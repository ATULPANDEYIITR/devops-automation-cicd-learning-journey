"use strict";

/*
 * Kubernetes configuration management using Node.js.
 *
 * Demonstrates:
 * - ConfigMap and Secret resource modeling
 * - Environment configuration precedence
 * - Event-driven configuration updates
 * - Immutable resources
 * - Validation and policy evaluation
 * - Pod restart behavior
 * - Secret redaction
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const crypto = require("node:crypto");
const EventEmitter = require("node:events");
const fs = require("node:fs/promises");

class ConfigurationError extends Error {
    constructor(message) {
        super(message);
        this.name = "ConfigurationError";
    }
}

const ResourceKind = Object.freeze({
    CONFIG_MAP: "ConfigMap",
    SECRET: "Secret"
});

const PodState = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed"
});

function validateResourceName(name) {
    if (
        typeof name !== "string" ||
        !/^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$/.test(name)
    ) {
        throw new ConfigurationError(
            `Invalid Kubernetes resource name: ${name}`
        );
    }
}

function validateEnvironmentName(name) {
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(name)) {
        throw new ConfigurationError(
            `Invalid environment variable: ${name}`
        );
    }
}

function validateEntries(entries) {
    if (
        !entries ||
        typeof entries !== "object" ||
        Array.isArray(entries) ||
        Object.keys(entries).length === 0
    ) {
        throw new ConfigurationError(
            "Configuration data must be a non-empty object."
        );
    }

    for (const [key, value] of Object.entries(entries)) {
        if (!/^[A-Za-z0-9._-]+$/.test(key)) {
            throw new ConfigurationError(
                `Invalid configuration key: ${key}`
            );
        }

        if (typeof value !== "string") {
            throw new ConfigurationError(
                `Configuration value ${key} must be a string.`
            );
        }
    }
}

class KubernetesResource {
    constructor(kind, name, namespace, immutable = false) {
        validateResourceName(name);
        validateResourceName(namespace);

        this.kind = kind;
        this.name = name;
        this.namespace = namespace;
        this.immutable = immutable;
        this.resourceVersion = 1;
    }

    get identifier() {
        return `${this.namespace}/${this.name}`;
    }
}

class ConfigMap extends KubernetesResource {
    constructor(name, namespace, data, immutable = false) {
        super(
            ResourceKind.CONFIG_MAP,
            name,
            namespace,
            immutable
        );

        validateEntries(data);
        this.data = Object.freeze({ ...data });
    }

    get(key) {
        if (!Object.hasOwn(this.data, key)) {
            throw new ConfigurationError(
                `ConfigMap key ${key} does not exist.`
            );
        }

        return this.data[key];
    }
}

class Secret extends KubernetesResource {
    #data;

    constructor(name, namespace, values, immutable = false) {
        super(
            ResourceKind.SECRET,
            name,
            namespace,
            immutable
        );

        validateEntries(values);

        this.#data = new Map(
            Object.entries(values).map(
                ([key, value]) => [
                    key,
                    Buffer.from(value, "utf8")
                ]
            )
        );
    }

    get(key) {
        const value = this.#data.get(key);

        if (!value) {
            throw new ConfigurationError(
                `Secret key ${key} does not exist.`
            );
        }

        return value.toString("utf8");
    }

    fingerprint() {
        const hash = crypto.createHash("sha256");

        for (const [key, value] of [...this.#data.entries()].sort()) {
            hash.update(key);
            hash.update("\0");
            hash.update(value);
        }

        return hash.digest("hex");
    }

    toJSON() {
        return {
            kind: this.kind,
            name: this.name,
            namespace: this.namespace,
            immutable: this.immutable,
            data: "[REDACTED]"
        };
    }
}

class ResourceStore extends EventEmitter {
    #resources = new Map();

    register(resource) {
        const key = `${resource.kind}:${resource.identifier}`;
        const existing = this.#resources.get(key);

        if (existing?.immutable) {
            throw new ConfigurationError(
                `${resource.identifier} is immutable.`
            );
        }

        if (existing) {
            resource.resourceVersion =
                existing.resourceVersion + 1;
        }

        this.#resources.set(key, resource);

        this.emit("resourceChanged", {
            kind: resource.kind,
            identifier: resource.identifier,
            resourceVersion: resource.resourceVersion
        });
    }

    get(kind, namespace, name) {
        const key = `${kind}:${namespace}/${name}`;
        const resource = this.#resources.get(key);

        if (!resource) {
            throw new ConfigurationError(
                `Resource not found: ${key}`
            );
        }

        return resource;
    }
}

class EnvironmentResolver {
    static resolve({
        configMaps = [],
        secrets = [],
        explicit = {}
    }) {
        const result = Object.create(null);

        // ConfigMap references provide non-sensitive defaults.
        for (const mapping of configMaps) {
            for (const [envName, sourceKey] of Object.entries(
                mapping.keys ?? {}
            )) {
                validateEnvironmentName(envName);

                result[envName] =
                    mapping.resource.get(sourceKey);
            }
        }

        // Secret references supply sensitive values.
        for (const mapping of secrets) {
            for (const [envName, sourceKey] of Object.entries(
                mapping.keys ?? {}
            )) {
                validateEnvironmentName(envName);

                result[envName] =
                    mapping.resource.get(sourceKey);
            }
        }

        // Explicit container environment values have highest precedence.
        for (const [key, value] of Object.entries(explicit)) {
            validateEnvironmentName(key);

            if (typeof value !== "string") {
                throw new ConfigurationError(
                    `Environment value ${key} must be a string.`
                );
            }

            result[key] = value;
        }

        return Object.freeze({ ...result });
    }
}

class ApplicationPolicy {
    static validate(environment) {
        const required = [
            "DB_HOST",
            "DB_PORT",
            "DB_NAME",
            "DB_USER",
            "DB_PASSWORD"
        ];

        const missing = required.filter(
            key => !environment[key]
        );

        if (missing.length) {
            throw new ConfigurationError(
                `Missing settings: ${missing.join(", ")}`
            );
        }

        const port = Number(environment.DB_PORT);

        if (
            !Number.isInteger(port) ||
            port < 1 ||
            port > 65535
        ) {
            throw new ConfigurationError(
                "DB_PORT must be an integer from 1 to 65535."
            );
        }

        const allowedLevels = new Set([
            "DEBUG",
            "INFO",
            "WARNING",
            "ERROR",
            "CRITICAL"
        ]);

        if (
            !allowedLevels.has(
                environment.LOG_LEVEL ?? "INFO"
            )
        ) {
            throw new ConfigurationError(
                "Unsupported LOG_LEVEL."
            );
        }

        if (
            !["true", "false"].includes(
                environment.FEATURE_ENABLED ?? "false"
            )
        ) {
            throw new ConfigurationError(
                "FEATURE_ENABLED must be true or false."
            );
        }

        return Object.freeze({
            host: environment.DB_HOST,
            port,
            database: environment.DB_NAME,
            username: environment.DB_USER,
            password: environment.DB_PASSWORD,
            logLevel: environment.LOG_LEVEL ?? "INFO",
            featureEnabled:
                environment.FEATURE_ENABLED === "true"
        });
    }
}

class Pod extends EventEmitter {
    constructor(name, namespace) {
        super();

        validateResourceName(name);
        validateResourceName(namespace);

        this.name = name;
        this.namespace = namespace;
        this.state = PodState.PENDING;
        this.configuration = null;
        this.generation = 0;
    }

    async start(environment) {
        this.state = PodState.PENDING;
        this.emit("stateChanged", this.state);

        try {
            const configuration =
                ApplicationPolicy.validate(environment);

            this.configuration = configuration;
            this.generation++;
            this.state = PodState.RUNNING;

            this.emit("stateChanged", this.state);

            return {
                pod: this.name,
                state: this.state,
                generation: this.generation
            };
        } catch (error) {
            this.state = PodState.FAILED;
            this.emit("stateChanged", this.state);
            throw error;
        }
    }

    safeConfiguration() {
        if (!this.configuration) {
            return null;
        }

        return {
            ...this.configuration,
            password: "[REDACTED]"
        };
    }
}

class DeploymentController {
    constructor(store) {
        this.store = store;
        this.pods = new Map();

        store.on("resourceChanged", event => {
            console.log(
                "Resource event:",
                event.identifier,
                "version:",
                event.resourceVersion
            );
        });
    }

    createPod(name, namespace) {
        const pod = new Pod(name, namespace);

        pod.on("stateChanged", state => {
            console.log(`${pod.name}: ${state}`);
        });

        this.pods.set(name, pod);
        return pod;
    }

    async deploy(pod, environment) {
        return pod.start(environment);
    }
}

async function demonstrateFileConfiguration() {
    const file = `application-${process.pid}.json`;

    try {
        const settings = {
            application: "inventory-service",
            replicas: 3,
            environment: "production"
        };

        await fs.writeFile(
            file,
            JSON.stringify(settings, null, 2),
            { encoding: "utf8", mode: 0o600, flag: "wx" }
        );

        const loaded = JSON.parse(
            await fs.readFile(file, "utf8")
        );

        if (loaded.replicas !== 3) {
            throw new ConfigurationError(
                "Invalid file configuration."
            );
        }

        console.log("File configuration validated.");
    } finally {
        await fs.rm(file, { force: true });
    }
}

async function main() {
    const store = new ResourceStore();

    const configMap = new ConfigMap(
        "inventory-config",
        "production",
        {
            DB_HOST:
                "postgres.production.svc.cluster.local",
            DB_PORT: "5432",
            DB_NAME: "inventory",
            DB_USER: "inventory_app",
            LOG_LEVEL: "INFO",
            FEATURE_ENABLED: "true"
        }
    );

    const secret = new Secret(
        "inventory-credentials",
        "production",
        {
            DB_PASSWORD:
                "Example-Only-Password-Change-Me"
        }
    );

    store.register(configMap);
    store.register(secret);

    const resolvedEnvironment =
        EnvironmentResolver.resolve({
            configMaps: [{
                resource: store.get(
                    ResourceKind.CONFIG_MAP,
                    "production",
                    "inventory-config"
                ),
                keys: {
                    DB_HOST: "DB_HOST",
                    DB_PORT: "DB_PORT",
                    DB_NAME: "DB_NAME",
                    DB_USER: "DB_USER",
                    LOG_LEVEL: "LOG_LEVEL",
                    FEATURE_ENABLED: "FEATURE_ENABLED"
                }
            }],
            secrets: [{
                resource: store.get(
                    ResourceKind.SECRET,
                    "production",
                    "inventory-credentials"
                ),
                keys: {
                    DB_PASSWORD: "DB_PASSWORD"
                }
            }],
            explicit: {
                LOG_LEVEL: "DEBUG"
            }
        });

    const controller = new DeploymentController(store);
    const pod = controller.createPod(
        "inventory-api",
        "production"
    );

    await controller.deploy(pod, resolvedEnvironment);

    console.log(
        "Effective configuration:",
        pod.safeConfiguration()
    );

    // Updating a resource does not change an existing Pod's
    // already-resolved environment configuration.
    const updatedConfigMap = new ConfigMap(
        "inventory-config",
        "production",
        {
            ...configMap.data,
            LOG_LEVEL: "WARNING"
        }
    );

    store.register(updatedConfigMap);

    console.log(
        "Existing Pod configuration:",
        pod.configuration.logLevel
    );

    const refreshedEnvironment =
        EnvironmentResolver.resolve({
            configMaps: [{
                resource: updatedConfigMap,
                keys: {
                    DB_HOST: "DB_HOST",
                    DB_PORT: "DB_PORT",
                    DB_NAME: "DB_NAME",
                    DB_USER: "DB_USER",
                    LOG_LEVEL: "LOG_LEVEL",
                    FEATURE_ENABLED: "FEATURE_ENABLED"
                }
            }],
            secrets: [{
                resource: secret,
                keys: {
                    DB_PASSWORD: "DB_PASSWORD"
                }
            }]
        });

    await controller.deploy(pod, refreshedEnvironment);

    console.log(
        "Configuration after restart:",
        pod.safeConfiguration()
    );

    console.log(
        "Secret fingerprint:",
        secret.fingerprint().slice(0, 16)
    );

    try {
        await controller.deploy(pod, {
            ...refreshedEnvironment,
            DB_PORT: "99999"
        });
    } catch (error) {
        console.log(
            "Expected deployment failure:",
            error.message
        );
    }

    const immutableConfig = new ConfigMap(
        "locked-config",
        "production",
        { MODE: "strict" },
        true
    );

    store.register(immutableConfig);

    try {
        store.register(
            new ConfigMap(
                "locked-config",
                "production",
                { MODE: "permissive" }
            )
        );
    } catch (error) {
        console.log(
            "Expected immutability failure:",
            error.message
        );
    }

    await demonstrateFileConfiguration();
}

main().catch(error => {
    console.error("Fatal configuration error:", error.message);
    process.exitCode = 1;
});
