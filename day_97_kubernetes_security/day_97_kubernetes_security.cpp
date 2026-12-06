#include <algorithm>
#include <chrono>
#include <cstdint>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

using namespace std;

enum class SubjectKind {
    User,
    Group,
    ServiceAccount
};

enum class RoleKind {
    Namespaced,
    Cluster
};

enum class AuditDecision {
    Allowed,
    Denied
};

struct Subject {
    SubjectKind kind;
    string name;
    string namespaceName;

    bool operator==(const Subject& other) const {
        return kind == other.kind &&
               name == other.name &&
               namespaceName == other.namespaceName;
    }
};

struct Rule {
    set<string> apiGroups;
    set<string> resources;
    set<string> verbs;
    set<string> resourceNames;

    bool matches(
        const string& verb,
        const string& apiGroup,
        const string& resource,
        const string& resourceName
    ) const {
        auto contains = [](const set<string>& values,
                           const string& value) {
            return values.count("*") || values.count(value);
        };

        return contains(verbs, verb) &&
               contains(apiGroups, apiGroup) &&
               contains(resources, resource) &&
               (resourceNames.empty() ||
                resourceNames.count(resourceName));
    }
};

struct Role {
    string name;
    string namespaceName;
    vector<Rule> rules;
};

struct ClusterRole {
    string name;
    vector<Rule> rules;
};

struct RoleBinding {
    string name;
    string namespaceName;
    vector<Subject> subjects;
    RoleKind roleKind;
    string roleName;
};

struct ClusterRoleBinding {
    string name;
    vector<Subject> subjects;
    string clusterRoleName;
};

struct ServiceAccount {
    string name;
    string namespaceName;
    bool automountToken = false;
};

struct SecurityContext {
    int runAsUser = 10001;
    int runAsGroup = 10001;
    bool runAsNonRoot = true;
    bool readOnlyRootFilesystem = true;
    bool allowPrivilegeEscalation = false;
    bool privileged = false;
    set<string> capabilitiesAdd;
    set<string> capabilitiesDrop = {"ALL"};
    string seccompProfile = "RuntimeDefault";
};

struct Container {
    string name;
    string image;
    SecurityContext security;
};

struct Pod {
    string name;
    string namespaceName;
    string serviceAccountName;
    SecurityContext security;
    vector<Container> containers;
    bool hostNetwork = false;
    bool hostPID = false;
    bool hostIPC = false;
};

struct AccessRequest {
    Subject subject;
    string verb;
    string apiGroup;
    string resource;
    string namespaceName;
    string resourceName;
    set<string> groups;
};

struct AuditRecord {
    string subject;
    string operation;
    string resource;
    string namespaceName;
    AuditDecision decision;
    string reason;
};

struct AuthorizationResult {
    bool allowed;
    string reason;
};

static void validateName(const string& value,
                         const string& field) {
    if (value.empty() || value.size() > 253) {
        throw invalid_argument("Invalid " + field);
    }

    for (char c : value) {
        if (!(isalnum(static_cast<unsigned char>(c)) ||
              c == '-' || c == '.')) {
            throw invalid_argument("Invalid " + field);
        }
    }

    if (!isalnum(static_cast<unsigned char>(value.front())) ||
        !isalnum(static_cast<unsigned char>(value.back()))) {
        throw invalid_argument("Invalid " + field);
    }
}

class KubernetesGovernanceEngine {
private:
    map<pair<string, string>, Role> roles;
    map<string, ClusterRole> clusterRoles;
    map<pair<string, string>, ServiceAccount> accounts;

    vector<RoleBinding> roleBindings;
    vector<ClusterRoleBinding> clusterBindings;
    vector<AuditRecord> audit;

    uint64_t policyVersion = 1;

    bool subjectMatches(
        const Subject& actual,
        const Subject& expected,
        const set<string>& groups
    ) const {
        if (expected.kind == SubjectKind::User) {
            return actual.kind == SubjectKind::User &&
                   actual.name == expected.name;
        }

        if (expected.kind == SubjectKind::Group) {
            return groups.count(expected.name) > 0;
        }

        return actual.kind == SubjectKind::ServiceAccount &&
               expected.kind == SubjectKind::ServiceAccount &&
               actual.name == expected.name &&
               actual.namespaceName == expected.namespaceName;
    }

    bool bindingMatches(
        const vector<Subject>& subjects,
        const AccessRequest& request
    ) const {
        return any_of(
            subjects.begin(),
            subjects.end(),
            [&](const Subject& subject) {
                return subjectMatches(
                    request.subject,
                    subject,
                    request.groups
                );
            }
        );
    }

    static bool rulesMatch(
        const vector<Rule>& rules,
        const AccessRequest& request
    ) {
        return any_of(
            rules.begin(),
            rules.end(),
            [&](const Rule& rule) {
                return rule.matches(
                    request.verb,
                    request.apiGroup,
                    request.resource,
                    request.resourceName
                );
            }
        );
    }

    void record(
        const AccessRequest& request,
        bool allowed,
        const string& reason
    ) {
        audit.push_back({
            request.subject.name,
            request.verb,
            request.resource,
            request.namespaceName,
            allowed ? AuditDecision::Allowed
                    : AuditDecision::Denied,
            reason
        });
    }

    static void validateContext(
        const SecurityContext& context,
        const string& location,
        vector<string>& violations
    ) {
        if (context.privileged) {
            violations.push_back(
                location + ": privileged execution prohibited"
            );
        }

        if (context.allowPrivilegeEscalation) {
            violations.push_back(
                location + ": privilege escalation enabled"
            );
        }

        if (!context.runAsNonRoot || context.runAsUser == 0) {
            violations.push_back(
                location + ": non-root execution required"
            );
        }

        if (context.runAsUser < 0 || context.runAsGroup < 0) {
            violations.push_back(
                location + ": invalid UID or GID"
            );
        }

        if (!context.readOnlyRootFilesystem) {
            violations.push_back(
                location + ": writable root filesystem"
            );
        }

        if (!context.capabilitiesDrop.count("ALL")) {
            violations.push_back(
                location + ": ALL capabilities must be dropped"
            );
        }

        if (!context.capabilitiesAdd.empty()) {
            violations.push_back(
                location + ": additional capabilities prohibited"
            );
        }

        if (context.seccompProfile != "RuntimeDefault" &&
            context.seccompProfile != "Localhost") {
            violations.push_back(
                location + ": invalid seccomp profile"
            );
        }
    }

public:
    void addRole(const Role& role) {
        validateName(role.name, "Role name");
        validateName(role.namespaceName, "namespace");

        if (role.rules.empty()) {
            throw invalid_argument("Role requires rules");
        }

        auto key = make_pair(role.namespaceName, role.name);

        if (roles.count(key)) {
            throw invalid_argument("Duplicate Role");
        }

        roles.emplace(key, role);
        ++policyVersion;
    }

    void addClusterRole(const ClusterRole& role) {
        validateName(role.name, "ClusterRole name");

        if (role.rules.empty()) {
            throw invalid_argument("ClusterRole requires rules");
        }

        if (clusterRoles.count(role.name)) {
            throw invalid_argument("Duplicate ClusterRole");
        }

        clusterRoles.emplace(role.name, role);
        ++policyVersion;
    }

    void addServiceAccount(const ServiceAccount& account) {
        validateName(account.name, "ServiceAccount");
        validateName(account.namespaceName, "namespace");

        auto key = make_pair(
            account.namespaceName,
            account.name
        );

        if (accounts.count(key)) {
            throw invalid_argument("Duplicate ServiceAccount");
        }

        accounts.emplace(key, account);
    }

    void addRoleBinding(const RoleBinding& binding) {
        validateName(binding.name, "RoleBinding");

        if (binding.subjects.empty()) {
            throw invalid_argument("Binding requires subjects");
        }

        if (binding.roleKind == RoleKind::Namespaced) {
            auto key = make_pair(
                binding.namespaceName,
                binding.roleName
            );

            if (!roles.count(key)) {
                throw invalid_argument("Referenced Role not found");
            }
        } else if (!clusterRoles.count(binding.roleName)) {
            throw invalid_argument(
                "Referenced ClusterRole not found"
            );
        }

        roleBindings.push_back(binding);
        ++policyVersion;
    }

    void addClusterRoleBinding(
        const ClusterRoleBinding& binding
    ) {
        validateName(binding.name, "ClusterRoleBinding");

        if (binding.subjects.empty()) {
            throw invalid_argument("Binding requires subjects");
        }

        if (!clusterRoles.count(binding.clusterRoleName)) {
            throw invalid_argument("ClusterRole not found");
        }

        clusterBindings.push_back(binding);
        ++policyVersion;
    }

    AuthorizationResult authorize(
        const AccessRequest& request
    ) {
        if (request.verb.empty() ||
            request.resource.empty() ||
            request.namespaceName.empty()) {
            throw invalid_argument(
                "Incomplete authorization request"
            );
        }

        string reason = "No matching RBAC rule";

        for (const auto& binding : roleBindings) {
            if (binding.namespaceName != request.namespaceName) {
                continue;
            }

            if (!bindingMatches(binding.subjects, request)) {
                continue;
            }

            const vector<Rule>* rules = nullptr;

            if (binding.roleKind == RoleKind::Namespaced) {
                auto it = roles.find({
                    binding.namespaceName,
                    binding.roleName
                });

                if (it != roles.end()) {
                    rules = &it->second.rules;
                }
            } else {
                auto it = clusterRoles.find(binding.roleName);

                if (it != clusterRoles.end()) {
                    rules = &it->second.rules;
                }
            }

            if (rules && rulesMatch(*rules, request)) {
                reason = "Granted by RoleBinding " + binding.name;
                record(request, true, reason);
                return {true, reason};
            }
        }

        for (const auto& binding : clusterBindings) {
            if (!bindingMatches(binding.subjects, request)) {
                continue;
            }

            auto it = clusterRoles.find(
                binding.clusterRoleName
            );

            if (it != clusterRoles.end() &&
                rulesMatch(it->second.rules, request)) {
                reason = "Granted by ClusterRoleBinding " +
                         binding.name;
                record(request, true, reason);
                return {true, reason};
            }
        }

        record(request, false, reason);
        return {false, reason};
    }

    void requireAuthorization(const AccessRequest& request) {
        auto result = authorize(request);

        if (!result.allowed) {
            throw runtime_error(
                "RBAC denied " + request.verb +
                " on " + request.resource
            );
        }
    }

    vector<string> validatePod(const Pod& pod) const {
        vector<string> violations;

        validateName(pod.name, "Pod name");
        validateName(pod.namespaceName, "namespace");
        validateName(pod.serviceAccountName, "ServiceAccount");

        auto accountKey = make_pair(
            pod.namespaceName,
            pod.serviceAccountName
        );

        if (!accounts.count(accountKey)) {
            violations.push_back(
                "ServiceAccount does not exist"
            );
        }

        if (pod.containers.empty()) {
            violations.push_back(
                "Pod must contain at least one container"
            );
        }

        if (pod.hostNetwork) {
            violations.push_back("Host networking prohibited");
        }

        if (pod.hostPID) {
            violations.push_back("Host PID prohibited");
        }

        if (pod.hostIPC) {
            violations.push_back("Host IPC prohibited");
        }

        validateContext(
            pod.security,
            "Pod",
            violations
        );

        for (const auto& container : pod.containers) {
            validateName(container.name, "container name");

            if (container.image.empty()) {
                violations.push_back(
                    "Container image is required"
                );
            }

            validateContext(
                container.security,
                "Container/" + container.name,
                violations
            );
        }

        sort(violations.begin(), violations.end());
        violations.erase(
            unique(violations.begin(), violations.end()),
            violations.end()
        );

        return violations;
    }

    void admitPod(const Pod& pod) const {
        auto violations = validatePod(pod);

        if (!violations.empty()) {
            string message = "Pod rejected:";

            for (const auto& violation : violations) {
                message += "\n - " + violation;
            }

            throw runtime_error(message);
        }
    }

    void printAudit() const {
        cout << "\nSECURITY AUDIT\n";

        size_t allowed = 0;
        size_t denied = 0;

        for (const auto& event : audit) {
            if (event.decision == AuditDecision::Allowed) {
                ++allowed;
            } else {
                ++denied;
            }

            cout << event.subject << " | "
                 << event.operation << " | "
                 << event.resource << " | "
                 << event.namespaceName << " | "
                 << (event.decision == AuditDecision::Allowed
                     ? "ALLOW" : "DENY")
                 << " | " << event.reason << '\n';
        }

        cout << "Total: " << audit.size()
             << ", Allowed: " << allowed
             << ", Denied: " << denied << '\n';
    }

    uint64_t getPolicyVersion() const {
        return policyVersion;
    }
};

int main() {
    try {
        KubernetesGovernanceEngine engine;

        Rule podReadRule{
            {""},
            {"pods"},
            {"get", "list", "watch"},
            {}
        };

        Rule deploymentReadRule{
            {"apps"},
            {"deployments"},
            {"get", "list", "watch"},
            {}
        };

        engine.addRole({
            "pod-reader",
            "production",
            {podReadRule}
        });

        engine.addClusterRole({
            "deployment-observer",
            {deploymentReadRule}
        });

        engine.addServiceAccount({
            "api-worker",
            "production",
            false
        });

        Subject worker{
            SubjectKind::ServiceAccount,
            "api-worker",
            "production"
        };

        engine.addRoleBinding({
            "api-pod-reader",
            "production",
            {worker},
            RoleKind::Namespaced,
            "pod-reader"
        });

        engine.addClusterRoleBinding({
            "api-deployment-observer",
            {worker},
            "deployment-observer"
        });

        cout << "KUBERNETES RBAC GOVERNANCE\n";

        vector<AccessRequest> requests = {
            {
                worker, "get", "", "pods",
                "production", "", {}
            },
            {
                worker, "delete", "", "pods",
                "production", "", {}
            },
            {
                worker, "get", "apps", "deployments",
                "production", "", {}
            },
            {
                worker, "get", "", "secrets",
                "production", "", {}
            },
            {
                worker, "get", "", "pods",
                "development", "", {}
            }
        };

        for (const auto& request : requests) {
            auto result = engine.authorize(request);

            cout << request.verb << " "
                 << request.resource << " "
                 << request.namespaceName << " => "
                 << (result.allowed ? "ALLOWED" : "DENIED")
                 << '\n';
        }

        SecurityContext secure{
            10001,
            10001,
            true,
            true,
            false,
            false,
            {},
            {"ALL"},
            "RuntimeDefault"
        };

        Pod validPod{
            "api-service",
            "production",
            "api-worker",
            secure,
            {
                {
                    "api",
                    "registry.example.com/api:1.0.0",
                    secure
                }
            },
            false,
            false,
            false
        };

        cout << "\nPOD ADMISSION\n";
        engine.admitPod(validPod);
        cout << "api-service: ACCEPTED\n";

        SecurityContext insecure{
            0,
            0,
            false,
            false,
            true,
            true,
            {"SYS_ADMIN"},
            {},
            "Unconfined"
        };

        Pod invalidPod{
            "unsafe-api",
            "production",
            "api-worker",
            insecure,
            {
                {
                    "api",
                    "registry.example.com/api:latest",
                    insecure
                }
            },
            true,
            false,
            false
        };

        try {
            engine.admitPod(invalidPod);
        } catch (const exception& error) {
            cout << "\nUNSAFE POD REJECTED\n"
                 << error.what() << '\n';
        }

        // Authorization must not become implicit from identity alone.
        auto denied = engine.authorize({
            worker,
            "create",
            "",
            "secrets",
            "production",
            "",
            {}
        });

        if (denied.allowed) {
            throw logic_error(
                "Security invariant violated: secret creation allowed"
            );
        }

        auto allowed = engine.authorize({
            worker,
            "list",
            "",
            "pods",
            "production",
            "",
            {}
        });

        if (!allowed.allowed) {
            throw logic_error(
                "Security invariant violated: Pod listing denied"
            );
        }

        engine.printAudit();

        cout << "\nPolicy version: "
             << engine.getPolicyVersion() << '\n';

        cout << "ALL GOVERNANCE TESTS PASSED\n";

    } catch (const exception& error) {
        cerr << "FATAL: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
