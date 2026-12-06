"use strict";

/**
 * Kubernetes Security Policy Evaluator
 *
 * Node.js 18+
 * Standard library only.
 *
 * Models:
 * - RBAC authorization
 * - ServiceAccount identity
 * - Role and ClusterRole bindings
 * - Pod security admission
 * - Event-driven audit records
 * - Asynchronous policy evaluation
 * - Policy versioning and validation
 */

const crypto = require("node:crypto");
const EventEmitter = require("node:events");

class PolicyError extends Error {
    constructor(message) {
        super(message);
        this.name = "PolicyError";
    }
}

class ValidationError extends PolicyError {
    constructor(message) {
        super(message);
        this.name = "ValidationError";
    }
}

class AuthorizationError extends PolicyError {
    constructor(message) {
        super(message);
        this.name = "AuthorizationError";
    }
}

const validName = /^[a-z0-9](?:[-a-z0-9.]*[a-z0-9])?$/;

function validateName(value, field) {
    if (
        typeof value !== "string" ||
        value.length > 253 ||
        !validName.test(value)
    ) {
        throw new ValidationError(`Invalid ${field}: ${value}`);
    }
}

function immutableRule(rule) {
    if (
        !Array.isArray(rule.apiGroups) ||
        !Array.isArray(rule.resources) ||
        !Array.isArray(rule.verbs) ||
        rule.apiGroups.length === 0 ||
        rule.resources.length === 0 ||
        rule.verbs.length === 0
    ) {
        throw new ValidationError("RBAC rule contains empty fields");
    }

    const allowedVerbs = new Set([
        "get", "list", "watch", "create", "update",
        "patch", "delete", "deletecollection", "*"
    ]);

    for (const verb of rule.verbs) {
        if (!allowedVerbs.has(verb)) {
            throw new ValidationError(`Invalid RBAC verb: ${verb}`);
        }
    }

    return Object.freeze({
        apiGroups: Object.freeze([...new Set(rule.apiGroups)]),
        resources: Object.freeze([...new Set(rule.resources)]),
        verbs: Object.freeze([...new Set(rule.verbs)]),
        resourceNames: Object.freeze([
            ...new Set(rule.resourceNames || [])
        ])
    });
}

class RBACRule {
    constructor(data) {
        Object.assign(this, immutableRule(data));
        Object.freeze(this);
    }

    matches(request) {
        return (
            (this.verbs.includes("*") ||
                this.verbs.includes(request.verb)) &&
            (this.apiGroups.includes("*") ||
                this.apiGroups.includes(request.apiGroup)) &&
            (this.resources.includes("*") ||
                this.resources.includes(request.resource)) &&
            (
                this.resourceNames.length === 0 ||
                this.resourceNames.includes(request.resourceName)
            )
        );
    }
}

class ServiceAccount {
    constructor({
        name,
        namespace,
        automountServiceAccountToken = false,
        imagePullSecrets = []
    }) {
        validateName(name, "ServiceAccount name");
        validateName(namespace, "namespace");

        this.name = name;
        this.namespace = namespace;
        this.automountServiceAccountToken =
            automountServiceAccountToken;
        this.imagePullSecrets = Object.freeze([...imagePullSecrets]);
        Object.freeze(this);
    }

    get identity() {
        return `system:serviceaccount:${this.namespace}:${this.name}`;
    }

    tokenMountAllowed(podOverride) {
        return podOverride ??
            this.automountServiceAccountToken;
    }
}

class Role {
    constructor({ name, namespace, rules }) {
        validateName(name, "Role name");
        validateName(namespace, "namespace");

        if (!Array.isArray(rules) || rules.length === 0) {
            throw new ValidationError("Role requires rules");
        }

        this.name = name;
        this.namespace = namespace;
        this.rules = Object.freeze(
            rules.map(rule => new RBACRule(rule))
        );

        Object.freeze(this);
    }
}

class ClusterRole {
    constructor({ name, rules }) {
        validateName(name, "ClusterRole name");

        if (!Array.isArray(rules) || rules.length === 0) {
            throw new ValidationError("ClusterRole requires rules");
        }

        this.name = name;
        this.rules = Object.freeze(
            rules.map(rule => new RBACRule(rule))
        );

        Object.freeze(this);
    }
}

class SecurityAudit extends EventEmitter {
    constructor(maxRecords = 10000) {
        super();
        this.maxRecords = maxRecords;
        this.records = [];
    }

    record(event) {
        const entry = Object.freeze({
            id: crypto.randomUUID(),
            timestamp: new Date().toISOString(),
            ...event
        });

        this.records.push(entry);

        if (this.records.length > this.maxRecords) {
            this.records.shift();
        }

        this.emit("security-event", entry);
        return entry;
    }

    report() {
        const denied = this.records.filter(
            item => !item.allowed
        ).length;

        return {
            total: this.records.length,
            allowed: this.records.length - denied,
            denied,
            records: [...this.records]
        };
    }
}

class KubernetesPolicyEngine {
    constructor() {
        this.roles = new Map();
        this.clusterRoles = new Map();
        this.serviceAccounts = new Map();
        this.roleBindings = [];
        this.clusterRoleBindings = [];
        this.audit = new SecurityAudit();
        this.policyVersion = 1;
    }

    namespaceKey(namespace, name) {
        return `${namespace}/${name}`;
    }

    registerRole(role) {
        const key = this.namespaceKey(
            role.namespace,
            role.name
        );

        if (this.roles.has(key)) {
            throw new ValidationError("Duplicate Role");
        }

        this.roles.set(key, role);
        this.policyVersion++;
    }

    registerClusterRole(role) {
        if (this.clusterRoles.has(role.name)) {
            throw new ValidationError("Duplicate ClusterRole");
        }

        this.clusterRoles.set(role.name, role);
        this.policyVersion++;
    }

    registerServiceAccount(account) {
        const key = this.namespaceKey(
            account.namespace,
            account.name
        );

        if (this.serviceAccounts.has(key)) {
            throw new ValidationError("Duplicate ServiceAccount");
        }

        this.serviceAccounts.set(key, account);
    }

    addRoleBinding(binding) {
        validateName(binding.name, "RoleBinding name");
        validateName(binding.namespace, "namespace");

        if (!Array.isArray(binding.subjects) ||
            binding.subjects.length === 0) {
            throw new ValidationError(
                "RoleBinding requires subjects"
            );
        }

        if (binding.roleKind === "Role") {
            const key = this.namespaceKey(
                binding.namespace,
                binding.roleName
            );

            if (!this.roles.has(key)) {
                throw new ValidationError(
                    "Referenced Role does not exist"
                );
            }
        } else if (binding.roleKind === "ClusterRole") {
            if (!this.clusterRoles.has(binding.roleName)) {
                throw new ValidationError(
                    "Referenced ClusterRole does not exist"
                );
            }
        } else {
            throw new ValidationError(
                "Unsupported role reference"
            );
        }

        this.roleBindings.push(Object.freeze({
            ...binding,
            subjects: Object.freeze(
                binding.subjects.map(s => Object.freeze({...s}))
            )
        }));

        this.policyVersion++;
    }

    addClusterRoleBinding(binding) {
        validateName(binding.name, "ClusterRoleBinding name");

        if (!this.clusterRoles.has(binding.clusterRoleName)) {
            throw new ValidationError(
                "Referenced ClusterRole does not exist"
            );
        }

        if (!Array.isArray(binding.subjects) ||
            binding.subjects.length === 0) {
            throw new ValidationError(
                "ClusterRoleBinding requires subjects"
            );
        }

        this.clusterRoleBindings.push(Object.freeze({
            ...binding,
            subjects: Object.freeze(
                binding.subjects.map(s => Object.freeze({...s}))
            )
        }));

        this.policyVersion++;
    }

    subjectMatches(actual, expected, groups = []) {
        if (expected.kind === "User") {
            return actual.kind === "User" &&
                actual.name === expected.name;
        }

        if (expected.kind === "Group") {
            return groups.includes(expected.name);
        }

        return (
            expected.kind === "ServiceAccount" &&
            actual.kind === "ServiceAccount" &&
            expected.name === actual.name &&
            expected.namespace === actual.namespace
        );
    }

    bindingMatches(binding, request) {
        return binding.subjects.some(subject =>
            this.subjectMatches(
                request.subject,
                subject,
                request.groups
            )
        );
    }

    async authorize(request) {
        await Promise.resolve();

        const {
            subject,
            verb,
            apiGroup,
            resource,
            namespace,
            resourceName = null,
            groups = []
        } = request;

        if (!subject || !subject.kind || !subject.name) {
            throw new ValidationError("Invalid RBAC subject");
        }

        if (
            !verb || !apiGroup && apiGroup !== "" ||
            !resource || !namespace
        ) {
            throw new ValidationError(
                "Incomplete authorization request"
            );
        }

        const normalized = {
            subject,
            verb,
            apiGroup,
            resource,
            namespace,
            resourceName,
            groups
        };

        let grantedBy = null;

        // RoleBindings grant namespace-scoped permissions.
        for (const binding of this.roleBindings) {
            if (binding.namespace !== namespace) continue;
            if (!this.bindingMatches(binding, normalized)) continue;

            const role = binding.roleKind === "Role"
                ? this.roles.get(
                    this.namespaceKey(
                        binding.namespace,
                        binding.roleName
                    )
                )
                : this.clusterRoles.get(binding.roleName);

            if (role && role.rules.some(
                rule => rule.matches(normalized)
            )) {
                grantedBy = `RoleBinding/${binding.name}`;
                break;
            }
        }

        // ClusterRoleBindings grant permissions cluster-wide.
        if (!grantedBy) {
            for (const binding of this.clusterRoleBindings) {
                if (!this.bindingMatches(binding, normalized)) {
                    continue;
                }

                const role = this.clusterRoles.get(
                    binding.clusterRoleName
                );

                if (role.rules.some(
                    rule => rule.matches(normalized)
                )) {
                    grantedBy =
                        `ClusterRoleBinding/${binding.name}`;
                    break;
                }
            }
        }

        const allowed = Boolean(grantedBy);

        this.audit.record({
            subject: subject.name,
            verb,
            resource,
            namespace,
            allowed,
            reason: grantedBy || "No matching RBAC rule",
            policyVersion: this.policyVersion
        });

        return {
            allowed,
            grantedBy,
            policyVersion: this.policyVersion
        };
    }

    async requireAuthorization(request) {
        const result = await this.authorize(request);

        if (!result.allowed) {
            throw new AuthorizationError(
                `Forbidden: ${request.verb} ${request.resource}`
            );
        }

        return result;
    }

    validateSecurityContext(context, location, errors) {
        if (context.privileged === true) {
            errors.push(`${location}: privileged execution`);
        }

        if (context.allowPrivilegeEscalation !== false) {
            errors.push(
                `${location}: privilege escalation must be false`
            );
        }

        if (context.runAsNonRoot !== true) {
            errors.push(`${location}: non-root execution required`);
        }

        if (context.runAsUser === 0) {
            errors.push(`${location}: UID 0 prohibited`);
        }

        if (context.readOnlyRootFilesystem !== true) {
            errors.push(`${location}: read-only root filesystem required`);
        }

        const dropped = new Set(context.capabilitiesDrop || []);
        if (!dropped.has("ALL")) {
            errors.push(`${location}: drop ALL capabilities`);
        }

        if ((context.capabilitiesAdd || []).length > 0) {
            errors.push(`${location}: added capabilities prohibited`);
        }

        if (!["RuntimeDefault", "Localhost"].includes(
            context.seccompProfile
        )) {
            errors.push(`${location}: invalid seccomp profile`);
        }
    }

    validatePod(pod) {
        const errors = [];

        validateName(pod.name, "Pod name");
        validateName(pod.namespace, "Pod namespace");

        if (!Array.isArray(pod.containers) ||
            pod.containers.length === 0) {
            errors.push("Pod must contain at least one container");
        }

        const accountKey = this.namespaceKey(
            pod.namespace,
            pod.serviceAccountName
        );

        const account = this.serviceAccounts.get(accountKey);

        if (!account) {
            errors.push("ServiceAccount does not exist");
        }

        if (pod.hostNetwork) {
            errors.push("Host networking prohibited");
        }

        if (pod.hostPID) {
            errors.push("Host PID namespace prohibited");
        }

        if (pod.hostIPC) {
            errors.push("Host IPC namespace prohibited");
        }

        if (pod.automountServiceAccountToken === true &&
            account &&
            !account.automountServiceAccountToken) {
            errors.push(
                "Pod overrides ServiceAccount token mounting policy"
            );
        }

        if (pod.securityContext) {
            this.validateSecurityContext(
                pod.securityContext,
                "Pod",
                errors
            );
        }

        for (const container of pod.containers || []) {
            if (!container.name || !container.image) {
                errors.push("Container name and image are required");
                continue;
            }

            this.validateSecurityContext(
                container.securityContext || {},
                `Container/${container.name}`,
                errors
            );
        }

        return {
            accepted: errors.length === 0,
            violations: [...new Set(errors)],
            serviceAccount: account
                ? account.identity
                : null
        };
    }

    async admitPod(pod) {
        const result = this.validatePod(pod);

        this.audit.record({
            subject: `system:serviceaccount:${pod.namespace}:${pod.serviceAccountName}`,
            verb: "admit",
            resource: "pods",
            namespace: pod.namespace,
            allowed: result.accepted,
            reason: result.accepted
                ? "Pod security validation passed"
                : result.violations.join("; "),
            policyVersion: this.policyVersion
        });

        if (!result.accepted) {
            throw new ValidationError(
                result.violations.join("; ")
            );
        }

        return result;
    }
}

function createRestrictedContext() {
    return {
        runAsUser: 10001,
        runAsGroup: 10001,
        runAsNonRoot: true,
        readOnlyRootFilesystem: true,
        allowPrivilegeEscalation: false,
        privileged: false,
        capabilitiesAdd: [],
        capabilitiesDrop: ["ALL"],
        seccompProfile: "RuntimeDefault"
    };
}

async function main() {
    const engine = new KubernetesPolicyEngine();

    engine.audit.on("security-event", event => {
        if (!event.allowed) {
            process.stderr.write(
                `[SECURITY ALERT] ${event.verb} ` +
                `${event.resource}: ${event.reason}\n`
            );
        }
    });

    engine.registerRole(new Role({
        name: "pod-reader",
        namespace: "production",
        rules: [{
            apiGroups: [""],
            resources: ["pods"],
            verbs: ["get", "list", "watch"]
        }]
    }));

    engine.registerClusterRole(new ClusterRole({
        name: "deployment-observer",
        rules: [{
            apiGroups: ["apps"],
            resources: ["deployments"],
            verbs: ["get", "list", "watch"]
        }]
    }));

    const account = new ServiceAccount({
        name: "api-worker",
        namespace: "production",
        automountServiceAccountToken: false
    });

    engine.registerServiceAccount(account);

    const worker = {
        kind: "ServiceAccount",
        name: "api-worker",
        namespace: "production"
    };

    engine.addRoleBinding({
        name: "api-pod-reader",
        namespace: "production",
        subjects: [worker],
        roleKind: "Role",
        roleName: "pod-reader"
    });

    engine.addClusterRoleBinding({
        name: "api-deployment-observer",
        subjects: [worker],
        clusterRoleName: "deployment-observer"
    });

    console.log("\nRBAC POLICY EVALUATION");

    const requests = [
        {
            verb: "get",
            apiGroup: "",
            resource: "pods",
            namespace: "production"
        },
        {
            verb: "delete",
            apiGroup: "",
            resource: "pods",
            namespace: "production"
        },
        {
            verb: "get",
            apiGroup: "apps",
            resource: "deployments",
            namespace: "production"
        },
        {
            verb: "get",
            apiGroup: "",
            resource: "secrets",
            namespace: "production"
        }
    ];

    for (const request of requests) {
        const result = await engine.authorize({
            ...request,
            subject: worker
        });

        console.log(
            `${request.verb.padEnd(8)} ` +
            `${request.resource.padEnd(12)} ` +
            `${result.allowed ? "ALLOWED" : "DENIED"}`
        );
    }

    console.log("\nSECURE POD ADMISSION");

    const securePod = {
        name: "api-service",
        namespace: "production",
        serviceAccountName: "api-worker",
        automountServiceAccountToken: false,
        hostNetwork: false,
        hostPID: false,
        hostIPC: false,
        securityContext: createRestrictedContext(),
        containers: [{
            name: "api",
            image: "registry.example.com/api:1.0.0",
            securityContext: createRestrictedContext()
        }]
    };

    const admission = await engine.admitPod(securePod);
    console.log("Accepted:", admission.accepted);
    console.log("Identity:", admission.serviceAccount);

    console.log("\nINSECURE POD ADMISSION");

    const insecurePod = {
        ...securePod,
        name: "unsafe-api",
        hostNetwork: true,
        securityContext: {
            runAsUser: 0,
            runAsNonRoot: false,
            readOnlyRootFilesystem: false,
            allowPrivilegeEscalation: true,
            privileged: true,
            capabilitiesAdd: ["SYS_ADMIN"],
            capabilitiesDrop: [],
            seccompProfile: "Unconfined"
        },
        containers: [{
            name: "api",
            image: "registry.example.com/api:latest",
            securityContext: {
                runAsUser: 0,
                runAsNonRoot: false,
                readOnlyRootFilesystem: false,
                allowPrivilegeEscalation: true,
                privileged: true,
                capabilitiesAdd: ["SYS_ADMIN"],
                capabilitiesDrop: [],
                seccompProfile: "Unconfined"
            }
        }]
    };

    try {
        await engine.admitPod(insecurePod);
    } catch (error) {
        console.log("Rejected:", error.message);
    }

    console.log("\nSERVICE ACCOUNT TOKEN POLICY");
    console.log({
        identity: account.identity,
        defaultTokenMount:
            account.automountServiceAccountToken,
        effectiveTokenMount:
            account.tokenMountAllowed(undefined)
    });

    console.log("\nSECURITY AUDIT");
    const report = engine.audit.report();

    console.log({
        total: report.total,
        allowed: report.allowed,
        denied: report.denied,
        policyVersion: engine.policyVersion
    });

    if (report.denied === 0) {
        throw new Error("Expected denied requests were not recorded");
    }

    console.log("\nALL POLICY EVALUATIONS COMPLETED");
}

main().catch(error => {
    console.error("Security engine failure:", error.message);
    process.exitCode = 1;
});
