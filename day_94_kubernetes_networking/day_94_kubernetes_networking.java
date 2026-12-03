import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.Collectors;

/**
 * Kubernetes Networking Enterprise Governance Simulator.
 *
 * Models:
 * - Namespaces and Pods
 * - ClusterIP, NodePort and LoadBalancer Services
 * - Service endpoint reconciliation
 * - Kubernetes DNS
 * - Ingress host and path routing
 * - NetworkPolicy ingress and egress
 * - Explicit state transitions
 * - Enterprise validation and diagnostics
 *
 * Java version: 17
 * External dependencies: None
 */
public class KubernetesNetworking {

    // ========================================================
    // ENUMERATIONS
    // ========================================================

    enum ServiceType {
        CLUSTER_IP,
        NODE_PORT,
        LOAD_BALANCER
    }

    enum Protocol {
        TCP,
        UDP,
        SCTP
    }

    enum PolicyDirection {
        INGRESS,
        EGRESS
    }

    enum PodState {
        PENDING,
        RUNNING,
        NOT_READY,
        TERMINATED
    }

    enum TrafficDecision {
        ALLOW,
        DENY
    }

    // ========================================================
    // EXCEPTIONS
    // ========================================================

    static class NetworkingException extends RuntimeException {
        NetworkingException(String message) {
            super(message);
        }
    }

    static class ResourceNotFoundException
            extends NetworkingException {
        ResourceNotFoundException(String message) {
            super(message);
        }
    }

    static class ConfigurationException
            extends NetworkingException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class PolicyViolationException
            extends NetworkingException {
        PolicyViolationException(String message) {
            super(message);
        }
    }

    // ========================================================
    // VALIDATION
    // ========================================================

    static final class Validation {

        private Validation() {}

        static void name(String value) {
            if (
                value == null ||
                !value.matches(
                    "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
                )
            ) {
                throw new ConfigurationException(
                    "Invalid Kubernetes resource name: " + value
                );
            }
        }

        static void port(int port) {
            if (port < 1 || port > 65535) {
                throw new ConfigurationException(
                    "Invalid port: " + port
                );
            }
        }

        static void ip(String value) {
            if (
                value == null ||
                !value.matches(
                    "(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}" +
                    "(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)"
                )
            ) {
                throw new ConfigurationException(
                    "Invalid IPv4 address: " + value
                );
            }
        }
    }

    // ========================================================
    // IMMUTABLE DOMAIN TYPES
    // ========================================================

    record Namespace(
        String name,
        Map<String, String> labels
    ) {
        Namespace {
            Validation.name(name);
            labels = Map.copyOf(labels);
        }
    }

    record ServicePort(
        String name,
        int port,
        int targetPort,
        Protocol protocol,
        Integer nodePort
    ) {
        ServicePort {
            Validation.name(name);
            Validation.port(port);
            Validation.port(targetPort);
            Objects.requireNonNull(protocol);

            if (nodePort != null) {
                Validation.port(nodePort);
            }
        }
    }

    record Endpoint(
        String podName,
        String ip,
        int port,
        boolean ready
    ) {}

    record PeerRule(
        Map<String, String> namespaceSelector,
        Map<String, String> podSelector
    ) {
        PeerRule {
            namespaceSelector = Map.copyOf(namespaceSelector);
            podSelector = Map.copyOf(podSelector);
        }
    }

    record IngressRoute(
        String host,
        String path,
        String serviceName,
        int servicePort,
        boolean exact
    ) {
        IngressRoute {
            if (
                host == null ||
                host.isBlank() ||
                host.contains("/")
            ) {
                throw new ConfigurationException(
                    "Invalid Ingress host"
                );
            }

            if (path == null || !path.startsWith("/")) {
                throw new ConfigurationException(
                    "Ingress path must begin with /"
                );
            }

            Validation.name(serviceName);
            Validation.port(servicePort);
        }
    }

    record TrafficRequest(
        Pod source,
        Pod destination,
        int destinationPort,
        Protocol protocol
    ) {
        TrafficRequest {
            Objects.requireNonNull(source);
            Objects.requireNonNull(destination);
            Objects.requireNonNull(protocol);
            Validation.port(destinationPort);
        }
    }

    record TrafficResult(
        TrafficDecision decision,
        String explanation
    ) {}

    // ========================================================
    // POD STATE MANAGEMENT
    // ========================================================

    static final class Pod {

        private final String name;
        private final String namespace;
        private final String ip;

        private final Map<String, String> labels;
        private final Set<Integer> containerPorts;

        private PodState state;

        Pod(
            String name,
            String namespace,
            String ip,
            Map<String, String> labels,
            Set<Integer> containerPorts,
            PodState initialState
        ) {
            Validation.name(name);
            Validation.name(namespace);
            Validation.ip(ip);

            this.name = name;
            this.namespace = namespace;
            this.ip = ip;
            this.labels = Map.copyOf(labels);
            this.containerPorts = Set.copyOf(containerPorts);
            this.state = Objects.requireNonNull(initialState);

            this.containerPorts.forEach(Validation::port);
        }

        synchronized void transition(PodState next) {

            if (state == PodState.TERMINATED) {
                throw new PolicyViolationException(
                    "Terminated Pods cannot transition"
                );
            }

            boolean valid = switch (state) {
                case PENDING ->
                    next == PodState.RUNNING ||
                    next == PodState.TERMINATED;

                case RUNNING ->
                    next == PodState.NOT_READY ||
                    next == PodState.TERMINATED;

                case NOT_READY ->
                    next == PodState.RUNNING ||
                    next == PodState.TERMINATED;

                case TERMINATED -> false;
            };

            if (!valid) {
                throw new PolicyViolationException(
                    "Invalid Pod state transition: " +
                    state + " -> " + next
                );
            }

            state = next;
        }

        boolean ready() {
            return state == PodState.RUNNING;
        }

        boolean exposes(int port) {
            return containerPorts.contains(port);
        }

        boolean matches(Map<String, String> selector) {
            return selector.entrySet().stream().allMatch(
                entry -> Objects.equals(
                    labels.get(entry.getKey()),
                    entry.getValue()
                )
            );
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        String ip() {
            return ip;
        }

        Map<String, String> labels() {
            return labels;
        }

        PodState state() {
            return state;
        }
    }

    // ========================================================
    // SERVICE MODEL
    // ========================================================

    static final class Service {

        private final String name;
        private final String namespace;

        private final ServiceType type;
        private final String clusterIP;
        private final String externalIP;

        private final Map<String, String> selector;
        private final List<ServicePort> ports;

        Service(
            String name,
            String namespace,
            ServiceType type,
            String clusterIP,
            String externalIP,
            Map<String, String> selector,
            List<ServicePort> ports
        ) {
            Validation.name(name);
            Validation.name(namespace);
            Validation.ip(clusterIP);

            if (externalIP != null) {
                Validation.ip(externalIP);
            }

            if (ports == null || ports.isEmpty()) {
                throw new ConfigurationException(
                    "Service requires at least one port"
                );
            }

            if (type == ServiceType.NODE_PORT) {
                for (ServicePort port : ports) {
                    if (port.nodePort() == null) {
                        throw new ConfigurationException(
                            "NodePort is required"
                        );
                    }

                    if (
                        port.nodePort() < 30000 ||
                        port.nodePort() > 32767
                    ) {
                        throw new ConfigurationException(
                            "NodePort outside default range"
                        );
                    }
                }
            }

            this.name = name;
            this.namespace = namespace;
            this.type = Objects.requireNonNull(type);
            this.clusterIP = clusterIP;
            this.externalIP = externalIP;
            this.selector = Map.copyOf(selector);
            this.ports = List.copyOf(ports);
        }

        String id() {
            return namespace + "/" + name;
        }

        List<ServicePort> ports() {
            return ports;
        }

        Map<String, String> selector() {
            return selector;
        }

        String clusterIP() {
            return clusterIP;
        }
    }

    // ========================================================
    // NETWORK POLICY
    // ========================================================

    static final class NetworkPolicy {

        private final String name;
        private final String namespace;

        private final Map<String, String> podSelector;

        private final Set<PolicyDirection> policyTypes;

        private final List<PeerRule> ingressFrom;
        private final List<PeerRule> egressTo;

        private final List<ServicePort> ingressPorts;
        private final List<ServicePort> egressPorts;

        NetworkPolicy(
            String name,
            String namespace,
            Map<String, String> podSelector,
            Set<PolicyDirection> policyTypes,
            List<PeerRule> ingressFrom,
            List<PeerRule> egressTo,
            List<ServicePort> ingressPorts,
            List<ServicePort> egressPorts
        ) {
            Validation.name(name);
            Validation.name(namespace);

            if (policyTypes.isEmpty()) {
                throw new ConfigurationException(
                    "NetworkPolicy requires policy types"
                );
            }

            this.name = name;
            this.namespace = namespace;
            this.podSelector = Map.copyOf(podSelector);
            this.policyTypes = Set.copyOf(policyTypes);
            this.ingressFrom = List.copyOf(ingressFrom);
            this.egressTo = List.copyOf(egressTo);
            this.ingressPorts = List.copyOf(ingressPorts);
            this.egressPorts = List.copyOf(egressPorts);
        }
    }

    // ========================================================
    // NETWORK POLICY ENGINE
    // ========================================================

    static final class PolicyEngine {

        private final Map<String, Namespace> namespaces;
        private final Map<String, NetworkPolicy> policies;

        PolicyEngine(
            Map<String, Namespace> namespaces,
            Map<String, NetworkPolicy> policies
        ) {
            this.namespaces = namespaces;
            this.policies = policies;
        }

        private boolean peerMatches(
            PeerRule rule,
            Pod source
        ) {
            Namespace namespace = namespaces.get(
                source.namespace()
            );

            return namespace != null &&
                matches(
                    namespace.labels(),
                    rule.namespaceSelector()
                ) &&
                matches(
                    source.labels(),
                    rule.podSelector()
                );
        }

        private boolean matches(
            Map<String, String> labels,
            Map<String, String> selector
        ) {
            return selector.entrySet().stream().allMatch(
                entry -> Objects.equals(
                    labels.get(entry.getKey()),
                    entry.getValue()
                )
            );
        }

        private boolean portMatches(
            List<ServicePort> ports,
            int port,
            Protocol protocol
        ) {
            return ports.stream().anyMatch(
                rule ->
                    rule.port() == port &&
                    rule.protocol() == protocol
            );
        }

        private boolean evaluate(
            TrafficRequest request,
            PolicyDirection direction
        ) {

            Pod target =
                direction == PolicyDirection.INGRESS
                    ? request.destination()
                    : request.source();

            Pod peer =
                direction == PolicyDirection.INGRESS
                    ? request.source()
                    : request.destination();

            List<NetworkPolicy> selecting =
                policies.values().stream()
                    .filter(policy ->
                        policy.namespace.equals(target.namespace())
                    )
                    .filter(policy ->
                        policy.policyTypes.contains(direction)
                    )
                    .filter(policy ->
                        matches(
                            target.labels(),
                            policy.podSelector
                        )
                    )
                    .toList();

            if (selecting.isEmpty()) {
                return true;
            }

            for (NetworkPolicy policy : selecting) {

                List<PeerRule> peers =
                    direction == PolicyDirection.INGRESS
                        ? policy.ingressFrom
                        : policy.egressTo;

                List<ServicePort> ports =
                    direction == PolicyDirection.INGRESS
                        ? policy.ingressPorts
                        : policy.egressPorts;

                boolean peerAllowed = peers.stream().anyMatch(
                    rule -> peerMatches(rule, peer)
                );

                boolean portAllowed =
                    ports.isEmpty() ||
                    portMatches(
                        ports,
                        request.destinationPort(),
                        request.protocol()
                    );

                if (peerAllowed && portAllowed) {
                    return true;
                }
            }

            return false;
        }

        TrafficResult evaluate(TrafficRequest request) {

            Pod source = request.source();
            Pod destination = request.destination();

            if (!destination.ready()) {
                return new TrafficResult(
                    TrafficDecision.DENY,
                    "Destination is not ready"
                );
            }

            if (!destination.exposes(request.destinationPort())) {
                return new TrafficResult(
                    TrafficDecision.DENY,
                    "Destination port is not exposed"
                );
            }

            if (!evaluate(request, PolicyDirection.INGRESS)) {
                return new TrafficResult(
                    TrafficDecision.DENY,
                    "Ingress policy denied traffic"
                );
            }

            if (!evaluate(request, PolicyDirection.EGRESS)) {
                return new TrafficResult(
                    TrafficDecision.DENY,
                    "Egress policy denied traffic"
                );
            }

            return new TrafficResult(
                TrafficDecision.ALLOW,
                "Ingress and egress policies permit traffic"
            );
        }
    }

    // ========================================================
    // DNS SERVICE
    // ========================================================

    static final class DNSResolver {

        private final String domain;
        private final Map<String, Service> services;
        private final Map<String, String> cache =
            new ConcurrentHashMap<>();

        DNSResolver(
            String domain,
            Map<String, Service> services
        ) {
            this.domain = domain;
            this.services = services;
        }

        String resolve(String hostname) {

            return cache.computeIfAbsent(
                hostname,
                this::lookup
            );
        }

        private String lookup(String hostname) {

            String suffix = ".svc." + domain;

            if (!hostname.endsWith(suffix)) {
                throw new NetworkingException(
                    "Invalid Kubernetes DNS suffix"
                );
            }

            String prefix = hostname.substring(
                0,
                hostname.length() - suffix.length()
            );

            String[] parts = prefix.split("\\.");

            if (parts.length != 2) {
                throw new NetworkingException(
                    "Invalid Service FQDN"
                );
            }

            String key = parts[1] + "/" + parts[0];

            Service service = services.get(key);

            if (service == null) {
                throw new ResourceNotFoundException(
                    "DNS Service not found: " + hostname
                );
            }

            return service.clusterIP();
        }

        void invalidate(String hostname) {
            cache.remove(hostname);
        }

        void clear() {
            cache.clear();
        }
    }

    // ========================================================
    // INGRESS ROUTING
    // ========================================================

    static final class IngressController {

        private final Map<String, Service> services;
        private final List<IngressRoute> routes =
            new ArrayList<>();

        IngressController(Map<String, Service> services) {
            this.services = services;
        }

        void addRoute(IngressRoute route, String namespace) {

            Service service = services.get(
                namespace + "/" + route.serviceName()
            );

            if (service == null) {
                throw new ResourceNotFoundException(
                    "Ingress backend Service does not exist"
                );
            }

            if (service.ports().stream().noneMatch(
                p -> p.port() == route.servicePort()
            )) {
                throw new ConfigurationException(
                    "Ingress backend port does not exist"
                );
            }

            routes.add(route);

            routes.sort(
                Comparator.comparingInt(
                    (IngressRoute r) -> r.path().length()
                ).reversed()
            );
        }

        IngressRoute resolve(String host, String path) {

            return routes.stream()
                .filter(route -> route.host().equals(host))
                .filter(route -> {
                    if (route.exact()) {
                        return route.path().equals(path);
                    }

                    return path.equals(route.path()) ||
                        path.startsWith(
                            route.path().endsWith("/")
                                ? route.path()
                                : route.path() + "/"
                        );
                })
                .findFirst()
                .orElseThrow(() ->
                    new ResourceNotFoundException(
                        "No matching Ingress route"
                    )
                );
        }
    }

    // ========================================================
    // SERVICE ENDPOINT CONTROLLER
    // ========================================================

    static final class EndpointController {

        private final Map<String, Pod> pods;

        EndpointController(Map<String, Pod> pods) {
            this.pods = pods;
        }

        List<Endpoint> reconcile(Service service) {

            return pods.values().stream()
                .filter(pod ->
                    pod.namespace().equals(serviceNamespace(service))
                )
                .filter(pod ->
                    pod.matches(service.selector())
                )
                .flatMap(pod ->
                    service.ports().stream().map(port ->
                        new Endpoint(
                            pod.name(),
                            pod.ip(),
                            port.targetPort(),
                            pod.ready()
                        )
                    )
                )
                .filter(Endpoint::ready)
                .toList();
        }

        private String serviceNamespace(Service service) {
            return service.id().substring(
                0,
                service.id().indexOf('/')
            );
        }
    }

    // ========================================================
    // ENTERPRISE CLUSTER SERVICE
    // ========================================================

    static final class ClusterService {

        private final Map<String, Namespace> namespaces =
            new ConcurrentHashMap<>();

        private final Map<String, Pod> pods =
            new ConcurrentHashMap<>();

        private final Map<String, Service> services =
            new ConcurrentHashMap<>();

        private final Map<String, NetworkPolicy> policies =
            new ConcurrentHashMap<>();

        private final Set<String> allocatedIPs =
            ConcurrentHashMap.newKeySet();

        private final DNSResolver dns;
        private final IngressController ingress;
        private final EndpointController endpointController;

        ClusterService() {
            dns = new DNSResolver(
                "cluster.local",
                services
            );

            ingress = new IngressController(services);

            endpointController =
                new EndpointController(pods);
        }

        void registerNamespace(Namespace namespace) {

            if (namespaces.putIfAbsent(
                namespace.name(),
                namespace
            ) != null) {
                throw new ConfigurationException(
                    "Duplicate namespace"
                );
            }
        }

        void registerPod(Pod pod) {

            if (!namespaces.containsKey(pod.namespace())) {
                throw new ResourceNotFoundException(
                    "Pod namespace does not exist"
                );
            }

            String key = pod.namespace() + "/" + pod.name();

            if (allocatedIPs.contains(pod.ip())) {
                throw new ConfigurationException(
                    "IP address already allocated"
                );
            }

            if (pods.putIfAbsent(key, pod) != null) {
                throw new ConfigurationException(
                    "Duplicate Pod"
                );
            }

            allocatedIPs.add(pod.ip());
        }

        void registerService(Service service) {

            if (!namespaces.containsKey(
                service.id().split("/")[0]
            )) {
                throw new ResourceNotFoundException(
                    "Service namespace does not exist"
                );
            }

            if (allocatedIPs.contains(service.clusterIP())) {
                throw new ConfigurationException(
                    "Service IP already allocated"
                );
            }

            if (services.putIfAbsent(
                service.id(),
                service
            ) != null) {
                throw new ConfigurationException(
                    "Duplicate Service"
                );
            }

            allocatedIPs.add(service.clusterIP());
        }

        void registerPolicy(NetworkPolicy policy) {

            if (!namespaces.containsKey(policy.namespace)) {
                throw new ResourceNotFoundException(
                    "Policy namespace does not exist"
                );
            }

            String key = policy.namespace + "/" + policy.name;

            if (policies.putIfAbsent(key, policy) != null) {
                throw new ConfigurationException(
                    "Duplicate NetworkPolicy"
                );
            }
        }

        Pod getPod(String namespace, String name) {

            Pod pod = pods.get(namespace + "/" + name);

            if (pod == null) {
                throw new ResourceNotFoundException(
                    "Pod not found"
                );
            }

            return pod;
        }

        List<Endpoint> endpoints(
            String namespace,
            String serviceName
        ) {
            Service service = services.get(
                namespace + "/" + serviceName
            );

            if (service == null) {
                throw new ResourceNotFoundException(
                    "Service not found"
                );
            }

            return endpointController.reconcile(service);
        }

        String resolveDNS(String hostname) {
            return dns.resolve(hostname);
        }

        Endpoint routeService(
            String namespace,
            String serviceName,
            int servicePort
        ) {

            Service service = services.get(
                namespace + "/" + serviceName
            );

            if (service == null) {
                throw new ResourceNotFoundException(
                    "Service not found"
                );
            }

            ServicePort port = service.ports().stream()
                .filter(p -> p.port() == servicePort)
                .findFirst()
                .orElseThrow(() ->
                    new ConfigurationException(
                        "Service port not found"
                    )
                );

            return endpoints(namespace, serviceName).stream()
                .filter(endpoint ->
                    endpoint.port() == port.targetPort()
                )
                .findFirst()
                .orElseThrow(() ->
                    new NetworkingException(
                        "No ready endpoint"
                    )
                );
        }

        TrafficResult evaluateTraffic(
            String sourceNamespace,
            String sourceName,
            String destinationNamespace,
            String destinationName,
            int port
        ) {

            Pod source = getPod(
                sourceNamespace,
                sourceName
            );

            Pod destination = getPod(
                destinationNamespace,
                destinationName
            );

            PolicyEngine engine = new PolicyEngine(
                namespaces,
                policies
            );

            return engine.evaluate(
                new TrafficRequest(
                    source,
                    destination,
                    port,
                    Protocol.TCP
                )
            );
        }

        IngressController ingress() {
            return ingress;
        }

        Map<String, Pod> pods() {
            return Collections.unmodifiableMap(pods);
        }

        Map<String, Service> services() {
            return Collections.unmodifiableMap(services);
        }

        void report() {

            System.out.println("\n=== ENTERPRISE NETWORK REPORT ===");

            System.out.println(
                "Namespaces: " + namespaces.size()
            );

            System.out.println(
                "Pods: " + pods.size()
            );

            System.out.println(
                "Services: " + services.size()
            );

            System.out.println(
                "Policies: " + policies.size()
            );

            System.out.println("\nEndpoint reconciliation:");

            services.forEach((key, service) -> {

                List<Endpoint> endpoints =
                    endpointController.reconcile(service);

                System.out.println(
                    key + " -> " + endpoints.size() +
                    " ready endpoint(s)"
                );
            });
        }
    }

    // ========================================================
    // APPLICATION EXECUTION
    // ========================================================

    public static void main(String[] args) {

        try {

            ClusterService cluster = new ClusterService();

            // Namespaces.
            cluster.registerNamespace(
                new Namespace(
                    "frontend",
                    Map.of("environment", "production")
                )
            );

            cluster.registerNamespace(
                new Namespace(
                    "backend",
                    Map.of("environment", "production")
                )
            );

            cluster.registerNamespace(
                new Namespace(
                    "database",
                    Map.of("environment", "production")
                )
            );

            // Pods.
            cluster.registerPod(
                new Pod(
                    "web-1",
                    "frontend",
                    "10.244.1.10",
                    Map.of("app", "web"),
                    Set.of(8080),
                    PodState.RUNNING
                )
            );

            cluster.registerPod(
                new Pod(
                    "api-1",
                    "backend",
                    "10.244.2.10",
                    Map.of("app", "api"),
                    Set.of(8080),
                    PodState.RUNNING
                )
            );

            cluster.registerPod(
                new Pod(
                    "api-2",
                    "backend",
                    "10.244.2.11",
                    Map.of("app", "api"),
                    Set.of(8080),
                    PodState.RUNNING
                )
            );

            cluster.registerPod(
                new Pod(
                    "postgres-1",
                    "database",
                    "10.244.3.10",
                    Map.of("app", "postgres"),
                    Set.of(5432),
                    PodState.RUNNING
                )
            );

            // Services.
            cluster.registerService(
                new Service(
                    "web-service",
                    "frontend",
                    ServiceType.CLUSTER_IP,
                    "10.96.0.10",
                    null,
                    Map.of("app", "web"),
                    List.of(
                        new ServicePort(
                            "http", 80, 8080,
                            Protocol.TCP, null
                        )
                    )
                )
            );

            cluster.registerService(
                new Service(
                    "api-service",
                    "backend",
                    ServiceType.CLUSTER_IP,
                    "10.96.0.20",
                    null,
                    Map.of("app", "api"),
                    List.of(
                        new ServicePort(
                            "http", 80, 8080,
                            Protocol.TCP, null
                        )
                    )
                )
            );

            cluster.registerService(
                new Service(
                    "database-service",
                    "database",
                    ServiceType.CLUSTER_IP,
                    "10.96.0.30",
                    null,
                    Map.of("app", "postgres"),
                    List.of(
                        new ServicePort(
                            "postgres", 5432, 5432,
                            Protocol.TCP, null
                        )
                    )
                )
            );

            // Database NetworkPolicy.
            cluster.registerPolicy(
                new NetworkPolicy(
                    "database-ingress",
                    "database",
                    Map.of("app", "postgres"),
                    Set.of(PolicyDirection.INGRESS),
                    List.of(
                        new PeerRule(
                            Map.of("environment", "production"),
                            Map.of("app", "api")
                        )
                    ),
                    List.of(),
                    List.of(
                        new ServicePort(
                            "postgres", 5432, 5432,
                            Protocol.TCP, null
                        )
                    ),
                    List.of()
                )
            );

            System.out.println(
                "=== KUBERNETES NETWORKING ENTERPRISE ENGINE ==="
            );

            // DNS.
            String dns =
                "api-service.backend.svc.cluster.local";

            System.out.println("\nDNS resolution:");

            System.out.println(
                dns + " -> " + cluster.resolveDNS(dns)
            );

            // Endpoint reconciliation.
            System.out.println("\nAPI endpoints:");

            cluster.endpoints(
                "backend",
                "api-service"
            ).forEach(System.out::println);

            // Service routing.
            Endpoint endpoint = cluster.routeService(
                "backend",
                "api-service",
                80
            );

            System.out.println("\nSelected backend:");

            System.out.println(
                endpoint.ip() + ":" + endpoint.port()
            );

            // Ingress configuration.
            cluster.ingress().addRoute(
                new IngressRoute(
                    "app.example.com",
                    "/",
                    "web-service",
                    80,
                    false
                ),
                "frontend"
            );

            IngressRoute route = cluster.ingress().resolve(
                "app.example.com",
                "/"
            );

            System.out.println("\nIngress destination:");

            System.out.println(
                route.serviceName() + ":" + route.servicePort()
            );

            // Policy evaluation.
            System.out.println("\nNetworkPolicy evaluation:");

            TrafficResult apiResult =
                cluster.evaluateTraffic(
                    "backend",
                    "api-1",
                    "database",
                    "postgres-1",
                    5432
                );

            TrafficResult webResult =
                cluster.evaluateTraffic(
                    "frontend",
                    "web-1",
                    "database",
                    "postgres-1",
                    5432
                );

            System.out.println(
                "API -> PostgreSQL: " + apiResult
            );

            System.out.println(
                "Web -> PostgreSQL: " + webResult
            );

            if (apiResult.decision() != TrafficDecision.ALLOW) {
                throw new NetworkingException(
                    "API should have access"
                );
            }

            if (webResult.decision() != TrafficDecision.DENY) {
                throw new NetworkingException(
                    "Web access should be denied"
                );
            }

            // Pod lifecycle.
            Pod apiPod = cluster.getPod(
                "backend",
                "api-1"
            );

            apiPod.transition(PodState.NOT_READY);

            System.out.println(
                "\nAPI Pod state: " + apiPod.state()
            );

            System.out.println(
                "Available API endpoints: " +
                cluster.endpoints(
                    "backend",
                    "api-service"
                ).size()
            );

            apiPod.transition(PodState.RUNNING);

            // Invalid route.
            try {
                cluster.routeService(
                    "backend",
                    "api-service",
                    9999
                );
            } catch (NetworkingException exception) {
                System.out.println(
                    "\nExpected routing failure: " +
                    exception.getMessage()
                );
            }

            // Final report.
            cluster.report();

            System.out.println(
                "\nAll enterprise networking checks passed."
            );

        } catch (NetworkingException exception) {

            System.err.println(
                "Networking configuration failure: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
