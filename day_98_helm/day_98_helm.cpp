#include <algorithm>
#include <cctype>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Helm Chart Governance and Release Eligibility Engine
 *
 * C++17
 *
 * Models:
 * - Chart metadata
 * - Chart versions
 * - Values configuration
 * - Template validation
 * - Environment policies
 * - Release revisions
 * - Automated checks
 * - Approval requirements
 * - Upgrade eligibility
 * - Rollback
 * - Release history
 *
 * The engine evaluates release decisions independently of
 * a Kubernetes cluster. Actual Helm execution is delegated
 * to the Helm CLI in deployment automation.
 */

namespace helm {

class ValidationError : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

class PolicyError : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

enum class ChartType {
    APPLICATION,
    LIBRARY
};

enum class Environment {
    DEVELOPMENT,
    STAGING,
    PRODUCTION
};

enum class ReleaseStatus {
    PENDING,
    DEPLOYED,
    FAILED,
    SUPERSEDED,
    ROLLED_BACK
};

enum class CheckStatus {
    PASSED,
    FAILED,
    UNKNOWN
};

enum class MergeStrategy {
    REPLACE,
    UPGRADE,
    ROLLBACK
};

std::string toString(ReleaseStatus status) {
    switch (status) {
        case ReleaseStatus::PENDING: return "PENDING";
        case ReleaseStatus::DEPLOYED: return "DEPLOYED";
        case ReleaseStatus::FAILED: return "FAILED";
        case ReleaseStatus::SUPERSEDED: return "SUPERSEDED";
        case ReleaseStatus::ROLLED_BACK: return "ROLLED_BACK";
    }
    return "UNKNOWN";
}

std::string toString(Environment environment) {
    switch (environment) {
        case Environment::DEVELOPMENT: return "DEVELOPMENT";
        case Environment::STAGING: return "STAGING";
        case Environment::PRODUCTION: return "PRODUCTION";
    }
    return "UNKNOWN";
}

struct ChartMetadata {
    std::string name;
    std::string version;
    std::string appVersion;
    std::string apiVersion = "v2";
    std::string description;
    ChartType type = ChartType::APPLICATION;
};

struct ResourceRequirements {
    std::string cpuRequest = "100m";
    std::string memoryRequest = "128Mi";
    std::string cpuLimit = "500m";
    std::string memoryLimit = "256Mi";
};

struct ChartValues {
    int replicas = 2;
    std::string imageRepository = "nginx";
    std::string imageTag = "1.27";
    std::string pullPolicy = "IfNotPresent";

    std::string serviceType = "ClusterIP";
    int servicePort = 80;
    int targetPort = 8080;

    std::string environment = "development";

    ResourceRequirements resources;
};

struct Chart {
    ChartMetadata metadata;
    ChartValues defaults;
    std::vector<std::string> templates;

    void validate() const;
};

struct Approval {
    std::string reviewer;
    bool authorized = false;
    bool approved = false;
};

struct AutomatedChecks {
    std::map<std::string, CheckStatus> results;

    bool allPassed() const {
        if (results.empty()) {
            return false;
        }

        return std::all_of(
            results.begin(),
            results.end(),
            [](const auto& item) {
                return item.second == CheckStatus::PASSED;
            }
        );
    }
};

struct ReleasePolicy {
    int minimumReplicas = 1;
    int requiredApprovals = 0;

    bool requirePinnedImage = true;
    bool requireResourceLimits = true;
    bool requireAllChecks = true;
    bool requireProductionApproval = true;

    bool allowRollback = true;
    bool allowMutableTags = false;
};

struct ReleaseRequest {
    std::string releaseName;
    std::string namespaceName;

    ChartValues values;

    Environment environment = Environment::DEVELOPMENT;

    AutomatedChecks checks;
    std::vector<Approval> approvals;

    bool chartValidated = false;
    bool manifestValidated = false;
};

struct EligibilityResult {
    bool eligible = false;
    std::vector<std::string> reasons;
};

struct ReleaseRevision {
    int revision = 0;
    std::string releaseName;
    std::string chartName;
    std::string chartVersion;
    std::string image;
    Environment environment = Environment::DEVELOPMENT;
    ReleaseStatus status = ReleaseStatus::PENDING;

    ChartValues values;
    std::string description;
};

class ValuesValidator {
public:
    static bool validName(const std::string& value) {
        if (value.empty() || value.size() > 63) {
            return false;
        }

        if (!std::islower(
                static_cast<unsigned char>(value.front())) &&
            !std::isdigit(
                static_cast<unsigned char>(value.front()))) {
            return false;
        }

        if (!std::isalnum(
                static_cast<unsigned char>(value.back()))) {
            return false;
        }

        return std::all_of(
            value.begin(),
            value.end(),
            [](unsigned char c) {
                return std::islower(c) ||
                       std::isdigit(c) ||
                       c == '-';
            }
        );
    }

    static bool validVersion(const std::string& version) {
        std::istringstream input(version);
        int major, minor, patch;
        char first, second;

        if (!(input >> major >> first >> minor >> second >> patch)) {
            return false;
        }

        return first == '.' &&
               second == '.' &&
               major >= 0 &&
               minor >= 0 &&
               patch >= 0;
    }

    static void validate(const ChartValues& values) {
        if (values.replicas < 1 || values.replicas > 100) {
            throw ValidationError(
                "Replica count must be between 1 and 100"
            );
        }

        if (values.imageRepository.empty() ||
            values.imageRepository.find(' ') != std::string::npos) {
            throw ValidationError("Invalid image repository");
        }

        if (values.imageTag.empty() ||
            values.imageTag.find(' ') != std::string::npos) {
            throw ValidationError("Invalid image tag");
        }

        if (values.serviceType != "ClusterIP" &&
            values.serviceType != "NodePort" &&
            values.serviceType != "LoadBalancer") {
            throw ValidationError("Invalid Kubernetes service type");
        }

        if (values.servicePort < 1 || values.servicePort > 65535 ||
            values.targetPort < 1 || values.targetPort > 65535) {
            throw ValidationError("Invalid service port");
        }

        if (values.environment != "development" &&
            values.environment != "staging" &&
            values.environment != "production") {
            throw ValidationError("Invalid deployment environment");
        }

        const auto& r = values.resources;

        if (r.cpuRequest.empty() ||
            r.memoryRequest.empty() ||
            r.cpuLimit.empty() ||
            r.memoryLimit.empty()) {
            throw ValidationError("Resource requirements are incomplete");
        }
    }
};

void Chart::validate() const {
    if (!ValuesValidator::validName(metadata.name)) {
        throw ValidationError("Invalid chart name");
    }

    if (!ValuesValidator::validVersion(metadata.version)) {
        throw ValidationError("Invalid chart version");
    }

    if (metadata.apiVersion != "v2") {
        throw ValidationError("Unsupported chart API version");
    }

    if (metadata.appVersion.empty()) {
        throw ValidationError("Application version is required");
    }

    if (templates.empty()) {
        throw ValidationError("Chart has no templates");
    }

    std::set<std::string> uniqueTemplates;

    for (const auto& file : templates) {
        if (file.empty() ||
            file.size() < 5 ||
            file.substr(file.size() - 5) != ".yaml") {
            throw ValidationError("Invalid template filename");
        }

        if (!uniqueTemplates.insert(file).second) {
            throw ValidationError("Duplicate template filename");
        }
    }

    ValuesValidator::validate(defaults);
}

class ReleasePolicyEngine {
private:
    ReleasePolicy policy;

public:
    explicit ReleasePolicyEngine(ReleasePolicy configuration)
        : policy(std::move(configuration)) {}

    EligibilityResult evaluate(
        const ReleaseRequest& request
    ) const {
        EligibilityResult result;

        const auto& values = request.values;

        try {
            ValuesValidator::validate(values);
        } catch (const ValidationError& error) {
            result.reasons.push_back(error.what());
        }

        if (!request.chartValidated) {
            result.reasons.push_back(
                "Chart validation has not passed"
            );
        }

        if (!request.manifestValidated) {
            result.reasons.push_back(
                "Rendered manifest validation has not passed"
            );
        }

        if (values.replicas < policy.minimumReplicas) {
            result.reasons.push_back(
                "Replica count is below environment policy"
            );
        }

        if (policy.requirePinnedImage &&
            !policy.allowMutableTags &&
            (values.imageTag == "latest" ||
             values.imageTag == "stable")) {
            result.reasons.push_back(
                "Mutable image tags are prohibited"
            );
        }

        if (policy.requireResourceLimits) {
            const auto& r = values.resources;

            if (r.cpuLimit.empty() || r.memoryLimit.empty()) {
                result.reasons.push_back(
                    "CPU and memory limits are mandatory"
                );
            }
        }

        if (policy.requireAllChecks &&
            !request.checks.allPassed()) {
            result.reasons.push_back(
                "One or more automated checks have not passed"
            );
        }

        int validApprovals = 0;

        std::set<std::string> reviewers;

        for (const auto& approval : request.approvals) {
            if (!approval.authorized) {
                continue;
            }

            if (!reviewers.insert(approval.reviewer).second) {
                continue;
            }

            if (approval.approved) {
                ++validApprovals;
            }
        }

        if (validApprovals < policy.requiredApprovals) {
            result.reasons.push_back(
                "Insufficient authorized approvals"
            );
        }

        if (request.environment == Environment::PRODUCTION &&
            policy.requireProductionApproval &&
            validApprovals == 0) {
            result.reasons.push_back(
                "Production requires at least one approval"
            );
        }

        result.eligible = result.reasons.empty();

        return result;
    }
};

class RepositoryReleaseEngine {
private:
    Chart chart;

    std::map<Environment, ReleasePolicyEngine> policies;

    std::map<std::string, std::vector<ReleaseRevision>> releases;

public:
    explicit RepositoryReleaseEngine(Chart source)
        : chart(std::move(source)) {
        chart.validate();

        ReleasePolicy development;
        development.minimumReplicas = 1;
        development.requiredApprovals = 0;

        ReleasePolicy staging;
        staging.minimumReplicas = 2;
        staging.requiredApprovals = 1;

        ReleasePolicy production;
        production.minimumReplicas = 3;
        production.requiredApprovals = 2;
        production.requireProductionApproval = true;

        policies.emplace(
            Environment::DEVELOPMENT,
            ReleasePolicyEngine(development)
        );

        policies.emplace(
            Environment::STAGING,
            ReleasePolicyEngine(staging)
        );

        policies.emplace(
            Environment::PRODUCTION,
            ReleasePolicyEngine(production)
        );
    }

    EligibilityResult evaluate(
        const ReleaseRequest& request
    ) const {
        auto found = policies.find(request.environment);

        if (found == policies.end()) {
            throw PolicyError("No policy for deployment environment");
        }

        return found->second.evaluate(request);
    }

    ReleaseRevision deploy(
        const ReleaseRequest& request
    ) {
        if (!ValuesValidator::validName(request.releaseName)) {
            throw ValidationError("Invalid release name");
        }

        if (!ValuesValidator::validName(request.namespaceName)) {
            throw ValidationError("Invalid namespace");
        }

        auto decision = evaluate(request);

        if (!decision.eligible) {
            std::ostringstream message;
            message << "Release rejected:";

            for (const auto& reason : decision.reasons) {
                message << "\n- " << reason;
            }

            throw PolicyError(message.str());
        }

        auto& history = releases[request.releaseName];

        ReleaseRevision revision;

        revision.revision =
            static_cast<int>(history.size()) + 1;

        revision.releaseName = request.releaseName;
        revision.chartName = chart.metadata.name;
        revision.chartVersion = chart.metadata.version;

        revision.image =
            request.values.imageRepository + ":" +
            request.values.imageTag;

        revision.environment = request.environment;
        revision.values = request.values;
        revision.status = ReleaseStatus::DEPLOYED;
        revision.description = "Successful deployment";

        if (!history.empty()) {
            history.back().status = ReleaseStatus::SUPERSEDED;
        }

        history.push_back(revision);

        return revision;
    }

    ReleaseRevision rollback(
        const std::string& releaseName,
        int targetRevision
    ) {
        auto found = releases.find(releaseName);

        if (found == releases.end()) {
            throw ValidationError("Unknown release");
        }

        auto& history = found->second;

        if (targetRevision < 1 ||
            targetRevision > static_cast<int>(history.size())) {
            throw ValidationError("Invalid rollback revision");
        }

        const auto target = history[targetRevision - 1];

        if (target.status == ReleaseStatus::FAILED) {
            throw PolicyError("Cannot restore a failed revision");
        }

        if (!history.empty()) {
            history.back().status = ReleaseStatus::SUPERSEDED;
        }

        ReleaseRevision restored = target;

        restored.revision =
            static_cast<int>(history.size()) + 1;

        restored.status = ReleaseStatus::ROLLED_BACK;

        restored.description =
            "Rollback to revision " +
            std::to_string(targetRevision);

        history.push_back(restored);

        return restored;
    }

    const std::vector<ReleaseRevision>& history(
        const std::string& releaseName
    ) const {
        auto found = releases.find(releaseName);

        if (found == releases.end()) {
            throw ValidationError("Release history not found");
        }

        return found->second;
    }

    void printHistory(const std::string& releaseName) const {
        const auto& entries = history(releaseName);

        std::cout
            << "\nRELEASE HISTORY\n"
            << std::left
            << std::setw(12) << "REVISION"
            << std::setw(18) << "ENVIRONMENT"
            << std::setw(16) << "IMAGE"
            << "STATUS\n";

        for (const auto& entry : entries) {
            std::cout
                << std::left
                << std::setw(12) << entry.revision
                << std::setw(18) << toString(entry.environment)
                << std::setw(16) << entry.image
                << toString(entry.status)
                << '\n';
        }
    }
};

AutomatedChecks successfulChecks() {
    return AutomatedChecks{
        {
            {"chart-lint", CheckStatus::PASSED},
            {"template-validation", CheckStatus::PASSED},
            {"security-scan", CheckStatus::PASSED},
            {"deployment-tests", CheckStatus::PASSED}
        }
    };
}

void runTests() {
    ChartValues valid;

    ValuesValidator::validate(valid);

    ChartValues invalid;
    invalid.replicas = 0;

    bool rejected = false;

    try {
        ValuesValidator::validate(invalid);
    } catch (const ValidationError&) {
        rejected = true;
    }

    if (!rejected) {
        throw std::runtime_error("Replica validation test failed");
    }

    Chart chart{
        {
            "enterprise-web",
            "1.0.0",
            "2.4.0",
            "v2",
            "Enterprise web chart",
            ChartType::APPLICATION
        },
        valid,
        {
            "deployment.yaml",
            "service.yaml",
            "configmap.yaml"
        }
    };

    chart.validate();

    std::cout << "All C++ validation tests passed.\n";
}

void demonstrate() {
    ChartValues defaults;

    Chart chart{
        {
            "enterprise-web",
            "1.0.0",
            "2.4.0",
            "v2",
            "Enterprise web application",
            ChartType::APPLICATION
        },
        defaults,
        {
            "deployment.yaml",
            "service.yaml",
            "_helpers.yaml"
        }
    };

    RepositoryReleaseEngine engine(chart);

    ReleaseRequest request;

    request.releaseName = "enterprise-web";
    request.namespaceName = "development";
    request.environment = Environment::DEVELOPMENT;

    request.values = defaults;
    request.values.replicas = 3;
    request.values.imageTag = "1.28";

    request.checks = successfulChecks();
    request.chartValidated = true;
    request.manifestValidated = true;

    auto result = engine.evaluate(request);

    std::cout << "DEVELOPMENT ELIGIBILITY: "
              << (result.eligible ? "APPROVED" : "REJECTED")
              << '\n';

    auto deployed = engine.deploy(request);

    std::cout << "DEPLOYED REVISION: "
              << deployed.revision << '\n';

    // Upgrade with a new values configuration.
    request.values.replicas = 4;
    request.values.imageTag = "1.29";

    auto upgraded = engine.deploy(request);

    std::cout << "UPGRADED REVISION: "
              << upgraded.revision << '\n';

    // Rollback restores the first revision's configuration.
    auto restored = engine.rollback("enterprise-web", 1);

    std::cout << "ROLLBACK REVISION: "
              << restored.revision << '\n';

    engine.printHistory("enterprise-web");

    // Production demonstrates approval and policy requirements.
    ReleaseRequest production = request;

    production.releaseName = "production-web";
    production.namespaceName = "production";
    production.environment = Environment::PRODUCTION;
    production.values.environment = "production";
    production.values.replicas = 3;

    production.approvals = {
        {"reviewer-a", true, true},
        {"reviewer-b", true, true}
    };

    auto productionResult = engine.evaluate(production);

    std::cout << "\nPRODUCTION ELIGIBILITY: "
              << (productionResult.eligible
                      ? "APPROVED"
                      : "REJECTED")
              << '\n';

    if (!productionResult.eligible) {
        for (const auto& reason : productionResult.reasons) {
            std::cout << "- " << reason << '\n';
        }
    }
}

} // namespace helm

int main(int argc, char* argv[]) {
    try {
        if (argc > 1 && std::string(argv[1]) == "--test") {
            helm::runTests();
        } else {
            helm::demonstrate();
        }

        return 0;

    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << '\n';
        return 1;
    }
}
