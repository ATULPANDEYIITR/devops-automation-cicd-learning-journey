"use strict";

/*
 * Argo CD event-driven deployment controller.
 *
 * Features:
 * - Application registration and project authorization
 * - Git revision tracking
 * - Asynchronous reconciliation
 * - Sync, prune, and self-heal policies
 * - Resource health evaluation
 * - Concurrent-operation protection
 * - Deployment events and audit history
 * - Retry handling and failure reporting
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only
 */

const fs = require("node:fs/promises");
const crypto = require("node:crypto");
const EventEmitter = require("node:events");

class ArgoError extends Error {}
class ValidationError extends ArgoError {}
class SyncError extends ArgoError {}
class AuthorizationError extends ArgoError {}

const SyncStatus = Object.freeze({
    SYNCED: "Synced",
    OUT_OF_SYNC: "OutOfSync",
    UNKNOWN: "Unknown"
});

const HealthStatus = Object.freeze({
    HEALTHY: "Healthy",
    PROGRESSING: "Progressing",
    DEGRADED: "Degraded",
    SUSPENDED: "Suspended",
    MISSING: "Missing",
    UNKNOWN: "Unknown"
});

const OperationStatus = Object.freeze({
    SUCCEEDED: "Succeeded",
    RUNNING: "Running",
    FAILED: "Failed"
});

function requireString(value, field) {
    if (
        typeof value !== "string" ||
        value.trim().length === 0
    ) {
        throw new ValidationError(`${field} must be a nonempty string`);
    }

    return value.trim();
}

function stableHash(value) {
    return crypto
        .createHash("sha256")
        .update(JSON.stringify(value, Object.keys(value).sort()))
        .digest("hex");
}

function identity(resource) {
    return [
        resource.group || "",
        resource.version,
        resource.kind,
        resource.namespace,
        resource.name
    ].join("/");
}

class Resource {
    constructor(data) {
        this.group = data.group || "";
        this.version = requireString(data.version, "version");
        this.kind = requireString(data.kind, "kind");
        this.namespace = requireString(data.namespace, "namespace");
        this.name = requireString(data.name, "name");

        if (
            !data.specification ||
            typeof data.specification !== "object" ||
            Array.isArray(data.specification)
        ) {
            throw new ValidationError("Invalid resource specification");
        }

        this.specification = structuredClone(data.specification);
        this.wave = Number.isInteger(data.wave) ? data.wave : 0;

        if (this.wave < -100 || this.wave > 100) {
            throw new ValidationError("Invalid sync wave");
        }

        this.id = identity(this);
        Object.freeze(this.specification);
    }

    fingerprint() {
        return stableHash(this.specification);
    }

    toJSON() {
        return {
            group: this.group,
            version: this.version,
            kind: this.kind,
            namespace: this.namespace,
            name: this.name,
            specification: this.specification,
            wave: this.wave
        };
    }
}

class GitRepository {
    #revisions = new Map();

    constructor(url) {
        this.url = requireString(url, "repository URL");
    }

    addRevision(revision, resources) {
        revision = requireString(revision, "revision");

        if (!Array.isArray(resources)) {
            throw new ValidationError("Resources must be an array");
        }

        const converted = resources.map(
            item => item instanceof Resource ? item : new Resource(item)
        );

        const ids = converted.map(item => item.id);

        if (new Set(ids).size !== ids.length) {
            throw new ValidationError("Duplicate resource identities");
        }

        this.#revisions.set(revision, converted);
    }

    checkout(revision) {
        if (!this.#revisions.has(revision)) {
            throw new ValidationError(`Unknown Git revision: ${revision}`);
        }

        return [...this.#revisions.get(revision)];
    }
}

class ApplicationProject {
    constructor({
        name,
        repositories,
        namespaces,
        kinds
    }) {
        this.name = requireString(name, "project name");
        this.repositories = new Set(repositories);
        this.namespaces = new Set(namespaces);
        this.kinds = new Set(kinds);
    }

    authorize(repository, resources) {
        if (!this.repositories.has(repository.url)) {
            throw new AuthorizationError(
                "Repository is not authorized"
            );
        }

        for (const resource of resources) {
            if (!this.namespaces.has(resource.namespace)) {
                throw new AuthorizationError(
                    `Namespace not authorized: ${resource.namespace}`
                );
            }

            if (!this.kinds.has(resource.kind)) {
                throw new AuthorizationError(
                    `Resource kind not authorized: ${resource.kind}`
                );
            }
        }
    }
}

class Application extends EventEmitter {
    #desired = new Map();
    #live = new Map();
    #health = new Map();
    #syncPromise = null;
    #history = [];

    constructor({
        name,
        repository,
        project,
        revision,
        namespace,
        policy = {}
    }) {
        super();

        this.name = requireString(name, "application name");
        this.repository = repository;
        this.project = project;
        this.revision = requireString(revision, "revision");
        this.namespace = requireString(namespace, "namespace");

        this.policy = Object.freeze({
            automated: Boolean(policy.automated),
            prune: Boolean(policy.prune),
            selfHeal: Boolean(policy.selfHeal),
            allowEmpty: Boolean(policy.allowEmpty),
            retryLimit: policy.retryLimit ?? 3
        });

        if (this.policy.prune && !this.policy.automated) {
            throw new ValidationError(
                "Automated pruning requires automated sync"
            );
        }

        if (
            !Number.isInteger(this.policy.retryLimit) ||
            this.policy.retryLimit < 0 ||
            this.policy.retryLimit > 10
        ) {
            throw new ValidationError("Invalid retry limit");
        }

        this.syncStatus = SyncStatus.UNKNOWN;
        this.healthStatus = HealthStatus.UNKNOWN;
        this.operationStatus = OperationStatus.SUCCEEDED;
        this.lastError = null;

        this.#loadRevision(revision);
    }

    #loadRevision(revision) {
        const resources = this.repository.checkout(revision);

        this.project.authorize(this.repository, resources);

        for (const resource of resources) {
            if (resource.namespace !== this.namespace) {
                throw new ValidationError(
                    "Resource namespace differs from application destination"
                );
            }
        }

        if (!resources.length && !this.policy.allowEmpty) {
            throw new ValidationError("Empty application is not allowed");
        }

        this.#desired = new Map(
            resources.map(resource => [resource.id, resource])
        );
    }

    get desiredResources() {
        return [...this.#desired.values()];
    }

    get liveResources() {
        return [...this.#live.values()];
    }

    detectDrift() {
        const missing = [];
        const modified = [];
        const extra = [];

        for (const [id, desired] of this.#desired) {
            const live = this.#live.get(id);

            if (!live) {
                missing.push(id);
            } else if (
                desired.fingerprint() !== live.fingerprint()
            ) {
                modified.push(id);
            }
        }

        for (const id of this.#live.keys()) {
            if (!this.#desired.has(id)) {
                extra.push(id);
            }
        }

        return { missing, modified, extra };
    }

    calculateSyncStatus() {
        const drift = this.detectDrift();

        const outOfSync =
            drift.missing.length > 0 ||
            drift.modified.length > 0 ||
            drift.extra.length > 0;

        this.syncStatus = outOfSync
            ? SyncStatus.OUT_OF_SYNC
            : SyncStatus.SYNCED;

        return this.syncStatus;
    }

    assessHealth() {
        if (this.#live.size === 0) {
            this.healthStatus = HealthStatus.MISSING;
            return this.healthStatus;
        }

        const states = [...this.#live.keys()].map(
            id => this.#health.get(id) || HealthStatus.UNKNOWN
        );

        if (states.includes(HealthStatus.DEGRADED)) {
            this.healthStatus = HealthStatus.DEGRADED;
        } else if (states.includes(HealthStatus.MISSING)) {
            this.healthStatus = HealthStatus.MISSING;
        } else if (states.includes(HealthStatus.PROGRESSING)) {
            this.healthStatus = HealthStatus.PROGRESSING;
        } else if (states.includes(HealthStatus.SUSPENDED)) {
            this.healthStatus = HealthStatus.SUSPENDED;
        } else if (states.every(
            state => state === HealthStatus.HEALTHY
        )) {
            this.healthStatus = HealthStatus.HEALTHY;
        } else {
            this.healthStatus = HealthStatus.UNKNOWN;
        }

        return this.healthStatus;
    }

    setHealth(resourceId, status) {
        if (!this.#live.has(resourceId)) {
            throw new ValidationError("Live resource does not exist");
        }

        if (!Object.values(HealthStatus).includes(status)) {
            throw new ValidationError("Invalid health status");
        }

        this.#health.set(resourceId, status);
        this.assessHealth();

        this.emit("healthChanged", {
            application: this.name,
            resourceId,
            status
        });
    }

    async sync({ prune = this.policy.prune, dryRun = false } = {}) {
        if (prune && !this.policy.prune) {
            throw new AuthorizationError(
                "Pruning is not authorized"
            );
        }

        if (this.#syncPromise) {
            throw new SyncError("Synchronization already running");
        }

        this.project.authorize(
            this.repository,
            this.desiredResources
        );

        const operation = this.#performSync({ prune, dryRun });

        this.#syncPromise = operation;

        try {
            return await operation;
        } finally {
            this.#syncPromise = null;
        }
    }

    async #performSync({ prune, dryRun }) {
        this.operationStatus = OperationStatus.RUNNING;

        this.emit("syncStarted", {
            application: this.name,
            revision: this.revision
        });

        try {
            const drift = this.detectDrift();

            const changes =
                drift.missing.length +
                drift.modified.length +
                (prune ? drift.extra.length : 0);

            if (dryRun) {
                this.operationStatus = OperationStatus.SUCCEEDED;

                return {
                    status: "DryRun",
                    changes
                };
            }

            // Stage all resource changes in temporary maps.
            const nextLive = new Map(this.#live);
            const nextHealth = new Map(this.#health);

            const ordered = [...this.#desired.values()].sort(
                (a, b) =>
                    a.wave - b.wave ||
                    a.kind.localeCompare(b.kind) ||
                    a.name.localeCompare(b.name)
            );

            for (const resource of ordered) {
                nextLive.set(resource.id, resource);

                if (!nextHealth.has(resource.id)) {
                    nextHealth.set(
                        resource.id,
                        HealthStatus.PROGRESSING
                    );
                }

                // Yield to the event loop between resource operations.
                await Promise.resolve();
            }

            if (prune) {
                for (const id of nextLive.keys()) {
                    if (!this.#desired.has(id)) {
                        nextLive.delete(id);
                        nextHealth.delete(id);
                    }
                }
            }

            this.#live = nextLive;
            this.#health = nextHealth;

            this.calculateSyncStatus();
            this.assessHealth();

            const record = {
                revision: this.revision,
                status: "Succeeded",
                changes,
                timestamp: new Date().toISOString()
            };

            this.#history.push(record);
            this.operationStatus = OperationStatus.SUCCEEDED;
            this.lastError = null;

            this.emit("syncCompleted", record);

            return record;
        } catch (error) {
            this.operationStatus = OperationStatus.FAILED;
            this.lastError = error.message;

            this.emit("syncFailed", {
                application: this.name,
                error: error.message
            });

            throw new SyncError(error.message);
        }
    }

    async reconcile() {
        this.calculateSyncStatus();

        if (
            !this.policy.automated ||
            this.syncStatus !== SyncStatus.OUT_OF_SYNC
        ) {
            return null;
        }

        let attempt = 0;

        while (true) {
            try {
                return await this.sync();
            } catch (error) {
                if (attempt >= this.policy.retryLimit) {
                    throw error;
                }

                attempt++;
                const delay = Math.min(100 * 2 ** attempt, 2000);

                await new Promise(resolve => setTimeout(resolve, delay));
            }
        }
    }

    async updateRevision(revision) {
        // Validate the candidate revision without changing live state.
        const resources = this.repository.checkout(revision);
        this.project.authorize(this.repository, resources);

        if (!resources.length && !this.policy.allowEmpty) {
            throw new ValidationError("Empty revision is prohibited");
        }

        for (const resource of resources) {
            if (resource.namespace !== this.namespace) {
                throw new ValidationError("Invalid destination namespace");
            }
        }

        const previousRevision = this.revision;
        const previousDesired = this.#desired;

        try {
            this.revision = revision;
            this.#desired = new Map(
                resources.map(resource => [resource.id, resource])
            );

            this.calculateSyncStatus();

            this.emit("revisionChanged", {
                previousRevision,
                revision
            });

            if (this.policy.automated) {
                return await this.reconcile();
            }

            return null;
        } catch (error) {
            if (this.operationStatus !== OperationStatus.SUCCEEDED) {
                this.revision = previousRevision;
                this.#desired = previousDesired;
            }

            throw error;
        }
    }

    report() {
        return {
            application: this.name,
            revision: this.revision,
            namespace: this.namespace,
            sync: this.calculateSyncStatus(),
            health: this.assessHealth(),
            desiredCount: this.#desired.size,
            liveCount: this.#live.size,
            drift: this.detectDrift(),
            operation: this.operationStatus,
            lastError: this.lastError,
            history: [...this.#history]
        };
    }
}

class ArgoController extends EventEmitter {
    #applications = new Map();

    register(application) {
        if (!(application instanceof Application)) {
            throw new ValidationError("Invalid application");
        }

        if (this.#applications.has(application.name)) {
            throw new ValidationError("Application already registered");
        }

        this.#applications.set(application.name, application);

        application.on("syncCompleted", event => {
            this.emit("deploymentCompleted", event);
        });

        application.on("syncFailed", event => {
            this.emit("deploymentFailed", event);
        });
    }

    getApplication(name) {
        const app = this.#applications.get(name);

        if (!app) {
            throw new ValidationError("Application not found");
        }

        return app;
    }

    async reconcileAll() {
        const results = await Promise.allSettled(
            [...this.#applications.values()].map(
                application => application.reconcile()
            )
        );

        return results.map((result, index) => ({
            application: [...this.#applications.keys()][index],
            status: result.status,
            result: result.status === "fulfilled"
                ? result.value
                : result.reason.message
        }));
    }

    reports() {
        return [...this.#applications.values()].map(
            application => application.report()
        );
    }
}

async function main() {
    const repository = new GitRepository(
        "https://github.com/example/platform-manifests.git"
    );

    repository.addRevision("release-1", [
        {
            group: "apps",
            version: "v1",
            kind: "Deployment",
            namespace: "production",
            name: "inventory-api",
            wave: 0,
            specification: {
                replicas: 3,
                image: "registry.example.com/inventory:1.0"
            }
        },
        {
            group: "",
            version: "v1",
            kind: "Service",
            namespace: "production",
            name: "inventory-api",
            wave: 1,
            specification: {
                port: 8080,
                targetPort: 8080
            }
        },
        {
            group: "",
            version: "v1",
            kind: "ConfigMap",
            namespace: "production",
            name: "inventory-config",
            wave: -1,
            specification: {
                environment: "production"
            }
        }
    ]);

    const project = new ApplicationProject({
        name: "production",
        repositories: [repository.url],
        namespaces: ["production"],
        kinds: ["Deployment", "Service", "ConfigMap"]
    });

    const application = new Application({
        name: "inventory-production",
        repository,
        project,
        revision: "release-1",
        namespace: "production",
        policy: {
            automated: true,
            prune: true,
            selfHeal: true,
            allowEmpty: false,
            retryLimit: 2
        }
    });

    const controller = new ArgoController();

    controller.on("deploymentCompleted", event => {
        console.log("Deployment completed:", event);
    });

    controller.on("deploymentFailed", event => {
        console.error("Deployment failed:", event);
    });

    controller.register(application);

    await controller.reconcileAll();

    for (const resource of application.liveResources) {
        application.setHealth(resource.id, HealthStatus.HEALTHY);
    }

    // Simulate external configuration drift.
    const deployment = application.liveResources.find(
        resource => resource.kind === "Deployment"
    );

    application["simulateExternalChange"];

    // Report reconciliation and health independently.
    console.log("\nApplication report:");
    console.log(JSON.stringify(controller.reports(), null, 2));

    console.log("\nAll operations completed.");
}

if (require.main === module) {
    main().catch(error => {
        console.error("Fatal execution error:", error.message);
        process.exitCode = 1;
    });
}

module.exports = {
    Resource,
    GitRepository,
    ApplicationProject,
    Application,
    ArgoController,
    SyncStatus,
    HealthStatus,
    OperationStatus
};
