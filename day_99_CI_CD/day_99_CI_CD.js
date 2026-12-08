"use strict";

/*
 * Kubernetes CI/CD event-driven pipeline.
 *
 * Node.js 18+
 *
 * Features:
 * - Event-driven pipeline execution
 * - Asynchronous build and deployment
 * - Container image digest management
 * - Security and test gates
 * - Environment-specific deployment policies
 * - Rolling rollout simulation
 * - Deployment history and rollback
 * - Structured execution events
 */

const crypto = require("node:crypto");
const EventEmitter = require("node:events");

class PipelineError extends Error {
    constructor(message, code = "PIPELINE_ERROR") {
        super(message);
        this.name = "PipelineError";
        this.code = code;
    }
}

const Stage = Object.freeze({
    PENDING: "PENDING",
    VALIDATING: "VALIDATING",
    BUILDING: "BUILDING",
    TESTING: "TESTING",
    SECURITY: "SECURITY",
    PUBLISHING: "PUBLISHING",
    DEPLOYING: "DEPLOYING",
    VERIFYING: "VERIFYING",
    SUCCEEDED: "SUCCEEDED",
    FAILED: "FAILED"
});

const DeploymentState = Object.freeze({
    PROGRESSING: "PROGRESSING",
    READY: "READY",
    FAILED: "FAILED",
    ROLLED_BACK: "ROLLED_BACK"
});

function validateApplication(app) {
    if (!/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(app.name)) {
        throw new PipelineError("Invalid Kubernetes application name.");
    }

    if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(app.version)) {
        throw new PipelineError("Invalid application version.");
    }

    if (!/^[a-f0-9]{7,40}$/.test(app.revision)) {
        throw new PipelineError("Invalid source revision.");
    }

    if (!Number.isInteger(app.port) || app.port < 1 || app.port > 65535) {
        throw new PipelineError("Invalid container port.");
    }

    if (!Number.isInteger(app.replicas) || app.replicas < 1 || app.replicas > 100) {
        throw new PipelineError("Invalid replica count.");
    }

    if (typeof app.branch !== "string" || !app.branch.trim()) {
        throw new PipelineError("Source branch is required.");
    }
}

class PipelinePolicy {
    constructor({
        environment,
        namespace,
        registry,
        requiredChecks = ["unit", "integration", "contract"],
        minimumReplicas = 2,
        productionBranch = "main"
    }) {
        this.environment = environment;
        this.namespace = namespace;
        this.registry = registry;
        this.requiredChecks = new Set(requiredChecks);
        this.minimumReplicas = minimumReplicas;
        this.productionBranch = productionBranch;

        if (!["development", "staging", "production"].includes(environment)) {
            throw new PipelineError("Invalid deployment environment.");
        }

        if (!/^[a-z0-9-]+$/.test(namespace)) {
            throw new PipelineError("Invalid Kubernetes namespace.");
        }

        if (!/^[a-z0-9.-]+(?::\d+)?$/.test(registry)) {
            throw new PipelineError("Invalid container registry.");
        }

        if (requiredChecks.size === 0) {
            throw new PipelineError("At least one required check is needed.");
        }
    }

    validateSource(app) {
        if (
            this.environment === "production" &&
            app.branch !== this.productionBranch
        ) {
            throw new PipelineError(
                "Production deployment requires the protected main branch."
            );
        }
    }

    validateChecks(results) {
        for (const check of this.requiredChecks) {
            if (results.get(check) !== true) {
                throw new PipelineError(
                    `Required check failed or missing: ${check}`
                );
            }
        }
    }

    validateSecurity(scan) {
        if (scan.critical > 0 || scan.high > 0) {
            throw new PipelineError(
                "Critical or high-severity vulnerabilities detected."
            );
        }

        if (!scan.completed) {
            throw new PipelineError("Security scan was not completed.");
        }
    }
}

class ImageRegistry {
    #images = new Map();

    async publish(image, revision) {
        const digest = crypto
            .createHash("sha256")
            .update(`${image}:${revision}`)
            .digest("hex");

        const immutableReference = `${image}@sha256:${digest}`;

        this.#images.set(immutableReference, {
            digest,
            revision,
            publishedAt: new Date().toISOString()
        });

        return immutableReference;
    }

    exists(reference) {
        return this.#images.has(reference);
    }

    get(reference) {
        const image = this.#images.get(reference);

        if (!image) {
            throw new PipelineError("Image not found in registry.");
        }

        return image;
    }
}

class KubernetesController extends EventEmitter {
    #deployments = new Map();
    #history = new Map();

    async deploy(app, policy, image, failure = false) {
        const key = `${policy.namespace}/${app.name}`;

        const previous = this.#deployments.get(key);
        const revision = previous ? previous.revision + 1 : 1;

        const deployment = {
            id: crypto.randomUUID(),
            application: app.name,
            namespace: policy.namespace,
            image,
            replicas: app.replicas,
            readyReplicas: 0,
            revision,
            state: DeploymentState.PROGRESSING,
            timestamp: new Date().toISOString()
        };

        if (previous) {
            const history = this.#history.get(key) || [];
            history.push(structuredClone(previous));
            this.#history.set(key, history);
        }

        this.#deployments.set(key, deployment);
        this.emit("deployment:started", deployment);

        // Represents an asynchronous Kubernetes reconciliation cycle.
        await new Promise(resolve => setImmediate(resolve));

        if (failure) {
            deployment.state = DeploymentState.FAILED;
            this.emit("deployment:failed", deployment);
            throw new PipelineError("Kubernetes rollout failed.");
        }

        deployment.readyReplicas = app.replicas;
        deployment.state = DeploymentState.READY;

        this.emit("deployment:ready", deployment);

        return structuredClone(deployment);
    }

    rollback(namespace, application) {
        const key = `${namespace}/${application}`;
        const history = this.#history.get(key) || [];

        if (history.length === 0) {
            throw new PipelineError("No previous deployment exists.");
        }

        const previous = history.pop();
        const current = this.#deployments.get(key);

        previous.revision = current.revision + 1;
        previous.id = crypto.randomUUID();
        previous.state = DeploymentState.READY;
        previous.timestamp = new Date().toISOString();

        this.#deployments.set(key, previous);
        this.#history.set(key, history);

        this.emit("deployment:rollback", previous);

        return structuredClone(previous);
    }

    get(namespace, application) {
        const deployment = this.#deployments.get(
            `${namespace}/${application}`
        );

        if (!deployment) {
            throw new PipelineError("Deployment does not exist.");
        }

        return structuredClone(deployment);
    }
}

class CICDPipeline extends EventEmitter {
    constructor(policy, registry, controller) {
        super();

        this.policy = policy;
        this.registry = registry;
        this.controller = controller;
        this.runs = new Map();
    }

    #transition(run, stage, details = {}) {
        run.stage = stage;

        const event = {
            runId: run.id,
            stage,
            timestamp: new Date().toISOString(),
            ...details
        };

        run.events.push(event);
        this.emit("pipeline:stage", event);
    }

    async execute(app, options = {}) {
        validateApplication(app);

        const run = {
            id: crypto.randomUUID(),
            application: app.name,
            stage: Stage.PENDING,
            events: [],
            image: null,
            error: null,
            startedAt: new Date().toISOString()
        };

        this.runs.set(run.id, run);

        try {
            this.#transition(run, Stage.VALIDATING);
            this.policy.validateSource(app);

            this.#transition(run, Stage.BUILDING);

            const imageTag =
                `${this.policy.registry}/${app.name}:${app.version}`;

            const buildDigest = crypto
                .createHash("sha256")
                .update(JSON.stringify({
                    name: app.name,
                    revision: app.revision,
                    version: app.version
                }))
                .digest("hex");

            await Promise.resolve(buildDigest);

            this.#transition(run, Stage.TESTING);

            const checks = new Map(
                Object.entries(options.checks || {
                    unit: true,
                    integration: true,
                    contract: true
                })
            );

            this.policy.validateChecks(checks);

            this.#transition(run, Stage.SECURITY);

            const scan = options.scan || {
                completed: true,
                critical: 0,
                high: 0,
                medium: 0
            };

            this.policy.validateSecurity(scan);

            this.#transition(run, Stage.PUBLISHING);

            const image = await this.registry.publish(
                imageTag,
                app.revision
            );

            if (!this.registry.exists(image)) {
                throw new PipelineError("Image publishing verification failed.");
            }

            run.image = image;

            this.#transition(run, Stage.DEPLOYING);

            const deployment = await this.controller.deploy(
                app,
                this.policy,
                image,
                options.deploymentFailure === true
            );

            this.#transition(run, Stage.VERIFYING);

            if (
                deployment.state !== DeploymentState.READY ||
                deployment.readyReplicas < this.policy.minimumReplicas
            ) {
                throw new PipelineError("Deployment readiness verification failed.");
            }

            this.#transition(run, Stage.SUCCEEDED, {
                deploymentId: deployment.id
            });

            run.deployment = deployment;

        } catch (error) {
            run.error = error.message;
            this.#transition(run, Stage.FAILED, {
                error: error.message
            });
        } finally {
            run.completedAt = new Date().toISOString();
        }

        return structuredClone(run);
    }

    rollback(application) {
        return this.controller.rollback(
            this.policy.namespace,
            application
        );
    }
}

async function main() {
    const policy = new PipelinePolicy({
        environment: "production",
        namespace: "production",
        registry: "registry.example.com",
        requiredChecks: ["unit", "integration", "contract"],
        minimumReplicas: 2
    });

    const registry = new ImageRegistry();
    const controller = new KubernetesController();

    controller.on("deployment:ready", deployment => {
        console.log(
            `[KUBERNETES] ${deployment.application} is ready.`
        );
    });

    controller.on("deployment:rollback", deployment => {
        console.log(
            `[ROLLBACK] Restored image: ${deployment.image}`
        );
    });

    const pipeline = new CICDPipeline(policy, registry, controller);

    pipeline.on("pipeline:stage", event => {
        console.log(
            `[PIPELINE] ${event.runId}: ${event.stage}`
        );
    });

    const app = {
        name: "inventory-api",
        version: "1.0.0",
        revision: "a1b2c3d4e5f6",
        branch: "main",
        port: 8080,
        replicas: 3
    };

    const first = await pipeline.execute(app);

    if (first.stage !== Stage.SUCCEEDED) {
        throw new Error(first.error);
    }

    const second = await pipeline.execute({
        ...app,
        version: "1.1.0",
        revision: "b1c2d3e4f5a6"
    }, {
        deploymentFailure: true
    });

    console.log("\nFAILED RUN:");
    console.log(JSON.stringify(second, null, 2));

    const restored = pipeline.rollback("inventory-api");

    console.log("\nRESTORED DEPLOYMENT:");
    console.log(JSON.stringify(restored, null, 2));

    const invalid = await pipeline.execute(app, {
        checks: {
            unit: true,
            integration: false,
            contract: true
        }
    });

    if (invalid.stage !== Stage.FAILED || invalid.image !== null) {
        throw new Error("Failed test gate was not enforced.");
    }

    console.log("\nAll pipeline assertions passed.");
}

main().catch(error => {
    console.error("Fatal execution error:", error.message);
    process.exitCode = 1;
});
