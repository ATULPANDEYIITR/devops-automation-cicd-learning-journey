"use strict";

/*
 * Helm Chart and Release Engineering
 * Node.js 18+
 *
 * Event-driven release lifecycle and policy evaluation.
 *
 * Features:
 * - Chart and values validation
 * - Environment-specific configuration
 * - Deep configuration merging
 * - Template configuration inspection
 * - Immutable release snapshots
 * - Event-driven deployment lifecycle
 * - Release revision tracking
 * - Upgrade and rollback
 * - Atomic release policy checks
 * - Asynchronous deployment simulation
 *
 * No npm dependencies.
 */

const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const path = require("node:path");

class HelmError extends Error {
    constructor(message, code = "HELM_ERROR") {
        super(message);
        this.name = "HelmError";
        this.code = code;
    }
}

const ReleaseStatus = Object.freeze({
    PENDING: "pending",
    DEPLOYED: "deployed",
    FAILED: "failed",
    SUPERSEDED: "superseded",
    ROLLED_BACK: "rolled_back"
});

const CheckStatus = Object.freeze({
    PASSED: "passed",
    FAILED: "failed",
    UNKNOWN: "unknown"
});

function assert(condition, message) {
    if (!condition) {
        throw new HelmError(message, "VALIDATION_ERROR");
    }
}

function deepClone(value) {
    return structuredClone(value);
}

function deepFreeze(value) {
    if (
        value !== null &&
        typeof value === "object" &&
        !Object.isFrozen(value)
    ) {
        Object.freeze(value);

        for (const child of Object.values(value)) {
            deepFreeze(child);
        }
    }

    return value;
}

/*
 * Deep merge preserves nested configuration.
 * Arrays are replaced rather than merged by index.
 */
function deepMerge(base, override) {
    const result = deepClone(base);

    for (const [key, value] of Object.entries(override)) {
        if (
            value &&
            typeof value === "object" &&
            !Array.isArray(value) &&
            result[key] &&
            typeof result[key] === "object" &&
            !Array.isArray(result[key])
        ) {
            result[key] = deepMerge(result[key], value);
        } else {
            result[key] = deepClone(value);
        }
    }

    return result;
}

class Chart {
    constructor(metadata, defaults, templates) {
        this.metadata = deepFreeze(deepClone(metadata));
        this.defaults = deepFreeze(deepClone(defaults));
        this.templates = Object.freeze([...templates]);

        this.validate();
    }

    validate() {
        const m = this.metadata;

        assert(
            /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(m.name),
            "Invalid chart name"
        );

        assert(
            /^2\.\d+$/.test(m.apiVersion),
            "This chart requires Helm API v2"
        );

        assert(
            /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/.test(
                m.version
            ),
            "Invalid chart SemVer version"
        );

        assert(
            typeof m.appVersion === "string" &&
            m.appVersion.length > 0,
            "Application version is required"
        );

        assert(
            this.templates.length > 0,
            "A chart requires at least one template"
        );

        const names = new Set();

        for (const template of this.templates) {
            assert(
                typeof template === "string" &&
                template.endsWith(".yaml"),
                "Templates must have YAML filenames"
            );

            assert(!names.has(template), "Duplicate template filename");
            names.add(template);
        }

        validateValues(this.defaults);
    }

    getChartReference() {
        return `${this.metadata.name}-${this.metadata.version}`;
    }

    fingerprint() {
        return crypto
            .createHash("sha256")
            .update(JSON.stringify({
                metadata: this.metadata,
                defaults: this.defaults,
                templates: this.templates
            }))
            .digest("hex");
    }
}

function validateValues(values) {
    assert(
        Number.isInteger(values.replicaCount) &&
        values.replicaCount >= 1 &&
        values.replicaCount <= 100,
        "replicaCount must be an integer from 1 to 100"
    );

    assert(
        values.image &&
        typeof values.image.repository === "string" &&
        values.image.repository.length > 0,
        "Image repository is required"
    );

    assert(
        /^[a-zA-Z0-9][a-zA-Z0-9._/-]*$/.test(
            values.image.repository
        ),
        "Invalid image repository"
    );

    assert(
        /^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/.test(
            values.image.tag
        ),
        "Invalid image tag"
    );

    assert(
        ["ClusterIP", "NodePort", "LoadBalancer"].includes(
            values.service.type
        ),
        "Unsupported Kubernetes service type"
    );

    for (const key of ["port", "targetPort"]) {
        assert(
            Number.isInteger(values.service[key]) &&
            values.service[key] >= 1 &&
            values.service[key] <= 65535,
            `Invalid service ${key}`
        );
    }

    assert(
        ["development", "staging", "production"].includes(
            values.environment
        ),
        "Unsupported environment"
    );

    assert(
        values.resources &&
        values.resources.requests &&
        values.resources.limits,
        "Resource requests and limits are required"
    );
}

class ValuesManager {
    constructor(defaultValues) {
        validateValues(defaultValues);
        this.defaults = deepFreeze(deepClone(defaultValues));
    }

    resolve(environmentOverrides = {}, releaseOverrides = {}) {
        const resolved = deepMerge(
            this.defaults,
            environmentOverrides
        );

        const finalValues = deepMerge(
            resolved,
            releaseOverrides
        );

        validateValues(finalValues);

        return deepFreeze(finalValues);
    }
}

class TemplateInspector {
    constructor(chart) {
        this.chart = chart;
    }

    inspect(values, releaseName, namespace) {
        validateValues(values);

        assert(
            /^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$/.test(releaseName),
            "Invalid release name"
        );

        assert(
            /^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$/.test(namespace),
            "Invalid namespace"
        );

        const fullname = `${releaseName}-${this.chart.metadata.name}`
            .slice(0, 63)
            .replace(/-+$/, "");

        const labels = {
            "app.kubernetes.io/name": this.chart.metadata.name,
            "app.kubernetes.io/instance": releaseName,
            "app.kubernetes.io/version": this.chart.metadata.appVersion,
            "app.kubernetes.io/managed-by": "Helm",
            "helm.sh/chart": this.chart.getChartReference()
        };

        return {
            namespace,
            fullname,
            deployment: {
                name: fullname,
                replicas: values.replicaCount,
                image: `${values.image.repository}:${values.image.tag}`,
                labels,
                security: {
                    runAsNonRoot: true,
                    allowPrivilegeEscalation: false,
                    readOnlyRootFilesystem: true
                },
                resources: deepClone(values.resources)
            },
            service: {
                name: fullname,
                type: values.service.type,
                port: values.service.port,
                targetPort: values.service.targetPort,
                labels
            }
        };
    }
}

class ReleasePolicy {
    constructor(configuration = {}) {
        this.minimumReplicas = configuration.minimumReplicas ?? 1;
        this.requirePinnedImage = configuration.requirePinnedImage ?? true;
        this.requireResourceLimits = configuration.requireResourceLimits ?? true;
        this.requirePassingChecks = configuration.requirePassingChecks ?? true;
        this.productionRequiresManualApproval =
            configuration.productionRequiresManualApproval ?? true;
    }

    evaluate(context) {
        const reasons = [];
        const { values, checks, environment, approved } = context;

        if (values.replicaCount < this.minimumReplicas) {
            reasons.push("Replica count is below policy minimum");
        }

        if (
            this.requirePinnedImage &&
            ["latest", "stable"].includes(values.image.tag)
        ) {
            reasons.push("Mutable image tags are prohibited");
        }

        if (
            this.requireResourceLimits &&
            (!values.resources?.limits?.cpu ||
             !values.resources?.limits?.memory)
        ) {
            reasons.push("CPU and memory limits are required");
        }

        if (this.requirePassingChecks) {
            for (const [name, status] of Object.entries(checks)) {
                if (status !== CheckStatus.PASSED) {
                    reasons.push(`Required check not passed: ${name}`);
                }
            }
        }

        if (
            environment === "production" &&
            this.productionRequiresManualApproval &&
            !approved
        ) {
            reasons.push("Production approval is required");
        }

        return Object.freeze({
            eligible: reasons.length === 0,
            reasons: Object.freeze(reasons)
        });
    }
}

class ReleaseManager extends EventEmitter {
    #releases = new Map();
    #policies = new Map();
    #sequence = 0;

    constructor() {
        super();
    }

    registerEnvironment(name, policy) {
        assert(
            ["development", "staging", "production"].includes(name),
            "Invalid environment"
        );

        this.#policies.set(name, policy);
    }

    getRelease(name) {
        const history = this.#releases.get(name);

        if (!history || history.length === 0) {
            throw new HelmError("Release does not exist", "NOT_FOUND");
        }

        return history.at(-1);
    }

    getHistory(name) {
        const history = this.#releases.get(name);

        if (!history) {
            throw new HelmError("Release does not exist", "NOT_FOUND");
        }

        return history.map((release) => deepClone(release));
    }

    async deploy(options) {
        const {
            chart,
            releaseName,
            namespace,
            values,
            environment,
            checks,
            approved = false
        } = options;

        assert(chart instanceof Chart, "A valid Chart is required");

        const resolvedValues = new ValuesManager(
            chart.defaults
        ).resolve(values);

        const policy = this.#policies.get(environment);

        assert(policy, "Environment policy is not registered");

        const eligibility = policy.evaluate({
            values: resolvedValues,
            checks,
            environment,
            approved
        });

        if (!eligibility.eligible) {
            this.emit("deployment:rejected", {
                releaseName,
                reasons: eligibility.reasons
            });

            throw new HelmError(
                eligibility.reasons.join("; "),
                "POLICY_REJECTED"
            );
        }

        const existing = this.#releases.get(releaseName) ?? [];

        const revision = existing.length + 1;

        const deployment = new TemplateInspector(chart).inspect(
            resolvedValues,
            releaseName,
            namespace
        );

        const pending = {
            id: ++this.#sequence,
            releaseName,
            namespace,
            revision,
            chart: chart.getChartReference(),
            chartFingerprint: chart.fingerprint(),
            environment,
            values: deepClone(resolvedValues),
            manifest: deployment,
            status: ReleaseStatus.PENDING,
            createdAt: new Date().toISOString()
        };

        this.emit("release:pending", deepClone(pending));

        try {
            // Simulates an asynchronous Kubernetes deployment operation.
            await new Promise((resolve) => setImmediate(resolve));

            pending.status = ReleaseStatus.DEPLOYED;
            pending.deployedAt = new Date().toISOString();

            const previous = existing.at(-1);

            if (previous) {
                previous.status = ReleaseStatus.SUPERSEDED;
            }

            existing.push(pending);
            this.#releases.set(releaseName, existing);

            this.emit("release:deployed", deepClone(pending));

            return deepClone(pending);
        } catch (error) {
            pending.status = ReleaseStatus.FAILED;
            this.emit("release:failed", {
                releaseName,
                error: error.message
            });
            throw error;
        }
    }

    async rollback(releaseName, targetRevision) {
        const history = this.#releases.get(releaseName);

        assert(history && history.length > 0, "Unknown release");

        assert(
            Number.isInteger(targetRevision) &&
            targetRevision >= 1 &&
            targetRevision <= history.length,
            "Invalid rollback revision"
        );

        const target = history[targetRevision - 1];

        assert(
            target.status !== ReleaseStatus.FAILED,
            "Cannot roll back to a failed revision"
        );

        const current = history.at(-1);

        if (current.status === ReleaseStatus.DEPLOYED) {
            current.status = ReleaseStatus.SUPERSEDED;
        }

        const restored = {
            ...deepClone(target),
            id: ++this.#sequence,
            revision: history.length + 1,
            status: ReleaseStatus.ROLLED_BACK,
            rollbackTarget: targetRevision,
            createdAt: new Date().toISOString()
        };

        history.push(restored);

        this.emit("release:rolled-back", deepClone(restored));

        return deepClone(restored);
    }
}

function buildDefaultValues() {
    return {
        replicaCount: 2,
        image: {
            repository: "nginx",
            tag: "1.27",
            pullPolicy: "IfNotPresent"
        },
        service: {
            type: "ClusterIP",
            port: 80,
            targetPort: 8080
        },
        environment: "development",
        resources: {
            requests: {
                cpu: "100m",
                memory: "128Mi"
            },
            limits: {
                cpu: "500m",
                memory: "256Mi"
            }
        }
    };
}

async function demonstrate() {
    const chart = new Chart(
        {
            apiVersion: "2.0",
            name: "enterprise-web",
            version: "1.0.0",
            appVersion: "2.4.0",
            description: "Enterprise web deployment"
        },
        buildDefaultValues(),
        [
            "deployment.yaml",
            "service.yaml",
            "_helpers.tpl"
        ]
    );

    const manager = new ReleaseManager();

    manager.registerEnvironment(
        "development",
        new ReleasePolicy()
    );

    manager.registerEnvironment(
        "staging",
        new ReleasePolicy({
            minimumReplicas: 2
        })
    );

    manager.registerEnvironment(
        "production",
        new ReleasePolicy({
            minimumReplicas: 3,
            requirePinnedImage: true,
            requirePassingChecks: true,
            productionRequiresManualApproval: true
        })
    );

    manager.on("release:pending", (release) => {
        console.log(`PENDING: ${release.releaseName}`);
    });

    manager.on("release:deployed", (release) => {
        console.log(
            `DEPLOYED: ${release.releaseName}, revision ${release.revision}`
        );
    });

    manager.on("release:rejected", (event) => {
        console.error("REJECTED:", event.reasons);
    });

    manager.on("release:rolled-back", (release) => {
        console.log(
            `ROLLBACK: revision ${release.revision}`
        );
    });

    const checks = {
        chartValidation: CheckStatus.PASSED,
        imageSecurityScan: CheckStatus.PASSED,
        manifestValidation: CheckStatus.PASSED,
        deploymentTests: CheckStatus.PASSED
    };

    const release = await manager.deploy({
        chart,
        releaseName: "enterprise-web",
        namespace: "development",
        environment: "development",
        values: {
            replicaCount: 3,
            image: {
                tag: "1.28"
            }
        },
        checks
    });

    console.log("\nDEPLOYMENT MANIFEST");
    console.log(JSON.stringify(release.manifest, null, 2));

    const upgrade = await manager.deploy({
        chart,
        releaseName: "enterprise-web",
        namespace: "development",
        environment: "development",
        values: {
            replicaCount: 4
        },
        checks
    });

    console.log("\nUPGRADED RELEASE");
    console.log(upgrade.revision);

    const rollback = await manager.rollback(
        "enterprise-web",
        1
    );

    console.log("\nROLLBACK RESULT");
    console.log(rollback.status);

    console.log("\nRELEASE HISTORY");

    for (const item of manager.getHistory("enterprise-web")) {
        console.log(
            `Revision ${item.revision}: ${item.status}`
        );
    }

    try {
        await manager.deploy({
            chart,
            releaseName: "production-web",
            namespace: "production",
            environment: "production",
            values: {},
            checks,
            approved: false
        });
    } catch (error) {
        console.log("\nEXPECTED POLICY FAILURE");
        console.log(error.message);
    }

    // Chart integrity is based on deterministic metadata and values.
    console.log("\nCHART SHA-256");
    console.log(chart.fingerprint());
}

async function runTests() {
    const defaults = buildDefaultValues();

    validateValues(defaults);

    const manager = new ValuesManager(defaults);

    const resolved = manager.resolve(
        { replicaCount: 3 },
        { image: { tag: "1.28" } }
    );

    assert(resolved.replicaCount === 3, "Override failed");
    assert(resolved.image.tag === "1.28", "Nested merge failed");

    try {
        validateValues({
            ...defaults,
            replicaCount: 0
        });
        throw new Error("Invalid replicas were accepted");
    } catch (error) {
        assert(
            error.code === "VALIDATION_ERROR",
            "Unexpected validation failure"
        );
    }

    try {
        manager.resolve(
            {},
            { unknownOption: true }
        );
        // Unknown fields are retained by this generic merge model.
        // Chart-specific schema enforcement belongs to the chart.
    } catch (error) {
        throw error;
    }

    console.log("All JavaScript tests passed.");
}

async function main() {
    if (process.argv.includes("--test")) {
        await runTests();
    } else {
        await demonstrate();
    }
}

main().catch((error) => {
    console.error(`[${error.code ?? "ERROR"}] ${error.message}`);
    process.exitCode = 1;
});
