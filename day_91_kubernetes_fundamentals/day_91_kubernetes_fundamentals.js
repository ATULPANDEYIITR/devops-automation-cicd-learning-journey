"use strict";

/**
 * Kubernetes Fundamentals
 *
 * Event-driven cluster control-plane and workload model.
 *
 * Features:
 * - Control-plane health
 * - Nodes and resource accounting
 * - Pod scheduling
 * - Deployments and ReplicaSets
 * - Services and endpoint discovery
 * - Asynchronous reconciliation
 * - Event subscriptions
 * - Rolling updates
 * - Resource policies
 * - Node failures and recovery
 *
 * Runtime: Node.js 18+
 */

const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");
const fs = require("node:fs/promises");


class KubernetesError extends Error {}
class ValidationError extends KubernetesError {}
class SchedulingError extends KubernetesError {}
class NotFoundError extends KubernetesError {}
class ResourceError extends KubernetesError {}


const NodeState = Object.freeze({
    READY: "Ready",
    NOT_READY: "NotReady",
    CORDONED: "SchedulingDisabled"
});

const PodState = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed",
    SUCCEEDED: "Succeeded",
    TERMINATING: "Terminating"
});

const ControlState = Object.freeze({
    HEALTHY: "Healthy",
    UNHEALTHY: "Unhealthy"
});


function requireInteger(value, name, minimum = 1) {
    if (!Number.isSafeInteger(value) || value < minimum) {
        throw new ValidationError(
            `${name} must be an integer >= ${minimum}`
        );
    }
}


function requireText(value, name) {
    if (typeof value !== "string" || value.trim().length === 0) {
        throw new ValidationError(`${name} cannot be empty`);
    }
}


function createResource(cpu, memory) {
    requireInteger(cpu, "CPU millicores");
    requireInteger(memory, "Memory MB");

    return Object.freeze({
        cpu,
        memory
    });
}


function matchesLabels(actual, selector) {
    return Object.entries(selector).every(
        ([key, value]) => actual[key] === value
    );
}


// ---------------------------------------------------------
// CONTROL PLANE
// ---------------------------------------------------------

class ControlPlane {
    constructor() {
        this.components = new Map([
            ["kube-apiserver", ControlState.HEALTHY],
            ["etcd", ControlState.HEALTHY],
            ["kube-scheduler", ControlState.HEALTHY],
            ["kube-controller-manager", ControlState.HEALTHY]
        ]);
    }

    get healthy() {
        return [...this.components.values()].every(
            state => state === ControlState.HEALTHY
        );
    }

    setComponent(name, state) {
        if (!this.components.has(name)) {
            throw new NotFoundError(`Unknown component: ${name}`);
        }

        if (!Object.values(ControlState).includes(state)) {
            throw new ValidationError("Invalid component state");
        }

        this.components.set(name, state);
    }

    assertHealthy() {
        if (!this.healthy) {
            throw new KubernetesError(
                "Control plane unavailable"
            );
        }
    }
}


// ---------------------------------------------------------
// NODE
// ---------------------------------------------------------

class WorkerNode {
    constructor({ name, cpu, memory }) {
        requireText(name, "Node name");
        requireInteger(cpu, "Node CPU capacity");
        requireInteger(memory, "Node memory capacity");

        this.name = name;
        this.capacity = createResource(cpu, memory);
        this.status = NodeState.READY;
        this.pods = new Map();
    }

    get allocated() {
        let cpu = 0;
        let memory = 0;

        for (const pod of this.pods.values()) {
            if (
                pod.status === PodState.RUNNING ||
                pod.status === PodState.PENDING
            ) {
                cpu += pod.resources.cpu;
                memory += pod.resources.memory;
            }
        }

        return { cpu, memory };
    }

    canFit(resources) {
        const allocated = this.allocated;

        return (
            this.status === NodeState.READY &&
            allocated.cpu + resources.cpu <= this.capacity.cpu &&
            allocated.memory + resources.memory <= this.capacity.memory
        );
    }

    attach(pod) {
        if (!this.canFit(pod.resources)) {
            throw new ResourceError(
                `Node ${this.name} cannot accommodate pod`
            );
        }

        this.pods.set(pod.uid, pod);
    }

    detach(podId) {
        this.pods.delete(podId);
    }
}


// ---------------------------------------------------------
// POD
// ---------------------------------------------------------

class Pod {
    constructor({
        name,
        namespace,
        image,
        resources,
        labels = {}
    }) {
        requireText(name, "Pod name");
        requireText(namespace, "Namespace");
        requireText(image, "Container image");

        this.uid = crypto.randomUUID();
        this.name = name;
        this.namespace = namespace;
        this.image = image;
        this.resources = resources;
        this.labels = Object.freeze({ ...labels });
        this.status = PodState.PENDING;
        this.nodeName = null;
        this.restartCount = 0;
        this.ready = false;
        this.createdAt = new Date();
    }

    start() {
        if (this.status !== PodState.PENDING) {
            throw new KubernetesError(
                "Pod cannot transition to Running"
            );
        }

        this.status = PodState.RUNNING;
        this.ready = true;
    }

    fail() {
        this.status = PodState.FAILED;
        this.ready = false;
    }

    restart() {
        if (this.status !== PodState.FAILED) {
            throw new KubernetesError("Pod is not failed");
        }

        this.restartCount++;
        this.status = PodState.PENDING;
        this.ready = false;
    }
}


// ---------------------------------------------------------
// DEPLOYMENT
// ---------------------------------------------------------

class Deployment {
    constructor({
        name,
        namespace,
        image,
        replicas,
        resources,
        labels
    }) {
        requireText(name, "Deployment name");
        requireText(namespace, "Namespace");
        requireText(image, "Image");
        requireInteger(replicas, "Replicas", 0);

        this.name = name;
        this.namespace = namespace;
        this.image = image;
        this.desiredReplicas = replicas;
        this.resources = resources;
        this.labels = Object.freeze({ ...labels });
        this.pods = new Set();
        this.generation = 1;
        this.phase = "Active";
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}


// ---------------------------------------------------------
// SCHEDULER
// ---------------------------------------------------------

class Scheduler {
    schedule(pod, nodes) {
        const candidates = [...nodes.values()]
            .filter(node => node.canFit(pod.resources))
            .sort((a, b) => {
                const x = a.allocated;
                const y = b.allocated;

                const remainingA =
                    a.capacity.cpu - x.cpu - pod.resources.cpu;

                const remainingB =
                    b.capacity.cpu - y.cpu - pod.resources.cpu;

                return remainingA - remainingB;
            });

        if (candidates.length === 0) {
            throw new SchedulingError(
                `No eligible node for ${pod.name}`
            );
        }

        const selected = candidates[0];

        selected.attach(pod);
        pod.nodeName = selected.name;
        pod.start();

        return selected.name;
    }
}


// ---------------------------------------------------------
// SERVICE
// ---------------------------------------------------------

class ClusterService {
    constructor({
        name,
        namespace,
        selector,
        port,
        targetPort
    }) {
        requireText(name, "Service name");
        requireText(namespace, "Service namespace");
        requireInteger(port, "Service port");
        requireInteger(targetPort, "Target port");

        if (port > 65535 || targetPort > 65535) {
            throw new ValidationError("Port exceeds TCP range");
        }

        if (Object.keys(selector).length === 0) {
            throw new ValidationError(
                "Service selector cannot be empty"
            );
        }

        this.name = name;
        this.namespace = namespace;
        this.selector = Object.freeze({ ...selector });
        this.port = port;
        this.targetPort = targetPort;
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}


// ---------------------------------------------------------
// EVENT-DRIVEN CLUSTER
// ---------------------------------------------------------

class KubernetesCluster extends EventEmitter {
    constructor(name) {
        super();

        requireText(name, "Cluster name");

        this.name = name;
        this.controlPlane = new ControlPlane();
        this.nodes = new Map();
        this.pods = new Map();
        this.deployments = new Map();
        this.services = new Map();
        this.scheduler = new Scheduler();
        this.events = [];
    }

    publish(type, details) {
        const event = Object.freeze({
            id: crypto.randomUUID(),
            type,
            details,
            timestamp: new Date().toISOString()
        });

        this.events.push(event);
        this.emit(type, event);
        this.emit("clusterEvent", event);
    }

    addNode(node) {
        this.controlPlane.assertHealthy();

        if (this.nodes.has(node.name)) {
            throw new ValidationError("Duplicate node");
        }

        this.nodes.set(node.name, node);
        this.publish("NodeAdded", { name: node.name });
    }

    createPod(pod) {
        this.controlPlane.assertHealthy();

        if (this.pods.has(pod.uid)) {
            throw new ValidationError("Duplicate pod UID");
        }

        // Failed scheduling does not leave a registered pod.
        const nodeName = this.scheduler.schedule(pod, this.nodes);

        this.pods.set(pod.uid, pod);

        this.publish("PodScheduled", {
            pod: pod.name,
            node: nodeName
        });

        return pod;
    }

    buildPod(deployment, suffix, image = deployment.image) {
        return new Pod({
            name: `${deployment.name}-${suffix}`,
            namespace: deployment.namespace,
            image,
            resources: deployment.resources,
            labels: deployment.labels
        });
    }

    async reconcile(deployment) {
        this.controlPlane.assertHealthy();

        const active = [...deployment.pods]
            .map(id => this.pods.get(id))
            .filter(pod => pod && pod.status === PodState.RUNNING);

        const difference = deployment.desiredReplicas - active.length;

        if (difference > 0) {
            for (let index = 0; index < difference; index++) {
                const pod = this.buildPod(
                    deployment,
                    `replica-${deployment.pods.size + 1}`
                );

                this.createPod(pod);
                deployment.pods.add(pod.uid);

                // Yield to the event loop between reconciliations.
                await new Promise(resolve => setImmediate(resolve));
            }
        } else if (difference < 0) {
            const excess = active.slice(
                deployment.desiredReplicas
            );

            for (const pod of excess) {
                this.deletePod(pod.uid);
                deployment.pods.delete(pod.uid);

                await new Promise(resolve => setImmediate(resolve));
            }
        }

        this.publish("DeploymentReconciled", {
            deployment: deployment.key,
            desired: deployment.desiredReplicas
        });

        return active.length + Math.max(difference, 0) -
            Math.max(-difference, 0);
    }

    async createDeployment(deployment) {
        this.controlPlane.assertHealthy();

        if (this.deployments.has(deployment.key)) {
            throw new ValidationError("Deployment already exists");
        }

        this.deployments.set(deployment.key, deployment);

        try {
            await this.reconcile(deployment);
        } catch (error) {
            for (const uid of deployment.pods) {
                this.deletePod(uid);
            }

            this.deployments.delete(deployment.key);
            throw error;
        }

        this.publish("DeploymentCreated", {
            name: deployment.key
        });
    }

    async scaleDeployment(key, replicas) {
        requireInteger(replicas, "Replica count", 0);

        this.controlPlane.assertHealthy();

        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new NotFoundError(key);
        }

        deployment.desiredReplicas = replicas;

        await this.reconcile(deployment);
    }

    deletePod(uid) {
        const pod = this.pods.get(uid);

        if (!pod) {
            return;
        }

        if (pod.nodeName) {
            this.nodes.get(pod.nodeName)?.detach(uid);
        }

        pod.status = PodState.TERMINATING;
        pod.ready = false;

        this.pods.delete(uid);

        this.publish("PodDeleted", {
            pod: pod.name
        });
    }

    addService(service) {
        this.controlPlane.assertHealthy();

        if (this.services.has(service.key)) {
            throw new ValidationError("Duplicate service");
        }

        this.services.set(service.key, service);
    }

    getEndpoints(key) {
        const service = this.services.get(key);

        if (!service) {
            throw new NotFoundError(key);
        }

        return [...this.pods.values()]
            .filter(pod =>
                pod.namespace === service.namespace &&
                pod.status === PodState.RUNNING &&
                pod.ready &&
                matchesLabels(pod.labels, service.selector)
            )
            .map(pod => ({
                pod: pod.name,
                node: pod.nodeName,
                port: service.targetPort
            }));
    }

    async rollingUpdate(key, newImage) {
        requireText(newImage, "New image");

        this.controlPlane.assertHealthy();

        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new NotFoundError(key);
        }

        const oldImage = deployment.image;
        const oldIds = [...deployment.pods];

        const replacements = [];
        deployment.phase = "Updating";

        try {
            // Create replacement replicas before removing old ones.
            for (let i = 0; i < deployment.desiredReplicas; i++) {
                const pod = this.buildPod(
                    deployment,
                    `replacement-${deployment.generation}-${i}`,
                    newImage
                );

                this.createPod(pod);
                replacements.push(pod.uid);

                await new Promise(resolve => setImmediate(resolve));
            }
        } catch (error) {
            for (const uid of replacements) {
                this.deletePod(uid);
            }

            deployment.phase = "Degraded";
            throw error;
        }

        deployment.image = newImage;
        deployment.generation++;
        deployment.pods = new Set(replacements);
        deployment.phase = "Active";

        for (const uid of oldIds) {
            this.deletePod(uid);
        }

        this.publish("RollingUpdateCompleted", {
            deployment: key,
            previousImage: oldImage,
            newImage
        });
    }

    async failNode(nodeName) {
        this.controlPlane.assertHealthy();

        const node = this.nodes.get(nodeName);

        if (!node) {
            throw new NotFoundError(nodeName);
        }

        node.status = NodeState.NOT_READY;

        const affected = [...node.pods.values()];

        node.pods.clear();

        for (const pod of affected) {
            pod.fail();

            this.publish("PodFailed", {
                pod: pod.name,
                node: nodeName
            });
        }

        this.publish("NodeNotReady", {
            node: nodeName,
            affectedPods: affected.length
        });

        return affected;
    }

    recoverNode(nodeName) {
        const node = this.nodes.get(nodeName);

        if (!node) {
            throw new NotFoundError(nodeName);
        }

        node.status = NodeState.READY;

        this.publish("NodeReady", { node: nodeName });
    }

    async recoverPod(uid) {
        this.controlPlane.assertHealthy();

        const pod = this.pods.get(uid);

        if (!pod) {
            throw new NotFoundError(uid);
        }

        pod.restart();
        this.scheduler.schedule(pod, this.nodes);

        this.publish("PodRecovered", {
            pod: pod.name,
            node: pod.nodeName
        });
    }

    validate() {
        const errors = [];

        for (const node of this.nodes.values()) {
            const allocated = node.allocated;

            if (allocated.cpu > node.capacity.cpu) {
                errors.push(`CPU exceeded on ${node.name}`);
            }

            if (allocated.memory > node.capacity.memory) {
                errors.push(`Memory exceeded on ${node.name}`);
            }

            for (const pod of node.pods.values()) {
                if (!this.pods.has(pod.uid)) {
                    errors.push(
                        `Unregistered pod on ${node.name}`
                    );
                }

                if (pod.nodeName !== node.name) {
                    errors.push(
                        `Pod-node reference mismatch: ${pod.name}`
                    );
                }
            }
        }

        for (const pod of this.pods.values()) {
            if (
                pod.status === PodState.RUNNING &&
                !this.nodes.get(pod.nodeName)?.pods.has(pod.uid)
            ) {
                errors.push(
                    `Running pod lacks node allocation: ${pod.name}`
                );
            }
        }

        return errors;
    }

    report() {
        return {
            cluster: this.name,
            controlPlaneHealthy: this.controlPlane.healthy,
            nodes: [...this.nodes.values()].map(node => ({
                name: node.name,
                status: node.status,
                capacity: node.capacity,
                allocated: node.allocated,
                podCount: node.pods.size
            })),
            podCounts: Object.fromEntries(
                Object.values(PodState).map(state => [
                    state,
                    [...this.pods.values()].filter(
                        pod => pod.status === state
                    ).length
                ])
            ),
            deploymentCount: this.deployments.size,
            serviceCount: this.services.size,
            validationErrors: this.validate()
        };
    }

    async exportReport(filename) {
        await fs.writeFile(
            filename,
            JSON.stringify(this.report(), null, 2),
            { encoding: "utf8", flag: "w" }
        );
    }
}


// ---------------------------------------------------------
// EXECUTION
// ---------------------------------------------------------

async function main() {
    const cluster = new KubernetesCluster("enterprise-cluster");

    cluster.on("clusterEvent", event => {
        console.log(
            `[EVENT] ${event.type}`,
            JSON.stringify(event.details)
        );
    });

    cluster.addNode(new WorkerNode({
        name: "worker-01",
        cpu: 4000,
        memory: 8192
    }));

    cluster.addNode(new WorkerNode({
        name: "worker-02",
        cpu: 4000,
        memory: 8192
    }));

    const resources = createResource(500, 512);

    const deployment = new Deployment({
        name: "payment-api",
        namespace: "production",
        image: "payment-api:1.0",
        replicas: 3,
        resources,
        labels: {
            app: "payment-api",
            tier: "backend"
        }
    });

    await cluster.createDeployment(deployment);

    cluster.addService(new ClusterService({
        name: "payment-service",
        namespace: "production",
        selector: { app: "payment-api" },
        port: 80,
        targetPort: 8080
    }));

    console.log("\nSERVICE ENDPOINTS");
    console.log(cluster.getEndpoints("production/payment-service"));

    await cluster.scaleDeployment(
        "production/payment-api",
        5
    );

    console.log("\nAFTER SCALING");
    console.log(JSON.stringify(cluster.report(), null, 2));

    await cluster.rollingUpdate(
        "production/payment-api",
        "payment-api:2.0"
    );

    console.log("\nAFTER ROLLING UPDATE");
    console.log(JSON.stringify(cluster.report(), null, 2));

    const failedPods = await cluster.failNode("worker-01");

    console.log("\nNODE FAILURE");
    console.log(failedPods.map(pod => pod.name));

    cluster.recoverNode("worker-01");

    for (const pod of failedPods) {
        await cluster.recoverPod(pod.uid);
    }

    console.log("\nFINAL CLUSTER REPORT");
    console.log(JSON.stringify(cluster.report(), null, 2));

    await cluster.exportReport("kubernetes_cluster_report.json");

    if (cluster.validate().length !== 0) {
        throw new KubernetesError(
            cluster.validate().join("; ")
        );
    }

    console.log("\nCluster validation successful.");
}

main().catch(error => {
    console.error("Cluster execution failed:", error.message);
    process.exitCode = 1;
});
