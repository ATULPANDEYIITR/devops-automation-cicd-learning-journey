"use strict";

/*
 * Production-oriented Kubernetes deployment controller model.
 *
 * Features:
 * - Event-driven reconciliation
 * - Deployment specifications
 * - Resource admission
 * - Node scheduling
 * - Rolling deployment
 * - Health monitoring
 * - Retry handling
 * - Replica management
 * - Service endpoint discovery
 * - Deployment history
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const crypto = require("node:crypto");
const EventEmitter = require("node:events");
const assert = require("node:assert/strict");

class KubernetesError extends Error {}
class ValidationError extends KubernetesError {}
class AdmissionError extends KubernetesError {}
class SchedulingError extends KubernetesError {}
class ReconciliationError extends KubernetesError {}

const PodState = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed",
    TERMINATING: "Terminating"
});

const DeploymentState = Object.freeze({
    PENDING: "Pending",
    PROGRESSING: "Progressing",
    AVAILABLE: "Available",
    DEGRADED: "Degraded"
});

function requireString(value, field) {
    if (
        typeof value !== "string" ||
        value.trim().length === 0
    ) {
        throw new ValidationError(`${field} is required`);
    }
}

function requireInteger(value, field, minimum = 0) {
    if (!Number.isSafeInteger(value) || value < minimum) {
        throw new ValidationError(
            `${field} must be an integer >= ${minimum}`
        );
    }
}

function matchesSelector(labels, selector) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

class ResourceVector {
    constructor(cpu, memory) {
        requireInteger(cpu, "CPU", 1);
        requireInteger(memory, "Memory", 1);

        this.cpu = cpu;
        this.memory = memory;

        Object.freeze(this);
    }

    fits(available) {
        return (
            available.cpu >= this.cpu &&
            available.memory >= this.memory
        );
    }
}

class NodeResource {
    constructor(name, cpu, memory, labels = {}) {
        requireString(name, "Node name");

        this.name = name;
        this.capacity = { cpu, memory };
        this.available = { cpu, memory };
        this.labels = Object.freeze({ ...labels });
        this.pods = new Set();
        this.ready = true;

        new ResourceVector(cpu, memory);
    }

    allocate(pod) {
        if (!this.ready || !pod.resources.fits(this.available)) {
            throw new SchedulingError(
                `Node ${this.name} cannot host ${pod.name}`
            );
        }

        this.available.cpu -= pod.resources.cpu;
        this.available.memory -= pod.resources.memory;
        this.pods.add(pod.id);
    }

    release(pod) {
        if (!this.pods.delete(pod.id)) {
            return;
        }

        this.available.cpu = Math.min(
            this.capacity.cpu,
            this.available.cpu + pod.resources.cpu
        );

        this.available.memory = Math.min(
            this.capacity.memory,
            this.available.memory + pod.resources.memory
        );
    }
}

class Pod {
    constructor(spec) {
        this.id = crypto.randomUUID();
        this.name = spec.name;
        this.namespace = spec.namespace;
        this.image = spec.image;
        this.labels = Object.freeze({ ...spec.labels });
        this.resources = spec.resources;
        this.nodeName = null;
        this.state = PodState.PENDING;
        this.ready = false;
        this.restartCount = 0;
        this.createdAt = new Date();
    }
}

class DeploymentSpec {
    constructor({
        name,
        namespace,
        image,
        replicas,
        resources,
        labels = {},
        maxSurge = 1,
        maxUnavailable = 0
    }) {
        requireString(name, "Deployment name");
        requireString(namespace, "Namespace");
        requireString(image, "Container image");

        requireInteger(replicas, "Replicas", 1);
        requireInteger(maxSurge, "maxSurge");
        requireInteger(maxUnavailable, "maxUnavailable");

        if (maxSurge + maxUnavailable === 0) {
            throw new ValidationError(
                "Rolling update must permit progress"
            );
        }

        this.name = name;
        this.namespace = namespace;
        this.image = image;
        this.replicas = replicas;
        this.resources = resources;
        this.labels = Object.freeze({ ...labels });
        this.maxSurge = maxSurge;
        this.maxUnavailable = maxUnavailable;
    }
}

class NamespaceQuota {
    constructor(name, cpu, memory) {
        requireString(name, "Namespace");
        this.name = name;
        this.cpu = cpu;
        this.memory = memory;
    }

    validate(pods, request) {
        let usedCpu = 0;
        let usedMemory = 0;

        for (const pod of pods) {
            if (
                pod.state === PodState.RUNNING ||
                pod.state === PodState.PENDING
            ) {
                usedCpu += pod.resources.cpu;
                usedMemory += pod.resources.memory;
            }
        }

        if (usedCpu + request.cpu > this.cpu) {
            throw new AdmissionError("CPU quota exceeded");
        }

        if (usedMemory + request.memory > this.memory) {
            throw new AdmissionError("Memory quota exceeded");
        }
    }
}

class Scheduler {
    constructor(nodes) {
        this.nodes = nodes;
    }

    schedule(pod) {
        const candidates = [...this.nodes.values()]
            .filter(node =>
                node.ready &&
                pod.resources.fits(node.available)
            )
            .sort((a, b) => {
                const score = node =>
                    node.available.cpu / node.capacity.cpu +
                    node.available.memory / node.capacity.memory;

                return score(b) - score(a);
            });

        if (candidates.length === 0) {
            throw new SchedulingError(
                `No eligible node for ${pod.name}`
            );
        }

        candidates[0].allocate(pod);
        pod.nodeName = candidates[0].name;
        pod.state = PodState.RUNNING;
        pod.ready = true;

        return candidates[0];
    }
}

class DeploymentController extends EventEmitter {
    constructor() {
        super();

        this.nodes = new Map();
        this.namespaces = new Map();
        this.deployments = new Map();
        this.services = new Map();
        this.pods = new Map();
        this.history = new Map();

        this.scheduler = new Scheduler(this.nodes);
    }

    addNode(node) {
        if (this.nodes.has(node.name)) {
            throw new ValidationError("Duplicate node");
        }

        this.nodes.set(node.name, node);
        this.emit("node.added", { node: node.name });
    }

    addNamespace(quota) {
        if (this.namespaces.has(quota.name)) {
            throw new ValidationError("Duplicate namespace");
        }

        this.namespaces.set(quota.name, quota);
    }

    deploymentKey(namespace, name) {
        return `${namespace}/${name}`;
    }

    namespacePods(namespace) {
        return [...this.pods.values()].filter(
            pod => pod.namespace === namespace
        );
    }

    createPod(deployment, revision) {
        const quota = this.namespaces.get(deployment.namespace);

        if (!quota) {
            throw new AdmissionError("Namespace not registered");
        }

        quota.validate(
            this.namespacePods(deployment.namespace),
            deployment.resources
        );

        const pod = new Pod({
            name: `${deployment.name}-r${revision}-${crypto.randomUUID().slice(0, 8)}`,
            namespace: deployment.namespace,
            image: deployment.image,
            labels: {
                ...deployment.labels,
                app: deployment.name,
                revision: String(revision)
            },
            resources: deployment.resources
        });

        this.pods.set(pod.id, pod);

        try {
            this.scheduler.schedule(pod);
        } catch (error) {
            this.pods.delete(pod.id);
            throw error;
        }

        this.emit("pod.scheduled", {
            pod: pod.name,
            node: pod.nodeName
        });

        return pod;
    }

    releasePod(pod) {
        if (!pod) return;

        pod.state = PodState.TERMINATING;
        pod.ready = false;

        if (pod.nodeName) {
            this.nodes.get(pod.nodeName)?.release(pod);
        }

        this.pods.delete(pod.id);

        this.emit("pod.deleted", { pod: pod.name });
    }

    async deploy(spec) {
        if (!(spec instanceof DeploymentSpec)) {
            throw new ValidationError("Invalid deployment specification");
        }

        const key = this.deploymentKey(spec.namespace, spec.name);

        if (this.deployments.has(key)) {
            throw new ValidationError("Deployment already exists");
        }

        const deployment = {
            spec,
            revision: 1,
            state: DeploymentState.PROGRESSING,
            podIds: [],
            generation: 1
        };

        this.deployments.set(key, deployment);

        try {
            await this.reconcile(key);
            this.recordHistory(key);
            return this.describe(key);
        } catch (error) {
            this.deleteDeployment(key);
            throw error;
        }
    }

    async reconcile(key) {
        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new ReconciliationError("Deployment not found");
        }

        deployment.state = DeploymentState.PROGRESSING;

        const currentPods = deployment.podIds
            .map(id => this.pods.get(id))
            .filter(Boolean);

        const required = deployment.spec.replicas;

        try {
            while (currentPods.length < required) {
                const pod = this.createPod(
                    deployment.spec,
                    deployment.revision
                );

                deployment.podIds.push(pod.id);
                currentPods.push(pod);

                await Promise.resolve();
            }

            while (currentPods.length > required) {
                const pod = currentPods.pop();
                this.releasePod(pod);
                deployment.podIds = deployment.podIds.filter(
                    id => id !== pod.id
                );
            }

            deployment.state = currentPods.every(p => p.ready)
                ? DeploymentState.AVAILABLE
                : DeploymentState.DEGRADED;

            this.emit("deployment.reconciled", {
                deployment: key,
                state: deployment.state,
                replicas: currentPods.length
            });

            return deployment.state;
        } catch (error) {
            deployment.state = DeploymentState.DEGRADED;
            throw error;
        }
    }

    async scale(key, replicas) {
        requireInteger(replicas, "Replicas", 1);

        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new ReconciliationError("Deployment not found");
        }

        const previous = deployment.spec.replicas;

        deployment.spec = new DeploymentSpec({
            ...deployment.spec,
            replicas
        });

        try {
            await this.reconcile(key);
            this.recordHistory(key);
        } catch (error) {
            deployment.spec = new DeploymentSpec({
                ...deployment.spec,
                replicas: previous
            });

            await this.reconcile(key);
            throw error;
        }
    }

    async rollingUpdate(key, newImage) {
        requireString(newImage, "New image");

        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new ReconciliationError("Deployment not found");
        }

        const previousSpec = deployment.spec;
        const previousRevision = deployment.revision;
        const previousIds = [...deployment.podIds];

        const newSpec = new DeploymentSpec({
            ...previousSpec,
            image: newImage
        });

        const replacementPods = [];

        deployment.state = DeploymentState.PROGRESSING;

        try {
            // New pods are created before old pods are removed.
            // The admission quota must account for temporary surge.
            for (let i = 0; i < newSpec.replicas; i++) {
                const pod = this.createPod(
                    newSpec,
                    previousRevision + 1
                );

                replacementPods.push(pod);
                await Promise.resolve();
            }

            if (!replacementPods.every(p => p.ready)) {
                throw new ReconciliationError(
                    "Replacement pods failed readiness"
                );
            }

            for (const id of previousIds) {
                this.releasePod(this.pods.get(id));
            }

            deployment.spec = newSpec;
            deployment.revision++;
            deployment.podIds = replacementPods.map(p => p.id);
            deployment.state = DeploymentState.AVAILABLE;
            deployment.generation++;

            this.recordHistory(key);

            this.emit("deployment.updated", {
                deployment: key,
                image: newImage,
                revision: deployment.revision
            });
        } catch (error) {
            for (const pod of replacementPods) {
                this.releasePod(pod);
            }

            deployment.spec = previousSpec;
            deployment.revision = previousRevision;
            deployment.podIds = previousIds;
            deployment.state = DeploymentState.AVAILABLE;

            throw error;
        }
    }

    recordHistory(key) {
        const deployment = this.deployments.get(key);

        if (!this.history.has(key)) {
            this.history.set(key, []);
        }

        this.history.get(key).push({
            revision: deployment.revision,
            image: deployment.spec.image,
            replicas: deployment.spec.replicas,
            timestamp: new Date().toISOString()
        });
    }

    async rollback(key) {
        const revisions = this.history.get(key) || [];

        if (revisions.length < 2) {
            throw new ReconciliationError(
                "No previous deployment revision"
            );
        }

        await this.rollingUpdate(
            key,
            revisions[revisions.length - 2].image
        );
    }

    createService({ name, namespace, selector, port, targetPort }) {
        requireString(name, "Service name");
        requireInteger(port, "Service port", 1);
        requireInteger(targetPort, "Target port", 1);

        if (port > 65535 || targetPort > 65535) {
            throw new ValidationError("Invalid port range");
        }

        if (!this.namespaces.has(namespace)) {
            throw new ValidationError("Unknown namespace");
        }

        const key = this.deploymentKey(namespace, name);

        if (this.services.has(key)) {
            throw new ValidationError("Duplicate service");
        }

        this.services.set(key, {
            name,
            namespace,
            selector: Object.freeze({ ...selector }),
            port,
            targetPort
        });
    }

    endpoints(key) {
        const service = this.services.get(key);

        if (!service) {
            throw new ValidationError("Service not found");
        }

        return [...this.pods.values()]
            .filter(pod =>
                pod.namespace === service.namespace &&
                pod.state === PodState.RUNNING &&
                pod.ready &&
                matchesSelector(pod.labels, service.selector)
            )
            .map(pod => ({
                pod: pod.name,
                node: pod.nodeName,
                port: service.targetPort
            }));
    }

    nodeFailure(nodeName) {
        const node = this.nodes.get(nodeName);

        if (!node) {
            throw new ValidationError("Unknown node");
        }

        node.ready = false;

        const affected = [...node.pods]
            .map(id => this.pods.get(id))
            .filter(Boolean);

        for (const pod of affected) {
            pod.state = PodState.FAILED;
            pod.ready = false;

            node.release(pod);
            this.pods.delete(pod.id);

            const key = this.deploymentKey(
                pod.namespace,
                pod.labels.app
            );

            const deployment = this.deployments.get(key);

            if (!deployment) continue;

            deployment.podIds = deployment.podIds.filter(
                id => id !== pod.id
            );

            try {
                const replacement = this.createPod(
                    deployment.spec,
                    deployment.revision
                );

                deployment.podIds.push(replacement.id);
                deployment.state = DeploymentState.AVAILABLE;
            } catch {
                deployment.state = DeploymentState.DEGRADED;
            }
        }

        this.emit("node.failed", { node: nodeName });
    }

    deleteDeployment(key) {
        const deployment = this.deployments.get(key);

        if (!deployment) return;

        for (const id of deployment.podIds) {
            this.releasePod(this.pods.get(id));
        }

        this.deployments.delete(key);
        this.history.delete(key);
    }

    describe(key) {
        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new ReconciliationError("Deployment not found");
        }

        const pods = deployment.podIds
            .map(id => this.pods.get(id))
            .filter(Boolean);

        return {
            name: deployment.spec.name,
            namespace: deployment.spec.namespace,
            image: deployment.spec.image,
            desiredReplicas: deployment.spec.replicas,
            readyReplicas: pods.filter(p => p.ready).length,
            revision: deployment.revision,
            state: deployment.state,
            pods: pods.map(p => ({
                name: p.name,
                node: p.nodeName,
                state: p.state
            }))
        };
    }

    report() {
        return {
            nodes: [...this.nodes.values()].map(node => ({
                name: node.name,
                ready: node.ready,
                available: node.available,
                allocatedPods: node.pods.size
            })),
            deployments: [...this.deployments.keys()].map(
                key => this.describe(key)
            )
        };
    }
}

async function main() {
    const controller = new DeploymentController();

    controller.on("deployment.updated", event => {
        console.log("Deployment event:", event);
    });

    controller.on("pod.scheduled", event => {
        console.log("Pod scheduled:", event);
    });

    controller.addNode(new NodeResource("worker-01", 4000, 8192));
    controller.addNode(new NodeResource("worker-02", 4000, 8192));
    controller.addNode(new NodeResource("worker-03", 8000, 16384));

    controller.addNamespace(
        new NamespaceQuota("production", 12000, 30000)
    );

    const resources = new ResourceVector(500, 512);

    const spec = new DeploymentSpec({
        name: "order-api",
        namespace: "production",
        image: "registry.example.com/order-api:1.0.0",
        replicas: 3,
        resources,
        labels: { tier: "backend" },
        maxSurge: 1,
        maxUnavailable: 0
    });

    await controller.deploy(spec);

    controller.createService({
        name: "order-service",
        namespace: "production",
        selector: { app: "order-api" },
        port: 80,
        targetPort: 8080
    });

    assert.equal(
        controller.endpoints("production/order-service").length,
        3
    );

    await controller.scale("production/order-api", 4);

    await controller.rollingUpdate(
        "production/order-api",
        "registry.example.com/order-api:2.0.0"
    );

    console.log("\nCLUSTER REPORT");
    console.log(JSON.stringify(controller.report(), null, 2));

    console.log("\nSERVICE ENDPOINTS");
    console.log(
        JSON.stringify(
            controller.endpoints("production/order-service"),
            null,
            2
        )
    );

    controller.nodeFailure("worker-01");

    console.log("\nAFTER NODE FAILURE");
    console.log(JSON.stringify(controller.report(), null, 2));
}

main().catch(error => {
    console.error("Orchestration failed:", error.message);
    process.exitCode = 1;
});
