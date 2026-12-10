#include <algorithm>
#include <chrono>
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

/*
 * GitOps Deployment and Reconciliation Engine
 *
 * C++17 implementation of declarative infrastructure management.
 *
 * Models:
 * - Git revisions
 * - Desired application resources
 * - Actual cluster resources
 * - Deployment policies
 * - Drift detection
 * - Status checks
 * - Pruning
 * - Reconciliation
 * - Deployment rollback
 * - Audit history
 *
 * No external dependencies.
 */

enum class ResourceKind {
    Deployment,
    Service,
    ConfigMap
};

enum class DeploymentStatus {
    Pending,
    Reconciling,
    Healthy,
    Degraded,
    Failed
};

enum class ChangeType {
    Created,
    Updated,
    Deleted,
    Unchanged
};

enum class SyncPolicy {
    Manual,
    Automatic
};

std::string toString(ResourceKind kind) {
    switch (kind) {
        case ResourceKind::Deployment:
            return "Deployment";
        case ResourceKind::Service:
            return "Service";
        case ResourceKind::ConfigMap:
            return "ConfigMap";
    }

    throw std::logic_error("Unknown resource kind.");
}

std::string toString(ChangeType change) {
    switch (change) {
        case ChangeType::Created:
            return "CREATED";
        case ChangeType::Updated:
            return "UPDATED";
        case ChangeType::Deleted:
            return "DELETED";
        case ChangeType::Unchanged:
            return "UNCHANGED";
    }

    return "UNKNOWN";
}

std::string toString(DeploymentStatus status) {
    switch (status) {
        case DeploymentStatus::Pending:
            return "PENDING";
        case DeploymentStatus::Reconciling:
            return "RECONCILING";
        case DeploymentStatus::Healthy:
            return "HEALTHY";
        case DeploymentStatus::Degraded:
            return "DEGRADED";
        case DeploymentStatus::Failed:
            return "FAILED";
    }

    return "UNKNOWN";
}

struct Resource {
    ResourceKind kind;
    std::string name;
    std::string namespaceName;
    std::string image;
    int replicas = 1;
    int availableReplicas = 1;
    std::map<std::string, std::string> configuration;

    std::string identity() const {
        return namespaceName + "/" +
               toString(kind) + "/" + name;
    }

    bool operator==(const Resource& other) const {
        return kind == other.kind &&
               name == other.name &&
               namespaceName == other.namespaceName &&
               image == other.image &&
               replicas == other.replicas &&
               availableReplicas == other.availableReplicas &&
               configuration == other.configuration;
    }
};

struct GitRevision {
    std::string commitId;
    std::string branch;
    std::string message;
    std::size_t version;
};

struct ChangeRecord {
    std::string resource;
    ChangeType type;
};

struct DeploymentRecord {
    GitRevision revision;
    DeploymentStatus status;
    std::vector<ChangeRecord> changes;
    std::string error;
};

struct DeploymentPolicy {
    SyncPolicy syncPolicy = SyncPolicy::Automatic;
    bool prune = true;
    bool selfHeal = true;
    bool requireHealthy = true;
    int maximumReplicas = 100;
};

class ManifestValidator {
public:
    static void validate(
        const std::vector<Resource>& resources,
        const std::string& namespaceName,
        const DeploymentPolicy& policy
    ) {
        if (resources.empty()) {
            throw std::invalid_argument(
                "Manifest cannot be empty."
            );
        }

        std::set<std::string> identities;

        for (const auto& resource : resources) {
            if (resource.name.empty()) {
                throw std::invalid_argument(
                    "Resource name cannot be empty."
                );
            }

            if (resource.namespaceName != namespaceName) {
                throw std::invalid_argument(
                    "Resource namespace violates application policy."
                );
            }

            if (!identities.insert(resource.identity()).second) {
                throw std::invalid_argument(
                    "Duplicate resource: " + resource.identity()
                );
            }

            if (resource.replicas < 0 ||
                resource.replicas > policy.maximumReplicas) {
                throw std::invalid_argument(
                    "Replica count violates deployment policy."
                );
            }

            if (resource.availableReplicas < 0) {
                throw std::invalid_argument(
                    "Available replicas cannot be negative."
                );
            }

            if (resource.kind == ResourceKind::Deployment) {
                if (resource.image.empty()) {
                    throw std::invalid_argument(
                        "Deployment image is required."
                    );
                }

                if (resource.image.find(":latest") != std::string::npos) {
                    throw std::invalid_argument(
                        "Mutable latest image tags are prohibited."
                    );
                }
            }
        }
    }
};

class GitRepository {
private:
    struct Commit {
        GitRevision revision;
        std::vector<Resource> resources;
    };

    std::map<std::string, std::vector<Commit>> branches_;

    static std::string generateCommitId(
        const std::string& branch,
        const std::string& message,
        std::size_t version
    ) {
        std::ostringstream output;

        output << std::hex
               << std::hash<std::string>{}(
                    branch + message + std::to_string(version)
               );

        return output.str();
    }

public:
    GitRevision commit(
        const std::string& branch,
        const std::string& message,
        const std::vector<Resource>& resources,
        const std::string& namespaceName,
        const DeploymentPolicy& policy
    ) {
        if (branch.empty() || message.empty()) {
            throw std::invalid_argument(
                "Branch and commit message are required."
            );
        }

        ManifestValidator::validate(
            resources,
            namespaceName,
            policy
        );

        auto& history = branches_[branch];

        const std::size_t version = history.size() + 1;

        GitRevision revision{
            generateCommitId(branch, message, version),
            branch,
            message,
            version
        };

        history.push_back({
            revision,
            resources
        });

        return revision;
    }

    std::pair<GitRevision, std::vector<Resource>> latest(
        const std::string& branch
    ) const {
        auto iterator = branches_.find(branch);

        if (iterator == branches_.end() ||
            iterator->second.empty()) {
            throw std::runtime_error(
                "Git branch does not exist."
            );
        }

        const auto& commit = iterator->second.back();

        return {
            commit.revision,
            commit.resources
        };
    }

    std::pair<GitRevision, std::vector<Resource>> getRevision(
        const std::string& branch,
        const std::string& commitId
    ) const {
        auto iterator = branches_.find(branch);

        if (iterator == branches_.end()) {
            throw std::runtime_error(
                "Git branch does not exist."
            );
        }

        for (const auto& commit : iterator->second) {
            if (commit.revision.commitId == commitId) {
                return {
                    commit.revision,
                    commit.resources
                };
            }
        }

        throw std::runtime_error(
            "Requested Git revision was not found."
        );
    }
};

class Cluster {
private:
    std::map<std::string, Resource> resources_;
    std::map<std::string, std::string> owners_;

public:
    using Snapshot = std::pair<
        std::map<std::string, Resource>,
        std::map<std::string, std::string>
    >;

    Snapshot snapshot() const {
        return {resources_, owners_};
    }

    void restore(const Snapshot& state) {
        resources_ = state.first;
        owners_ = state.second;
    }

    ChangeType apply(
        const std::string& application,
        const Resource& desired
    ) {
        const std::string identity = desired.identity();

        auto iterator = resources_.find(identity);

        ChangeType change;

        if (iterator == resources_.end()) {
            change = ChangeType::Created;
        } else if (!(iterator->second == desired)) {
            change = ChangeType::Updated;
        } else {
            change = ChangeType::Unchanged;
        }

        resources_[identity] = desired;
        owners_[identity] = application;

        return change;
    }

    std::vector<ChangeRecord> prune(
        const std::string& application,
        const std::set<std::string>& desiredIdentities
    ) {
        std::vector<ChangeRecord> changes;

        for (auto iterator = owners_.begin();
             iterator != owners_.end();) {

            const std::string identity = iterator->first;

            if (iterator->second == application &&
                desiredIdentities.find(identity) ==
                    desiredIdentities.end()) {

                resources_.erase(identity);

                changes.push_back({
                    identity,
                    ChangeType::Deleted
                });

                iterator = owners_.erase(iterator);
            } else {
                ++iterator;
            }
        }

        return changes;
    }

    std::optional<Resource> get(
        const std::string& identity
    ) const {
        auto iterator = resources_.find(identity);

        if (iterator == resources_.end()) {
            return std::nullopt;
        }

        return iterator->second;
    }

    void simulateDrift(
        const std::string& identity,
        int replicas
    ) {
        auto iterator = resources_.find(identity);

        if (iterator == resources_.end()) {
            throw std::runtime_error(
                "Cannot modify nonexistent resource."
            );
        }

        iterator->second.replicas = replicas;
    }

    const std::map<std::string, Resource>& resources() const {
        return resources_;
    }
};

class GitOpsController {
private:
    GitRepository& repository_;
    Cluster& cluster_;
    DeploymentPolicy policy_;
    std::vector<DeploymentRecord> history_;

    std::vector<std::string> evaluateHealth(
        const std::vector<Resource>& resources
    ) const {
        std::vector<std::string> failures;

        for (const auto& resource : resources) {
            if (resource.kind == ResourceKind::Deployment &&
                resource.availableReplicas < resource.replicas) {

                failures.push_back(
                    resource.name +
                    " has insufficient available replicas."
                );
            }
        }

        return failures;
    }

public:
    GitOpsController(
        GitRepository& repository,
        Cluster& cluster,
        DeploymentPolicy policy
    )
        : repository_(repository),
          cluster_(cluster),
          policy_(policy) {}

    std::vector<std::string> detectDrift(
        const std::string& branch
    ) const {
        auto [revision, desired] = repository_.latest(branch);

        std::vector<std::string> drift;

        for (const auto& resource : desired) {
            auto actual = cluster_.get(resource.identity());

            if (!actual) {
                drift.push_back(
                    "MISSING: " + resource.identity()
                );
            } else if (!(*actual == resource)) {
                drift.push_back(
                    "MODIFIED: " + resource.identity()
                );
            }
        }

        return drift;
    }

    DeploymentRecord reconcile(
        const std::string& application,
        const std::string& branch,
        const std::string& namespaceName,
        std::optional<std::string> commitId = std::nullopt
    ) {
        if (policy_.syncPolicy == SyncPolicy::Manual &&
            !commitId.has_value()) {
            throw std::runtime_error(
                "Manual synchronization requires an explicit revision."
            );
        }

        auto revisionData = commitId
            ? repository_.getRevision(branch, *commitId)
            : repository_.latest(branch);

        const GitRevision revision = revisionData.first;
        const auto& desired = revisionData.second;

        ManifestValidator::validate(
            desired,
            namespaceName,
            policy_
        );

        const Cluster::Snapshot previous = cluster_.snapshot();

        DeploymentRecord record{
            revision,
            DeploymentStatus::Reconciling,
            {},
            ""
        };

        try {
            std::set<std::string> desiredIdentities;

            for (const auto& resource : desired) {
                desiredIdentities.insert(resource.identity());

                ChangeType change = cluster_.apply(
                    application,
                    resource
                );

                record.changes.push_back({
                    resource.identity(),
                    change
                });
            }

            if (policy_.prune) {
                auto deleted = cluster_.prune(
                    application,
                    desiredIdentities
                );

                record.changes.insert(
                    record.changes.end(),
                    deleted.begin(),
                    deleted.end()
                );
            }

            auto failures = evaluateHealth(desired);

            if (policy_.requireHealthy && !failures.empty()) {
                std::ostringstream error;

                for (const auto& failure : failures) {
                    error << failure << " ";
                }

                throw std::runtime_error(error.str());
            }

            record.status = failures.empty()
                ? DeploymentStatus::Healthy
                : DeploymentStatus::Degraded;

        } catch (const std::exception& error) {
            cluster_.restore(previous);

            record.status = DeploymentStatus::Failed;
            record.error = error.what();

            history_.push_back(record);

            throw;
        }

        history_.push_back(record);

        return record;
    }

    std::optional<DeploymentRecord> selfHeal(
        const std::string& application,
        const std::string& branch,
        const std::string& namespaceName
    ) {
        if (!policy_.selfHeal) {
            return std::nullopt;
        }

        if (detectDrift(branch).empty()) {
            return std::nullopt;
        }

        return reconcile(
            application,
            branch,
            namespaceName
        );
    }

    DeploymentRecord rollback(
        const std::string& application,
        const std::string& branch,
        const std::string& namespaceName,
        const std::string& previousCommit
    ) {
        return reconcile(
            application,
            branch,
            namespaceName,
            previousCommit
        );
    }

    const std::vector<DeploymentRecord>& history() const {
        return history_;
    }
};

std::vector<Resource> createManifest(int replicas) {
    return {
        {
            ResourceKind::Deployment,
            "orders-api",
            "production",
            "registry.example.com/orders:v2.1.0",
            replicas,
            replicas,
            {{"port", "8080"}}
        },
        {
            ResourceKind::Service,
            "orders-service",
            "production",
            "",
            1,
            1,
            {{"port", "80"}, {"targetPort", "8080"}}
        },
        {
            ResourceKind::ConfigMap,
            "orders-config",
            "production",
            "",
            1,
            1,
            {{"environment", "production"}}
        }
    };
}

void printRecord(const DeploymentRecord& record) {
    std::cout
        << "Revision: " << record.revision.commitId
        << "\nStatus: " << toString(record.status)
        << "\n";

    for (const auto& change : record.changes) {
        std::cout
            << "  " << change.resource
            << " -> " << toString(change.type)
            << "\n";
    }
}

int main() {
    try {
        DeploymentPolicy policy{
            SyncPolicy::Automatic,
            true,
            true,
            true,
            100
        };

        GitRepository repository;
        Cluster cluster;

        GitOpsController controller(
            repository,
            cluster,
            policy
        );

        const std::string application = "orders-api";
        const std::string branch = "main";
        const std::string namespaceName = "production";

        std::cout << "\n1. Create Git revision\n";

        GitRevision first = repository.commit(
            branch,
            "Deploy orders API v2.1.0",
            createManifest(3),
            namespaceName,
            policy
        );

        std::cout
            << "Commit: " << first.commitId
            << "\n";

        std::cout << "\n2. Initial deployment\n";

        auto initial = controller.reconcile(
            application,
            branch,
            namespaceName
        );

        printRecord(initial);

        std::cout << "\n3. Idempotent reconciliation\n";

        auto repeated = controller.reconcile(
            application,
            branch,
            namespaceName
        );

        printRecord(repeated);

        std::cout << "\n4. Introduce configuration drift\n";

        cluster.simulateDrift(
            "production/Deployment/orders-api",
            1
        );

        for (const auto& drift : controller.detectDrift(branch)) {
            std::cout << drift << "\n";
        }

        std::cout << "\n5. Self-healing\n";

        auto healed = controller.selfHeal(
            application,
            branch,
            namespaceName
        );

        if (healed) {
            printRecord(*healed);
        }

        std::cout << "\n6. Deploy updated revision\n";

        GitRevision second = repository.commit(
            branch,
            "Scale orders API",
            createManifest(5),
            namespaceName,
            policy
        );

        std::cout
            << "New revision: " << second.commitId
            << "\n";

        printRecord(
            controller.reconcile(
                application,
                branch,
                namespaceName
            )
        );

        std::cout << "\n7. Rollback\n";

        printRecord(
            controller.rollback(
                application,
                branch,
                namespaceName,
                first.commitId
            )
        );

        std::cout << "\n8. Final cluster state\n";

        for (const auto& [identity, resource] :
             cluster.resources()) {

            std::cout
                << identity
                << " replicas=" << resource.replicas
                << " image=" << resource.image
                << "\n";
        }

        std::cout << "\n9. Deployment history\n";

        for (const auto& record : controller.history()) {
            std::cout
                << record.revision.commitId
                << " "
                << toString(record.status)
                << "\n";
        }

        return 0;

    } catch (const std::exception& error) {
        std::cerr
            << "GitOps execution failed: "
            << error.what()
            << "\n";

        return 1;
    }
}
