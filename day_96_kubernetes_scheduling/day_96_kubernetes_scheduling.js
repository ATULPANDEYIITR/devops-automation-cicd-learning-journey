"use strict";

/*
 * Kubernetes Scheduling Policy Engine
 *
 * Implements:
 * - Resource request and limit validation
 * - Node selectors and required/preferred affinity
 * - Taints and tolerations
 * - Asynchronous scheduling queues
 * - Event-driven scheduling notifications
 * - Resource reservation and rollback
 * - Scheduling failure handling
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only
 */

const { EventEmitter } = require("node:events");
const assert = require("node:assert/strict");

class SchedulingError extends Error {}
class ValidationError extends SchedulingError {}
class UnschedulableError extends SchedulingError {}

const EFFECTS = new Set([
    "NoSchedule",
    "PreferNoSchedule",
    "NoExecute"
]);

function validateResources(resources, name) {
    if (
        !resources ||
        !Number.isSafeInteger(resources.cpu) ||
        !Number.isSafeInteger(resources.memory) ||
        resources.cpu < 0 ||
        resources.memory < 0
    ) {
        throw new ValidationError(`Invalid ${name} resources`);
    }
}

function addResources(a, b) {
    return {
        cpu: a.cpu + b.cpu,
        memory: a.memory + b.memory
    };
}

function subtractResources(a, b) {
    if (!fits(a, b)) {
        throw new ValidationError("Resource reservation exceeds capacity");
    }

    return {
        cpu: a.cpu - b.cpu,
        memory: a.memory - b.memory
    };
}

function fits(available, requested) {
    return (
        available.cpu >= requested.cpu &&
        available.memory >= requested.memory
    );
}

function matchExpression(expression, labels) {
    const { key, operator, values = [] } = expression;
    const exists = Object.hasOwn(labels, key);
    const value = labels[key];

    switch (operator) {
        case "In":
            return exists && values.includes(value);

        case "NotIn":
            return !exists || !values.includes(value);

        case "Exists":
            return exists;

        case "DoesNotExist":
            return !exists;

        default:
            throw new ValidationError(
                `Unsupported affinity operator: ${operator}`
            );
    }
}

function matchAffinity(terms, labels) {
    if (!terms || terms.length === 0) return true;

    // Terms use OR semantics; expressions within each term use AND.
    return terms.some(term =>
        term.every(expression =>
            matchExpression(expression, labels)
        )
    );
}

function validateAffinity(terms = []) {
    if (!Array.isArray(terms)) {
        throw new ValidationError("Affinity terms must be an array");
    }

    for (const term of terms) {
        if (!Array.isArray(term) || term.length === 0) {
            throw new ValidationError("Affinity term cannot be empty");
        }

        for (const expression of term) {
            if (!expression.key) {
                throw new ValidationError("Affinity key is required");
            }

            if (!["In", "NotIn", "Exists", "DoesNotExist"].includes(
                expression.operator
            )) {
                throw new ValidationError("Invalid affinity operator");
            }

            const values = expression.values || [];

            if (
                ["In", "NotIn"].includes(expression.operator) &&
                values.length === 0
            ) {
                throw new ValidationError("In and NotIn require values");
            }

            if (
                ["Exists", "DoesNotExist"].includes(expression.operator) &&
                values.length !== 0
            ) {
                throw new ValidationError(
                    "Exists and DoesNotExist cannot have values"
                );
            }
        }
    }
}

function tolerates(taint, tolerations) {
    return tolerations.some(toleration => {
        if (
            toleration.effect &&
            toleration.effect !== taint.effect
        ) {
            return false;
        }

        if (
            toleration.key !== "" &&
            toleration.key !== taint.key
        ) {
            return false;
        }

        if (
            toleration.key === "" &&
            toleration.operator !== "Exists"
        ) {
            return false;
        }

        if (toleration.operator === "Exists") {
            return true;
        }

        if (toleration.operator === "Equal") {
            return toleration.value === taint.value;
        }

        return false;
    });
}

class Node {
    constructor({
        name,
        capacity,
        labels = {},
        taints = [],
        unschedulable = false
    }) {
        if (!name || typeof name !== "string") {
            throw new ValidationError("Node name is required");
        }

        validateResources(capacity, "node capacity");

        this.name = name;
        this.capacity = Object.freeze({ ...capacity });
        this.labels = Object.freeze({ ...labels });
        this.taints = taints.map(taint => {
            if (!EFFECTS.has(taint.effect) || !taint.key) {
                throw new ValidationError("Invalid node taint");
            }
            return Object.freeze({ ...taint });
        });

        this.unschedulable = Boolean(unschedulable);
        this.allocated = { cpu: 0, memory: 0 };
        this.pods = new Set();
    }

    get remaining() {
        return {
            cpu: this.capacity.cpu - this.allocated.cpu,
            memory: this.capacity.memory - this.allocated.memory
        };
    }

    reserve(pod) {
        if (!fits(this.remaining, pod.requests)) {
            throw new UnschedulableError("Resource capacity changed");
        }

        this.allocated = addResources(this.allocated, pod.requests);
        this.pods.add(pod.name);
    }

    release(pod) {
        if (!this.pods.has(pod.name)) {
            throw new SchedulingError("Pod is not allocated on this node");
        }

        this.allocated = subtractResources(
            this.allocated,
            pod.requests
        );

        this.pods.delete(pod.name);
    }
}

class Pod {
    constructor({
        name,
        requests,
        limits,
        selector = {},
        requiredAffinity = [],
        preferredAffinity = [],
        tolerations = [],
        priority = 0
    }) {
        if (!name || typeof name !== "string") {
            throw new ValidationError("Pod name is required");
        }

        validateResources(requests, "pod requests");
        validateResources(limits, "pod limits");

        if (!fits(limits, requests)) {
            throw new ValidationError(
                "Limits cannot be smaller than requests"
            );
        }

        if (!Number.isSafeInteger(priority) || priority < 0) {
            throw new ValidationError("Invalid pod priority");
        }

        validateAffinity(requiredAffinity);
        validateAffinity(preferredAffinity);

        for (const t of tolerations) {
            if (!["Equal", "Exists"].includes(t.operator)) {
                throw new ValidationError("Invalid toleration operator");
            }

            if (t.operator === "Exists" && t.value) {
                throw new ValidationError(
                    "Exists toleration cannot specify a value"
                );
            }

            if (
                t.effect &&
                !EFFECTS.has(t.effect)
            ) {
                throw new ValidationError("Invalid toleration effect");
            }
        }

        this.name = name;
        this.requests = Object.freeze({ ...requests });
        this.limits = Object.freeze({ ...limits });
        this.selector = Object.freeze({ ...selector });
        this.requiredAffinity = requiredAffinity;
        this.preferredAffinity = preferredAffinity;
        this.tolerations = tolerations;
        this.priority = priority;
        this.status = "Pending";
        this.nodeName = null;
    }
}

class SchedulingPolicy {
    evaluate(pod, node) {
        const failures = [];

        if (node.unschedulable) {
            failures.push("Node is unschedulable");
        }

        if (!fits(node.remaining, pod.requests)) {
            failures.push("Insufficient resources");
        }

        for (const [key, value] of Object.entries(pod.selector)) {
            if (node.labels[key] !== value) {
                failures.push(`Node selector mismatch: ${key}`);
            }
        }

        if (!matchAffinity(pod.requiredAffinity, node.labels)) {
            failures.push("Required node affinity mismatch");
        }

        for (const taint of node.taints) {
            if (
                ["NoSchedule", "NoExecute"].includes(taint.effect) &&
                !tolerates(taint, pod.tolerations)
            ) {
                failures.push(
                    `Untolerated taint: ${taint.key}:${taint.effect}`
                );
            }
        }

        return {
            eligible: failures.length === 0,
            failures
        };
    }

    score(pod, node) {
        let score = 0;

        for (const term of pod.preferredAffinity) {
            if (term.every(expression =>
                matchExpression(expression, node.labels)
            )) {
                score += 10;
            }
        }

        const remaining = node.remaining;

        const cpuRatio = node.capacity.cpu
            ? remaining.cpu / node.capacity.cpu
            : 0;

        const memoryRatio = node.capacity.memory
            ? remaining.memory / node.capacity.memory
            : 0;

        score += Math.floor(Math.min(cpuRatio, memoryRatio) * 100);

        for (const taint of node.taints) {
            if (
                taint.effect === "PreferNoSchedule" &&
                !tolerates(taint, pod.tolerations)
            ) {
                score -= 20;
            }
        }

        return score;
    }
}

class SchedulingQueue {
    constructor() {
        this.pending = [];
        this.processing = false;
    }

    enqueue(pod) {
        if (pod.status !== "Pending") {
            throw new SchedulingError("Only pending pods can enter the queue");
        }

        this.pending.push(pod);
        this.pending.sort(
            (a, b) => b.priority - a.priority ||
                a.name.localeCompare(b.name)
        );
    }

    dequeue() {
        return this.pending.shift();
    }

    get size() {
        return this.pending.length;
    }
}

class KubernetesScheduler extends EventEmitter {
    constructor(nodes) {
        super();

        if (!Array.isArray(nodes) || nodes.length === 0) {
            throw new ValidationError("Cluster must contain nodes");
        }

        this.nodes = new Map();

        for (const node of nodes) {
            if (this.nodes.has(node.name)) {
                throw new ValidationError("Duplicate node name");
            }

            this.nodes.set(node.name, node);
        }

        this.policy = new SchedulingPolicy();
        this.queue = new SchedulingQueue();
        this.decisions = new Map();
    }

    async schedule(pod) {
        this.queue.enqueue(pod);

        if (this.queue.processing) {
            return { queued: true, pod: pod.name };
        }

        this.queue.processing = true;
        const results = [];

        try {
            let current;

            while ((current = this.queue.dequeue()) !== undefined) {
                results.push(await this._scheduleOne(current));
            }
        } finally {
            this.queue.processing = false;
        }

        return results.find(result => result.pod === pod.name);
    }

    async _scheduleOne(pod) {
        // Yield to the event loop so asynchronous workloads can interleave.
        await new Promise(resolve => setImmediate(resolve));

        const candidates = [];
        const rejected = {};

        for (const node of this.nodes.values()) {
            const evaluation = this.policy.evaluate(pod, node);

            if (!evaluation.eligible) {
                rejected[node.name] = evaluation.failures;
                continue;
            }

            candidates.push({
                node,
                score: this.policy.score(pod, node)
            });
        }

        candidates.sort(
            (a, b) => b.score - a.score ||
                a.node.name.localeCompare(b.node.name)
        );

        if (candidates.length === 0) {
            pod.status = "Pending";

            const result = {
                pod: pod.name,
                status: "Unschedulable",
                rejected
            };

            this.decisions.set(pod.name, result);
            this.emit("unschedulable", result);

            return result;
        }

        const selected = candidates[0].node;

        // Recheck and reserve as one synchronous operation.
        try {
            selected.reserve(pod);
            pod.nodeName = selected.name;
            pod.status = "Running";
        } catch (error) {
            pod.status = "Pending";
            this.emit("schedulingError", {
                pod: pod.name,
                error: error.message
            });

            throw error;
        }

        const result = {
            pod: pod.name,
            node: selected.name,
            status: "Scheduled",
            score: candidates[0].score,
            rejected
        };

        this.decisions.set(pod.name, result);
        this.emit("scheduled", result);

        return result;
    }

    evict(pod) {
        if (pod.status !== "Running" || !pod.nodeName) {
            throw new SchedulingError("Pod is not running");
        }

        const node = this.nodes.get(pod.nodeName);

        node.release(pod);

        const previousNode = pod.nodeName;
        pod.nodeName = null;
        pod.status = "Pending";

        this.emit("evicted", {
            pod: pod.name,
            previousNode
        });
    }

    report() {
        return [...this.nodes.values()].map(node => ({
            node: node.name,
            capacity: node.capacity,
            allocated: node.allocated,
            remaining: node.remaining,
            pods: [...node.pods]
        }));
    }
}

async function main() {
    const scheduler = new KubernetesScheduler([
        new Node({
            name: "general-01",
            capacity: { cpu: 8000, memory: 16384 },
            labels: {
                zone: "north",
                workload: "general",
                disk: "ssd"
            }
        }),
        new Node({
            name: "general-02",
            capacity: { cpu: 4000, memory: 8192 },
            labels: {
                zone: "south",
                workload: "general",
                disk: "ssd"
            }
        }),
        new Node({
            name: "gpu-01",
            capacity: { cpu: 16000, memory: 32768 },
            labels: {
                zone: "north",
                workload: "gpu",
                disk: "nvme"
            },
            taints: [{
                key: "dedicated",
                value: "gpu",
                effect: "NoSchedule"
            }]
        })
    ]);

    scheduler.on("scheduled", event => {
        console.log("[SCHEDULED]", event);
    });

    scheduler.on("unschedulable", event => {
        console.log("[UNSCHEDULABLE]", event);
    });

    scheduler.on("evicted", event => {
        console.log("[EVICTED]", event);
    });

    const workloads = [
        new Pod({
            name: "web-api",
            requests: { cpu: 1000, memory: 1024 },
            limits: { cpu: 2000, memory: 2048 },
            selector: { workload: "general" },
            priority: 10
        }),

        new Pod({
            name: "analytics",
            requests: { cpu: 2000, memory: 4096 },
            limits: { cpu: 4000, memory: 8192 },
            requiredAffinity: [[
                {
                    key: "zone",
                    operator: "In",
                    values: ["north"]
                }
            ]],
            preferredAffinity: [[
                {
                    key: "disk",
                    operator: "In",
                    values: ["ssd"]
                }
            ]],
            priority: 20
        }),

        new Pod({
            name: "gpu-training",
            requests: { cpu: 6000, memory: 12288 },
            limits: { cpu: 8000, memory: 16384 },
            selector: { workload: "gpu" },
            tolerations: [{
                key: "dedicated",
                operator: "Equal",
                value: "gpu",
                effect: "NoSchedule"
            }],
            priority: 50
        }),

        new Pod({
            name: "unauthorized-gpu",
            requests: { cpu: 1000, memory: 1024 },
            limits: { cpu: 2000, memory: 2048 },
            selector: { workload: "gpu" }
        })
    ];

    for (const pod of workloads) {
        await scheduler.schedule(pod);
    }

    console.log("\nCLUSTER RESOURCE REPORT");
    console.log(JSON.stringify(scheduler.report(), null, 2));

    const gpuPod = workloads.find(p => p.name === "gpu-training");

    assert.equal(gpuPod.status, "Running");
    assert.equal(gpuPod.nodeName, "gpu-01");

    const unauthorizedPod = workloads.find(
        p => p.name === "unauthorized-gpu"
    );

    assert.equal(unauthorizedPod.status, "Pending");

    scheduler.evict(gpuPod);

    assert.equal(gpuPod.status, "Pending");

    console.log("\nAll scheduling assertions passed.");
}

main().catch(error => {
    console.error("Scheduler failure:", error.message);
    process.exitCode = 1;
});
