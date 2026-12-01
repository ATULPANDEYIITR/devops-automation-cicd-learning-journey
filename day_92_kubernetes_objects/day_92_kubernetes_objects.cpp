#include <algorithm>
#include <cstdint>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

class KubernetesError : public runtime_error {
public:
    explicit KubernetesError(const string& message)
        : runtime_error(message) {}
};

enum class PodPhase {
    Pending,
    Running,
    Failed,
    Succeeded
};

enum class ServiceType {
    ClusterIP,
    NodePort,
    LoadBalancer
};

string phaseName(PodPhase phase) {
    switch (phase) {
        case PodPhase::Pending: return "Pending";
        case PodPhase::Running: return "Running";
        case PodPhase::Failed: return "Failed";
        case PodPhase::Succeeded: return "Succeeded";
    }

    throw KubernetesError("Unknown Pod phase");
}

struct Container {
    string name;
    string image;
    int port;
    int cpuRequestMillicores;
    int memoryRequestMiB;
};

struct Pod {
    string name;
    string ip;
    map<string, string> labels;
    vector<Container> containers;
    PodPhase phase = PodPhase::Pending;
    bool ready = false;
    string ownerReplicaSet;
    int restartCount = 0;
};

struct ReplicaSet {
    string name;
    map<string, string> selector;
    map<string, string> templateLabels;
    vector<Container> containers;
    int desiredReplicas = 0;
    vector<string> podNames;
    int generation = 1;
};

struct Deployment {
    string name;
    map<string, string> selector;
    map<string, string> templateLabels;
    vector<Container> containers;
    int replicas = 0;
    int maxSurge = 1;
    int maxUnavailable = 0;
    int generation = 1;
    vector<string> replicaSetNames;
};

struct Service {
    string name;
    map<string, string> selector;
    int port;
    int targetPort;
    ServiceType type = ServiceType::ClusterIP;
    string clusterIP;
};

class KubernetesCluster {
private:
    string namespaceName;

    map<string, Pod> pods;
    map<string, ReplicaSet> replicaSets;
    map<string, Deployment> deployments;
    map<string, Service> services;

    int podIpCounter = 10;
    int serviceIpCounter = 10;
    int podSequence = 1;

    static void validateName(const string& name) {
        if (name.empty() || name.size() > 63) {
            throw KubernetesError("Invalid Kubernetes object name");
        }

        for (char c : name) {
            if (!(
                (c >= 'a' && c <= 'z') ||
                (c >= '0' && c <= '9') ||
                c == '-'
            )) {
                throw KubernetesError("Invalid DNS-compatible name");
            }
        }

        if (name.front() == '-' || name.back() == '-') {
            throw KubernetesError("Name cannot start or end with a hyphen");
        }
    }

    static void validateLabels(
        const map<string, string>& labels
    ) {
        for (const auto& [key, value] : labels) {
            if (key.empty() || key.size() > 253 || value.size() > 63) {
                throw KubernetesError("Invalid label");
            }
        }
    }

    static void validateContainer(const Container& container) {
        validateName(container.name);

        if (container.image.empty() ||
            container.image.find(':') == string::npos) {
            throw KubernetesError("Container image must include a tag");
        }

        if (container.port < 1 || container.port > 65535) {
            throw KubernetesError("Invalid container port");
        }

        if (container.cpuRequestMillicores < 0 ||
            container.memoryRequestMiB < 0) {
            throw KubernetesError("Resource requests cannot be negative");
        }
    }

    static bool matches(
        const map<string, string>& labels,
        const map<string, string>& selector
    ) {
        for (const auto& [key, value] : selector) {
            auto it = labels.find(key);

            if (it == labels.end() || it->second != value) {
                return false;
            }
        }

        return true;
    }

    string allocatePodIP() {
        if (podIpCounter > 250) {
            throw KubernetesError("Pod IP address pool exhausted");
        }

        return "10.244.0." + to_string(podIpCounter++);
    }

    void createPod(ReplicaSet& rs) {
        string podName =
            rs.name + "-pod-" + to_string(podSequence++);

        Pod pod;
        pod.name = podName;
        pod.ip = allocatePodIP();
        pod.labels = rs.templateLabels;
        pod.containers = rs.containers;
        pod.ownerReplicaSet = rs.name;
        pod.phase = PodPhase::Running;
        pod.ready = true;

        pods.emplace(podName, pod);
        rs.podNames.push_back(podName);

        cout << "  Created Pod: " << podName
             << " [" << pod.ip << "]\n";
    }

    void deletePod(ReplicaSet& rs, const string& podName) {
        auto it = pods.find(podName);

        if (it == pods.end()) {
            throw KubernetesError("Pod ownership inconsistency");
        }

        it->second.ready = false;
        it->second.phase = PodPhase::Failed;

        pods.erase(it);

        auto& names = rs.podNames;

        names.erase(
            remove(names.begin(), names.end(), podName),
            names.end()
        );

        cout << "  Deleted Pod: " << podName << "\n";
    }

    ReplicaSet& createReplicaSet(
        Deployment& deployment,
        const vector<Container>& containers,
        int desired,
        int generation
    ) {
        string name = deployment.name +
            "-rs-" + to_string(generation);

        auto existing = replicaSets.find(name);

        if (existing != replicaSets.end()) {
            return existing->second;
        }

        ReplicaSet rs;
        rs.name = name;
        rs.selector = deployment.selector;
        rs.templateLabels = deployment.templateLabels;
        rs.containers = containers;
        rs.desiredReplicas = desired;
        rs.generation = generation;

        auto result = replicaSets.emplace(name, move(rs));

        deployment.replicaSetNames.push_back(name);

        return result.first->second;
    }

    int readyCount(const ReplicaSet& rs) const {
        int count = 0;

        for (const string& name : rs.podNames) {
            auto it = pods.find(name);

            if (it != pods.end() &&
                it->second.ready &&
                it->second.phase == PodPhase::Running) {
                ++count;
            }
        }

        return count;
    }

public:
    explicit KubernetesCluster(string ns = "default")
        : namespaceName(move(ns)) {
        validateName(namespaceName);
    }

    void createDeployment(Deployment deployment) {
        validateName(deployment.name);
        validateLabels(deployment.selector);
        validateLabels(deployment.templateLabels);

        if (deployment.selector.empty()) {
            throw KubernetesError("Deployment selector cannot be empty");
        }

        if (!matches(deployment.templateLabels, deployment.selector)) {
            throw KubernetesError("Template does not match selector");
        }

        if (deployment.replicas < 0 ||
            deployment.maxSurge < 0 ||
            deployment.maxUnavailable < 0) {
            throw KubernetesError("Invalid Deployment configuration");
        }

        for (const auto& container : deployment.containers) {
            validateContainer(container);
        }

        if (deployments.count(deployment.name)) {
            throw KubernetesError("Deployment already exists");
        }

        auto inserted = deployments.emplace(
            deployment.name,
            move(deployment)
        );

        Deployment& stored = inserted.first->second;

        createReplicaSet(
            stored,
            stored.containers,
            stored.replicas,
            stored.generation
        );

        reconcile(stored.name);
    }

    void reconcile(const string& deploymentName) {
        auto deploymentIt = deployments.find(deploymentName);

        if (deploymentIt == deployments.end()) {
            throw KubernetesError("Deployment not found");
        }

        Deployment& deployment = deploymentIt->second;

        cout << "Reconciling Deployment: "
             << deployment.name << "\n";

        for (const string& rsName : deployment.replicaSetNames) {
            ReplicaSet& rs = replicaSets.at(rsName);

            vector<string> existing;

            for (const string& podName : rs.podNames) {
                if (pods.count(podName)) {
                    existing.push_back(podName);
                }
            }

            rs.podNames = existing;

            while (static_cast<int>(rs.podNames.size()) <
                   rs.desiredReplicas) {
                createPod(rs);
            }

            while (static_cast<int>(rs.podNames.size()) >
                   rs.desiredReplicas) {
                // Remove a non-ready Pod first.
                auto victim = find_if(
                    rs.podNames.begin(),
                    rs.podNames.end(),
                    [&](const string& name) {
                        return !pods.at(name).ready;
                    }
                );

                if (victim == rs.podNames.end()) {
                    victim = rs.podNames.begin();
                }

                deletePod(rs, *victim);
            }
        }
    }

    void scale(const string& name, int replicas) {
        if (replicas < 0) {
            throw KubernetesError("Replicas cannot be negative");
        }

        auto it = deployments.find(name);

        if (it == deployments.end()) {
            throw KubernetesError("Deployment not found");
        }

        Deployment& deployment = it->second;
        deployment.replicas = replicas;
        deployment.generation++;

        ReplicaSet& active =
            replicaSets.at(deployment.replicaSetNames.back());

        active.desiredReplicas = replicas;

        reconcile(name);
    }

    void updateImage(
        const string& deploymentName,
        const string& containerName,
        const string& image
    ) {
        auto it = deployments.find(deploymentName);

        if (it == deployments.end()) {
            throw KubernetesError("Deployment not found");
        }

        Deployment& deployment = it->second;

        vector<Container> updated = deployment.containers;
        bool found = false;

        for (auto& container : updated) {
            if (container.name == containerName) {
                container.image = image;
                validateContainer(container);
                found = true;
            }
        }

        if (!found) {
            throw KubernetesError("Container not found");
        }

        for (const string& rsName : deployment.replicaSetNames) {
            replicaSets.at(rsName).desiredReplicas = 0;
        }

        deployment.containers = updated;
        deployment.generation++;

        ReplicaSet& next = createReplicaSet(
            deployment,
            updated,
            deployment.replicas,
            deployment.generation
        );

        next.desiredReplicas = deployment.replicas;

        reconcile(deploymentName);
    }

    void createService(Service service) {
        validateName(service.name);
        validateLabels(service.selector);

        if (service.selector.empty()) {
            throw KubernetesError("Service selector cannot be empty");
        }

        if (service.port < 1 || service.port > 65535 ||
            service.targetPort < 1 || service.targetPort > 65535) {
            throw KubernetesError("Invalid Service port");
        }

        if (services.count(service.name)) {
            throw KubernetesError("Service already exists");
        }

        service.clusterIP =
            "10.96.0." + to_string(serviceIpCounter++);

        cout << "Created Service: " << service.name
             << " [" << service.clusterIP << "]\n";

        services.emplace(service.name, move(service));
    }

    vector<string> serviceEndpoints(const string& name) const {
        auto serviceIt = services.find(name);

        if (serviceIt == services.end()) {
            throw KubernetesError("Service not found");
        }

        const Service& service = serviceIt->second;
        vector<string> result;

        for (const auto& [podName, pod] : pods) {
            if (pod.ready &&
                pod.phase == PodPhase::Running &&
                matches(pod.labels, service.selector)) {
                result.push_back(
                    pod.ip + ":" + to_string(service.targetPort)
                );
            }
        }

        return result;
    }

    void printStatus(const string& name) const {
        auto it = deployments.find(name);

        if (it == deployments.end()) {
            throw KubernetesError("Deployment not found");
        }

        const Deployment& deployment = it->second;

        int actual = 0;
        int ready = 0;

        for (const string& rsName : deployment.replicaSetNames) {
            const ReplicaSet& rs = replicaSets.at(rsName);

            for (const string& podName : rs.podNames) {
                if (pods.count(podName)) {
                    ++actual;
                }
            }

            ready += readyCount(rs);

            cout << "ReplicaSet " << rs.name
                 << " desired=" << rs.desiredReplicas
                 << " ready=" << readyCount(rs) << "\n";
        }

        cout << "Deployment: " << deployment.name << "\n"
             << "Namespace: " << namespaceName << "\n"
             << "Generation: " << deployment.generation << "\n"
             << "Desired replicas: " << deployment.replicas << "\n"
             << "Actual replicas: " << actual << "\n"
             << "Ready replicas: " << ready << "\n"
             << "Available: "
             << (ready == deployment.replicas ? "yes" : "no")
             << "\n";
    }

    void failPod(const string& name) {
        auto it = pods.find(name);

        if (it == pods.end()) {
            throw KubernetesError("Pod not found");
        }

        it->second.fail();
        it->second.ready = false;

        cout << "Pod failed: " << name << "\n";
    }

    vector<string> listPodNames() const {
        vector<string> result;

        for (const auto& [name, pod] : pods) {
            result.push_back(name);
        }

        return result;
    }

    void printEndpoints(const string& serviceName) const {
        auto endpoints = serviceEndpoints(serviceName);

        cout << "Endpoints for " << serviceName << ":\n";

        if (endpoints.empty()) {
            cout << "  No ready endpoints\n";
            return;
        }

        for (const auto& endpoint : endpoints) {
            cout << "  " << endpoint << "\n";
        }
    }
};

int main() {
    try {
        KubernetesCluster cluster("production");

        Container webContainer{
            "web",
            "nginx:1.27",
            8080,
            100,
            128
        };

        Deployment deployment;
        deployment.name = "web-app";
        deployment.selector = {{"app", "web"}};
        deployment.templateLabels = {
            {"app", "web"},
            {"tier", "frontend"}
        };
        deployment.containers = {webContainer};
        deployment.replicas = 3;
        deployment.maxSurge = 1;
        deployment.maxUnavailable = 0;

        cout << "\nINITIAL DEPLOYMENT\n";
        cluster.createDeployment(deployment);
        cluster.printStatus("web-app");

        Service service;
        service.name = "web-service";
        service.selector = {{"app", "web"}};
        service.port = 80;
        service.targetPort = 8080;

        cluster.createService(service);
        cluster.printEndpoints("web-service");

        cout << "\nSCALING TO FOUR REPLICAS\n";
        cluster.scale("web-app", 4);
        cluster.printStatus("web-app");

        cout << "\nIMAGE UPDATE\n";
        cluster.updateImage("web-app", "web", "nginx:1.28");
        cluster.printStatus("web-app");

        cout << "\nPOD FAILURE\n";

        auto names = cluster.listPodNames();

        if (!names.empty()) {
            cluster.failPod(names.front());
        }

        cluster.printEndpoints("web-service");

        cout << "\nRECONCILIATION\n";
        cluster.reconcile("web-app");
        cluster.printStatus("web-app");

        cluster.printEndpoints("web-service");

    } catch (const exception& error) {
        cerr << "Kubernetes error: " << error.what() << "\n";
        return 1;
    }

    return 0;
}
