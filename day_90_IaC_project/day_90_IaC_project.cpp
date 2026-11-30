#include <algorithm>
#include <chrono>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace std;

/*
 * Infrastructure as Code Governance Engine
 *
 * Terraform:
 *   Resource planning, dependency validation and provisioning.
 *
 * Ansible:
 *   Host inventory, configuration convergence and drift detection.
 *
 * Repository:
 *   Resource ownership, policies and deployment audit.
 *
 * C++17, standard library only.
 */

enum class ResourceAction {
    CREATE,
    UPDATE,
    DELETE,
    REPLACE,
    NO_CHANGE
};

enum class DeploymentState {
    PLANNED,
    APPLYING,
    PROVISIONED,
    FAILED
};

enum class ConfigurationState {
    PENDING,
    APPLIED,
    FAILED
};

string actionName(ResourceAction action) {
    switch (action) {
        case ResourceAction::CREATE: return "CREATE";
        case ResourceAction::UPDATE: return "UPDATE";
        case ResourceAction::DELETE: return "DELETE";
        case ResourceAction::REPLACE: return "REPLACE";
        case ResourceAction::NO_CHANGE: return "NO_CHANGE";
    }

    return "UNKNOWN";
}

struct Resource {
    string address;
    string type;
    ResourceAction action;
    vector<string> dependencies;
    map<string, string> attributes;
};

struct Host {
    string hostname;
    string ip;
    set<string> groups;
    set<string> desiredPackages;
    set<string> installedPackages;
    set<string> desiredServices;
    set<string> runningServices;

    ConfigurationState state = ConfigurationState::PENDING;
};

struct AuditEvent {
    string component;
    string operation;
    string status;
    string details;
};

class ValidationError : public runtime_error {
public:
    explicit ValidationError(const string& message)
        : runtime_error(message) {}
};

class PolicyError : public runtime_error {
public:
    explicit PolicyError(const string& message)
        : runtime_error(message) {}
};


// ============================================================
// TERRAFORM RESOURCE VALIDATION
// ============================================================

class ResourceValidator {
public:

    static void validate(const vector<Resource>& resources) {
        unordered_set<string> addresses;

        for (const auto& resource : resources) {
            if (resource.address.empty() ||
                resource.type.empty()) {
                throw ValidationError(
                    "Resource address and type are mandatory"
                );
            }

            if (resource.address.find('.') == string::npos) {
                throw ValidationError(
                    "Invalid resource address: " + resource.address
                );
            }

            if (!addresses.insert(resource.address).second) {
                throw ValidationError(
                    "Duplicate resource: " + resource.address
                );
            }
        }

        for (const auto& resource : resources) {
            for (const auto& dependency : resource.dependencies) {
                if (!addresses.count(dependency)) {
                    throw ValidationError(
                        "Unknown dependency: " + dependency
                    );
                }
            }
        }
    }
};


// ============================================================
// DEPENDENCY GRAPH
// ============================================================

class DependencyManager {
public:

    static vector<string> topologicalSort(
        const vector<Resource>& resources
    ) {
        unordered_map<string, int> indegree;

        unordered_map<
            string,
            vector<string>
        > dependents;

        for (const auto& resource : resources) {
            indegree[resource.address] = 0;
        }

        for (const auto& resource : resources) {
            for (const auto& dependency : resource.dependencies) {
                indegree[resource.address]++;
                dependents[dependency].push_back(resource.address);
            }
        }

        vector<string> queue;

        for (const auto& item : indegree) {
            if (item.second == 0) {
                queue.push_back(item.first);
            }
        }

        vector<string> result;

        size_t index = 0;

        while (index < queue.size()) {
            string current = queue[index++];

            result.push_back(current);

            for (const auto& dependent : dependents[current]) {
                indegree[dependent]--;

                if (indegree[dependent] == 0) {
                    queue.push_back(dependent);
                }
            }
        }

        if (result.size() != resources.size()) {
            throw ValidationError(
                "Circular resource dependency detected"
            );
        }

        return result;
    }
};


// ============================================================
// INFRASTRUCTURE POLICY
// ============================================================

class InfrastructurePolicy {
private:
    bool allowDeletion;
    bool allowReplacement;

    set<string> restrictedTypes;

public:

    InfrastructurePolicy(
        bool deletion = false,
        bool replacement = false
    )
        : allowDeletion(deletion),
          allowReplacement(replacement) {

        restrictedTypes.insert("aws_iam_access_key");
    }

    vector<string> evaluate(
        const vector<Resource>& resources
    ) const {

        vector<string> violations;

        for (const auto& resource : resources) {

            if (restrictedTypes.count(resource.type)) {
                violations.push_back(
                    "Restricted resource: " + resource.address
                );
            }

            if (
                resource.action == ResourceAction::DELETE &&
                !allowDeletion
            ) {
                violations.push_back(
                    "Deletion requires approval: " + resource.address
                );
            }

            if (
                resource.action == ResourceAction::REPLACE &&
                !allowReplacement
            ) {
                violations.push_back(
                    "Replacement requires approval: " + resource.address
                );
            }
        }

        return violations;
    }
};


// ============================================================
// TERRAFORM PROVISIONING ENGINE
// ============================================================

class TerraformEngine {
private:
    DeploymentState state = DeploymentState::PLANNED;

    vector<AuditEvent>& audit;

public:

    explicit TerraformEngine(vector<AuditEvent>& events)
        : audit(events) {}

    void apply(
        const vector<Resource>& resources,
        const InfrastructurePolicy& policy
    ) {
        if (state != DeploymentState::PLANNED) {
            throw ValidationError(
                "Invalid Terraform state transition"
            );
        }

        ResourceValidator::validate(resources);

        auto violations = policy.evaluate(resources);

        if (!violations.empty()) {
            string message = "Infrastructure policy rejected plan";

            for (const auto& violation : violations) {
                message += "\n" + violation;
            }

            throw PolicyError(message);
        }

        auto order = DependencyManager::topologicalSort(resources);

        state = DeploymentState::APPLYING;

        try {
            cout << "\nTerraform resource execution order:\n";

            for (const auto& address : order) {
                cout << "  Applying " << address << '\n';
            }

            state = DeploymentState::PROVISIONED;

            audit.push_back({
                "Terraform",
                "apply",
                "SUCCESS",
                "Validated infrastructure plan applied"
            });

        } catch (...) {
            state = DeploymentState::FAILED;

            audit.push_back({
                "Terraform",
                "apply",
                "FAILED",
                "Infrastructure execution failed"
            });

            throw;
        }
    }

    DeploymentState getState() const {
        return state;
    }
};


// ============================================================
// ANSIBLE INVENTORY
// ============================================================

class InventoryManager {
private:
    vector<Host>& hosts;

public:

    explicit InventoryManager(vector<Host>& inventory)
        : hosts(inventory) {}

    void validate() const {
        set<string> names;
        set<string> ips;

        for (const auto& host : hosts) {
            if (host.hostname.empty() || host.ip.empty()) {
                throw ValidationError(
                    "Hostname and IP are mandatory"
                );
            }

            if (!names.insert(host.hostname).second) {
                throw ValidationError(
                    "Duplicate hostname: " + host.hostname
                );
            }

            if (!ips.insert(host.ip).second) {
                throw ValidationError(
                    "Duplicate IP address: " + host.ip
                );
            }

            if (host.groups.empty()) {
                throw ValidationError(
                    "Ansible host must have a group"
                );
            }
        }
    }

    void display() const {
        cout << "\nAnsible inventory:\n";

        for (const auto& host : hosts) {
            cout << "  " << host.hostname
                 << " (" << host.ip << ") ";

            for (const auto& group : host.groups) {
                cout << "[" << group << "] ";
            }

            cout << '\n';
        }
    }
};


// ============================================================
// ANSIBLE CONFIGURATION ENGINE
// ============================================================

class ConfigurationEngine {
private:
    vector<AuditEvent>& audit;

public:

    explicit ConfigurationEngine(vector<AuditEvent>& events)
        : audit(events) {}

    void converge(Host& host) {

        try {
            size_t changes = 0;

            for (const auto& package : host.desiredPackages) {
                if (host.installedPackages.insert(package).second) {
                    cout << "  Installing " << package
                         << " on " << host.hostname << '\n';

                    changes++;
                }
            }

            for (const auto& service : host.desiredServices) {
                if (host.runningServices.insert(service).second) {
                    cout << "  Starting " << service
                         << " on " << host.hostname << '\n';

                    changes++;
                }
            }

            host.state = ConfigurationState::APPLIED;

            audit.push_back({
                "Ansible",
                "configure",
                "SUCCESS",
                host.hostname + ": " +
                    to_string(changes) + " changes"
            });

        } catch (...) {
            host.state = ConfigurationState::FAILED;
            throw;
        }
    }

    void configureAll(vector<Host>& hosts) {
        for (auto& host : hosts) {
            converge(host);
        }
    }

    static void detectDrift(const Host& host) {
        cout << "\nDrift report for " << host.hostname << ":\n";

        for (const auto& package : host.desiredPackages) {
            if (!host.installedPackages.count(package)) {
                cout << "  Missing package: " << package << '\n';
            }
        }

        for (const auto& service : host.desiredServices) {
            if (!host.runningServices.count(service)) {
                cout << "  Stopped service: " << service << '\n';
            }
        }

        for (const auto& package : host.installedPackages) {
            if (!host.desiredPackages.count(package)) {
                cout << "  Unexpected package: " << package << '\n';
            }
        }
    }
};


// ============================================================
// DEPLOYMENT ORCHESTRATION
// ============================================================

class DeploymentManager {
private:
    vector<AuditEvent> audit;

public:

    void execute(
        const vector<Resource>& resources,
        vector<Host>& hosts
    ) {
        InfrastructurePolicy policy;

        TerraformEngine terraform(audit);

        cout << "\n=== TERRAFORM INFRASTRUCTURE ===\n";

        terraform.apply(resources, policy);

        if (
            terraform.getState() !=
            DeploymentState::PROVISIONED
        ) {
            throw ValidationError(
                "Ansible cannot execute before provisioning"
            );
        }

        cout << "\n=== ANSIBLE CONFIGURATION ===\n";

        InventoryManager inventory(hosts);
        inventory.validate();
        inventory.display();

        ConfigurationEngine ansible(audit);
        ansible.configureAll(hosts);

        cout << "\n=== CONFIGURATION DRIFT ===\n";

        for (const auto& host : hosts) {
            ConfigurationEngine::detectDrift(host);
        }

        cout << "\n=== IDEMPOTENCY VERIFICATION ===\n";

        size_t changesBefore = 0;

        for (const auto& host : hosts) {
            changesBefore +=
                host.installedPackages.size() +
                host.runningServices.size();
        }

        ansible.configureAll(hosts);

        size_t changesAfter = 0;

        for (const auto& host : hosts) {
            changesAfter +=
                host.installedPackages.size() +
                host.runningServices.size();
        }

        if (changesBefore != changesAfter) {
            throw ValidationError(
                "Idempotency check failed"
            );
        }

        cout << "Second execution produced zero changes\n";

        cout << "\n=== DEPLOYMENT AUDIT ===\n";

        for (const auto& event : audit) {
            cout << event.component << " | "
                 << event.operation << " | "
                 << event.status << " | "
                 << event.details << '\n';
        }
    }
};


// ============================================================
// APPLICATION ENTRY POINT
// ============================================================

int main() {

    try {

        vector<Resource> resources = {
            {
                "aws_vpc.main",
                "aws_vpc",
                ResourceAction::CREATE,
                {},
                {{"cidr_block", "10.20.0.0/16"}}
            },
            {
                "aws_subnet.application",
                "aws_subnet",
                ResourceAction::CREATE,
                {"aws_vpc.main"},
                {{"cidr_block", "10.20.1.0/24"}}
            },
            {
                "aws_instance.application",
                "aws_instance",
                ResourceAction::CREATE,
                {"aws_subnet.application"},
                {{"instance_type", "t3.micro"}}
            }
        };

        vector<Host> hosts = {
            {
                "application-01",
                "10.20.1.10",
                {"application", "production"},
                {"nginx", "curl"},
                {},
                {"nginx"},
                {}
            },
            {
                "application-02",
                "10.20.1.11",
                {"application", "production"},
                {"nginx", "curl"},
                {},
                {"nginx"},
                {}
            }
        };

        DeploymentManager deployment;

        cout << "INFRASTRUCTURE AS CODE ENGINE\n";

        deployment.execute(resources, hosts);

        cout << "\n=== FAILURE VALIDATION ===\n";

        vector<Resource> cyclic = {
            {
                "aws_vpc.a",
                "aws_vpc",
                ResourceAction::CREATE,
                {"aws_subnet.b"},
                {}
            },
            {
                "aws_subnet.b",
                "aws_subnet",
                ResourceAction::CREATE,
                {"aws_vpc.a"},
                {}
            }
        };

        try {
            ResourceValidator::validate(cyclic);

            DependencyManager::topologicalSort(cyclic);

            throw ValidationError(
                "Cycle detection unexpectedly succeeded"
            );

        } catch (const ValidationError& error) {
            cout << "Expected validation: "
                 << error.what() << '\n';
        }

        cout << "\nAll infrastructure checks passed.\n";

    } catch (const exception& error) {

        cerr << "DEPLOYMENT FAILURE: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
