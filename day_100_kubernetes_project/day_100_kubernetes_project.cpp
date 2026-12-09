#include <algorithm>
#include <cmath>
#include <exception>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <numeric>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Kubernetes cluster resource and governance engine.
 *
 * C++17
 *
 * Features:
 * - Node resource accounting
 * - Pod scheduling
 * - Namespace quotas
 * - Deployment reconciliation
 * - Replica management
 * - Rolling updates
 * - Health states
 * - Node failure recovery
 * - Service endpoint discovery
 *
 * No external dependencies.
 */

class KubernetesException : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

class ValidationException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class SchedulingException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class DeploymentException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

struct ResourceVector {
    int cpu;
    int memory;

    ResourceVector(int c, int m) : cpu(c), memory(m) {
        if (cpu <= 0 || memory <= 0) {
            throw ValidationException(
                "CPU and memory requests must be positive"
            );
        }
    }
};

enum class PodStatus {
    Pending,
    Running,
    Failed,
    Terminating
};

enum class DeploymentStatus {
    Pending,
    Progressing,
    Available,
    Degraded
};

std::string toString(PodStatus status) {
    switch (status) {
        case PodStatus::Pending: return "Pending";
        case PodStatus::Running: return "Running";
        case PodStatus::Failed: return "Failed";
        case PodStatus::Terminating: return "Terminating";
    }

    return "Unknown";
}

std::string toString(DeploymentStatus status) {
    switch (status) {
        case DeploymentStatus::Pending: return "Pending";
        case DeploymentStatus::Progressing: return "Progressing";
        case DeploymentStatus::Available: return "Available";
        case DeploymentStatus::Degraded: return "Degraded";
    }

    return "Unknown";
}

struct Pod {
    int id;
    std::string name;
    std::string namespaceName;
    std::string deploymentName;
    std::string image;
    ResourceVector resources;
    std::map<std::string, std::string> labels;
    std::string node;
    PodStatus status = PodStatus::Pending;
    bool ready = false;

    Pod(
        int identifier,
        std::string podName,
        std::string ns,
        std::string deployment,
        std::string containerImage,
        ResourceVector request,
        std::map<std::string, std::string> podLabels
    )
        : id(identifier),
          name(std::move(podName)),
          namespaceName(std::move(ns)),
          deploymentName(std::move(deployment)),
          image(std::move(containerImage)),
          resources(request),
          labels(std::move(podLabels)) {}
};

class Node {
private:
    std::string name_;
    ResourceVector capacity_;
    int availableCpu_;
    int availableMemory_;
    bool ready_ = true;
    std::set<int> podIds_;

public:
    Node(
        std::string name,
        int cpu,
        int memory
    )
        : name_(std::move(name)),
          capacity_(cpu, memory),
          availableCpu_(cpu),
          availableMemory_(memory) {
        if (name_.empty()) {
            throw ValidationException("Node name is required");
        }
    }

    bool canHost(const ResourceVector& request) const {
        return ready_
            && availableCpu_ >= request.cpu
            && availableMemory_ >= request.memory;
    }

    void allocate(const Pod& pod) {
        if (!canHost(pod.resources)) {
            throw SchedulingException(
                "Insufficient resources on " + name_
            );
        }

        if (podIds_.count(pod.id)) {
            throw ValidationException("Pod already allocated");
        }

        availableCpu_ -= pod.resources.cpu;
        availableMemory_ -= pod.resources.memory;
        podIds_.insert(pod.id);
    }

    void release(const Pod& pod) {
        if (podIds_.erase(pod.id) == 0) {
            return;
        }

        availableCpu_ = std::min(
            capacity_.cpu,
            availableCpu_ + pod.resources.cpu
        );

        availableMemory_ = std::min(
            capacity_.memory,
            availableMemory_ + pod.resources.memory
        );
    }

    void setReady(bool ready) {
        ready_ = ready;
    }

    bool isReady() const {
        return ready_;
    }

    const std::string& name() const {
        return name_;
    }

    int availableCpu() const {
        return availableCpu_;
    }

    int availableMemory() const {
        return availableMemory_;
    }

    const std::set<int>& podIds() const {
        return podIds_;
    }

    std::size_t podCount() const {
        return podIds_.size();
    }
};

struct NamespaceQuota {
    std::string name;
    int cpuLimit;
    int memoryLimit;

    NamespaceQuota(
        std::string namespaceName,
        int cpu,
        int memory
    )
        : name(std::move(namespaceName)),
          cpuLimit(cpu),
          memoryLimit(memory) {
        if (name.empty() || cpu <= 0 || memory <= 0) {
            throw ValidationException("Invalid namespace quota");
        }
    }
};

struct Deployment {
    std::string name;
    std::string namespaceName;
    std::string image;
    ResourceVector resources;
    int desiredReplicas;
    int revision = 1;
    int maxSurge = 1;
    int maxUnavailable = 0;
    DeploymentStatus status = DeploymentStatus::Pending;
    std::vector<int> podIds;
    std::vector<std::string> imageHistory;

    Deployment(
        std::string deploymentName,
        std::string ns,
        std::string containerImage,
        ResourceVector request,
        int replicas
    )
        : name(std::move(deploymentName)),
          namespaceName(std::move(ns)),
          image(std::move(containerImage)),
          resources(request),
          desiredReplicas(replicas) {
        if (
            name.empty() ||
            namespaceName.empty() ||
            image.empty() ||
            desiredReplicas < 1
        ) {
            throw ValidationException(
                "Invalid deployment configuration"
            );
        }

        imageHistory.push_back(image);
    }
};

struct Service {
    std::string name;
    std::string namespaceName;
    std::map<std::string, std::string> selector;
    int port;
    int targetPort;
};

class Cluster {
private:
    std::string name_;
    int nextPodId_ = 1;

    std::map<std::string, Node> nodes_;
    std::map<std::string, NamespaceQuota> quotas_;
    std::map<int, Pod> pods_;
    std::map<std::string, Deployment> deployments_;
    std::map<std::string, Service> services_;

    static std::string deploymentKey(
        const std::string& ns,
        const std::string& name
    ) {
        return ns + "/" + name;
    }

    int namespaceUsageCpu(const std::string& ns) const {
        int total = 0;

        for (const auto& [id, pod] : pods_) {
            if (
                pod.namespaceName == ns &&
                pod.status == PodStatus::Running
            ) {
                total += pod.resources.cpu;
            }
        }

        return total;
    }

    int namespaceUsageMemory(const std::string& ns) const {
        int total = 0;

        for (const auto& [id, pod] : pods_) {
            if (
                pod.namespaceName == ns &&
                pod.status == PodStatus::Running
            ) {
                total += pod.resources.memory;
            }
        }

        return total;
    }

    void validateQuota(
        const std::string& ns,
        const ResourceVector& request
    ) const {
        auto it = quotas_.find(ns);

        if (it == quotas_.end()) {
            throw ValidationException("Namespace does not exist");
        }

        const auto& quota = it->second;

        if (
            namespaceUsageCpu(ns) + request.cpu > quota.cpuLimit
        ) {
            throw ValidationException("Namespace CPU quota exceeded");
        }

        if (
            namespaceUsageMemory(ns) + request.memory >
            quota.memoryLimit
        ) {
            throw ValidationException("Namespace memory quota exceeded");
        }
    }

    Node& schedule(Pod& pod) {
        std::vector<Node*> candidates;

        for (auto& [name, node] : nodes_) {
            if (node.canHost(pod.resources)) {
                candidates.push_back(&node);
            }
        }

        if (candidates.empty()) {
            throw SchedulingException(
                "No eligible node for " + pod.name
            );
        }

        std::sort(
            candidates.begin(),
            candidates.end(),
            [](const Node* a, const Node* b) {
                double scoreA =
                    static_cast<double>(a->availableCpu()) +
                    static_cast<double>(a->availableMemory()) / 4.0;

                double scoreB =
                    static_cast<double>(b->availableCpu()) +
                    static_cast<double>(b->availableMemory()) / 4.0;

                return scoreA > scoreB;
            }
        );

        Node& selected = *candidates.front();
        selected.allocate(pod);

        pod.node = selected.name();
        pod.status = PodStatus::Running;
        pod.ready = true;

        return selected;
    }

    Pod& createPod(Deployment& deployment) {
        validateQuota(
            deployment.namespaceName,
            deployment.resources
        );

        int id = nextPodId_++;

        std::string podName =
            deployment.name + "-r" +
            std::to_string(deployment.revision) +
            "-" + std::to_string(id);

        std::map<std::string, std::string> labels = {
            {"app", deployment.name},
            {"revision", std::to_string(deployment.revision)}
        };

        Pod pod(
            id,
            podName,
            deployment.namespaceName,
            deployment.name,
            deployment.image,
            deployment.resources,
            std::move(labels)
        );

        auto inserted = pods_.emplace(id, std::move(pod));

        try {
            schedule(inserted.first->second);
        } catch (...) {
            pods_.erase(inserted.first);
            throw;
        }

        deployment.podIds.push_back(id);

        std::cout
            << "Scheduled " << podName
            << " on " << inserted.first->second.node
            << '\n';

        return inserted.first->second;
    }

    void deletePod(int id) {
        auto it = pods_.find(id);

        if (it == pods_.end()) {
            return;
        }

        Pod& pod = it->second;

        auto node = nodes_.find(pod.node);

        if (node != nodes_.end()) {
            node->second.release(pod);
        }

        pod.status = PodStatus::Terminating;
        pod.ready = false;

        pods_.erase(it);
    }

    bool labelsMatch(
        const std::map<std::string, std::string>& labels,
        const std::map<std::string, std::string>& selector
    ) const {
        for (const auto& [key, value] : selector) {
            auto it = labels.find(key);

            if (it == labels.end() || it->second != value) {
                return false;
            }
        }

        return true;
    }

public:
    explicit Cluster(std::string name)
        : name_(std::move(name)) {
        if (name_.empty()) {
            throw ValidationException("Cluster name is required");
        }
    }

    void addNode(Node node) {
        const std::string name = node.name();

        if (nodes_.count(name)) {
            throw ValidationException("Duplicate node");
        }

        nodes_.emplace(name, std::move(node));
    }

    void addNamespace(NamespaceQuota quota) {
        if (quotas_.count(quota.name)) {
            throw ValidationException("Duplicate namespace");
        }

        quotas_.emplace(quota.name, std::move(quota));
    }

    void createDeployment(Deployment deployment) {
        std::string key = deploymentKey(
            deployment.namespaceName,
            deployment.name
        );

        if (deployments_.count(key)) {
            throw ValidationException("Deployment already exists");
        }

        if (!quotas_.count(deployment.namespaceName)) {
            throw ValidationException("Unknown namespace");
        }

        deployments_.emplace(key, std::move(deployment));

        Deployment& stored = deployments_.at(key);
        stored.status = DeploymentStatus::Progressing;

        std::vector<int> created;

        try {
            for (int i = 0; i < stored.desiredReplicas; ++i) {
                created.push_back(createPod(stored).id);
            }

            stored.status = DeploymentStatus::Available;
        } catch (...) {
            for (int id : created) {
                deletePod(id);
            }

            deployments_.erase(key);
            throw;
        }
    }

    void scale(
        const std::string& key,
        int replicas
    ) {
        if (replicas < 1) {
            throw ValidationException(
                "Replica count must be positive"
            );
        }

        auto it = deployments_.find(key);

        if (it == deployments_.end()) {
            throw DeploymentException("Deployment not found");
        }

        Deployment& deployment = it->second;
        int previous = deployment.desiredReplicas;

        if (replicas > previous) {
            std::vector<int> created;

            try {
                for (int i = previous; i < replicas; ++i) {
                    created.push_back(createPod(deployment).id);
                }
            } catch (...) {
                for (int id : created) {
                    deletePod(id);
                }

                deployment.podIds.erase(
                    std::remove_if(
                        deployment.podIds.begin(),
                        deployment.podIds.end(),
                        [&created](int id) {
                            return std::find(
                                created.begin(),
                                created.end(),
                                id
                            ) != created.end();
                        }
                    ),
                    deployment.podIds.end()
                );

                throw;
            }
        } else if (replicas < previous) {
            int excess = previous - replicas;

            for (int i = 0; i < excess; ++i) {
                int id = deployment.podIds.back();
                deployment.podIds.pop_back();
                deletePod(id);
            }
        }

        deployment.desiredReplicas = replicas;
        deployment.status = DeploymentStatus::Available;
    }

    void rollingUpdate(
        const std::string& key,
        const std::string& newImage
    ) {
        if (newImage.empty()) {
            throw ValidationException("Image cannot be empty");
        }

        auto it = deployments_.find(key);

        if (it == deployments_.end()) {
            throw DeploymentException("Deployment not found");
        }

        Deployment& deployment = it->second;

        const std::string previousImage = deployment.image;
        const int previousRevision = deployment.revision;
        const std::vector<int> previousIds = deployment.podIds;

        deployment.status = DeploymentStatus::Progressing;
        deployment.image = newImage;
        deployment.revision++;

        std::vector<int> replacements;

        try {
            for (
                int i = 0;
                i < deployment.desiredReplicas;
                ++i
            ) {
                replacements.push_back(createPod(deployment).id);
            }

            for (int id : previousIds) {
                deletePod(id);
            }

            deployment.podIds = replacements;
            deployment.imageHistory.push_back(newImage);
            deployment.status = DeploymentStatus::Available;

        } catch (...) {
            for (int id : replacements) {
                deletePod(id);
            }

            deployment.podIds = previousIds;
            deployment.image = previousImage;
            deployment.revision = previousRevision;
            deployment.status = DeploymentStatus::Available;

            throw;
        }
    }

    void rollback(const std::string& key) {
        auto it = deployments_.find(key);

        if (it == deployments_.end()) {
            throw DeploymentException("Deployment not found");
        }

        const auto& history = it->second.imageHistory;

        if (history.size() < 2) {
            throw DeploymentException("No previous image revision");
        }

        rollingUpdate(key, history[history.size() - 2]);
    }

    void createService(Service service) {
        if (
            service.name.empty() ||
            service.port < 1 ||
            service.port > 65535 ||
            service.targetPort < 1 ||
            service.targetPort > 65535
        ) {
            throw ValidationException("Invalid service configuration");
        }

        if (!quotas_.count(service.namespaceName)) {
            throw ValidationException("Unknown namespace");
        }

        std::string key = deploymentKey(
            service.namespaceName,
            service.name
        );

        if (services_.count(key)) {
            throw ValidationException("Service already exists");
        }

        services_.emplace(key, std::move(service));
    }

    std::vector<std::string> endpoints(
        const std::string& key
    ) const {
        auto serviceIt = services_.find(key);

        if (serviceIt == services_.end()) {
            throw ValidationException("Service not found");
        }

        const Service& service = serviceIt->second;
        std::vector<std::string> result;

        for (const auto& [id, pod] : pods_) {
            if (
                pod.namespaceName == service.namespaceName &&
                pod.status == PodStatus::Running &&
                pod.ready &&
                labelsMatch(pod.labels, service.selector)
            ) {
                result.push_back(
                    pod.name + "@" + pod.node + ":" +
                    std::to_string(service.targetPort)
                );
            }
        }

        return result;
    }

    void failNode(const std::string& nodeName) {
        auto it = nodes_.find(nodeName);

        if (it == nodes_.end()) {
            throw ValidationException("Node not found");
        }

        Node& node = it->second;
        node.setReady(false);

        std::vector<int> affected(
            node.podIds().begin(),
            node.podIds().end()
        );

        for (int id : affected) {
            auto podIt = pods_.find(id);

            if (podIt == pods_.end()) {
                continue;
            }

            std::string key = deploymentKey(
                podIt->second.namespaceName,
                podIt->second.deploymentName
            );

            auto deploymentIt = deployments_.find(key);

            if (deploymentIt != deployments_.end()) {
                auto& ids = deploymentIt->second.podIds;

                ids.erase(
                    std::remove(ids.begin(), ids.end(), id),
                    ids.end()
                );
            }

            node.release(podIt->second);
            pods_.erase(podIt);
        }

        // Reconcile affected deployments after node loss.
        for (auto& [key, deployment] : deployments_) {
            if (deployment.podIds.size() <
                static_cast<std::size_t>(deployment.desiredReplicas)) {
                try {
                    while (
                        deployment.podIds.size() <
                        static_cast<std::size_t>(
                            deployment.desiredReplicas
                        )
                    ) {
                        createPod(deployment);
                    }

                    deployment.status = DeploymentStatus::Available;
                } catch (const SchedulingException&) {
                    deployment.status = DeploymentStatus::Degraded;
                }
            }
        }
    }

    void recoverNode(const std::string& nodeName) {
        auto it = nodes_.find(nodeName);

        if (it == nodes_.end()) {
            throw ValidationException("Node not found");
        }

        it->second.setReady(true);
    }

    void printReport() const {
        std::cout << "\nCLUSTER: " << name_ << "\n";

        std::cout << "\nNODES\n";

        for (const auto& [name, node] : nodes_) {
            std::cout
                << name
                << " ready=" << std::boolalpha << node.isReady()
                << " available_cpu=" << node.availableCpu()
                << " available_memory=" << node.availableMemory()
                << " pods=" << node.podCount()
                << '\n';
        }

        std::cout << "\nDEPLOYMENTS\n";

        for (const auto& [key, deployment] : deployments_) {
            int ready = 0;

            for (int id : deployment.podIds) {
                auto pod = pods_.find(id);

                if (
                    pod != pods_.end() &&
                    pod->second.ready
                ) {
                    ready++;
                }
            }

            std::cout
                << key
                << " image=" << deployment.image
                << " desired=" << deployment.desiredReplicas
                << " ready=" << ready
                << " revision=" << deployment.revision
                << " status=" << toString(deployment.status)
                << '\n';
        }
    }
};

int main() {
    try {
        Cluster cluster("production-cluster");

        cluster.addNode(Node("worker-01", 4000, 8192));
        cluster.addNode(Node("worker-02", 4000, 8192));
        cluster.addNode(Node("worker-03", 8000, 16384));

        cluster.addNamespace(
            NamespaceQuota("production", 12000, 30000)
        );

        Deployment payment(
            "payment-api",
            "production",
            "registry.example.com/payment-api:1.0.0",
            ResourceVector(500, 512),
            3
        );

        cluster.createDeployment(std::move(payment));

        cluster.createService({
            "payment-service",
            "production",
            {{"app", "payment-api"}},
            80,
            8080
        });

        cluster.printReport();

        std::cout << "\nSERVICE ENDPOINTS\n";

        for (
            const auto& endpoint :
            cluster.endpoints("production/payment-service")
        ) {
            std::cout << endpoint << '\n';
        }

        std::cout << "\nSCALING TO FIVE REPLICAS\n";
        cluster.scale("production/payment-api", 5);

        std::cout << "\nROLLING UPDATE\n";

        cluster.rollingUpdate(
            "production/payment-api",
            "registry.example.com/payment-api:2.0.0"
        );

        cluster.printReport();

        std::cout << "\nNODE FAILURE\n";
        cluster.failNode("worker-01");

        cluster.printReport();

        std::cout << "\nNODE RECOVERY\n";
        cluster.recoverNode("worker-01");

        std::cout << "\nROLLBACK\n";
        cluster.rollback("production/payment-api");

        cluster.printReport();

    } catch (const KubernetesException& error) {
        std::cerr
            << "Orchestration error: "
            << error.what()
            << '\n';

        return 1;
    } catch (const std::exception& error) {
        std::cerr
            << "Unexpected error: "
            << error.what()
            << '\n';

        return 2;
    }

    return 0;
}
