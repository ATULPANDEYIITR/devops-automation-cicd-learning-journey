'use strict';

/**
 * GitOps event-driven deployment controller.
 *
 * Features:
 * - Declarative desired-state management
 * - Git revision tracking
 * - Asynchronous reconciliation
 * - Event-driven deployment notifications
 * - Drift detection
 * - Self-healing
 * - Resource pruning
 * - Health evaluation
 * - Retry with exponential backoff
 * - Deployment serialization
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 */

const crypto = require('node:crypto');
const { EventEmitter } = require('node:events');


class GitOpsError extends Error {
    constructor(message) {
        super(message);
        this.name = 'GitOpsError';
    }
}

class ValidationError extends GitOpsError {
    constructor(message) {
        super(message);
        this.name = 'ValidationError';
    }
}

class DeploymentError extends GitOpsError {
    constructor(message) {
        super(message);
        this.name = 'DeploymentError';
    }
}

const DeploymentState = Object.freeze({
    PENDING: 'PENDING',
    RECONCILING: 'RECONCILING',
    HEALTHY: 'HEALTHY',
    DEGRADED: 'DEGRADED',
    FAILED: 'FAILED'
});

const Change = Object.freeze({
    CREATED: 'CREATED',
    UPDATED: 'UPDATED',
    DELETED: 'DELETED',
    UNCHANGED: 'UNCHANGED'
});


function deepClone(value) {
    return structuredClone(value);
}


function canonicalize(value) {
    if (Array.isArray(value)) {
        return value.map(canonicalize);
    }

    if (value && typeof value === 'object') {
        return Object.fromEntries(
            Object.keys(value)
                .sort()
                .map(key => [key, canonicalize(value[key])])
        );
    }

    return value;
}


function fingerprint(resource) {
    return crypto
        .createHash('sha256')
        .update(JSON.stringify(canonicalize(resource)))
        .digest('hex');
}


class ManifestValidator {
    static allowedKinds = new Set([
        'Deployment',
        'Service',
        'ConfigMap',
        'Ingress'
    ]);

    validate(resources, namespace) {
        if (!Array.isArray(resources) || resources.length === 0) {
            throw new ValidationError(
                'At least one resource is required.'
            );
        }

        const identities = new Set();

        for (const resource of resources) {
            if (!resource || typeof resource !== 'object') {
                throw new ValidationError(
                    'Each resource must be an object.'
                );
            }

            const {
                kind,
                name,
                namespace: resourceNamespace,
                spec
            } = resource;

            if (!ManifestValidator.allowedKinds.has(kind)) {
                throw new ValidationError(
                    `Unsupported resource kind: ${kind}`
                );
            }

            if (
                typeof name !== 'string' ||
                !/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/.test(name)
            ) {
                throw new ValidationError(
                    `Invalid resource name: ${name}`
                );
            }

            if (resourceNamespace !== namespace) {
                throw new ValidationError(
                    `Unauthorized namespace: ${resourceNamespace}`
                );
            }

            if (
                !spec ||
                typeof spec !== 'object' ||
                Array.isArray(spec)
            ) {
                throw new ValidationError(
                    `Invalid spec for ${name}`
                );
            }

            const identity =
                `${resourceNamespace}/${kind}/${name}`;

            if (identities.has(identity)) {
                throw new ValidationError(
                    `Duplicate resource: ${identity}`
                );
            }

            identities.add(identity);

            if (kind === 'Deployment') {
                const replicas = spec.replicas ?? 1;

                if (
                    !Number.isInteger(replicas) ||
                    replicas < 0 ||
                    replicas > 10000
                ) {
                    throw new ValidationError(
                        `Invalid replica count: ${replicas}`
                    );
                }

                if (
                    typeof spec.image !== 'string' ||
                    spec.image.length === 0 ||
                    spec.image.endsWith(':latest')
                ) {
                    throw new ValidationError(
                        `Deployment ${name} requires a pinned image.`
                    );
                }
            }
        }

        return true;
    }
}


class GitRepository {
    #branches = new Map();

    constructor(url) {
        if (!url.startsWith('https://')) {
            throw new ValidationError(
                'Repository must use HTTPS.'
            );
        }

        this.url = url;
    }

    commit(branch, message, resources) {
        if (!branch || !message) {
            throw new ValidationError(
                'Branch and commit message are required.'
            );
        }

        const content = JSON.stringify(canonicalize(resources));

        const manifestHash = crypto
            .createHash('sha256')
            .update(content)
            .digest('hex');

        const timestamp = new Date().toISOString();

        const commitId = crypto
            .createHash('sha256')
            .update(`${branch}:${timestamp}:${manifestHash}`)
            .digest('hex')
            .slice(0, 12);

        const revision = Object.freeze({
            commitId,
            branch,
            message,
            timestamp,
            manifestHash
        });

        if (!this.#branches.has(branch)) {
            this.#branches.set(branch, []);
        }

        this.#branches.get(branch).push({
            revision,
            resources: deepClone(resources)
        });

        return revision;
    }

    getLatest(branch) {
        const history = this.#branches.get(branch);

        if (!history?.length) {
            throw new GitOpsError(
                `No commits found on ${branch}.`
            );
        }

        const latest = history[history.length - 1];

        return {
            revision: latest.revision,
            resources: deepClone(latest.resources)
        };
    }

    getRevision(branch, commitId) {
        const history = this.#branches.get(branch) ?? [];

        const entry = history.find(
            item => item.revision.commitId === commitId
        );

        if (!entry) {
            throw new GitOpsError(
                `Unknown Git revision: ${commitId}`
            );
        }

        return {
            revision: entry.revision,
            resources: deepClone(entry.resources)
        };
    }
}


class Cluster {
    #resources = new Map();
    #owners = new Map();

    get(identity) {
        const resource = this.#resources.get(identity);

        return resource ? deepClone(resource) : null;
    }

    snapshot() {
        return {
            resources: new Map(
                [...this.#resources].map(
                    ([key, value]) => [key, deepClone(value)]
                )
            ),
            owners: new Map(this.#owners)
        };
    }

    restore(snapshot) {
        this.#resources = snapshot.resources;
        this.#owners = snapshot.owners;
    }

    apply(application, resource) {
        const identity =
            `${resource.namespace}/${resource.kind}/${resource.name}`;

        const previous = this.#resources.get(identity);

        const change = !previous
            ? Change.CREATED
            : fingerprint(previous) !== fingerprint(resource)
                ? Change.UPDATED
                : Change.UNCHANGED;

        this.#resources.set(identity, deepClone(resource));
        this.#owners.set(identity, application);

        return { identity, change };
    }

    prune(application, desiredIdentities) {
        const changes = [];

        for (const [identity, owner] of this.#owners) {
            if (
                owner === application &&
                !desiredIdentities.has(identity)
            ) {
                this.#resources.delete(identity);
                this.#owners.delete(identity);

                changes.push({
                    identity,
                    change: Change.DELETED
                });
            }
        }

        return changes;
    }

    simulateDrift(identity, field, value) {
        const resource = this.#resources.get(identity);

        if (!resource) {
            throw new GitOpsError(
                `Resource not found: ${identity}`
            );
        }

        resource.spec[field] = value;
    }

    get resources() {
        return [...this.#resources.entries()].map(
            ([identity, resource]) => ({
                identity,
                resource: deepClone(resource)
            })
        );
    }
}


class HealthEvaluator {
    evaluate(resources) {
        const failures = [];

        for (const resource of resources) {
            if (resource.kind !== 'Deployment') {
                continue;
            }

            const desired = resource.spec.replicas ?? 1;
            const available =
                resource.spec.availableReplicas ?? desired;

            if (available < desired) {
                failures.push({
                    resource: resource.name,
                    desired,
                    available
                });
            }
        }

        return {
            healthy: failures.length === 0,
            failures
        };
    }
}


class GitOpsController extends EventEmitter {
    #reconciliationQueue = Promise.resolve();
    #deploymentHistory = [];
    #validator = new ManifestValidator();
    #health = new HealthEvaluator();

    constructor(repository, cluster) {
        super();

        this.repository = repository;
        this.cluster = cluster;
    }

    /**
     * Serialize reconciliation to prevent concurrent
     * deployments from overwriting one another.
     */
    reconcile(application, options = {}) {
        const operation = this.#reconciliationQueue.then(
            () => this.#performReconciliation(
                application,
                options
            )
        );

        this.#reconciliationQueue = operation.catch(
            () => undefined
        );

        return operation;
    }

    async #performReconciliation(application, options) {
        const entry = options.commitId
            ? this.repository.getRevision(
                application.branch,
                options.commitId
            )
            : this.repository.getLatest(application.branch);

        const { revision, resources } = entry;

        this.#validator.validate(
            resources,
            application.namespace
        );

        const snapshot = this.cluster.snapshot();

        const record = {
            application: application.name,
            commitId: revision.commitId,
            startedAt: new Date().toISOString(),
            state: DeploymentState.RECONCILING,
            changes: [],
            error: null
        };

        this.emit('deployment:started', record);

        try {
            const desiredIdentities = new Set();

            for (const resource of resources) {
                const identity =
                    `${resource.namespace}/${resource.kind}/${resource.name}`;

                desiredIdentities.add(identity);
            }

            for (const resource of resources) {
                const result = await this.#retry(
                    () => this.cluster.apply(
                        application.name,
                        resource
                    ),
                    3
                );

                record.changes.push(result);

                this.emit('resource:applied', result);
            }

            if (application.prune) {
                const deleted = this.cluster.prune(
                    application.name,
                    desiredIdentities
                );

                record.changes.push(...deleted);

                for (const change of deleted) {
                    this.emit('resource:deleted', change);
                }
            }

            const health = this.#health.evaluate(resources);

            if (application.requireHealthy && !health.healthy) {
                throw new DeploymentError(
                    JSON.stringify(health.failures)
                );
            }

            record.state = DeploymentState.HEALTHY;
            record.completedAt = new Date().toISOString();

            this.#deploymentHistory.push(
                deepClone(record)
            );

            this.emit('deployment:healthy', record);

            return deepClone(record);

        } catch (error) {
            this.cluster.restore(snapshot);

            record.state = DeploymentState.FAILED;
            record.error = error.message;
            record.completedAt = new Date().toISOString();

            this.#deploymentHistory.push(
                deepClone(record)
            );

            this.emit('deployment:failed', record);

            throw new DeploymentError(
                `Reconciliation failed: ${error.message}`
            );
        }
    }

    async #retry(operation, maxAttempts) {
        let lastError;

        for (let attempt = 1; attempt <= maxAttempts; attempt++) {
            try {
                return await operation();
            } catch (error) {
                lastError = error;

                if (attempt === maxAttempts) {
                    break;
                }

                const delay = Math.min(
                    100 * (2 ** (attempt - 1)),
                    2000
                );

                await new Promise(
                    resolve => setTimeout(resolve, delay)
                );
            }
        }

        throw lastError;
    }

    detectDrift(application) {
        const { resources } = this.repository.getLatest(
            application.branch
        );

        const drift = [];

        for (const desired of resources) {
            const identity =
                `${desired.namespace}/${desired.kind}/${desired.name}`;

            const actual = this.cluster.get(identity);

            if (!actual) {
                drift.push({
                    identity,
                    type: 'MISSING'
                });
            } else if (
                fingerprint(actual) !== fingerprint(desired)
            ) {
                drift.push({
                    identity,
                    type: 'MODIFIED'
                });
            }
        }

        return drift;
    }

    async selfHeal(application) {
        if (!application.selfHeal) {
            return null;
        }

        const drift = this.detectDrift(application);

        if (drift.length === 0) {
            return null;
        }

        this.emit('drift:detected', drift);

        return this.reconcile(application);
    }

    async rollback(application, commitId) {
        return this.reconcile(application, {
            commitId
        });
    }

    get history() {
        return deepClone(this.#deploymentHistory);
    }
}


async function main() {
    const repository = new GitRepository(
        'https://git.example.com/platform/infrastructure.git'
    );

    const cluster = new Cluster();

    const controller = new GitOpsController(
        repository,
        cluster
    );

    const application = Object.freeze({
        name: 'inventory-api',
        branch: 'main',
        namespace: 'production',
        prune: true,
        selfHeal: true,
        requireHealthy: true
    });

    controller.on('deployment:started', event => {
        console.log(
            `[STARTED] ${event.commitId}`
        );
    });

    controller.on('deployment:healthy', event => {
        console.log(
            `[HEALTHY] ${event.application}`
        );
    });

    controller.on('deployment:failed', event => {
        console.error(
            `[FAILED] ${event.error}`
        );
    });

    controller.on('drift:detected', drift => {
        console.log('[DRIFT]', drift);
    });

    const manifests = [
        {
            kind: 'Deployment',
            name: 'inventory-api',
            namespace: 'production',
            spec: {
                replicas: 3,
                availableReplicas: 3,
                image: 'registry.example.com/inventory:v1.4.0'
            },
            labels: {
                app: 'inventory-api'
            }
        },
        {
            kind: 'Service',
            name: 'inventory-service',
            namespace: 'production',
            spec: {
                port: 80,
                targetPort: 8080
            }
        }
    ];

    const firstRevision = repository.commit(
        'main',
        'Deploy inventory API v1.4.0',
        manifests
    );

    console.log('\nInitial deployment');

    await controller.reconcile(application);

    console.log('\nIdempotency verification');

    const repeated = await controller.reconcile(application);

    console.log(
        'Changes:',
        repeated.changes.map(item => item.change)
    );

    console.log('\nSimulating manual drift');

    cluster.simulateDrift(
        'production/Deployment/inventory-api',
        'replicas',
        1
    );

    console.log(
        'Drift:',
        controller.detectDrift(application)
    );

    console.log('\nSelf-healing');

    await controller.selfHeal(application);

    console.log(
        'Restored replicas:',
        cluster.get(
            'production/Deployment/inventory-api'
        ).spec.replicas
    );

    console.log('\nDeployment history');

    for (const record of controller.history) {
        console.log(
            record.commitId,
            record.state,
            record.changes.length
        );
    }

    console.log('\nRollback');

    await controller.rollback(
        application,
        firstRevision.commitId
    );

    console.log('\nCluster resources');

    for (const entry of cluster.resources) {
        console.log(entry.identity, entry.resource.spec);
    }
}


if (require.main === module) {
    main().catch(error => {
        console.error(error);
        process.exitCode = 1;
    });
}

module.exports = {
    GitRepository,
    Cluster,
    GitOpsController,
    ManifestValidator,
    HealthEvaluator,
    DeploymentState,
    Change
};
