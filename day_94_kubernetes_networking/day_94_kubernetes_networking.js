"use strict";

/*
 * Kubernetes Networking Event-Driven Simulator
 *
 * Covers:
 * - Service registration and endpoint reconciliation
 * - ClusterIP, NodePort and LoadBalancer
 * - DNS resolution and caching
 * - Ingress host and path matching
 * - NetworkPolicy ingress and egress evaluation
 * - Asynchronous health updates
 * - Event-driven networking diagnostics
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const { EventEmitter } = require("node:events");
const net = require("node:net");

// ============================================================
// CONSTANTS
// ============================================================

const ServiceType = Object.freeze({
    CLUSTER_IP: "ClusterIP",
    NODE_PORT: "NodePort",
    LOAD_BALANCER: "LoadBalancer"
});

const Protocol = Object.freeze({
    TCP: "TCP",
    UDP: "UDP",
    SCTP: "SCTP"
});

const Direction = Object.freeze({
    INGRESS: "Ingress",
    EGRESS: "Egress"
});

// ============================================================
// ERRORS
// ============================================================

class NetworkingError extends Error {}
class ValidationError extends NetworkingError {}
class NotFoundError extends NetworkingError {}
class PolicyDeniedError extends NetworkingError {}
class DNSLookupError extends NetworkingError {}

// ============================================================
// VALIDATION
// ============================================================

function validateName(value, field = "name") {
    if (
        typeof value !== "string" ||
        value.length < 1 ||
        value.length > 63 ||
        !/^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(value)
    ) {
        throw new ValidationError(`Invalid ${field}: ${value}`);
    }
}

function validatePort(port) {
    if (
        !Number.isInteger(port) ||
        port < 1 ||
        port > 65535
    ) {
        throw new ValidationError(`Invalid port: ${port}`);
    }
}

function validateIP(address) {
    if (net.isIP(address) === 0) {
        throw new ValidationError(`Invalid IP address: ${address}`);
    }
}

function validateLabels(labels) {
    if (
        labels === null ||
        typeof labels !== "object" ||
        Array.isArray(labels)
    ) {
        throw new ValidationError("Labels must be an object");
    }

    for (const [key, value] of Object.entries(labels)) {
        if (!key || typeof value !== "string" || !value) {
            throw new ValidationError("Invalid label");
        }
    }
}

function matchesSelector(labels, selector) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

// ============================================================
// NETWORK MODELS
// ============================================================

class Namespace {
    constructor(name, labels = {}) {
        validateName(name);
        validateLabels(labels);

        this.name = name;
        this.labels = Object.freeze({ ...labels });
    }
}

class Pod {
    constructor({
        name,
        namespace,
        ip,
        labels,
        ports,
        ready = true
    }) {
        validateName(name);
        validateName(namespace);
        validateIP(ip);
        validateLabels(labels);

        if (!Array.isArray(ports) || ports.length === 0) {
            throw new ValidationError("Pod requires container ports");
        }

        ports.forEach(validatePort);

        this.name = name;
        this.namespace = namespace;
        this.ip = ip;
        this.labels = Object.freeze({ ...labels });
        this.ports = new Set(ports);
        this.ready = Boolean(ready);
    }

    get id() {
        return `${this.namespace}/${this.name}`;
    }
}

class Service {
    constructor({
        name,
        namespace,
        type = ServiceType.CLUSTER_IP,
        clusterIP,
        externalIP = null,
        selector,
        ports
    }) {
        validateName(name);
        validateName(namespace);
        validateIP(clusterIP);
        validateLabels(selector);

        if (!Object.values(ServiceType).includes(type)) {
            throw new ValidationError("Unknown Service type");
        }

        if (!Array.isArray(ports) || ports.length === 0) {
            throw new ValidationError("Service requires ports");
        }

        for (const port of ports) {
            validatePort(port.port);
            validatePort(port.targetPort);

            if (!Object.values(Protocol).includes(port.protocol)) {
                throw new ValidationError("Invalid protocol");
            }

            if (type === ServiceType.NODE_PORT) {
                validatePort(port.nodePort);
                if (port.nodePort < 30000 || port.nodePort > 32767) {
                    throw new ValidationError(
                        "NodePort must be between 30000 and 32767"
                    );
                }
            }
        }

        if (externalIP !== null) {
            validateIP(externalIP);
        }

        this.name = name;
        this.namespace = namespace;
        this.type = type;
        this.clusterIP = clusterIP;
        this.externalIP = externalIP;
        this.selector = Object.freeze({ ...selector });
        this.ports = ports.map(port => Object.freeze({ ...port }));
    }

    get id() {
        return `${this.namespace}/${this.name}`;
    }
}

class NetworkPolicy {
    constructor({
        name,
        namespace,
        podSelector,
        policyTypes,
        ingressFrom = [],
        egressTo = [],
        ingressPorts = [],
        egressPorts = []
    }) {
        validateName(name);
        validateName(namespace);
        validateLabels(podSelector);

        if (!Array.isArray(policyTypes) || policyTypes.length === 0) {
            throw new ValidationError("Policy types are required");
        }

        for (const type of policyTypes) {
            if (!Object.values(Direction).includes(type)) {
                throw new ValidationError("Invalid policy direction");
            }
        }

        this.name = name;
        this.namespace = namespace;
        this.podSelector = Object.freeze({ ...podSelector });
        this.policyTypes = new Set(policyTypes);

        this.ingressFrom = ingressFrom.map(peer => ({
            namespaceSelector: { ...(peer.namespaceSelector || {}) },
            podSelector: { ...(peer.podSelector || {}) },
            ipBlock: peer.ipBlock || null
        }));

        this.egressTo = egressTo.map(peer => ({
            namespaceSelector: { ...(peer.namespaceSelector || {}) },
            podSelector: { ...(peer.podSelector || {}) },
            ipBlock: peer.ipBlock || null
        }));

        this.ingressPorts = ingressPorts.map(port => ({ ...port }));
        this.egressPorts = egressPorts.map(port => ({ ...port }));

        for (const port of [
            ...this.ingressPorts,
            ...this.egressPorts
        ]) {
            validatePort(port.port);
        }
    }
}

// ============================================================
// DNS CACHE
// ============================================================

class DNSCache {
    constructor(ttlMilliseconds = 30000) {
        if (ttlMilliseconds <= 0) {
            throw new ValidationError("DNS TTL must be positive");
        }

        this.ttl = ttlMilliseconds;
        this.entries = new Map();
    }

    get(hostname) {
        const entry = this.entries.get(hostname);

        if (!entry) return null;

        if (Date.now() >= entry.expiresAt) {
            this.entries.delete(hostname);
            return null;
        }

        return entry.address;
    }

    set(hostname, address) {
        this.entries.set(hostname, {
            address,
            expiresAt: Date.now() + this.ttl
        });
    }

    invalidate(hostname) {
        this.entries.delete(hostname);
    }

    clear() {
        this.entries.clear();
    }
}

// ============================================================
// INGRESS ROUTER
// ============================================================

class IngressRouter {

    constructor(cluster) {
        this.cluster = cluster;
        this.rules = new Map();
    }

    addRule({
        namespace,
        host,
        path,
        serviceName,
        servicePort,
        pathType = "Prefix"
    }) {
        validateName(namespace);
        validateName(serviceName);
        validatePort(servicePort);

        if (!host || host.includes("/")) {
            throw new ValidationError("Invalid Ingress host");
        }

        if (!path.startsWith("/")) {
            throw new ValidationError("Path must start with /");
        }

        if (!["Prefix", "Exact"].includes(pathType)) {
            throw new ValidationError("Unsupported path type");
        }

        const service = this.cluster.getService(
            namespace,
            serviceName
        );

        if (!service.ports.some(p => p.port === servicePort)) {
            throw new ValidationError("Unknown backend Service port");
        }

        const key = `${namespace}/${host}`;

        if (!this.rules.has(key)) {
            this.rules.set(key, []);
        }

        const paths = this.rules.get(key);

        if (paths.some(
            p => p.path === path && p.pathType === pathType
        )) {
            throw new ValidationError("Duplicate Ingress path");
        }

        paths.push({
            path,
            serviceName,
            servicePort,
            pathType
        });

        paths.sort((a, b) => b.path.length - a.path.length);
    }

    route(namespace, host, requestPath) {
        const key = `${namespace}/${host}`;
        const paths = this.rules.get(key) || [];

        const selected = paths.find(rule => {
            if (rule.pathType === "Exact") {
                return requestPath === rule.path;
            }

            return (
                requestPath === rule.path ||
                requestPath.startsWith(
                    rule.path.endsWith("/")
                        ? rule.path
                        : `${rule.path}/`
                )
            );
        });

        if (!selected) {
            throw new NetworkingError(
                `No Ingress route for ${host}${requestPath}`
            );
        }

        return this.cluster.routeService(
            namespace,
            selected.serviceName,
            selected.servicePort
        );
    }
}

// ============================================================
// CLUSTER
// ============================================================

class KubernetesCluster extends EventEmitter {

    constructor(domain = "cluster.local") {
        super();

        this.domain = domain;
        this.namespaces = new Map();
        this.pods = new Map();
        this.services = new Map();
        this.policies = new Map();

        this.podIPs = new Set();
        this.serviceIPs = new Set();

        this.dnsCache = new DNSCache();
        this.ingress = new IngressRouter(this);
    }

    addNamespace(namespace) {
        if (this.namespaces.has(namespace.name)) {
            throw new ValidationError("Namespace already exists");
        }

        this.namespaces.set(namespace.name, namespace);
        this.emit("namespaceAdded", namespace);
    }

    addPod(pod) {
        if (!this.namespaces.has(pod.namespace)) {
            throw new NotFoundError("Namespace does not exist");
        }

        if (this.pods.has(pod.id)) {
            throw new ValidationError("Pod already exists");
        }

        if (
            this.podIPs.has(pod.ip) ||
            this.serviceIPs.has(pod.ip)
        ) {
            throw new ValidationError("IP address already allocated");
        }

        this.pods.set(pod.id, pod);
        this.podIPs.add(pod.ip);

        this.emit("podAdded", pod);
        this.emit("endpointsChanged", pod.namespace);
    }

    getPod(namespace, name) {
        const pod = this.pods.get(`${namespace}/${name}`);

        if (!pod) {
            throw new NotFoundError("Pod not found");
        }

        return pod;
    }

    addService(service) {
        if (!this.namespaces.has(service.namespace)) {
            throw new NotFoundError("Namespace does not exist");
        }

        if (this.services.has(service.id)) {
            throw new ValidationError("Service already exists");
        }

        if (
            this.serviceIPs.has(service.clusterIP) ||
            this.podIPs.has(service.clusterIP)
        ) {
            throw new ValidationError("Service IP conflict");
        }

        this.services.set(service.id, service);
        this.serviceIPs.add(service.clusterIP);

        this.dnsCache.invalidate(
            `${service.name}.${service.namespace}.svc.${this.domain}`
        );

        this.emit("serviceAdded", service);
        this.emit("endpointsChanged", service.namespace);
    }

    getService(namespace, name) {
        const service = this.services.get(`${namespace}/${name}`);

        if (!service) {
            throw new NotFoundError("Service not found");
        }

        return service;
    }

    addNetworkPolicy(policy) {
        if (!this.namespaces.has(policy.namespace)) {
            throw new NotFoundError("Namespace does not exist");
        }

        const key = `${policy.namespace}/${policy.name}`;

        if (this.policies.has(key)) {
            throw new ValidationError("NetworkPolicy already exists");
        }

        this.policies.set(key, policy);
        this.emit("policyAdded", policy);
    }

    async updatePodReadiness(namespace, name, ready) {
        const pod = this.getPod(namespace, name);

        // Yield control so consumers can observe state transitions.
        await Promise.resolve();

        pod.ready = Boolean(ready);

        this.emit("podReadinessChanged", {
            pod: pod.id,
            ready: pod.ready
        });

        this.emit("endpointsChanged", namespace);

        return pod;
    }

    getEndpoints(service) {
        const endpoints = [];

        for (const pod of this.pods.values()) {
            if (
                pod.namespace !== service.namespace ||
                !matchesSelector(pod.labels, service.selector)
            ) {
                continue;
            }

            for (const servicePort of service.ports) {
                endpoints.push({
                    pod,
                    ip: pod.ip,
                    port: servicePort.targetPort,
                    protocol: servicePort.protocol,
                    ready: pod.ready
                });
            }
        }

        return endpoints;
    }

    getReadyEndpoints(service) {
        return this.getEndpoints(service).filter(
            endpoint => endpoint.ready
        );
    }

    serviceDNS(name, namespace) {
        this.getService(namespace, name);

        return `${name}.${namespace}.svc.${this.domain}`;
    }

    resolveDNS(hostname) {
        const cached = this.dnsCache.get(hostname);

        if (cached) return cached;

        const suffix = `.svc.${this.domain}`;

        if (!hostname.endsWith(suffix)) {
            throw new DNSLookupError("Invalid Service DNS suffix");
        }

        const shortName = hostname.slice(0, -suffix.length);
        const parts = shortName.split(".");

        if (parts.length !== 2) {
            throw new DNSLookupError("Invalid Service DNS name");
        }

        const [serviceName, namespace] = parts;
        const service = this.getService(namespace, serviceName);

        this.dnsCache.set(hostname, service.clusterIP);

        return service.clusterIP;
    }

    // --------------------------------------------------------
    // NETWORK POLICY
    // --------------------------------------------------------

    peerMatches(peer, sourcePod) {
        if (peer.ipBlock) {
            throw new NetworkingError(
                "IPBlock requires an external-IP-aware evaluator"
            );
        }

        const namespace = this.namespaces.get(sourcePod.namespace);

        return (
            matchesSelector(
                namespace.labels,
                peer.namespaceSelector
            ) &&
            matchesSelector(
                sourcePod.labels,
                peer.podSelector
            )
        );
    }

    portMatches(rules, port, protocol) {
        return rules.some(
            rule =>
                rule.port === port &&
                (rule.protocol || Protocol.TCP) === protocol
        );
    }

    evaluateDirection(
        source,
        destination,
        port,
        protocol,
        direction
    ) {
        const target =
            direction === Direction.INGRESS
                ? destination
                : source;

        const peer =
            direction === Direction.INGRESS
                ? source
                : destination;

        const policies = [...this.policies.values()].filter(
            policy =>
                policy.namespace === target.namespace &&
                matchesSelector(
                    target.labels,
                    policy.podSelector
                ) &&
                policy.policyTypes.has(direction)
        );

        if (policies.length === 0) return true;

        for (const policy of policies) {
            const peers =
                direction === Direction.INGRESS
                    ? policy.ingressFrom
                    : policy.egressTo;

            const ports =
                direction === Direction.INGRESS
                    ? policy.ingressPorts
                    : policy.egressPorts;

            const peerAllowed = peers.some(
                rule => this.peerMatches(rule, peer)
            );

            const portAllowed =
                ports.length === 0 ||
                this.portMatches(ports, port, protocol);

            if (peerAllowed && portAllowed) return true;
        }

        return false;
    }

    canConnect(source, destination, port, protocol = Protocol.TCP) {
        validatePort(port);

        if (!destination.ready) return false;
        if (!destination.ports.has(port)) return false;

        const ingress = this.evaluateDirection(
            source,
            destination,
            port,
            protocol,
            Direction.INGRESS
        );

        const egress = this.evaluateDirection(
            source,
            destination,
            port,
            protocol,
            Direction.EGRESS
        );

        return ingress && egress;
    }

    // --------------------------------------------------------
    // SERVICE ROUTING
    // --------------------------------------------------------

    routeService(namespace, name, servicePort) {
        const service = this.getService(namespace, name);

        const selectedPort = service.ports.find(
            p => p.port === servicePort
        );

        if (!selectedPort) {
            throw new NetworkingError("Service port not found");
        }

        const endpoints = this.getReadyEndpoints(service).filter(
            endpoint =>
                endpoint.port === selectedPort.targetPort
        );

        if (endpoints.length === 0) {
            throw new NetworkingError("No ready Service endpoints");
        }

        // Stable round-robin selection.
        const index = service._nextEndpoint || 0;
        service._nextEndpoint = (index + 1) % endpoints.length;

        const selected = endpoints[index];

        this.emit("trafficRouted", {
            service: service.id,
            endpoint: selected.ip
        });

        return selected;
    }

    // --------------------------------------------------------
    // DIAGNOSTICS
    // --------------------------------------------------------

    diagnostics() {
        const services = [...this.services.values()];

        return {
            namespaces: this.namespaces.size,
            pods: this.pods.size,
            readyPods: [...this.pods.values()].filter(
                pod => pod.ready
            ).length,
            services: services.length,
            policies: this.policies.size,
            endpointlessServices: services
                .filter(service => this.getReadyEndpoints(service).length === 0)
                .map(service => service.id)
        };
    }
}

// ============================================================
// APPLICATION SCENARIO
// ============================================================

async function main() {

    const cluster = new KubernetesCluster();

    // Event subscriptions.
    cluster.on("podAdded", pod => {
        console.log(`[EVENT] Pod added: ${pod.id}`);
    });

    cluster.on("trafficRouted", event => {
        console.log(
            `[EVENT] ${event.service} -> ${event.endpoint}`
        );
    });

    cluster.on("podReadinessChanged", event => {
        console.log(
            `[EVENT] ${event.pod} readiness=${event.ready}`
        );
    });

    // Namespaces.
    cluster.addNamespace(
        new Namespace("frontend", {
            environment: "production"
        })
    );

    cluster.addNamespace(
        new Namespace("backend", {
            environment: "production"
        })
    );

    cluster.addNamespace(
        new Namespace("database", {
            environment: "production"
        })
    );

    // Pods.
    cluster.addPod(
        new Pod({
            name: "web-1",
            namespace: "frontend",
            ip: "10.244.1.10",
            labels: { app: "web" },
            ports: [8080]
        })
    );

    cluster.addPod(
        new Pod({
            name: "api-1",
            namespace: "backend",
            ip: "10.244.2.10",
            labels: { app: "api" },
            ports: [8080]
        })
    );

    cluster.addPod(
        new Pod({
            name: "api-2",
            namespace: "backend",
            ip: "10.244.2.11",
            labels: { app: "api" },
            ports: [8080]
        })
    );

    cluster.addPod(
        new Pod({
            name: "postgres-1",
            namespace: "database",
            ip: "10.244.3.10",
            labels: { app: "postgres" },
            ports: [5432]
        })
    );

    // Services.
    cluster.addService(
        new Service({
            name: "web-service",
            namespace: "frontend",
            clusterIP: "10.96.0.10",
            selector: { app: "web" },
            ports: [
                {
                    port: 80,
                    targetPort: 8080,
                    protocol: Protocol.TCP
                }
            ]
        })
    );

    cluster.addService(
        new Service({
            name: "api-service",
            namespace: "backend",
            clusterIP: "10.96.0.20",
            selector: { app: "api" },
            ports: [
                {
                    port: 80,
                    targetPort: 8080,
                    protocol: Protocol.TCP
                }
            ]
        })
    );

    cluster.addService(
        new Service({
            name: "database-service",
            namespace: "database",
            clusterIP: "10.96.0.30",
            selector: { app: "postgres" },
            ports: [
                {
                    port: 5432,
                    targetPort: 5432,
                    protocol: Protocol.TCP
                }
            ]
        })
    );

    // NetworkPolicy: only production API Pods may access PostgreSQL.
    cluster.addNetworkPolicy(
        new NetworkPolicy({
            name: "database-ingress",
            namespace: "database",
            podSelector: { app: "postgres" },
            policyTypes: [Direction.INGRESS],
            ingressFrom: [
                {
                    namespaceSelector: {
                        environment: "production"
                    },
                    podSelector: {
                        app: "api"
                    }
                }
            ],
            ingressPorts: [
                {
                    port: 5432,
                    protocol: Protocol.TCP
                }
            ]
        })
    );

    // Ingress configuration.
    cluster.ingress.addRule({
        namespace: "frontend",
        host: "app.example.com",
        path: "/",
        serviceName: "web-service",
        servicePort: 80,
        pathType: "Prefix"
    });

    console.log("\n=== KUBERNETES NETWORKING ===");

    // DNS.
    const dns = cluster.serviceDNS(
        "api-service",
        "backend"
    );

    console.log("\nDNS:", dns);
    console.log("Resolved:", cluster.resolveDNS(dns));

    // Endpoint discovery.
    const apiService = cluster.getService(
        "backend",
        "api-service"
    );

    console.log(
        "\nEndpoints:",
        cluster.getReadyEndpoints(apiService).map(
            endpoint => endpoint.ip
        )
    );

    // Service routing.
    console.log("\nService routing:");

    for (let i = 0; i < 3; i++) {
        const endpoint = cluster.routeService(
            "backend",
            "api-service",
            80
        );

        console.log(endpoint.ip);
    }

    // Ingress.
    console.log("\nIngress:");

    const webEndpoint = cluster.ingress.route(
        "frontend",
        "app.example.com",
        "/"
    );

    console.log(webEndpoint.ip);

    // NetworkPolicy.
    const apiPod = cluster.getPod("backend", "api-1");
    const webPod = cluster.getPod("frontend", "web-1");
    const databasePod = cluster.getPod("database", "postgres-1");

    console.log("\nNetworkPolicy:");

    console.log(
        "API -> PostgreSQL:",
        cluster.canConnect(apiPod, databasePod, 5432)
    );

    console.log(
        "Web -> PostgreSQL:",
        cluster.canConnect(webPod, databasePod, 5432)
    );

    // Asynchronous endpoint reconciliation.
    console.log("\nPod health transition:");

    await cluster.updatePodReadiness(
        "backend",
        "api-1",
        false
    );

    console.log(
        "Ready endpoints:",
        cluster.getReadyEndpoints(apiService).length
    );

    await cluster.updatePodReadiness(
        "backend",
        "api-1",
        true
    );

    // Failure handling.
    console.log("\nFailure handling:");

    try {
        cluster.resolveDNS("missing.backend.svc.cluster.local");
    } catch (error) {
        console.log(error.message);
    }

    try {
        cluster.routeService("backend", "api-service", 9999);
    } catch (error) {
        console.log(error.message);
    }

    // Diagnostics.
    console.log(
        "\nDiagnostics:",
        JSON.stringify(cluster.diagnostics(), null, 2)
    );

    // Assertions.
    console.log("\nAssertions:");

    console.assert(
        cluster.canConnect(apiPod, databasePod, 5432)
    );

    console.assert(
        !cluster.canConnect(webPod, databasePod, 5432)
    );

    console.assert(
        cluster.resolveDNS(dns) === "10.96.0.20"
    );

    console.log("Networking checks completed.");
}

main().catch(error => {
    console.error("Fatal networking error:", error.message);
    process.exitCode = 1;
});
