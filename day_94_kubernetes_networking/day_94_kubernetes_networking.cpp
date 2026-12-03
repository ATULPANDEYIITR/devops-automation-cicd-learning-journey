#include <algorithm>
#include <cstdint>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>

using namespace std;

// ============================================================
// ENUMERATIONS
// ============================================================

enum class ServiceType {
    ClusterIP,
    NodePort,
    LoadBalancer
};

enum class Protocol {
    TCP,
    UDP,
    SCTP
};

enum class Direction {
    Ingress,
    Egress
};

// ============================================================
// EXCEPTIONS
// ============================================================

class NetworkingError : public runtime_error {
public:
    explicit NetworkingError(const string& message)
        : runtime_error(message) {}
};

class ValidationError : public NetworkingError {
public:
    using NetworkingError::NetworkingError;
};

class ResourceNotFound : public NetworkingError {
public:
    using NetworkingError::NetworkingError;
};

// ============================================================
// VALIDATION
// ============================================================

bool validName(const string& value) {
    if (value.empty() || value.size() > 63) {
        return false;
    }

    if (!islower(value.front()) && !isdigit(value.front())) {
        return false;
    }

    if (!islower(value.back()) && !isdigit(value.back())) {
        return false;
    }

    return all_of(
        value.begin(),
        value.end(),
        [](unsigned char c) {
            return islower(c) || isdigit(c) || c == '-';
        }
    );
}

void requireName(const string& value) {
    if (!validName(value)) {
        throw ValidationError("Invalid DNS resource name: " + value);
    }
}

void requirePort(int port) {
    if (port < 1 || port > 65535) {
        throw ValidationError("Port outside valid range");
    }
}

// ============================================================
// DOMAIN STRUCTURES
// ============================================================

using Labels = map<string, string>;

struct Namespace {
    string name;
    Labels labels;
};

struct Pod {
    string name;
    string namespaceName;
    string ip;
    Labels labels;
    set<int> containerPorts;
    bool ready = true;
};

struct ServicePort {
    int port;
    int targetPort;
    Protocol protocol = Protocol::TCP;
    optional<int> nodePort;
};

struct Service {
    string name;
    string namespaceName;
    string clusterIP;
    ServiceType type;
    Labels selector;
    vector<ServicePort> ports;
};

struct Endpoint {
    string podName;
    string ip;
    int port;
    bool ready;
};

struct PeerRule {
    Labels namespaceSelector;
    Labels podSelector;
};

struct NetworkPolicy {
    string name;
    string namespaceName;
    Labels podSelector;

    set<Direction> policyTypes;

    vector<PeerRule> ingressFrom;
    vector<PeerRule> egressTo;

    vector<ServicePort> ingressPorts;
    vector<ServicePort> egressPorts;
};

struct TrafficResult {
    bool allowed;
    string reason;
};

// ============================================================
// POLICY HELPERS
// ============================================================

bool matches(
    const Labels& actual,
    const Labels& selector
) {
    return all_of(
        selector.begin(),
        selector.end(),
        [&](const auto& entry) {
            auto it = actual.find(entry.first);

            return it != actual.end() &&
                   it->second == entry.second;
        }
    );
}

// ============================================================
// NETWORKING ENGINE
// ============================================================

class KubernetesNetwork {

private:

    map<string, Namespace> namespaces;
    map<string, Pod> pods;
    map<string, Service> services;
    map<string, NetworkPolicy> policies;

    set<string> podIPs;
    set<string> serviceIPs;

    static string resourceKey(
        const string& ns,
        const string& name
    ) {
        return ns + "/" + name;
    }

    const Namespace& getNamespace(
        const string& name
    ) const {
        auto it = namespaces.find(name);

        if (it == namespaces.end()) {
            throw ResourceNotFound("Namespace not found");
        }

        return it->second;
    }

    const Pod& getPod(
        const string& ns,
        const string& name
    ) const {
        auto it = pods.find(resourceKey(ns, name));

        if (it == pods.end()) {
            throw ResourceNotFound("Pod not found");
        }

        return it->second;
    }

    const Service& getService(
        const string& ns,
        const string& name
    ) const {
        auto it = services.find(resourceKey(ns, name));

        if (it == services.end()) {
            throw ResourceNotFound("Service not found");
        }

        return it->second;
    }

    bool peerMatches(
        const PeerRule& peer,
        const Pod& source
    ) const {

        const Namespace& ns = getNamespace(source.namespaceName);

        return matches(ns.labels, peer.namespaceSelector) &&
               matches(source.labels, peer.podSelector);
    }

    bool portMatches(
        const vector<ServicePort>& rules,
        int port,
        Protocol protocol
    ) const {

        return any_of(
            rules.begin(),
            rules.end(),
            [&](const ServicePort& rule) {
                return rule.port == port &&
                       rule.protocol == protocol;
            }
        );
    }

    // Policies selecting a Pod are additive.
    bool evaluateDirection(
        const Pod& source,
        const Pod& destination,
        int port,
        Protocol protocol,
        Direction direction
    ) const {

        const Pod& target =
            direction == Direction::Ingress
                ? destination
                : source;

        const Pod& peer =
            direction == Direction::Ingress
                ? source
                : destination;

        vector<const NetworkPolicy*> selecting;

        for (const auto& [key, policy] : policies) {

            if (policy.namespaceName != target.namespaceName) {
                continue;
            }

            if (!policy.policyTypes.count(direction)) {
                continue;
            }

            if (!matches(target.labels, policy.podSelector)) {
                continue;
            }

            selecting.push_back(&policy);
        }

        // An unselected direction is unrestricted.
        if (selecting.empty()) {
            return true;
        }

        for (const NetworkPolicy* policy : selecting) {

            const auto& peers =
                direction == Direction::Ingress
                    ? policy->ingressFrom
                    : policy->egressTo;

            const auto& ports =
                direction == Direction::Ingress
                    ? policy->ingressPorts
                    : policy->egressPorts;

            bool peerAllowed = any_of(
                peers.begin(),
                peers.end(),
                [&](const PeerRule& rule) {
                    return peerMatches(rule, peer);
                }
            );

            // Empty port rules mean all ports.
            bool portAllowed =
                ports.empty() ||
                portMatches(ports, port, protocol);

            if (peerAllowed && portAllowed) {
                return true;
            }
        }

        return false;
    }

public:

    // --------------------------------------------------------
    // RESOURCE REGISTRATION
    // --------------------------------------------------------

    void addNamespace(Namespace ns) {

        requireName(ns.name);

        if (namespaces.count(ns.name)) {
            throw ValidationError("Namespace already exists");
        }

        namespaces.emplace(ns.name, move(ns));
    }

    void addPod(Pod pod) {

        requireName(pod.name);
        requireName(pod.namespaceName);
        requirePort(*pod.containerPorts.begin());

        getNamespace(pod.namespaceName);

        string key = resourceKey(
            pod.namespaceName,
            pod.name
        );

        if (pods.count(key)) {
            throw ValidationError("Pod already exists");
        }

        if (
            podIPs.count(pod.ip) ||
            serviceIPs.count(pod.ip)
        ) {
            throw ValidationError("Duplicate IP address");
        }

        for (int port : pod.containerPorts) {
            requirePort(port);
        }

        podIPs.insert(pod.ip);
        pods.emplace(key, move(pod));
    }

    void addService(Service service) {

        requireName(service.name);
        requireName(service.namespaceName);

        getNamespace(service.namespaceName);

        string key = resourceKey(
            service.namespaceName,
            service.name
        );

        if (services.count(key)) {
            throw ValidationError("Service already exists");
        }

        if (
            podIPs.count(service.clusterIP) ||
            serviceIPs.count(service.clusterIP)
        ) {
            throw ValidationError("Service IP conflict");
        }

        if (service.ports.empty()) {
            throw ValidationError("Service requires ports");
        }

        for (const auto& port : service.ports) {

            requirePort(port.port);
            requirePort(port.targetPort);

            if (service.type == ServiceType::NodePort) {

                if (!port.nodePort.has_value()) {
                    throw ValidationError(
                        "NodePort value is required"
                    );
                }

                if (
                    *port.nodePort < 30000 ||
                    *port.nodePort > 32767
                ) {
                    throw ValidationError(
                        "NodePort outside default range"
                    );
                }
            }
        }

        serviceIPs.insert(service.clusterIP);
        services.emplace(key, move(service));
    }

    void addPolicy(NetworkPolicy policy) {

        requireName(policy.name);
        requireName(policy.namespaceName);

        getNamespace(policy.namespaceName);

        if (policy.policyTypes.empty()) {
            throw ValidationError("Policy type is required");
        }

        string key = resourceKey(
            policy.namespaceName,
            policy.name
        );

        if (policies.count(key)) {
            throw ValidationError("Policy already exists");
        }

        policies.emplace(key, move(policy));
    }

    // --------------------------------------------------------
    // SERVICE ENDPOINTS
    // --------------------------------------------------------

    vector<Endpoint> endpoints(
        const Service& service
    ) const {

        vector<Endpoint> result;

        for (const auto& [key, pod] : pods) {

            if (pod.namespaceName != service.namespaceName) {
                continue;
            }

            if (!matches(pod.labels, service.selector)) {
                continue;
            }

            for (const auto& port : service.ports) {
                result.push_back({
                    pod.name,
                    pod.ip,
                    port.targetPort,
                    pod.ready
                });
            }
        }

        return result;
    }

    vector<Endpoint> readyEndpoints(
        const Service& service
    ) const {

        auto all = endpoints(service);

        all.erase(
            remove_if(
                all.begin(),
                all.end(),
                [](const Endpoint& endpoint) {
                    return !endpoint.ready;
                }
            ),
            all.end()
        );

        return all;
    }

    // --------------------------------------------------------
    // DNS
    // --------------------------------------------------------

    string serviceDNS(
        const string& serviceName,
        const string& namespaceName
    ) const {

        getService(namespaceName, serviceName);

        return serviceName + "." +
               namespaceName +
               ".svc.cluster.local";
    }

    string resolveDNS(
        const string& hostname
    ) const {

        const string suffix = ".svc.cluster.local";

        if (
            hostname.size() <= suffix.size() ||
            hostname.substr(
                hostname.size() - suffix.size()
            ) != suffix
        ) {
            throw NetworkingError("Invalid Service DNS name");
        }

        string prefix = hostname.substr(
            0,
            hostname.size() - suffix.size()
        );

        size_t separator = prefix.find('.');

        if (
            separator == string::npos ||
            prefix.find('.', separator + 1) != string::npos
        ) {
            throw NetworkingError("Malformed Service DNS name");
        }

        string serviceName = prefix.substr(0, separator);
        string namespaceName = prefix.substr(separator + 1);

        return getService(
            namespaceName,
            serviceName
        ).clusterIP;
    }

    // --------------------------------------------------------
    // NETWORK POLICY
    // --------------------------------------------------------

    TrafficResult evaluateTraffic(
        const string& sourceNamespace,
        const string& sourceName,
        const string& destinationNamespace,
        const string& destinationName,
        int destinationPort,
        Protocol protocol = Protocol::TCP
    ) const {

        requirePort(destinationPort);

        const Pod& source = getPod(
            sourceNamespace,
            sourceName
        );

        const Pod& destination = getPod(
            destinationNamespace,
            destinationName
        );

        if (!destination.ready) {
            return {
                false,
                "Destination Pod is not ready"
            };
        }

        if (!destination.containerPorts.count(destinationPort)) {
            return {
                false,
                "Destination does not expose requested port"
            };
        }

        bool ingress = evaluateDirection(
            source,
            destination,
            destinationPort,
            protocol,
            Direction::Ingress
        );

        bool egress = evaluateDirection(
            source,
            destination,
            destinationPort,
            protocol,
            Direction::Egress
        );

        if (!ingress) {
            return {
                false,
                "Destination ingress policy denied traffic"
            };
        }

        if (!egress) {
            return {
                false,
                "Source egress policy denied traffic"
            };
        }

        return {
            true,
            "Ingress and egress policies permit traffic"
        };
    }

    // --------------------------------------------------------
    // SERVICE ROUTING
    // --------------------------------------------------------

    Endpoint routeService(
        const string& ns,
        const string& name,
        int servicePort
    ) const {

        const Service& service = getService(ns, name);

        auto port = find_if(
            service.ports.begin(),
            service.ports.end(),
            [&](const ServicePort& p) {
                return p.port == servicePort;
            }
        );

        if (port == service.ports.end()) {
            throw NetworkingError("Service port not found");
        }

        auto available = readyEndpoints(service);

        available.erase(
            remove_if(
                available.begin(),
                available.end(),
                [&](const Endpoint& endpoint) {
                    return endpoint.port != port->targetPort;
                }
            ),
            available.end()
        );

        if (available.empty()) {
            throw NetworkingError("No ready Service endpoints");
        }

        // Deterministic selection keeps tests reproducible.
        return available.front();
    }

    // --------------------------------------------------------
    // REPORTING
    // --------------------------------------------------------

    void report() const {

        cout << "\n=== CLUSTER NETWORK REPORT ===\n";

        cout << "Namespaces: " << namespaces.size() << '\n';
        cout << "Pods: " << pods.size() << '\n';
        cout << "Services: " << services.size() << '\n';
        cout << "NetworkPolicies: " << policies.size() << '\n';

        cout << "\nService endpoint inventory:\n";

        for (const auto& [key, service] : services) {

            auto available = readyEndpoints(service);

            cout << key
                 << " -> "
                 << available.size()
                 << " ready endpoint(s)\n";

            for (const auto& endpoint : available) {
                cout << "  "
                     << endpoint.ip
                     << ":"
                     << endpoint.port
                     << '\n';
            }
        }
    }
};

// ============================================================
// APPLICATION SCENARIO
// ============================================================

int main() {

    try {

        KubernetesNetwork cluster;

        cluster.addNamespace({
            "frontend",
            {{"environment", "production"}}
        });

        cluster.addNamespace({
            "backend",
            {{"environment", "production"}}
        });

        cluster.addNamespace({
            "database",
            {{"environment", "production"}}
        });

        cluster.addPod({
            "web-1",
            "frontend",
            "10.244.1.10",
            {{"app", "web"}},
            {8080},
            true
        });

        cluster.addPod({
            "api-1",
            "backend",
            "10.244.2.10",
            {{"app", "api"}},
            {8080},
            true
        });

        cluster.addPod({
            "api-2",
            "backend",
            "10.244.2.11",
            {{"app", "api"}},
            {8080},
            true
        });

        cluster.addPod({
            "postgres-1",
            "database",
            "10.244.3.10",
            {{"app", "postgres"}},
            {5432},
            true
        });

        // ClusterIP Services.
        cluster.addService({
            "web-service",
            "frontend",
            "10.96.0.10",
            ServiceType::ClusterIP,
            {{"app", "web"}},
            {
                {80, 8080, Protocol::TCP, nullopt}
            }
        });

        cluster.addService({
            "api-service",
            "backend",
            "10.96.0.20",
            ServiceType::ClusterIP,
            {{"app", "api"}},
            {
                {80, 8080, Protocol::TCP, nullopt}
            }
        });

        cluster.addService({
            "database-service",
            "database",
            "10.96.0.30",
            ServiceType::ClusterIP,
            {{"app", "postgres"}},
            {
                {5432, 5432, Protocol::TCP, nullopt}
            }
        });

        // Database ingress restriction.
        NetworkPolicy databasePolicy;

        databasePolicy.name = "database-ingress";
        databasePolicy.namespaceName = "database";

        databasePolicy.podSelector = {
            {"app", "postgres"}
        };

        databasePolicy.policyTypes = {
            Direction::Ingress
        };

        databasePolicy.ingressFrom = {
            {
                {{"environment", "production"}},
                {{"app", "api"}}
            }
        };

        databasePolicy.ingressPorts = {
            {5432, 5432, Protocol::TCP, nullopt}
        };

        cluster.addPolicy(databasePolicy);

        cout << "=== KUBERNETES NETWORKING ENGINE ===\n";

        // DNS resolution.
        string dns = cluster.serviceDNS(
            "api-service",
            "backend"
        );

        cout << "\nDNS name: " << dns << '\n';
        cout << "Resolved IP: "
             << cluster.resolveDNS(dns)
             << '\n';

        // Endpoint discovery.
        const Service& apiService = cluster.getService(
            "backend",
            "api-service"
        );

        cout << "\nAPI endpoints:\n";

        for (const auto& endpoint :
             cluster.readyEndpoints(apiService)) {

            cout << endpoint.ip
                 << ":"
                 << endpoint.port
                 << '\n';
        }

        // Service routing.
        Endpoint selected = cluster.routeService(
            "backend",
            "api-service",
            80
        );

        cout << "\nSelected backend: "
             << selected.ip
             << ":"
             << selected.port
             << '\n';

        // Policy evaluation.
        cout << "\nNetworkPolicy decisions:\n";

        TrafficResult apiToDatabase =
            cluster.evaluateTraffic(
                "backend",
                "api-1",
                "database",
                "postgres-1",
                5432
            );

        TrafficResult webToDatabase =
            cluster.evaluateTraffic(
                "frontend",
                "web-1",
                "database",
                "postgres-1",
                5432
            );

        cout << "API -> Database: "
             << (apiToDatabase.allowed ? "ALLOW" : "DENY")
             << " | "
             << apiToDatabase.reason
             << '\n';

        cout << "Web -> Database: "
             << (webToDatabase.allowed ? "ALLOW" : "DENY")
             << " | "
             << webToDatabase.reason
             << '\n';

        // Negative case: unavailable port.
        TrafficResult invalidPort =
            cluster.evaluateTraffic(
                "backend",
                "api-1",
                "database",
                "postgres-1",
                9999
            );

        cout << "Invalid port: "
             << (invalidPort.allowed ? "ALLOW" : "DENY")
             << '\n';

        // Assertions.
        if (!apiToDatabase.allowed) {
            throw NetworkingError("API access should be permitted");
        }

        if (webToDatabase.allowed) {
            throw NetworkingError("Web access should be denied");
        }

        if (cluster.resolveDNS(dns) != "10.96.0.20") {
            throw NetworkingError("DNS assertion failed");
        }

        if (cluster.readyEndpoints(apiService).size() != 2) {
            throw NetworkingError("Endpoint assertion failed");
        }

        cluster.report();

        cout << "\nAll networking validations passed.\n";

        return 0;

    } catch (const exception& error) {

        cerr << "Networking failure: "
             << error.what()
             << '\n';

        return 1;
    }
}
