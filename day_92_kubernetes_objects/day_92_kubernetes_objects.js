"use strict";

/*
 * Kubernetes Objects: Pods, ReplicaSets, Deployments, and Services.
 * Runtime: Node.js 18+
 *
 * Event-driven control-plane simulation with asynchronous reconciliation,
 * selector-based endpoint discovery, scaling, and image rollouts.
 */

const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");

class KubernetesError extends Error {}
class ValidationError extends KubernetesError {}
class NotFoundError extends KubernetesError {}
class ConflictError extends KubernetesError {}

const PodPhase = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed",
    SUCCEEDED: "Succeeded"
});

const ServiceType = Object.freeze({
    CLUSTER_IP: "ClusterIP",
    NODE_PORT: "NodePort",
    LOAD_BALANCER: "LoadBalancer"
});

function validateName(name) {
    if (
        typeof name !== "string" ||
        name.length > 63 ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(name)
    ) {
        throw new ValidationError(`Invalid Kubernetes name: ${name}`);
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
        if (
            !key ||
            typeof value !== "string" ||
            key.length > 253 ||
            value.length > 63
        ) {
            throw new ValidationError("Invalid label");
        }
    }
}

function matchesSelector(labels, selector) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

function validateContainer(container) {
    validateName(container.name);

    if (
        typeof container.image !== "string" ||
        !container.image.includes(":")
    ) {
        throw new ValidationError("Image must include a tag");
    }

    if (
        !Number.isInteger(container.port) ||
        container.port < 1 ||
        container.port > 65535
    ) {
        throw new ValidationError("Invalid container port");
    }
}

class Pod {
    constructor({ name, labels, containers, ownerReplicaSet = null }) {
        validateName(name);
        validateLabels(labels);

        if (!Array.isArray(containers) || containers.length === 0) {
            throw new ValidationError("Pod requires containers");
        }

        const containerNames = new Set();

        for (const container of containers) {
            validateContainer(container);

            if (containerNames.has(container.name)) {
                throw new ValidationError("Duplicate container name");
            }

            containerNames.add(container.name);
        }

        this.name = name;
        this.uid = crypto.randomUUID();
        this.labels = Object.freeze({ ...labels });
        this.containers = containers.map(c => Object.freeze({ ...c }));
        this.ownerReplicaSet = ownerReplicaSet;
        this.phase = PodPhase.PENDING;
        this.ready = false;
        this.ip = null;
        this.restartCount = 0;
        this.createdAt = new Date();
    }

    start(ip) {
        if (
            this.phase === PodPhase.FAILED ||
            this.phase === PodPhase.SUCCEEDED
        ) {
            throw new ConflictError("Terminal Pod cannot be restarted in place");
        }

        this.ip = ip;
        this.phase = PodPhase.RUNNING;
        this.ready = true;
    }

    fail() {
        this.phase = PodPhase.FAILED;
        this.ready = false;
    }

    restart() {
        this.restartCount++;
        this.phase = PodPhase.RUNNING;
        this.ready = true;
    }
}

class ReplicaSet {
    constructor({
        name,
        selector,
        template,
        desiredReplicas,
        generation
    }) {
        validateName(name);
        validateLabels(selector);
        validateLabels(template.labels);

        if (Object.keys(selector).length === 0) {
            throw new ValidationError("ReplicaSet selector cannot be empty");
        }

        if (!matchesSelector(template.labels, selector)) {
            throw new ValidationError("Template does not match selector");
        }

        if (!Number.isInteger(desiredReplicas) || desiredReplicas < 0) {
            throw new ValidationError("Invalid replica count");
        }

        template.containers.forEach(validateContainer);

        this.name = name;
        this.selector = Object.freeze({ ...selector });
        this.template = structuredClone(template);
        this.desiredReplicas = desiredReplicas;
        this.generation = generation;
        this.pods = new Map();
    }

    get readyReplicas() {
        return [...this.pods.values()].filter(
            pod => pod.ready && pod.phase === PodPhase.RUNNING
        ).length;
    }
}

class Deployment {
    constructor({
        name,
        selector,
        template,
        replicas,
        maxSurge = 1,
        maxUnavailable = 0
    }) {
        validateName(name);
        validateLabels(selector);
        validateLabels(template.labels);

        if (Object.keys(selector).length === 0) {
            throw new ValidationError("Deployment selector cannot be empty");
        }

        if (!matchesSelector(template.labels, selector)) {
            throw new ValidationError("Template labels do not match selector");
        }

        if (!Number.isInteger(replicas) || replicas < 0) {
            throw new ValidationError("Invalid replica count");
        }

        if (
            !Number.isInteger(maxSurge) ||
            !Number.isInteger(maxUnavailable) ||
            maxSurge < 0 ||
            maxUnavailable < 0
        ) {
            throw new ValidationError("Invalid rolling update configuration");
        }

        template.containers.forEach(validateContainer);

        this.name = name;
        this.selector = Object.freeze({ ...selector });
        this.template = structuredClone(template);
        this.replicas = replicas;
        this.maxSurge = maxSurge;
        this.maxUnavailable = maxUnavailable;
        this.generation = 1;
        this.replicaSets = new Map();
    }
}

class Service {
    constructor({
        name,
        selector,
        port,
        targetPort,
        type = ServiceType.CLUSTER_IP
    }) {
        validateName(name);
        validateLabels(selector);

        if (Object.keys(selector).length === 0) {
            throw new ValidationError("Service selector cannot be empty");
        }

        for (const value of [port, targetPort]) {
            if (!Number.isInteger(value) || value < 1 || value > 65535) {
                throw new ValidationError("Invalid Service port");
            }
        }

        if (!Object.values(ServiceType).includes(type)) {
            throw new ValidationError("Unsupported Service type");
        }

        this.name = name;
        this.selector = Object.freeze({ ...selector });
        this.port = port;
        this.targetPort = targetPort;
        this.type = type;
        this.clusterIP = null;
    }
}

class KubernetesCluster extends EventEmitter {
    constructor(namespace = "default") {
        super();

        validateName(namespace);

        this.namespace = namespace;
        this.deployments = new Map();
        this.replicaSets = new Map();
        this.pods = new Map();
        this.services = new Map();

        this.ipCounter = 10;
        this.serviceCounter = 10;
        this.reconciliationQueue = new Map();
        this.pending = new Set();
    }

    allocatePodIP() {
        if (this.ipCounter > 250) {
            throw new KubernetesError("Pod IP pool exhausted");
        }

        return `10.244.0.${this.ipCounter++}`;
    }

    createPod(pod) {
        if (this.pods.has(pod.name)) {
            throw new ConflictError(`Pod already exists: ${pod.name}`);
        }

        pod.start(this.allocatePodIP());
        this.pods.set(pod.name, pod);

        this.emit("pod.created", {
            name: pod.name,
            ip: pod.ip
        });

        return pod;
    }

    deletePod(name) {
        const pod = this.pods.get(name);

        if (!pod) {
            throw new NotFoundError(`Pod not found: ${name}`);
        }

        pod.ready = false;
        pod.phase = PodPhase.FAILED;

        this.pods.delete(name);

        for (const rs of this.replicaSets.values()) {
            rs.pods.delete(name);
        }

        this.emit("pod.deleted", { name });
    }

    createReplicaSet(deployment, template, replicas, generation) {
        const name = `${deployment.name}-rs-${generation}`;

        if (this.replicaSets.has(name)) {
            return this.replicaSets.get(name);
        }

        const rs = new ReplicaSet({
            name,
            selector: deployment.selector,
            template,
            desiredReplicas: replicas,
            generation
        });

        this.replicaSets.set(name, rs);
        deployment.replicaSets.set(name, rs);

        this.emit("replicaset.created", {
            name,
            generation,
            desiredReplicas: replicas
        });

        return rs;
    }

    createDeployment(deployment) {
        if (this.deployments.has(deployment.name)) {
            throw new ConflictError("Deployment already exists");
        }

        this.deployments.set(deployment.name, deployment);

        this.createReplicaSet(
            deployment,
            deployment.template,
            deployment.replicas,
            deployment.generation
        );

        this.emit("deployment.created", { name: deployment.name });

        return this.reconcile(deployment.name);
    }

    async reconcile(name) {
        if (this.pending.has(name)) {
            return this.reconciliationQueue.get(name);
        }

        const deployment = this.deployments.get(name);

        if (!deployment) {
            throw new NotFoundError("Deployment not found");
        }

        const task = (async () => {
            for (const rs of deployment.replicaSets.values()) {
                const owned = [...rs.pods.values()].filter(
                    pod => this.pods.has(pod.name)
                );

                let actual = owned.length;

                while (actual < rs.desiredReplicas) {
                    const podName =
                        `${rs.name}-pod-${crypto.randomUUID().slice(0, 8)}`;

                    const pod = new Pod({
                        name: podName,
                        labels: rs.template.labels,
                        containers: rs.template.containers,
                        ownerReplicaSet: rs.name
                    });

                    this.createPod(pod);
                    rs.pods.set(pod.name, pod);
                    actual++;
                }

                while (actual > rs.desiredReplicas) {
                    const candidates = [...rs.pods.values()]
                        .filter(pod => this.pods.has(pod.name))
                        .sort((a, b) => {
                            return Number(a.ready) - Number(b.ready);
                        });

                    const victim = candidates[0];

                    if (!victim) {
                        break;
                    }

                    this.deletePod(victim.name);
                    actual--;
                }
            }

            this.emit("deployment.reconciled", {
                name,
                generation: deployment.generation
            });

            return this.status(name);
        })();

        this.pending.add(name);
        this.reconciliationQueue.set(name, task);

        try {
            return await task;
        } finally {
            this.pending.delete(name);
            this.reconciliationQueue.delete(name);
        }
    }

    async scale(name, replicas) {
        if (!Number.isInteger(replicas) || replicas < 0) {
            throw new ValidationError("Invalid replica count");
        }

        const deployment = this.deployments.get(name);

        if (!deployment) {
            throw new NotFoundError("Deployment not found");
        }

        deployment.replicas = replicas;
        deployment.generation++;

        const active = [...deployment.replicaSets.values()]
            .sort((a, b) => b.generation - a.generation)[0];

        active.desiredReplicas = replicas;

        this.emit("deployment.scaled", { name, replicas });

        return this.reconcile(name);
    }

    async updateImage(name, containerName, image) {
        const deployment = this.deployments.get(name);

        if (!deployment) {
            throw new NotFoundError("Deployment not found");
        }

        const template = structuredClone(deployment.template);
        const container = template.containers.find(
            item => item.name === containerName
        );

        if (!container) {
            throw new NotFoundError("Container not found");
        }

        container.image = image;
        validateContainer(container);

        for (const rs of deployment.replicaSets.values()) {
            rs.desiredReplicas = 0;
        }

        deployment.template = template;
        deployment.generation++;

        const rs = this.createReplicaSet(
            deployment,
            template,
            deployment.replicas,
            deployment.generation
        );

        rs.desiredReplicas = deployment.replicas;

        this.emit("deployment.imageUpdated", {
            name,
            image,
            generation: deployment.generation
        });

        return this.reconcile(name);
    }

    createService(service) {
        if (this.services.has(service.name)) {
            throw new ConflictError("Service already exists");
        }

        service.clusterIP = `10.96.0.${this.serviceCounter++}`;
        this.services.set(service.name, service);

        this.emit("service.created", {
            name: service.name,
            clusterIP: service.clusterIP
        });
    }

    endpoints(name) {
        const service = this.services.get(name);

        if (!service) {
            throw new NotFoundError("Service not found");
        }

        return [...this.pods.values()]
            .filter(pod => {
                return (
                    pod.ready &&
                    pod.phase === PodPhase.RUNNING &&
                    matchesSelector(pod.labels, service.selector)
                );
            })
            .map(pod => ({
                pod: pod.name,
                ip: pod.ip,
                port: service.targetPort
            }));
    }

    status(name) {
        const deployment = this.deployments.get(name);

        if (!deployment) {
            throw new NotFoundError("Deployment not found");
        }

        const pods = [...deployment.replicaSets.values()]
            .flatMap(rs => [...rs.pods.values()])
            .filter(pod => this.pods.has(pod.name));

        const ready = pods.filter(pod => pod.ready).length;

        return {
            name,
            namespace: this.namespace,
            generation: deployment.generation,
            desired: deployment.replicas,
            actual: pods.length,
            ready,
            available: ready === deployment.replicas,
            replicaSets: [...deployment.replicaSets.values()].map(rs => ({
                name: rs.name,
                desired: rs.desiredReplicas,
                ready: rs.readyReplicas
            }))
        };
    }
}

async function main() {
    const cluster = new KubernetesCluster("production");

    cluster.on("pod.created", event => {
        console.log("EVENT Pod created:", event);
    });

    cluster.on("deployment.reconciled", event => {
        console.log("EVENT Deployment reconciled:", event);
    });

    const deployment = new Deployment({
        name: "web-app",
        selector: { app: "web" },
        template: {
            labels: {
                app: "web",
                tier: "frontend"
            },
            containers: [{
                name: "web",
                image: "nginx:1.27",
                port: 8080
            }]
        },
        replicas: 3,
        maxSurge: 1,
        maxUnavailable: 0
    });

    await cluster.createDeployment(deployment);

    const service = new Service({
        name: "web-service",
        selector: { app: "web" },
        port: 80,
        targetPort: 8080
    });

    cluster.createService(service);

    console.log("\nINITIAL STATE");
    console.log(JSON.stringify(cluster.status("web-app"), null, 2));

    console.log("\nSERVICE ENDPOINTS");
    console.log(cluster.endpoints("web-service"));

    console.log("\nSCALING");
    await cluster.scale("web-app", 4);
    console.log(cluster.status("web-app"));

    console.log("\nIMAGE UPDATE");
    await cluster.updateImage("web-app", "web", "nginx:1.28");
    console.log(cluster.status("web-app"));

    console.log("\nFAILURE SIMULATION");

    const failedPod = [...cluster.pods.values()][0];
    failedPod.fail();

    console.log("Endpoints after failure:");
    console.log(cluster.endpoints("web-service"));

    await cluster.reconcile("web-app");

    console.log("\nRECOVERED STATE");
    console.log(cluster.status("web-app"));

    console.log("\nFINAL ENDPOINTS");
    console.log(cluster.endpoints("web-service"));
}

main().catch(error => {
    console.error("Cluster operation failed:", error.message);
    process.exitCode = 1;
});
