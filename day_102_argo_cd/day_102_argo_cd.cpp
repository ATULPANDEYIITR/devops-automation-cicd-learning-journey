#include <algorithm>
#include <chrono>
#include <cctype>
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
 * Argo CD deployment and reconciliation engine.
 *
 * Models:
 * - Git desired state
 * - Application and project authorization
 * - Kubernetes resource identities
 * - Synchronization and pruning
 * - Self-healing and drift detection
 * - Health assessment
 * - Sync waves
 * - Automated deployment eligibility
 * - Deployment audit history
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic argocd.cpp -o argocd
 */

namespace argocd {

enum class SyncStatus {
    Synced,
    OutOfSync,
    Unknown
};

enum class HealthStatus {
    Healthy,
    Progressing,
    Degraded,
    Suspended,
    Missing,
    Unknown
};

enum class OperationStatus {
    Succeeded,
    Running,
    Failed
};

enum class OperationType {
    Sync,
    Prune,
    SelfHeal
};

std::string toString(SyncStatus value) {
    switch (value) {
        case SyncStatus::Synced: return "Synced";
        case SyncStatus::OutOfSync: return "OutOfSync";
        default: return "Unknown";
    }
}

std::string toString(HealthStatus value) {
    switch (value) {
        case HealthStatus::Healthy: return "Healthy";
        case HealthStatus::Progressing: return "Progressing";
        case HealthStatus::Degraded: return "Degraded";
        case HealthStatus::Suspended: return "Suspended";
        case HealthStatus::Missing: return "Missing";
        default: return "Unknown";
    }
}

class ArgoException : public std::runtime_error {
public:
    explicit ArgoException(const std::string& message)
        : std::runtime_error(message) {}
};

struct ResourceKey {
    std::string group;
    std::string version;
    std::string kind;
    std::string namespaceName;
    std::string name;

    bool operator<(const ResourceKey& other) const {
        return std::tie(
            group, version, kind, namespaceName, name
        ) < std::tie(
            other.group,
            other.version,
            other.kind,
            other.namespaceName,
            other.name
        );
    }

    bool operator==(const ResourceKey& other) const {
        return group == other.group &&
               version == other.version &&
               kind == other.kind &&
               namespaceName == other.namespaceName &&
               name == other.name;
    }
};

struct Resource {
    ResourceKey key;
    std::map<std::string, std::string> specification;
    int wave = 0;

    Resource(
        ResourceKey resourceKey,
        std::map<std::string, std::string> spec,
        int syncWave = 0
    ) : key(std::move(resourceKey)),
        specification(std::move(spec)),
        wave(syncWave) {

        if (key.version.empty() ||
            key.kind.empty() ||
            key.namespaceName.empty() ||
            key.name.empty()) {
            throw ArgoException("Incomplete resource identity");
        }

        if (wave < -100 || wave > 100) {
            throw ArgoException("Invalid sync wave");
        }
    }

    bool equivalent(const Resource& other) const {
        return key == other.key &&
               specification == other.specification;
    }
};

struct SyncPolicy {
    bool automated = false;
    bool prune = false;
    bool selfHeal = false;
    bool allowEmpty = false;

    void validate() const {
        if (prune && !automated) {
            throw ArgoException(
                "Automated pruning requires automated synchronization"
            );
        }
    }
};

struct ApplicationProject {
    std::string name;
    std::set<std::string> allowedRepositories;
    std::set<std::string> allowedNamespaces;
    std::set<std::string> allowedKinds;

    void authorize(
        const std::string& repository,
        const std::vector<Resource>& resources
    ) const {
        if (!allowedRepositories.count(repository)) {
            throw ArgoException("Repository access denied");
        }

        for (const auto& resource : resources) {
            if (!allowedNamespaces.count(
                    resource.key.namespaceName)) {
                throw ArgoException("Namespace access denied");
            }

            if (!allowedKinds.count(resource.key.kind)) {
                throw ArgoException("Resource kind access denied");
            }
        }
    }
};

class GitRepository {
private:
    std::string url_;
    std::map<std::string, std::vector<Resource>> revisions_;

public:
    explicit GitRepository(std::string url)
        : url_(std::move(url)) {
        if (url_.empty()) {
            throw ArgoException("Repository URL is required");
        }
    }

    const std::string& url() const {
        return url_;
    }

    void addRevision(
        const std::string& revision,
        const std::vector<Resource>& resources
    ) {
        if (revision.empty()) {
            throw ArgoException("Git revision is required");
        }

        std::set<ResourceKey> identities;

        for (const auto& resource : resources) {
            if (!identities.insert(resource.key).second) {
                throw ArgoException(
                    "Duplicate resource in Git revision"
                );
            }
        }

        revisions_[revision] = resources;
    }

    std::vector<Resource> checkout(
        const std::string& revision
    ) const {
        auto iterator = revisions_.find(revision);

        if (iterator == revisions_.end()) {
            throw ArgoException("Git revision not found");
        }

        return iterator->second;
    }
};

struct DriftReport {
    std::vector<ResourceKey> missing;
    std::vector<ResourceKey> modified;
    std::vector<ResourceKey> extra;

    std::size_t total(bool includeExtra) const {
        return missing.size() +
               modified.size() +
               (includeExtra ? extra.size() : 0);
    }

    bool hasDrift() const {
        return !missing.empty() ||
               !modified.empty() ||
               !extra.empty();
    }
};

struct DeploymentRecord {
    std::string revision;
    std::string status;
    std::string timestamp;
    std::size_t resourcesApplied = 0;
    std::size_t changes = 0;
};

class Application {
private:
    std::string name_;
    std::string revision_;
    std::string namespace_;
    const GitRepository& repository_;
    const ApplicationProject& project_;
    SyncPolicy policy_;

    std::map<ResourceKey, Resource> desired_;
    std::map<ResourceKey, Resource> live_;

    std::map<ResourceKey, HealthStatus> health_;

    SyncStatus syncStatus_ = SyncStatus::Unknown;
    HealthStatus healthStatus_ = HealthStatus::Unknown;
    OperationStatus operationStatus_ = OperationStatus::Succeeded;

    std::vector<DeploymentRecord> history_;
    std::optional<std::string> lastError_;

    bool operationActive_ = false;

    std::string timestamp() const {
        const auto now = std::chrono::system_clock::now();

        const auto time = std::chrono::system_clock::to_time_t(now);

        std::tm utc{};

#ifdef _WIN32
        gmtime_s(&utc, &time);
#else
        gmtime_r(&time, &utc);
#endif

        std::ostringstream output;
        output << std::put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");

        return output.str();
    }

    std::map<ResourceKey, Resource> makeDesired(
        const std::vector<Resource>& resources
    ) const {
        std::map<ResourceKey, Resource> result;

        for (const auto& resource : resources) {
            if (resource.key.namespaceName != namespace_) {
                throw ArgoException(
                    "Resource namespace differs from destination"
                );
            }

            if (!result.emplace(resource.key, resource).second) {
                throw ArgoException("Duplicate resource identity");
            }
        }

        return result;
    }

public:
    Application(
        std::string name,
        const GitRepository& repository,
        const ApplicationProject& project,
        std::string revision,
        std::string namespaceName,
        SyncPolicy policy
    )
        : name_(std::move(name)),
          revision_(std::move(revision)),
          namespace_(std::move(namespaceName)),
          repository_(repository),
          project_(project),
          policy_(policy) {

        if (name_.empty() || namespace_.empty()) {
            throw ArgoException("Invalid application identity");
        }

        policy_.validate();

        auto resources = repository_.checkout(revision_);

        project_.authorize(repository_.url(), resources);

        if (resources.empty() && !policy_.allowEmpty) {
            throw ArgoException("Empty applications are prohibited");
        }

        desired_ = makeDesired(resources);
    }

    const std::string& name() const {
        return name_;
    }

    DriftReport detectDrift() const {
        DriftReport report;

        for (const auto& [key, desired] : desired_) {
            auto iterator = live_.find(key);

            if (iterator == live_.end()) {
                report.missing.push_back(key);
            } else if (!desired.equivalent(iterator->second)) {
                report.modified.push_back(key);
            }
        }

        for (const auto& [key, live] : live_) {
            (void)live;

            if (!desired_.count(key)) {
                report.extra.push_back(key);
            }
        }

        return report;
    }

    SyncStatus calculateSyncStatus() {
        syncStatus_ = detectDrift().hasDrift()
            ? SyncStatus::OutOfSync
            : SyncStatus::Synced;

        return syncStatus_;
    }

    HealthStatus assessHealth() {
        if (live_.empty()) {
            healthStatus_ = HealthStatus::Missing;
            return healthStatus_;
        }

        bool progressing = false;
        bool suspended = false;
        bool degraded = false;
        bool missing = false;
        bool allHealthy = true;

        for (const auto& [key, resource] : live_) {
            (void)resource;

            auto iterator = health_.find(key);

            const HealthStatus state =
                iterator == health_.end()
                ? HealthStatus::Unknown
                : iterator->second;

            degraded |= state == HealthStatus::Degraded;
            missing |= state == HealthStatus::Missing;
            progressing |= state == HealthStatus::Progressing;
            suspended |= state == HealthStatus::Suspended;
            allHealthy &= state == HealthStatus::Healthy;
        }

        if (degraded) healthStatus_ = HealthStatus::Degraded;
        else if (missing) healthStatus_ = HealthStatus::Missing;
        else if (progressing) healthStatus_ = HealthStatus::Progressing;
        else if (suspended) healthStatus_ = HealthStatus::Suspended;
        else if (allHealthy) healthStatus_ = HealthStatus::Healthy;
        else healthStatus_ = HealthStatus::Unknown;

        return healthStatus_;
    }

    void setHealth(
        const ResourceKey& key,
        HealthStatus status
    ) {
        if (!live_.count(key)) {
            throw ArgoException("Resource is not live");
        }

        health_[key] = status;
        assessHealth();
    }

    DeploymentRecord sync(
        std::optional<bool> pruneOverride = std::nullopt,
        bool dryRun = false
    ) {
        if (operationActive_) {
            throw ArgoException("Synchronization already running");
        }

        const bool prune = pruneOverride.value_or(policy_.prune);

        if (prune && !policy_.prune) {
            throw ArgoException("Pruning is not authorized");
        }

        project_.authorize(
            repository_.url(),
            [&]() {
                std::vector<Resource> resources;

                for (const auto& [key, resource] : desired_) {
                    (void)key;
                    resources.push_back(resource);
                }

                return resources;
            }()
        );

        if (desired_.empty() && !policy_.allowEmpty) {
            throw ArgoException("Empty desired state is prohibited");
        }

        operationActive_ = true;
        operationStatus_ = OperationStatus::Running;

        try {
            const DriftReport drift = detectDrift();

            const std::size_t changes = drift.total(prune);

            if (dryRun) {
                operationActive_ = false;
                operationStatus_ = OperationStatus::Succeeded;

                return {
                    revision_,
                    "DryRun",
                    timestamp(),
                    0,
                    changes
                };
            }

            auto stagedLive = live_;
            auto stagedHealth = health_;

            std::vector<Resource> ordered;

            for (const auto& [key, resource] : desired_) {
                (void)key;
                ordered.push_back(resource);
            }

            std::stable_sort(
                ordered.begin(),
                ordered.end(),
                [](const Resource& a, const Resource& b) {
                    if (a.wave != b.wave) {
                        return a.wave < b.wave;
                    }

                    return a.key.name < b.key.name;
                }
            );

            for (const auto& resource : ordered) {
                stagedLive[resource.key] = resource;

                if (!stagedHealth.count(resource.key)) {
                    stagedHealth[resource.key] =
                        HealthStatus::Progressing;
                }
            }

            if (prune) {
                for (auto iterator = stagedLive.begin();
                     iterator != stagedLive.end();) {

                    if (!desired_.count(iterator->first)) {
                        stagedHealth.erase(iterator->first);
                        iterator = stagedLive.erase(iterator);
                    } else {
                        ++iterator;
                    }
                }
            }

            // Commit staged state only after every validation succeeds.
            live_.swap(stagedLive);
            health_.swap(stagedHealth);

            calculateSyncStatus();
            assessHealth();

            DeploymentRecord record{
                revision_,
                "Succeeded",
                timestamp(),
                ordered.size(),
                changes
            };

            history_.push_back(record);

            operationStatus_ = OperationStatus::Succeeded;
            operationActive_ = false;
            lastError_.reset();

            return record;

        } catch (const std::exception& error) {
            operationStatus_ = OperationStatus::Failed;
            operationActive_ = false;
            lastError_ = error.what();

            throw;
        }
    }

    std::optional<DeploymentRecord> reconcile() {
        calculateSyncStatus();

        if (!policy_.automated ||
            syncStatus_ != SyncStatus::OutOfSync) {
            return std::nullopt;
        }

        return sync();
    }

    void updateRevision(const std::string& revision) {
        auto resources = repository_.checkout(revision);

        project_.authorize(repository_.url(), resources);

        if (resources.empty() && !policy_.allowEmpty) {
            throw ArgoException("Empty revision is prohibited");
        }

        auto nextDesired = makeDesired(resources);

        const std::string previousRevision = revision_;
        auto previousDesired = desired_;

        try {
            revision_ = revision;
            desired_ = std::move(nextDesired);

            calculateSyncStatus();

            if (policy_.automated) {
                reconcile();
            }
        } catch (...) {
            revision_ = previousRevision;
            desired_ = std::move(previousDesired);
            throw;
        }
    }

    void simulateExternalDrift(
        const ResourceKey& key,
        const std::map<std::string, std::string>& changedSpec
    ) {
        auto iterator = live_.find(key);

        if (iterator == live_.end()) {
            throw ArgoException("Cannot modify nonexistent live resource");
        }

        Resource modified = iterator->second;
        modified.specification = changedSpec;

        iterator->second = modified;
        calculateSyncStatus();
    }

    void printReport() {
        std::cout << "\nApplication: " << name_ << '\n'
                  << "Revision: " << revision_ << '\n'
                  << "Namespace: " << namespace_ << '\n'
                  << "Sync: " << toString(calculateSyncStatus()) << '\n'
                  << "Health: " << toString(assessHealth()) << '\n'
                  << "Desired resources: " << desired_.size() << '\n'
                  << "Live resources: " << live_.size() << '\n'
                  << "Deployment records: " << history_.size() << '\n';

        const auto drift = detectDrift();

        std::cout << "Missing: " << drift.missing.size() << '\n'
                  << "Modified: " << drift.modified.size() << '\n'
                  << "Extra: " << drift.extra.size() << '\n';

        if (lastError_) {
            std::cout << "Last error: " << *lastError_ << '\n';
        }
    }
};

} // namespace argocd

int main() {
    using namespace argocd;

    try {
        GitRepository repository(
            "https://github.com/example/platform-manifests.git"
        );

        Resource deployment{
            {
                "apps", "v1", "Deployment",
                "production", "catalog-api"
            },
            {
                {"replicas", "3"},
                {"image", "registry.example.com/catalog:2.0"}
            },
            0
        };

        Resource config{
            {
                "", "v1", "ConfigMap",
                "production", "catalog-config"
            },
            {
                {"environment", "production"},
                {"log_level", "INFO"}
            },
            -1
        };

        Resource service{
            {
                "", "v1", "Service",
                "production", "catalog-api"
            },
            {
                {"port", "8080"},
                {"targetPort", "8080"}
            },
            1
        };

        repository.addRevision(
            "release-2",
            {deployment, config, service}
        );

        ApplicationProject project{
            "production-platform",
            {repository.url()},
            {"production"},
            {"Deployment", "Service", "ConfigMap"}
        };

        SyncPolicy policy{
            true,
            true,
            true,
            false
        };

        Application application(
            "catalog-production",
            repository,
            project,
            "release-2",
            "production",
            policy
        );

        std::cout << "Initial state: "
                  << toString(application.calculateSyncStatus())
                  << '\n';

        auto record = application.sync();

        std::cout << "Synchronization: "
                  << record.status << '\n'
                  << "Resources applied: "
                  << record.resourcesApplied << '\n';

        for (const auto& resource : {
                 deployment, config, service
             }) {
            application.setHealth(
                resource.key,
                HealthStatus::Healthy
            );
        }

        std::cout << "\nHealthy deployment: "
                  << toString(application.assessHealth())
                  << '\n';

        // Simulate a manual change made outside Git.
        application.simulateExternalDrift(
            deployment.key,
            {
                {"replicas", "1"},
                {"image", "registry.example.com/catalog:2.0"}
            }
        );

        std::cout << "After external drift: "
                  << toString(application.calculateSyncStatus())
                  << '\n';

        // Automated self-healing reconciles the resource.
        auto repair = application.reconcile();

        if (repair) {
            std::cout << "Self-healing operation: "
                      << repair->status << '\n';
        }

        application.printReport();

        std::cout << "\nArgo CD governance simulation completed.\n";

        return 0;

    } catch (const std::exception& error) {
        std::cerr << "Execution error: "
                  << error.what() << '\n';

        return 1;
    }
}
