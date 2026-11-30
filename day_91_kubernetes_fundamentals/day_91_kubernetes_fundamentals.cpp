#include <algorithm>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <map>
#include <numeric>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Kubernetes Fundamentals
 *
 * Repository-independent cluster governance and workload engine.
 *
 * Models:
 * - Control plane components
 * - Worker nodes
 * - Resource-aware scheduling
 * - Pods and containers
 * - Deployments
 * - Replica management
 * - Services and endpoint selection
 * - Node failure
 * - Pod recovery
 * - Cluster invariants
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes.cpp -o kubernetes
 */

class KubernetesException : public runtime_error {
public:
    using runtime_error::runtime_error;
};

class SchedulingException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class ValidationException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class ResourceException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};


enum class NodeStatus {
    Ready,
    NotReady,
    Cordoned
};

enum class PodStatus {
    Pending,
    Running,
    Failed,
    Succeeded,
    Terminating
};

enum class ComponentStatus {
    Healthy,
    Unhealthy
};

enum class DeploymentStatus {
    Active,
    Updating,
    Degraded
};


string toString(NodeStatus status) {
    switch (status) {
        case NodeStatus::Ready: return "Ready";
        case NodeStatus::NotReady: return "NotReady";
        case NodeStatus::Cordoned: return "SchedulingDisabled";
    }

    return "Unknown";
}

string toString(PodStatus status) {
    switch (status) {
        case PodStatus::Pending: return "Pending";
        case PodStatus::Running: return "Running";
        case PodStatus::Failed: return "Failed";
        case PodStatus::Succeeded: return "Succeeded";
        case PodStatus::Terminating: return "Terminating";
    }

    return "Unknown";
}


void validateText(const string& value, const string& field) {
    if (value.empty() ||
        value.find_first_not_of(" \t\n\r") == string::npos) {
        throw ValidationException(field + " cannot be empty");
    }
}


// ---------------------------------------------------------
// RESOURCE REQUIREMENTS
// ---------------------------------------------------------

struct Resources {
    int cpuMillicores;
    int memoryMB;

    Resources(int cpu, int memory)
        : cpuMillicores(cpu), memoryMB(memory) {

        if (cpu <= 0 || memory <= 0) {
            throw ValidationException(
                "Resource requirements must be positive"
            );
        }
    }
};


// ---------------------------------------------------------
// CONTAINER
// ---------------------------------------------------------

struct Container {
    string name;
    string image;
    Resources resources;
    bool ready = true;
    int restartCount = 0;

    Container(
        string containerName,
        string containerImage,
        Resources requirements
    )
        : name(move(containerName)),
          image(move(containerImage)),
          resources(requirements) {

        validateText(name, "Container name");
        validateText(image, "Container image");
    }

    void restart() {
        ++restartCount;
        ready = true;
    }
};


// ---------------------------------------------------------
// POD
// ---------------------------------------------------------

struct Pod {
    string uid;
    string name;
    string nameSpace;
    Container container;
    Resources resources;
    map<string, string> labels;

    PodStatus status = PodStatus::Pending;
    optional<string> nodeName;
    int restartCount = 0;

    Pod(
        string id,
        string podName,
        string ns,
        Container c,
        map<string, string> podLabels
    )
        : uid(move(id)),
          name(move(podName)),
          nameSpace(move(ns)),
          container(move(c)),
          resources(container.resources),
          labels(move(podLabels)) {

        validateText(uid, "Pod UID");
        validateText(name, "Pod name");
        validateText(nameSpace, "Namespace");
    }

    void start() {
        if (status != PodStatus::Pending) {
            throw KubernetesException(
                "Only pending pods can start"
            );
        }

        status = PodStatus::Running;
    }

    void fail() {
        status = PodStatus::Failed;
        container.ready = false;
    }

    void restart() {
        if (status != PodStatus::Failed) {
            throw KubernetesException(
                "Only failed pods can restart"
            );
        }

        container.restart();
        ++restartCount;
        status = PodStatus::Pending;
    }
};


// ---------------------------------------------------------
// WORKER NODE
// ---------------------------------------------------------

class WorkerNode {
private:
    string name;
    Resources capacity;
    NodeStatus status = NodeStatus::Ready;
    map<string, Pod*> pods;

public:
    WorkerNode(
        string nodeName,
        Resources nodeCapacity
    )
        : name(move(nodeName)),
          capacity(nodeCapacity) {

        validateText(name, "Node name");
    }

    const string& getName() const {
        return name;
    }

    NodeStatus getStatus() const {
        return status;
    }

    void setStatus(NodeStatus newStatus) {
        status = newStatus;
    }

    int allocatedCPU() const {
        int total = 0;

        for (const auto& entry : pods) {
            const Pod* pod = entry.second;

            if (pod->status == PodStatus::Running ||
                pod->status == PodStatus::Pending) {
                total += pod->resources.cpuMillicores;
            }
        }

        return total;
    }

    int allocatedMemory() const {
        int total = 0;

        for (const auto& entry : pods) {
            const Pod* pod = entry.second;

            if (pod->status == PodStatus::Running ||
                pod->status == PodStatus::Pending) {
                total += pod->resources.memoryMB;
            }
        }

        return total;
    }

    bool canFit(const Resources& requested) const {
        if (status != NodeStatus::Ready) {
            return false;
        }

        return (
            allocatedCPU() + requested.cpuMillicores
                <= capacity.cpuMillicores &&
            allocatedMemory() + requested.memoryMB
                <= capacity.memoryMB
        );
    }

    void attach(Pod& pod) {
        if (!canFit(pod.resources)) {
            throw ResourceException(
                "Insufficient resources on " + name
            );
        }

        if (pods.count(pod.uid)) {
            throw ValidationException(
                "Pod already assigned to node"
            );
        }

        pods[pod.uid] = &pod;
        pod.nodeName = name;
    }

    void detach(const string& podId) {
        pods.erase(podId);
    }

    vector<Pod*> getPods() const {
        vector<Pod*> result;

        for (const auto& entry : pods) {
            result.push_back(entry.second);
        }

        return result;
    }

    void print() const {
        cout << left << setw(15) << name
             << setw(22) << toString(status)
             << "CPU: " << allocatedCPU()
             << "/" << capacity.cpuMillicores
             << " mCPU, Memory: "
             << allocatedMemory()
             << "/" << capacity.memoryMB
             << " MB, Pods: " << pods.size()
             << '\n';
    }
};


// ---------------------------------------------------------
// DEPLOYMENT
// ---------------------------------------------------------

struct Deployment {
    string name;
    string nameSpace;
    string image;
    int desiredReplicas;
    Resources resources;
    map<string, string> labels;
    vector<string> podIds;
    int generation = 1;
    DeploymentStatus status = DeploymentStatus::Active;

    Deployment(
        string deploymentName,
        string ns,
        string containerImage,
        int replicas,
        Resources requirements,
        map<string, string> selectors
    )
        : name(move(deploymentName)),
          nameSpace(move(ns)),
          image(move(containerImage)),
          desiredReplicas(replicas),
          resources(requirements),
          labels(move(selectors)) {

        validateText(name, "Deployment name");
        validateText(nameSpace, "Namespace");
        validateText(image, "Image");

        if (replicas < 0) {
            throw ValidationException(
                "Replica count cannot be negative"
            );
        }
    }

    string key() const {
        return nameSpace + "/" + name;
    }
};


// ---------------------------------------------------------
// SERVICE
// ---------------------------------------------------------

struct Service {
    string name;
    string nameSpace;
    map<string, string> selector;
    int port;
    int targetPort;

    Service(
        string serviceName,
        string ns,
        map<string, string> serviceSelector,
        int servicePort,
        int containerPort
    )
        : name(move(serviceName)),
          nameSpace(move(ns)),
          selector(move(serviceSelector)),
          port(servicePort),
          targetPort(containerPort) {

        validateText(name, "Service name");
        validateText(nameSpace, "Namespace");

        if (port < 1 || port > 65535 ||
            targetPort < 1 || targetPort > 65535) {
            throw ValidationException("Invalid service port");
        }

        if (selector.empty()) {
            throw ValidationException(
                "Service selector cannot be empty"
            );
        }
    }
};


// ---------------------------------------------------------
// SCHEDULER
// ---------------------------------------------------------

class Scheduler {
public:
    WorkerNode& schedule(
        Pod& pod,
        map<string, WorkerNode>& nodes
    ) {
        WorkerNode* selected = nullptr;
        int bestRemainingCPU = 0;

        for (auto& entry : nodes) {
            WorkerNode& node = entry.second;

            if (!node.canFit(pod.resources)) {
                continue;
            }

            int remaining =
                node.allocatedCPU()
                + pod.resources.cpuMillicores;

            if (selected == nullptr ||
                remaining > bestRemainingCPU) {
                selected = &node;
                bestRemainingCPU = remaining;
            }
        }

        if (selected == nullptr) {
            throw SchedulingException(
                "No node can accommodate pod " + pod.name
            );
        }

        selected->attach(pod);
        pod.start();

        return *selected;
    }
};


// ---------------------------------------------------------
// CLUSTER
// ---------------------------------------------------------

class KubernetesCluster {
private:
    string name;

    map<string, WorkerNode> nodes;
    map<string, Pod> pods;
    map<string, Deployment> deployments;
    map<string, Service> services;

    map<string, ComponentStatus> controlPlane;

    Scheduler scheduler;

    int generatedId = 0;

    string nextId() {
        return "pod-" + to_string(++generatedId);
    }

    void requireHealthyControlPlane() const {
        for (const auto& component : controlPlane) {
            if (component.second != ComponentStatus::Healthy) {
                throw KubernetesException(
                    "Control plane component unhealthy: "
                    + component.first
                );
            }
        }
    }

    bool matches(
        const map<string, string>& actual,
        const map<string, string>& selector
    ) const {
        return all_of(
            selector.begin(),
            selector.end(),
            [&](const auto& pair) {
                auto it = actual.find(pair.first);

                return it != actual.end() &&
                       it->second == pair.second;
            }
        );
    }

    Pod createPodObject(
        const Deployment& deployment,
        const string& podName,
        const string& image
    ) {
        Container container(
            podName + "-container",
            image,
            deployment.resources
        );

        return Pod(
            nextId(),
            podName,
            deployment.nameSpace,
            move(container),
            deployment.labels
        );
    }

public:
    explicit KubernetesCluster(string clusterName)
        : name(move(clusterName)) {

        validateText(name, "Cluster name");

        controlPlane = {
            {"kube-apiserver", ComponentStatus::Healthy},
            {"etcd", ComponentStatus::Healthy},
            {"kube-scheduler", ComponentStatus::Healthy},
            {"kube-controller-manager", ComponentStatus::Healthy}
        };
    }

    void setControlPlaneStatus(
        const string& component,
        ComponentStatus status
    ) {
        auto it = controlPlane.find(component);

        if (it == controlPlane.end()) {
            throw ValidationException(
                "Unknown control plane component"
            );
        }

        it->second = status;
    }

    void addNode(WorkerNode node) {
        requireHealthyControlPlane();

        string nodeName = node.getName();

        if (nodes.count(nodeName)) {
            throw ValidationException("Duplicate node");
        }

        nodes.emplace(nodeName, move(node));
    }

    void createPod(Pod pod) {
        requireHealthyControlPlane();

        if (pods.count(pod.uid)) {
            throw ValidationException("Duplicate pod UID");
        }

        string id = pod.uid;

        // Schedule before committing the pod to cluster storage.
        // This avoids retaining an unscheduled object on failure.
        auto result = pods.emplace(id, move(pod));

        try {
            scheduler.schedule(result.first->second, nodes);
        } catch (...) {
            pods.erase(id);
            throw;
        }

        cout << "[SCHEDULED] "
             << result.first->second.name
             << " -> "
             << *result.first->second.nodeName
             << '\n';
    }

    void createDeployment(Deployment deployment) {
        requireHealthyControlPlane();

        string key = deployment.key();

        if (deployments.count(key)) {
            throw ValidationException(
                "Deployment already exists"
            );
        }

        auto inserted = deployments.emplace(
            key,
            move(deployment)
        );

        Deployment& stored = inserted.first->second;
        vector<string> created;

        try {
            for (int i = 0; i < stored.desiredReplicas; ++i) {
                Pod pod = createPodObject(
                    stored,
                    stored.name + "-" + to_string(i),
                    stored.image
                );

                string id = pod.uid;

                createPod(move(pod));

                created.push_back(id);
                stored.podIds.push_back(id);
            }
        } catch (...) {
            for (const string& id : created) {
                deletePod(id);
            }

            deployments.erase(key);
            throw;
        }

        cout << "[DEPLOYMENT CREATED] "
             << key << '\n';
    }

    void deletePod(const string& id) {
        auto it = pods.find(id);

        if (it == pods.end()) {
            return;
        }

        if (it->second.nodeName) {
            auto node = nodes.find(*it->second.nodeName);

            if (node != nodes.end()) {
                node->second.detach(id);
            }
        }

        pods.erase(it);
    }

    void scaleDeployment(
        const string& key,
        int desired
    ) {
        requireHealthyControlPlane();

        if (desired < 0) {
            throw ValidationException(
                "Replica count cannot be negative"
            );
        }

        auto it = deployments.find(key);

        if (it == deployments.end()) {
            throw ValidationException(
                "Deployment not found"
            );
        }

        Deployment& deployment = it->second;

        vector<string> active;

        for (const string& id : deployment.podIds) {
            auto pod = pods.find(id);

            if (pod != pods.end() &&
                pod->second.status == PodStatus::Running) {
                active.push_back(id);
            }
        }

        int current = static_cast<int>(active.size());

        if (desired > current) {
            vector<string> created;

            try {
                for (int i = current; i < desired; ++i) {
                    Pod pod = createPodObject(
                        deployment,
                        deployment.name + "-scale-" +
                            to_string(i),
                        deployment.image
                    );

                    string id = pod.uid;
                    createPod(move(pod));

                    created.push_back(id);
                }
            } catch (...) {
                for (const string& id : created) {
                    deletePod(id);
                }

                throw;
            }

            deployment.podIds.insert(
                deployment.podIds.end(),
                created.begin(),
                created.end()
            );
        } else if (desired < current) {
            for (int i = desired; i < current; ++i) {
                deletePod(active[i]);
            }

            set<string> removed(
                active.begin() + desired,
                active.end()
            );

            auto& ids = deployment.podIds;

            ids.erase(
                remove_if(
                    ids.begin(),
                    ids.end(),
                    [&](const string& id) {
                        return removed.count(id) > 0;
                    }
                ),
                ids.end()
            );
        }

        deployment.desiredReplicas = desired;

        cout << "[SCALED] " << key
             << " -> " << desired << '\n';
    }

    void addService(Service service) {
        requireHealthyControlPlane();

        string key = service.nameSpace + "/" + service.name;

        if (services.count(key)) {
            throw ValidationException(
                "Service already exists"
            );
        }

        services.emplace(key, move(service));
    }

    vector<string> serviceEndpoints(
        const string& key
    ) const {
        auto service = services.find(key);

        if (service == services.end()) {
            throw ValidationException("Service not found");
        }

        vector<string> result;

        for (const auto& entry : pods) {
            const Pod& pod = entry.second;

            if (pod.nameSpace != service->second.nameSpace) {
                continue;
            }

            if (pod.status != PodStatus::Running ||
                !pod.container.ready) {
                continue;
            }

            if (matches(
                pod.labels,
                service->second.selector
            )) {
                result.push_back(
                    pod.name + "@" + *pod.nodeName
                );
            }
        }

        return result;
    }

    void rollingUpdate(
        const string& key,
        const string& newImage
    ) {
        requireHealthyControlPlane();
        validateText(newImage, "Image");

        auto it = deployments.find(key);

        if (it == deployments.end()) {
            throw ValidationException(
                "Deployment not found"
            );
        }

        Deployment& deployment = it->second;

        vector<string> oldIds = deployment.podIds;
        vector<string> replacements;

        deployment.status = DeploymentStatus::Updating;

        try {
            for (int i = 0;
                 i < deployment.desiredReplicas;
                 ++i) {

                Pod pod = createPodObject(
                    deployment,
                    deployment.name + "-update-" +
                        to_string(deployment.generation) +
                        "-" + to_string(i),
                    newImage
                );

                string id = pod.uid;
                createPod(move(pod));
                replacements.push_back(id);
            }
        } catch (...) {
            for (const string& id : replacements) {
                deletePod(id);
            }

            deployment.status = DeploymentStatus::Degraded;
            throw;
        }

        deployment.podIds = replacements;
        deployment.image = newImage;
        ++deployment.generation;
        deployment.status = DeploymentStatus::Active;

        for (const string& id : oldIds) {
            deletePod(id);
        }

        cout << "[ROLLING UPDATE] "
             << key << " -> " << newImage << '\n';
    }

    vector<string> failNode(const string& nodeName) {
        requireHealthyControlPlane();

        auto it = nodes.find(nodeName);

        if (it == nodes.end()) {
            throw ValidationException("Node not found");
        }

        WorkerNode& node = it->second;
        node.setStatus(NodeStatus::NotReady);

        vector<string> affected;

        for (Pod* pod : node.getPods()) {
            pod->fail();
            affected.push_back(pod->uid);
        }

        for (const string& id : affected) {
            node.detach(id);
        }

        cout << "[NODE FAILURE] "
             << nodeName
             << ", affected pods: "
             << affected.size()
             << '\n';

        return affected;
    }

    void recoverNode(const string& nodeName) {
        auto it = nodes.find(nodeName);

        if (it == nodes.end()) {
            throw ValidationException("Node not found");
        }

        it->second.setStatus(NodeStatus::Ready);
    }

    void recoverPod(const string& id) {
        requireHealthyControlPlane();

        auto it = pods.find(id);

        if (it == pods.end()) {
            throw ValidationException("Pod not found");
        }

        Pod& pod = it->second;

        if (pod.status != PodStatus::Failed) {
            throw KubernetesException(
                "Pod is not failed"
            );
        }

        pod.restart();

        try {
            scheduler.schedule(pod, nodes);
        } catch (...) {
            pod.fail();
            throw;
        }

        cout << "[POD RECOVERED] "
             << pod.name << '\n';
    }

    vector<string> validate() const {
        vector<string> errors;

        for (const auto& entry : nodes) {
            const WorkerNode& node = entry.second;

            for (Pod* pod : node.getPods()) {
                auto found = pods.find(pod->uid);

                if (found == pods.end()) {
                    errors.push_back(
                        "Unregistered pod on " + node.getName()
                    );
                }

                if (!pod->nodeName ||
                    *pod->nodeName != node.getName()) {
                    errors.push_back(
                        "Pod-node reference mismatch"
                    );
                }
            }
        }

        for (const auto& entry : pods) {
            const Pod& pod = entry.second;

            if (pod.status == PodStatus::Running) {
                if (!pod.nodeName) {
                    errors.push_back(
                        "Running pod without node"
                    );
                    continue;
                }

                auto node = nodes.find(*pod.nodeName);

                if (node == nodes.end()) {
                    errors.push_back(
                        "Running pod references missing node"
                    );
                    continue;
                }

                vector<Pod*> assigned = node->second.getPods();

                bool found = any_of(
                    assigned.begin(),
                    assigned.end(),
                    [&](Pod* candidate) {
                        return candidate->uid == pod.uid;
                    }
                );

                if (!found) {
                    errors.push_back(
                        "Running pod lacks node allocation"
                    );
                }
            }
        }

        return errors;
    }

    void report() const {
        cout << "\n====================================\n";
        cout << "KUBERNETES CLUSTER: " << name << '\n';
        cout << "====================================\n";

        cout << "\nCONTROL PLANE\n";

        for (const auto& component : controlPlane) {
            cout << component.first << ": "
                 << (
                    component.second == ComponentStatus::Healthy
                    ? "Healthy"
                    : "Unhealthy"
                 )
                 << '\n';
        }

        cout << "\nWORKER NODES\n";

        for (const auto& entry : nodes) {
            entry.second.print();
        }

        cout << "\nPOD STATUS\n";

        map<PodStatus, int> counts;

        for (const auto& entry : pods) {
            ++counts[entry.second.status];
        }

        for (const auto& entry : counts) {
            cout << toString(entry.first)
                 << ": " << entry.second << '\n';
        }

        cout << "\nDEPLOYMENTS: "
             << deployments.size() << '\n';

        cout << "SERVICES: "
             << services.size() << '\n';

        vector<string> errors = validate();

        cout << "VALIDATION: "
             << (errors.empty() ? "PASSED" : "FAILED")
             << '\n';

        for (const string& error : errors) {
            cout << "ERROR: " << error << '\n';
        }
    }
};


// ---------------------------------------------------------
// MAIN
// ---------------------------------------------------------

int main() {
    try {
        KubernetesCluster cluster("production-cluster");

        cluster.addNode(
            WorkerNode(
                "worker-01",
                Resources(4000, 8192)
            )
        );

        cluster.addNode(
            WorkerNode(
                "worker-02",
                Resources(4000, 8192)
            )
        );

        Resources applicationResources(500, 512);

        Deployment deployment(
            "inventory-api",
            "production",
            "inventory-api:1.0",
            3,
            applicationResources,
            {
                {"app", "inventory-api"},
                {"tier", "backend"}
            }
        );

        cluster.createDeployment(move(deployment));

        cluster.addService(
            Service(
                "inventory-service",
                "production",
                {{"app", "inventory-api"}},
                80,
                8080
            )
        );

        cout << "\nSERVICE ENDPOINTS\n";

        for (const string& endpoint :
             cluster.serviceEndpoints(
                 "production/inventory-service"
             )) {
            cout << endpoint << '\n';
        }

        cluster.report();

        cluster.scaleDeployment(
            "production/inventory-api",
            5
        );

        cluster.rollingUpdate(
            "production/inventory-api",
            "inventory-api:2.0"
        );

        vector<string> affected =
            cluster.failNode("worker-01");

        cluster.recoverNode("worker-01");

        for (const string& id : affected) {
            try {
                cluster.recoverPod(id);
            } catch (const KubernetesException& error) {
                cerr << "Recovery failed: "
                     << error.what() << '\n';
            }
        }

        cluster.report();

        // Explicit resource-exhaustion test.
        try {
            Container largeContainer(
                "large-container",
                "busybox:1.36",
                Resources(12000, 20000)
            );

            Pod oversized(
                "pod-large",
                "oversized-pod",
                "production",
                move(largeContainer),
                {{"app", "large"}}
            );

            cluster.createPod(move(oversized));

        } catch (const KubernetesException& error) {
            cout << "\nEXPECTED SCHEDULING FAILURE: "
                 << error.what() << '\n';
        }

        vector<string> errors = cluster.validate();

        if (!errors.empty()) {
            throw KubernetesException(
                "Cluster invariants failed"
            );
        }

        cout << "\nAll cluster invariants passed.\n";

        return 0;

    } catch (const exception& error) {
        cerr << "Fatal error: "
             << error.what() << '\n';

        return 1;
    }
}
