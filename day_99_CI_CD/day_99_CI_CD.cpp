#include <algorithm>
#include <cctype>
#include <cstdint>
#include <exception>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

enum class PipelineStage {
    Pending,
    Validating,
    Building,
    Testing,
    Scanning,
    Publishing,
    Deploying,
    Verifying,
    Succeeded,
    Failed
};

enum class DeploymentState {
    Progressing,
    Ready,
    Failed,
    RolledBack
};

enum class Environment {
    Development,
    Staging,
    Production
};

string toString(PipelineStage stage) {
    static const map<PipelineStage, string> names = {
        {PipelineStage::Pending, "PENDING"},
        {PipelineStage::Validating, "VALIDATING"},
        {PipelineStage::Building, "BUILDING"},
        {PipelineStage::Testing, "TESTING"},
        {PipelineStage::Scanning, "SCANNING"},
        {PipelineStage::Publishing, "PUBLISHING"},
        {PipelineStage::Deploying, "DEPLOYING"},
        {PipelineStage::Verifying, "VERIFYING"},
        {PipelineStage::Succeeded, "SUCCEEDED"},
        {PipelineStage::Failed, "FAILED"}
    };

    return names.at(stage);
}

class PipelineException : public runtime_error {
public:
    explicit PipelineException(const string& message)
        : runtime_error(message) {}
};

struct Application {
    string name;
    string version;
    string revision;
    string branch;
    int port;
    int replicas;
};

struct PipelinePolicy {
    Environment environment;
    string namespaceName;
    string registry;
    set<string> requiredChecks;
    int minimumReplicas;

    void validate() const {
        if (namespaceName.empty() || registry.empty()) {
            throw PipelineException("Namespace and registry are required.");
        }

        if (requiredChecks.empty()) {
            throw PipelineException("At least one required check is necessary.");
        }

        if (minimumReplicas < 1) {
            throw PipelineException("Minimum replicas must be positive.");
        }
    }
};

struct Image {
    string reference;
    string digest;
    string sourceRevision;
};

struct Deployment {
    string id;
    string application;
    string namespaceName;
    Image image;
    int replicas;
    int readyReplicas;
    int revision;
    DeploymentState state;
};

struct PipelineRun {
    string id;
    PipelineStage stage = PipelineStage::Pending;
    optional<Image> image;
    optional<string> error;
    vector<PipelineStage> events;
};

class ImageRegistry {
private:
    map<string, Image> images;

    static string hashInput(const string& input) {
        // Deterministic demonstration fingerprint, not a cryptographic
        // replacement for a production SHA-256 image digest.
        uint64_t hash = 14695981039346656037ULL;

        for (unsigned char ch : input) {
            hash ^= ch;
            hash *= 1099511628211ULL;
        }

        stringstream output;
        output << hex << setw(16) << setfill('0') << hash;
        return output.str();
    }

public:
    Image publish(const string& reference, const string& revision) {
        if (reference.empty() || revision.empty()) {
            throw PipelineException("Invalid image publishing request.");
        }

        Image image{
            reference,
            hashInput(reference + ":" + revision),
            revision
        };

        auto existing = images.find(reference);

        if (existing != images.end() &&
            existing->second.digest != image.digest) {
            throw PipelineException("Image tag collision detected.");
        }

        images[reference] = image;
        return image;
    }

    bool contains(const Image& image) const {
        auto found = images.find(image.reference);

        return found != images.end() &&
               found->second.digest == image.digest;
    }
};

class KubernetesCluster {
private:
    map<string, Deployment> active;
    map<string, vector<Deployment>> history;
    int nextId = 1;

    static string key(const string& ns, const string& app) {
        return ns + "/" + app;
    }

public:
    Deployment deploy(
        const Application& app,
        const PipelinePolicy& policy,
        const Image& image,
        bool simulateFailure
    ) {
        string deploymentKey = key(policy.namespaceName, app.name);

        int revision = 1;

        auto current = active.find(deploymentKey);

        if (current != active.end()) {
            revision = current->second.revision + 1;
            history[deploymentKey].push_back(current->second);
        }

        Deployment deployment{
            "deployment-" + to_string(nextId++),
            app.name,
            policy.namespaceName,
            image,
            app.replicas,
            0,
            revision,
            DeploymentState::Progressing
        };

        active[deploymentKey] = deployment;

        if (simulateFailure) {
            active[deploymentKey].state = DeploymentState::Failed;
            throw PipelineException("Kubernetes rollout failed.");
        }

        deployment.readyReplicas = app.replicas;
        deployment.state = DeploymentState::Ready;

        active[deploymentKey] = deployment;

        return deployment;
    }

    Deployment rollback(
        const string& namespaceName,
        const string& application
    ) {
        string deploymentKey = key(namespaceName, application);

        auto found = history.find(deploymentKey);

        if (found == history.end() || found->second.empty()) {
            throw PipelineException("No previous deployment is available.");
        }

        auto current = active.find(deploymentKey);

        if (current == active.end()) {
            throw PipelineException("Active deployment is missing.");
        }

        Deployment restored = found->second.back();
        found->second.pop_back();

        restored.revision = current->second.revision + 1;
        restored.id = "deployment-" + to_string(nextId++);
        restored.state = DeploymentState::Ready;
        restored.readyReplicas = restored.replicas;

        active[deploymentKey] = restored;

        return restored;
    }

    optional<Deployment> get(
        const string& namespaceName,
        const string& application
    ) const {
        auto found = active.find(key(namespaceName, application));

        if (found == active.end()) {
            return nullopt;
        }

        return found->second;
    }
};

class GovernanceEngine {
private:
    PipelinePolicy policy;
    ImageRegistry& registry;
    KubernetesCluster& cluster;
    int nextRun = 1;

    void transition(PipelineRun& run, PipelineStage stage) {
        run.stage = stage;
        run.events.push_back(stage);
        cout << "Pipeline " << run.id
             << " -> " << toString(stage) << '\n';
    }

    void validate(const Application& app) const {
        if (app.name.empty() || app.name.size() > 63) {
            throw PipelineException("Invalid application name.");
        }

        if (!all_of(
            app.name.begin(),
            app.name.end(),
            [](unsigned char ch) {
                return islower(ch) || isdigit(ch) || ch == '-';
            }
        )) {
            throw PipelineException("Application name must be lowercase DNS syntax.");
        }

        if (app.version.empty() || app.revision.size() < 7) {
            throw PipelineException("Invalid version or source revision.");
        }

        if (app.port < 1 || app.port > 65535) {
            throw PipelineException("Invalid container port.");
        }

        if (app.replicas < 1 || app.replicas > 100) {
            throw PipelineException("Replica count must be between 1 and 100.");
        }

        if (
            policy.environment == Environment::Production &&
            app.branch != "main"
        ) {
            throw PipelineException("Production requires main branch.");
        }
    }

    void evaluateChecks(
        const map<string, bool>& checks
    ) const {
        for (const auto& required : policy.requiredChecks) {
            auto found = checks.find(required);

            if (found == checks.end() || !found->second) {
                throw PipelineException(
                    "Required status check failed: " + required
                );
            }
        }
    }

public:
    GovernanceEngine(
        PipelinePolicy policy,
        ImageRegistry& registry,
        KubernetesCluster& cluster
    ) : policy(std::move(policy)),
        registry(registry),
        cluster(cluster) {
        this->policy.validate();
    }

    PipelineRun execute(
        const Application& app,
        const map<string, bool>& checks,
        int criticalVulnerabilities,
        int highVulnerabilities,
        bool deploymentFailure = false
    ) {
        PipelineRun run;
        run.id = "run-" + to_string(nextRun++);

        try {
            transition(run, PipelineStage::Validating);
            validate(app);

            transition(run, PipelineStage::Building);

            string reference =
                policy.registry + "/" +
                app.name + ":" + app.version;

            transition(run, PipelineStage::Testing);
            evaluateChecks(checks);

            transition(run, PipelineStage::Scanning);

            if (criticalVulnerabilities > 0 ||
                highVulnerabilities > 0) {
                throw PipelineException(
                    "Security policy rejected the image."
                );
            }

            transition(run, PipelineStage::Publishing);

            Image image = registry.publish(reference, app.revision);

            if (!registry.contains(image)) {
                throw PipelineException("Registry verification failed.");
            }

            run.image = image;

            transition(run, PipelineStage::Deploying);

            Deployment deployment = cluster.deploy(
                app,
                policy,
                image,
                deploymentFailure
            );

            transition(run, PipelineStage::Verifying);

            if (
                deployment.state != DeploymentState::Ready ||
                deployment.readyReplicas < policy.minimumReplicas
            ) {
                throw PipelineException("Deployment readiness failed.");
            }

            transition(run, PipelineStage::Succeeded);

        } catch (const exception& error) {
            run.error = error.what();
            transition(run, PipelineStage::Failed);
        }

        return run;
    }

    Deployment rollback(const string& application) {
        return cluster.rollback(policy.namespaceName, application);
    }
};

void printDeployment(const Deployment& deployment) {
    cout << "\nDeployment details\n"
         << "Application: " << deployment.application << '\n'
         << "Namespace: " << deployment.namespaceName << '\n'
         << "Image: " << deployment.image.reference << '\n'
         << "Digest: " << deployment.image.digest << '\n'
         << "Revision: " << deployment.revision << '\n'
         << "Ready replicas: " << deployment.readyReplicas
         << "/" << deployment.replicas << '\n';
}

int main() {
    try {
        PipelinePolicy policy{
            Environment::Production,
            "production",
            "registry.example.com",
            {"unit", "integration", "security"},
            2
        };

        ImageRegistry registry;
        KubernetesCluster cluster;

        GovernanceEngine engine(policy, registry, cluster);

        Application first{
            "orders-api",
            "1.0.0",
            "a1b2c3d4e5f6",
            "main",
            8080,
            3
        };

        map<string, bool> passingChecks{
            {"unit", true},
            {"integration", true},
            {"security", true}
        };

        PipelineRun initial = engine.execute(
            first,
            passingChecks,
            0,
            0
        );

        if (initial.stage != PipelineStage::Succeeded) {
            throw PipelineException("Initial deployment failed.");
        }

        Application second = first;
        second.version = "2.0.0";
        second.revision = "b1c2d3e4f5a6";

        PipelineRun failed = engine.execute(
            second,
            passingChecks,
            0,
            0,
            true
        );

        if (failed.stage != PipelineStage::Failed) {
            throw PipelineException("Failure simulation was unsuccessful.");
        }

        cout << "\nRolling back failed deployment...\n";

        Deployment restored = engine.rollback("orders-api");
        printDeployment(restored);

        map<string, bool> failedChecks{
            {"unit", true},
            {"integration", false},
            {"security", true}
        };

        PipelineRun rejected = engine.execute(
            first,
            failedChecks,
            0,
            0
        );

        if (
            rejected.stage != PipelineStage::Failed ||
            rejected.image.has_value()
        ) {
            throw PipelineException("Failed checks were not enforced.");
        }

        PipelineRun insecure = engine.execute(
            first,
            passingChecks,
            1,
            0
        );

        if (insecure.stage != PipelineStage::Failed) {
            throw PipelineException("Security gate was not enforced.");
        }

        cout << "\nAll governance engine tests passed.\n";

    } catch (const exception& error) {
        cerr << "Execution error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
