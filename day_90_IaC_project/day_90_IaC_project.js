"use strict";

/**
 * Infrastructure as Code Automation Engine
 *
 * Terraform: infrastructure lifecycle and dependency events.
 * Ansible: configuration convergence and host management.
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library.
 */

const { EventEmitter } = require("node:events");
const { spawn } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const path = require("node:path");


const InfrastructureState = Object.freeze({
    PLANNED: "PLANNED",
    APPLYING: "APPLYING",
    PROVISIONED: "PROVISIONED",
    FAILED: "FAILED",
    DESTROYED: "DESTROYED"
});

const ResourceAction = Object.freeze({
    CREATE: "create",
    UPDATE: "update",
    DELETE: "delete",
    REPLACE: "replace",
    NO_CHANGE: "no_change"
});

const ConfigurationState = Object.freeze({
    PENDING: "PENDING",
    APPLIED: "APPLIED",
    FAILED: "FAILED"
});


class AutomationError extends Error {
    constructor(message, code = "AUTOMATION_ERROR") {
        super(message);
        this.name = "AutomationError";
        this.code = code;
    }
}


function validateString(value, field) {
    if (
        typeof value !== "string" ||
        value.trim().length === 0
    ) {
        throw new AutomationError(
            `${field} must be a non-empty string`,
            "VALIDATION_ERROR"
        );
    }
}


function validateResource(resource) {
    validateString(resource.address, "Resource address");
    validateString(resource.type, "Resource type");

    if (!Object.values(ResourceAction).includes(resource.action)) {
        throw new AutomationError(
            `Unsupported action: ${resource.action}`
        );
    }

    if (!Array.isArray(resource.dependencies)) {
        throw new AutomationError(
            "Dependencies must be an array"
        );
    }
}


class InfrastructurePlan {

    constructor(resources) {
        if (!Array.isArray(resources)) {
            throw new AutomationError("Resources must be an array");
        }

        this.id = crypto.randomUUID();
        this.createdAt = new Date().toISOString();
        this.resources = resources.map(resource => ({
            ...resource,
            dependencies: [...(resource.dependencies || [])]
        }));

        this.validate();
    }

    validate() {
        const addresses = new Set();

        for (const resource of this.resources) {
            validateResource(resource);

            if (addresses.has(resource.address)) {
                throw new AutomationError(
                    `Duplicate resource: ${resource.address}`
                );
            }

            addresses.add(resource.address);
        }

        for (const resource of this.resources) {
            for (const dependency of resource.dependencies) {
                if (!addresses.has(dependency)) {
                    throw new AutomationError(
                        `Unknown dependency: ${dependency}`
                    );
                }
            }
        }
    }

    getSummary() {
        const counts = new Map();

        for (const action of Object.values(ResourceAction)) {
            counts.set(action, 0);
        }

        for (const resource of this.resources) {
            counts.set(
                resource.action,
                counts.get(resource.action) + 1
            );
        }

        return Object.fromEntries(counts);
    }
}


// ============================================================
// DEPENDENCY GRAPH
// ============================================================

class DependencyGraph {

    static order(resources) {
        const indegree = new Map();
        const dependents = new Map();

        for (const resource of resources) {
            indegree.set(resource.address, 0);
            dependents.set(resource.address, []);
        }

        for (const resource of resources) {
            for (const dependency of resource.dependencies) {
                indegree.set(
                    resource.address,
                    indegree.get(resource.address) + 1
                );

                dependents.get(dependency).push(resource.address);
            }
        }

        const queue = [];

        for (const [address, degree] of indegree) {
            if (degree === 0) {
                queue.push(address);
            }
        }

        const result = [];

        while (queue.length > 0) {
            const current = queue.shift();
            result.push(current);

            for (const dependent of dependents.get(current)) {
                const degree = indegree.get(dependent) - 1;
                indegree.set(dependent, degree);

                if (degree === 0) {
                    queue.push(dependent);
                }
            }
        }

        if (result.length !== resources.length) {
            throw new AutomationError(
                "Circular dependency detected",
                "DEPENDENCY_CYCLE"
            );
        }

        return result;
    }
}


// ============================================================
// TERRAFORM PLAN POLICY
// ============================================================

class TerraformPolicy {

    constructor({
        allowDeletion = false,
        allowReplacement = false,
        restrictedTypes = []
    } = {}) {
        this.allowDeletion = allowDeletion;
        this.allowReplacement = allowReplacement;
        this.restrictedTypes = new Set(restrictedTypes);
    }

    evaluate(plan) {
        const errors = [];

        for (const resource of plan.resources) {
            if (this.restrictedTypes.has(resource.type)) {
                errors.push(
                    `Restricted resource type: ${resource.type}`
                );
            }

            if (
                resource.action === ResourceAction.DELETE &&
                !this.allowDeletion
            ) {
                errors.push(
                    `Deletion approval required: ${resource.address}`
                );
            }

            if (
                resource.action === ResourceAction.REPLACE &&
                !this.allowReplacement
            ) {
                errors.push(
                    `Replacement approval required: ${resource.address}`
                );
            }
        }

        return {
            allowed: errors.length === 0,
            violations: errors
        };
    }
}


// ============================================================
// EVENT-DRIVEN DEPLOYMENT CONTROLLER
// ============================================================

class DeploymentController extends EventEmitter {

    constructor(policy) {
        super();

        this.policy = policy;
        this.state = InfrastructureState.PLANNED;
        this.audit = [];

        this.on("infrastructure:provisioned", event => {
            this.record("Terraform", "provisioned", event);
        });

        this.on("configuration:completed", event => {
            this.record("Ansible", "configured", event);
        });

        this.on("deployment:failed", event => {
            this.record("Deployment", "failed", event);
        });
    }

    record(component, operation, details) {
        this.audit.push({
            timestamp: new Date().toISOString(),
            component,
            operation,
            details
        });
    }

    async provision(plan, executor) {
        if (this.state !== InfrastructureState.PLANNED) {
            throw new AutomationError(
                `Cannot provision from state ${this.state}`
            );
        }

        const evaluation = this.policy.evaluate(plan);

        if (!evaluation.allowed) {
            throw new AutomationError(
                evaluation.violations.join("; "),
                "POLICY_REJECTED"
            );
        }

        const order = DependencyGraph.order(plan.resources);

        this.state = InfrastructureState.APPLYING;

        try {
            const result = await executor(plan, order);

            this.state = InfrastructureState.PROVISIONED;

            this.emit("infrastructure:provisioned", {
                planId: plan.id,
                resourceCount: plan.resources.length,
                result
            });

            return result;

        } catch (error) {
            this.state = InfrastructureState.FAILED;

            this.emit("deployment:failed", {
                component: "Terraform",
                message: error.message
            });

            throw error;
        }
    }

    assertProvisioned() {
        if (this.state !== InfrastructureState.PROVISIONED) {
            throw new AutomationError(
                "Configuration requires provisioned infrastructure"
            );
        }
    }
}


// ============================================================
// ANSIBLE HOST MODEL
// ============================================================

class ManagedHost {

    constructor({
        hostname,
        address,
        groups,
        desiredPackages,
        desiredServices
    }) {
        validateString(hostname, "Hostname");
        validateString(address, "Host address");

        if (!Array.isArray(groups) || groups.length === 0) {
            throw new AutomationError(
                "At least one Ansible group is required"
            );
        }

        this.hostname = hostname;
        this.address = address;
        this.groups = new Set(groups);

        this.desiredPackages = new Set(desiredPackages);
        this.desiredServices = new Set(desiredServices);

        this.installedPackages = new Set();
        this.runningServices = new Set();

        this.state = ConfigurationState.PENDING;
    }

    drift() {
        const difference = (expected, actual) =>
            [...expected].filter(item => !actual.has(item));

        return {
            missingPackages: difference(
                this.desiredPackages,
                this.installedPackages
            ),
            missingServices: difference(
                this.desiredServices,
                this.runningServices
            ),
            unexpectedPackages: difference(
                this.installedPackages,
                this.desiredPackages
            )
        };
    }
}


// ============================================================
// ANSIBLE INVENTORY
// ============================================================

class InventoryManager {

    constructor(hosts) {
        this.hosts = hosts;
        this.validate();
    }

    validate() {
        const hostnames = new Set();
        const addresses = new Set();

        for (const host of this.hosts) {
            if (hostnames.has(host.hostname)) {
                throw new AutomationError(
                    `Duplicate hostname: ${host.hostname}`
                );
            }

            if (addresses.has(host.address)) {
                throw new AutomationError(
                    `Duplicate IP: ${host.address}`
                );
            }

            hostnames.add(host.hostname);
            addresses.add(host.address);
        }
    }

    toJSON() {
        const inventory = {
            _meta: {
                hostvars: {}
            }
        };

        for (const host of this.hosts) {
            inventory._meta.hostvars[host.hostname] = {
                ansible_host: host.address
            };

            for (const group of host.groups) {
                inventory[group] ??= { hosts: [] };
                inventory[group].hosts.push(host.hostname);
            }
        }

        return inventory;
    }

    async export(filename) {
        await fs.writeFile(
            filename,
            JSON.stringify(this.toJSON(), null, 2),
            { encoding: "utf8", mode: 0o600 }
        );
    }
}


// ============================================================
// ANSIBLE CONFIGURATION CONVERGENCE
// ============================================================

class ConfigurationEngine {

    constructor() {
        this.events = [];
    }

    async configureHost(host) {
        const changes = [];

        try {
            for (const packageName of host.desiredPackages) {
                if (!host.installedPackages.has(packageName)) {
                    host.installedPackages.add(packageName);

                    changes.push({
                        task: "install_package",
                        target: packageName,
                        changed: true
                    });
                }
            }

            for (const service of host.desiredServices) {
                if (!host.runningServices.has(service)) {
                    host.runningServices.add(service);

                    changes.push({
                        task: "start_service",
                        target: service,
                        changed: true
                    });
                }
            }

            host.state = ConfigurationState.APPLIED;

            const result = {
                hostname: host.hostname,
                changedTasks: changes.length,
                tasks: changes
            };

            this.events.push(result);

            return result;

        } catch (error) {
            host.state = ConfigurationState.FAILED;

            throw new AutomationError(
                `Configuration failed on ${host.hostname}: ${error.message}`
            );
        }
    }

    async configureAll(hosts, concurrency = 2) {
        if (
            !Number.isInteger(concurrency) ||
            concurrency < 1
        ) {
            throw new AutomationError(
                "Concurrency must be a positive integer"
            );
        }

        const results = new Array(hosts.length);
        let nextIndex = 0;

        async function worker(engine) {
            while (true) {
                const index = nextIndex++;

                if (index >= hosts.length) {
                    return;
                }

                try {
                    results[index] = {
                        success: true,
                        result: await engine.configureHost(hosts[index])
                    };
                } catch (error) {
                    results[index] = {
                        success: false,
                        error: error.message
                    };
                }
            }
        }

        await Promise.all(
            Array.from(
                { length: Math.min(concurrency, hosts.length) },
                () => worker(this)
            )
        );

        return results;
    }
}


// ============================================================
// SAFE EXTERNAL COMMAND EXECUTION
// ============================================================

function executeCommand(
    executable,
    args,
    workingDirectory,
    timeout = 300000
) {
    const allowedExecutables = new Set([
        "terraform",
        "ansible-playbook",
        "ansible-inventory"
    ]);

    if (!allowedExecutables.has(executable)) {
        throw new AutomationError("Executable not permitted");
    }

    if (!Array.isArray(args)) {
        throw new AutomationError("Arguments must be an array");
    }

    return new Promise((resolve, reject) => {
        const child = spawn(executable, args, {
            cwd: path.resolve(workingDirectory),
            shell: false,
            windowsHide: true,
            stdio: ["ignore", "pipe", "pipe"]
        });

        let stdout = "";
        let stderr = "";
        let settled = false;

        const timer = setTimeout(() => {
            child.kill();
            finish(
                new AutomationError("Command execution timed out")
            );
        }, timeout);

        function finish(error, result) {
            if (settled) return;
            settled = true;
            clearTimeout(timer);

            if (error) reject(error);
            else resolve(result);
        }

        child.stdout.on("data", chunk => {
            stdout += chunk.toString();

            if (stdout.length > 5_000_000) {
                child.kill();
                finish(
                    new AutomationError("Output size limit exceeded")
                );
            }
        });

        child.stderr.on("data", chunk => {
            stderr += chunk.toString();

            if (stderr.length > 1_000_000) {
                child.kill();
                finish(
                    new AutomationError("Error output limit exceeded")
                );
            }
        });

        child.on("error", error => finish(error));

        child.on("close", code => {
            if (code !== 0) {
                finish(
                    new AutomationError(
                        `${executable} exited with ${code}: ${stderr}`
                    )
                );
                return;
            }

            finish(null, { stdout, stderr, code });
        });
    });
}


// ============================================================
// COMPLETE WORKFLOW
// ============================================================

async function main() {

    console.log("\n=== TERRAFORM + ANSIBLE ENGINE ===");

    const resources = [
        {
            address: "aws_vpc.main",
            type: "aws_vpc",
            action: ResourceAction.CREATE,
            dependencies: []
        },
        {
            address: "aws_subnet.application",
            type: "aws_subnet",
            action: ResourceAction.CREATE,
            dependencies: ["aws_vpc.main"]
        },
        {
            address: "aws_instance.application",
            type: "aws_instance",
            action: ResourceAction.CREATE,
            dependencies: ["aws_subnet.application"]
        }
    ];

    const plan = new InfrastructurePlan(resources);

    const policy = new TerraformPolicy({
        allowDeletion: false,
        allowReplacement: false,
        restrictedTypes: ["aws_iam_access_key"]
    });

    const controller = new DeploymentController(policy);

    console.log("\n1. Terraform plan");

    console.log(plan.getSummary());

    console.log("\n2. Dependency ordering");

    console.log(
        DependencyGraph.order(plan.resources)
    );

    console.log("\n3. Provisioning");

    await controller.provision(
        plan,
        async (validatedPlan, order) => {
            await Promise.resolve();

            return {
                planId: validatedPlan.id,
                appliedResources: order
            };
        }
    );

    const hosts = [
        new ManagedHost({
            hostname: "application-01",
            address: "10.20.1.10",
            groups: ["application", "production"],
            desiredPackages: ["nginx", "curl"],
            desiredServices: ["nginx"]
        }),
        new ManagedHost({
            hostname: "application-02",
            address: "10.20.1.11",
            groups: ["application", "production"],
            desiredPackages: ["nginx", "curl"],
            desiredServices: ["nginx"]
        })
    ];

    const inventory = new InventoryManager(hosts);

    console.log("\n4. Ansible inventory");

    console.log(
        JSON.stringify(inventory.toJSON(), null, 2)
    );

    console.log("\n5. Configuration automation");

    const engine = new ConfigurationEngine();

    const results = await engine.configureAll(hosts, 2);

    for (const result of results) {
        console.log(result);
    }

    if (results.some(result => !result.success)) {
        throw new AutomationError(
            "Configuration failed on at least one host"
        );
    }

    controller.emit("configuration:completed", {
        configuredHosts: hosts.length
    });

    console.log("\n6. Drift detection");

    for (const host of hosts) {
        console.log(host.hostname, host.drift());
    }

    console.log("\n7. Idempotency");

    const before = engine.events.reduce(
        (total, event) => total + event.changedTasks,
        0
    );

    await engine.configureAll(hosts, 2);

    const after = engine.events.reduce(
        (total, event) => total + event.changedTasks,
        0
    );

    if (before !== after) {
        throw new AutomationError(
            "Idempotency verification failed"
        );
    }

    console.log("Second execution introduced zero changes");

    console.log("\n8. Policy rejection test");

    const destructivePlan = new InfrastructurePlan([
        {
            address: "aws_instance.old",
            type: "aws_instance",
            action: ResourceAction.DELETE,
            dependencies: []
        }
    ]);

    const rejected = policy.evaluate(destructivePlan);

    console.log(rejected);

    if (rejected.allowed) {
        throw new AutomationError(
            "Destructive policy test failed"
        );
    }

    console.log("\n9. Audit events");

    console.log(
        JSON.stringify(controller.audit, null, 2)
    );

    console.log("\nDeployment completed successfully.");
}


main().catch(error => {
    console.error("DEPLOYMENT ERROR:", error.message);
    process.exitCode = 1;
});
