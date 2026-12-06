# Kubernetes Security Governance: RBAC, Service Accounts, and Security Contexts

## 1. Project Scope

This project implements a Kubernetes security governance model using five independent technical implementations:

- Python: repository-style security simulation using domain objects, authorization decisions, validation, and audit records.
- JavaScript: asynchronous and event-driven security policy evaluation.
- C++17: an efficient authorization and admission evaluation engine.
- Java 17: an enterprise-oriented governance architecture with immutable domain objects and service classes.
- PostgreSQL: a relational security governance database with authorization functions, admission procedures, constraints, triggers, and reporting views.

The implementations examine three distinct Kubernetes security mechanisms:

1. Role-Based Access Control (RBAC) determines which authenticated identities can perform operations on Kubernetes resources.
2. Service Accounts provide identities for workloads and other processes operating inside a cluster.
3. Security Contexts configure security-related properties of Pods and containers.

These mechanisms operate at different stages of workload security. They must be configured together rather than treated as substitutes for one another.

## 2. Kubernetes Security Architecture

Kubernetes security involves several layers.

| Layer | Responsibility |
|---|---|
| Authentication | Establishes the identity making an API request |
| Authorization | Determines whether that identity may perform the requested operation |
| Admission control | Evaluates whether an API object satisfies applicable admission policies |
| Service Accounts | Provide workload identities |
| Security Contexts | Configure process and container security properties |
| Network policies | Restrict permitted network communication |
| Audit logging | Records API activity and security decisions |
| Runtime security | Detects or restricts unsafe behavior during execution |

The implementations focus on RBAC, Service Accounts, and Security Contexts, while using admission evaluation and auditing to demonstrate their interaction.

A simplified workload security flow is:

    User or Workload
           |
           v
    Authentication
           |
           v
    RBAC Authorization
           |
           v
    Admission Evaluation
           |
           v
    Pod Security Validation
           |
           v
    Pod Scheduling and Execution
           |
           v
    Runtime Monitoring and Audit

Authentication, authorization, and admission are separate controls. A successful authorization decision does not establish that a Pod is safe to run.

## 3. Role-Based Access Control

### 3.1 RBAC terminology

RBAC associates subjects with permissions through role bindings.

The principal objects are:

| Object | Purpose |
|---|---|
| Role | Defines permissions within a namespace |
| ClusterRole | Defines reusable permissions at cluster scope |
| RoleBinding | Grants a Role or ClusterRole to subjects within a namespace |
| ClusterRoleBinding | Grants a ClusterRole to subjects across the cluster |
| Subject | Identifies a user, group, or ServiceAccount |
| Rule | Defines permitted API groups, resources, and verbs |

A subject represents the identity receiving permissions. A rule represents the permissions available through the referenced role.

### 3.2 API groups, resources, and verbs

A Kubernetes authorization rule uses three principal dimensions.

- API group identifies the API group containing a resource.
- Resource identifies the Kubernetes object type.
- Verb identifies the requested operation.

Examples include:

| API group | Resource | Verb | Operation |
|---|---|---|---|
| Core group | pods | get | Retrieve one Pod |
| Core group | pods | list | List Pods |
| Core group | pods | watch | Observe changes |
| Core group | secrets | get | Retrieve a Secret |
| apps | deployments | create | Create a Deployment |
| apps | deployments | update | Modify a Deployment |

The core API group is represented by an empty string.

A wildcard permission is represented by `*`. Wildcards can grant extensive permissions and should be avoided when narrower rules are sufficient.

Resource-name restrictions can limit permissions to specific named resources.

### 3.3 Role and ClusterRole

A Role is namespace-scoped.

A Role created in the `production` namespace does not independently grant permissions in `development`.

A ClusterRole is a cluster-level permission definition. It can describe permissions for cluster-scoped resources or namespace-scoped resources.

A ClusterRole does not automatically grant access. It must be associated with subjects through an appropriate binding.

A ClusterRole can also be referenced by a RoleBinding. In that situation, the resulting grant is restricted to the namespace of the RoleBinding.

### 3.4 RoleBinding and ClusterRoleBinding

The distinction is important:

| Property | RoleBinding | ClusterRoleBinding |
|---|---|---|
| Subject | User, group, or ServiceAccount | User, group, or ServiceAccount |
| Role reference | Role or ClusterRole | ClusterRole |
| Permission scope | One namespace | Cluster-wide |
| Typical use | Application workload access | Cluster-wide operational access |

For example, an application ServiceAccount can receive permission to list Pods in `production` without receiving permission to list Pods in every namespace.

A ClusterRoleBinding would create a broader grant.

### 3.5 Authorization evaluation

The implementations use additive RBAC evaluation.

A request is represented by:

- Subject
- Verb
- API group
- Resource
- Namespace
- Optional resource name

The evaluator searches the applicable RoleBindings and ClusterRoleBindings.

If a matching rule grants the operation, the request is authorized.

If no matching rule exists, the request is denied.

Kubernetes RBAC does not provide explicit deny rules. A separate matching role cannot be used to cancel a permission granted through another binding.

The Python, JavaScript, C++, and Java implementations model this behavior.

The PostgreSQL `authorize_request` function performs corresponding relational evaluation.

### 3.6 Least privilege

Least privilege means providing only the permissions required for a workload or user to perform its assigned responsibilities.

For an API workload that only needs to discover Pods, an appropriate permission set might contain:

| Resource | Permitted verbs |
|---|---|
| pods | get, list, watch |

It should not automatically receive permissions to:

- Create Secrets
- Delete Pods
- Modify Roles
- Create ClusterRoleBindings
- Modify other namespaces
- Access unrelated resources

The implementations include positive and negative authorization tests to demonstrate this distinction.

## 4. Service Accounts

### 4.1 Purpose

A ServiceAccount is a Kubernetes identity intended for processes running inside a cluster.

Applications, controllers, operators, and automated workloads can use ServiceAccounts when interacting with the Kubernetes API.

A Pod normally uses the ServiceAccount assigned through its Pod specification. If no ServiceAccount is specified, Kubernetes normally uses the namespace's `default` ServiceAccount.

A ServiceAccount is not a user account and should not be treated as a human administrator identity.

### 4.2 ServiceAccount identity

A ServiceAccount identity follows this structure:

    system:serviceaccount:<namespace>:<service-account-name>

For example:

    system:serviceaccount:production:api-worker

This identity can be associated with Roles and ClusterRoles through bindings.

The implementations represent the namespace and ServiceAccount name as separate attributes to prevent accidental identity collisions.

### 4.3 Token mounting

Kubernetes supports projected ServiceAccount tokens for workload authentication.

Automatic token mounting can be controlled at the ServiceAccount and Pod levels.

The relevant fields are:

- `automountServiceAccountToken` on a ServiceAccount.
- `automountServiceAccountToken` on a Pod.

A ServiceAccount can disable automatic token mounting by default.

A Pod can explicitly configure token mounting. The effective behavior must be evaluated according to Kubernetes field precedence.

The demonstration uses a disabled-by-default configuration.

Disabling automatic mounting reduces unnecessary credential exposure for applications that do not need Kubernetes API access.

It does not replace RBAC. A workload that does not mount an API token should still have an appropriately restricted identity configuration.

### 4.4 Token security

ServiceAccount tokens are credentials and must be protected.

Operational controls include:

- Avoid embedding tokens in container images.
- Avoid storing credentials in source repositories.
- Prefer short-lived projected tokens.
- Limit token distribution to processes that require them.
- Avoid unnecessary Secret access.
- Review ServiceAccount permissions.
- Rotate or revoke credentials when exposure is suspected.
- Audit unusual API activity.

The PostgreSQL implementation stores ServiceAccount metadata and secret references, not actual credential values.

### 4.5 ServiceAccount and RBAC relationship

A ServiceAccount supplies an identity.

RBAC determines what that identity can do.

These are separate operations.

For example:

    ServiceAccount: api-worker
    Namespace: production

    Role: pod-reader
    Permissions: get, list, watch pods

    RoleBinding: api-pod-reader
    Subject: api-worker

The binding connects the identity with the permission definition.

Creating a ServiceAccount alone does not provide broad API permissions.

## 5. Kubernetes Security Contexts

### 5.1 Purpose

A SecurityContext defines security-related execution settings for a Pod or container.

Pod-level settings provide defaults or configure Pod-wide behavior. Container-level settings configure individual containers.

A container-level setting can override an applicable Pod-level setting.

The actual effective configuration depends on the specific field and Kubernetes API semantics.

### 5.2 User and group identities

Important fields include:

| Field | Purpose |
|---|---|
| runAsUser | Configures the process user ID |
| runAsGroup | Configures the primary group ID |
| runAsNonRoot | Requires non-root execution |
| fsGroup | Controls group ownership behavior for supported mounted volumes |

Running containers as non-root reduces the impact of application compromise.

A numeric user ID should be selected based on the container image and its filesystem requirements.

The examples use UID and GID `10001`.

A non-root configuration should be tested against actual image permissions and mounted volumes.

### 5.3 Privilege escalation

The `allowPrivilegeEscalation` field controls whether a process can gain additional privileges through mechanisms such as set-user-ID executables.

A restrictive configuration uses:

    allowPrivilegeEscalation: false

This setting does not independently guarantee that a container has no dangerous privileges. Other security settings must also be evaluated.

### 5.4 Privileged containers

The `privileged` field controls whether a container runs in privileged mode.

Privileged containers have substantially broader access to host resources.

They can undermine container isolation and increase the consequences of application compromise.

For ordinary application workloads:

    privileged: false

is the appropriate baseline.

### 5.5 Linux capabilities

Linux capabilities divide traditional root privileges into separate units.

Examples include:

- `NET_ADMIN`
- `NET_RAW`
- `SYS_ADMIN`
- `SYS_PTRACE`

A restrictive configuration drops unnecessary capabilities.

A common baseline is:

    capabilities:
      drop:
        - ALL

Specific capabilities should only be added when a documented workload requirement exists.

Adding `SYS_ADMIN` or other powerful capabilities without a clear requirement increases risk.

### 5.6 Read-only root filesystem

The `readOnlyRootFilesystem` field controls whether the container root filesystem is mounted read-only.

A restrictive configuration uses:

    readOnlyRootFilesystem: true

Applications that require writable storage should use appropriately configured volumes.

Common examples include:

- Temporary working directories
- Application-generated files
- Runtime caches
- Explicitly managed application data

A read-only root filesystem limits opportunities for an attacker to modify executable files or persist changes inside the container filesystem.

### 5.7 Seccomp

Seccomp restricts the system calls available to processes.

Kubernetes supports seccomp profiles including:

| Profile | Meaning |
|---|---|
| RuntimeDefault | Uses the container runtime's default profile |
| Localhost | Uses a locally available profile |
| Unconfined | Disables seccomp restrictions |

A typical restrictive configuration is:

    seccompProfile:
      type: RuntimeDefault

Localhost profiles require the appropriate profile to be installed and maintained on the nodes.

### 5.8 Pod-level and container-level configuration

Pod-level security settings can establish common execution requirements.

Container-level settings can establish more specific restrictions.

Every regular application container should be evaluated.

Production policies should also account for:

- Init containers
- Ephemeral containers
- Sidecars
- Debug containers
- Volume configuration
- Host namespace settings

The demonstration focuses on regular containers and the primary SecurityContext fields.

## 6. Pod Security Admission

Pod Security Admission provides a Kubernetes mechanism for enforcing Pod security standards at namespace scope.

Kubernetes defines three Pod Security Standards:

| Standard | Purpose |
|---|---|
| Privileged | Unrestricted policy |
| Baseline | Prevents known privilege escalations |
| Restricted | Applies stronger workload isolation requirements |

The Restricted standard imposes stricter requirements on container execution, capabilities, privilege escalation, seccomp, and other settings.

The exact requirements depend on the Kubernetes version and applicable policy configuration.

Pod Security Admission supports three enforcement modes:

- `enforce`: Rejects Pods that violate the selected standard.
- `audit`: Records violations without rejecting the request.
- `warn`: Reports violations to the requesting client.

Namespace labels can configure the applicable Pod Security Standard and version.

The source programs implement a simplified restrictive validation model for educational policy evaluation. They are not complete implementations of Kubernetes Pod Security Admission.

The PostgreSQL policy model similarly represents selected security controls rather than every official Restricted profile requirement.

## 7. Relationship Between the Three Security Mechanisms

The mechanisms address different security questions.

| Mechanism | Security question |
|---|---|
| RBAC | What can this identity do through the Kubernetes API? |
| ServiceAccount | Which workload identity is being used? |
| SecurityContext | Under which operating-system security settings does the workload execute? |

Consider an application running in the `production` namespace.

Its security configuration can be represented as:

    Pod: api-service
        |
        +-- ServiceAccount: api-worker
        |       |
        |       +-- RoleBinding: api-pod-reader
        |               |
        |               +-- Role: pod-reader
        |                       |
        |                       +-- get pods
        |                       +-- list pods
        |                       +-- watch pods
        |
        +-- Pod SecurityContext
        |       |
        |       +-- Non-root execution
        |       +-- Read-only root filesystem
        |       +-- Restricted privileges
        |
        +-- Container SecurityContext
                |
                +-- UID 10001
                +-- No privilege escalation
                +-- Drop ALL capabilities
                +-- RuntimeDefault seccomp

A workload can have a valid ServiceAccount but excessive RBAC permissions.

A workload can have restrictive RBAC permissions but execute as root.

A workload can use a restrictive SecurityContext but access sensitive API resources through an unnecessarily privileged ServiceAccount.

Security requires all three controls to be evaluated independently.

## 8. Python Implementation

The Python implementation uses dataclasses and enumerations to represent Kubernetes security objects.

### 8.1 Domain objects

The main objects are:

- `Subject`
- `PolicyRule`
- `Role`
- `ClusterRole`
- `RoleBinding`
- `ClusterRoleBinding`
- `ServiceAccount`
- `SecurityContext`
- `Container`
- `Pod`
- `AuditEvent`

The `KubernetesSecurityEngine` manages the in-memory registry.

### 8.2 Authorization algorithm

The authorization algorithm performs the following operations:

1. Receive a subject and API request.
2. Identify applicable RoleBindings.
3. Match the requesting subject.
4. Resolve the referenced Role or ClusterRole.
5. Evaluate the rule against the requested verb, API group, and resource.
6. Evaluate an optional resource-name restriction.
7. Check ClusterRoleBindings if no namespace binding grants access.
8. Record the decision.
9. Return the authorization result.

The model uses additive authorization.

A matching rule grants access. Missing permissions result in denial.

### 8.3 Pod validation

The Pod validator evaluates:

- ServiceAccount existence
- Host networking
- Host PID namespace
- Host IPC namespace
- Privileged execution
- Non-root execution
- Privilege escalation
- Read-only root filesystem
- Linux capabilities
- Seccomp profile

Violations are collected instead of stopping at the first error.

This approach provides a more useful security report.

### 8.4 Error handling

Custom exceptions distinguish:

- Invalid configuration
- Authorization failures
- Missing referenced resources
- General security-policy errors

The demonstration includes positive and negative authorization tests and secure and insecure Pod configurations.

### 8.5 Complexity

Let:

- R represent the number of registered roles.
- B represent the number of bindings.
- P represent the number of rules evaluated.
- C represent the number of containers in a Pod.

The basic in-memory authorization implementation scans bindings and their rules.

Its worst-case evaluation cost is proportional to the applicable bindings and rules.

Pod validation takes approximately O(C) time because each container is checked independently.

A production implementation should use indexed lookups and cache carefully versioned authorization data.

## 9. JavaScript Implementation

The JavaScript implementation provides an asynchronous and event-driven policy evaluation architecture.

### 9.1 Asynchronous authorization

The authorization service uses an asynchronous method.

This provides an appropriate integration point for future API requests, remote identity providers, external policy services, and audit delivery.

The current implementation uses an in-memory registry and does not require external services.

### 9.2 Maps and policy registries

The implementation uses:

- `Map` for roles, ClusterRoles, and ServiceAccounts.
- Arrays for binding collections.
- `Set` for deduplicated permissions.
- Immutable objects for registered policy definitions.

Map-based lookup avoids repeatedly searching the entire registry for individual role references.

### 9.3 Event-driven auditing

`SecurityAudit` extends Node.js `EventEmitter`.

Every authorization or admission decision produces an event.

Listeners can observe events and react to denied requests.

This demonstrates how a security monitoring system can separate policy evaluation from audit processing.

The audit buffer is bounded to prevent unlimited in-memory growth.

Production systems should forward audit events to durable storage and monitoring infrastructure.

### 9.4 Policy versioning

Every registered role or binding changes the policy version.

Authorization results contain the version used for evaluation.

This provides a basic mechanism for correlating decisions with policy changes.

A production implementation would also need transactional updates, policy snapshots, cache invalidation, and concurrency controls.

### 9.5 Admission evaluation

The JavaScript validator checks the ServiceAccount and selected Pod and container security settings.

It returns an admission result containing:

- Accepted status
- Security violations
- ServiceAccount identity

The asynchronous admission method rejects invalid Pods through a custom exception.

## 10. C++17 Implementation

The C++ implementation focuses on a compact repository of domain objects and a deterministic authorization engine.

### 10.1 Domain modeling

The program uses:

- Structs for Kubernetes resources.
- Enums for subject types and authorization decisions.
- Maps for role registries.
- Vectors for binding collections and audit events.
- Sets for verbs, resources, API groups, and capabilities.

The domain objects separate policy definitions from authorization requests.

### 10.2 Authorization engine

The `KubernetesGovernanceEngine` evaluates authorization requests.

Its private helper functions handle:

- Subject matching
- Binding matching
- Rule evaluation
- Audit recording

Public methods provide controlled operations for registering security objects and evaluating requests.

### 10.3 Admission engine

The Pod validator checks security properties at both Pod and container levels.

It returns a list of violations.

The admission method rejects Pods when any security violation exists.

### 10.4 Performance characteristics

The C++ implementation uses ordered maps and sets.

Typical map lookups have logarithmic complexity in the number of registered objects.

Set membership checks are logarithmic in the number of entries.

Rule evaluation is linear in the number of rules associated with a role.

This provides predictable behavior for the demonstration.

Large-scale authorization systems should consider hash-based indexes, immutable policy snapshots, and workload-specific caching.

### 10.5 Failure handling

Invalid names, missing roles, empty bindings, missing images, and unsafe security configurations are handled through exceptions.

The demonstration checks that unauthorized Secret creation is rejected and valid Pod listing is permitted.

## 11. Java 17 Enterprise Implementation

The Java implementation separates registry management, authorization, auditing, and Pod admission.

### 11.1 Immutable domain types

Java records represent:

- Subjects
- Access requests
- Rules
- Roles
- ClusterRoles
- Bindings
- ServiceAccounts
- Security contexts
- Containers
- Pods
- Audit events
- Admission results

Immutable collections prevent callers from changing registered policy definitions through retained mutable references.

### 11.2 Registry service

`KubernetesRegistry` manages the security configuration.

It maintains separate registries for:

- Namespaced Roles
- ClusterRoles
- ServiceAccounts
- RoleBindings
- ClusterRoleBindings

It also maintains a policy version.

### 11.3 Authorization service

`RBACAuthorizationService` evaluates requests using the registered policies.

It separates identity matching from permission matching.

The authorization service records every decision through `AuditService`.

### 11.4 Admission service

`PodSecurityPolicy` validates the Pod configuration.

`PodAdmissionService` converts the validation outcome into an explicit state:

- `PENDING`
- `ACCEPTED`
- `REJECTED`

The admission service also records the decision in the audit registry.

### 11.5 Enterprise design decisions

The implementation uses:

- Interfaces for role definitions.
- Records for immutable domain objects.
- Concurrent collections for registry access.
- Atomic counters for policy versions.
- Custom exceptions for failure classification.
- Stream operations for matching and reporting.
- Separate services for policy evaluation and audit processing.

The model is suitable for illustrating enterprise service boundaries.

It is not a replacement for Kubernetes API server authorization or admission plugins.

## 12. PostgreSQL Database Architecture

The PostgreSQL implementation stores security configuration and evaluation results in relational form.

### 12.1 Main relationships

The database models:

    Clusters
       |
       +-- Namespaces
               |
               +-- ServiceAccounts
               |       |
               |       +-- Principals
               |
               +-- Roles
               |       |
               |       +-- RBAC Rules
               |
               +-- RoleBindings
               |       |
               |       +-- Binding Subjects
               |
               +-- Pods
                       |
                       +-- Containers
                       |
                       +-- Security Contexts
                       |
                       +-- Admission Violations

    Clusters
       |
       +-- ClusterRoles
       |       |
       |       +-- RBAC Rules
       |
       +-- ClusterRoleBindings
               |
               +-- Binding Subjects

### 12.2 Referential integrity

Foreign keys enforce relationships between clusters, namespaces, identities, roles, bindings, and workloads.

Check constraints enforce structural rules.

Examples include:

- Exactly one role reference in a binding.
- Exactly one binding reference in a binding-subject record.
- Positive user and group identifiers.
- Valid security profile names.
- Nonempty RBAC rule arrays.

These checks prevent several invalid database states.

### 12.3 Authorization function

The `authorize_request` function performs database-backed authorization evaluation.

It checks:

- Principal availability
- Namespace RoleBindings
- ClusterRoleBindings
- API groups
- Resources
- Verbs
- Resource-name restrictions

It returns an authorization result and an explanatory reason.

The function models authorization for direct principal bindings. A production implementation must also resolve group memberships, ServiceAccount namespace constraints, Kubernetes default groups, and authentication-derived identities.

### 12.4 Admission procedure

The `evaluate_pod_admission` procedure performs several operations inside a database transaction:

1. Locks the target Pod row.
2. Verifies that the Pod exists.
3. Verifies that the policy is active.
4. Removes previous violations for the Pod.
5. Checks host namespace configuration.
6. Checks ServiceAccount availability.
7. Checks token-mount overrides.
8. Evaluates every stored security context.
9. Records violations.
10. Updates the Pod admission state.
11. Creates an audit record.

The procedure uses a row lock to reduce concurrent updates to the same Pod admission record.

### 12.5 Triggers

The `trg_pod_admission_audit` trigger observes admission-state changes.

It records transitions such as:

    PENDING -> ACCEPTED

    PENDING -> REJECTED

This keeps the audit record associated with the state transition.

### 12.6 Reporting views

Three views provide commonly required operational information:

| View | Purpose |
|---|---|
| v_service_account_inventory | ServiceAccount inventory and token configuration |
| v_pod_security_report | Pod admission states and violation counts |
| v_security_denials | Denied security operations |

The additional queries examine RBAC assignments, ServiceAccount exposure, Pod violations, and audit statistics.

### 12.7 Transaction behavior

The script uses transactions for consistent sample-data creation.

The admission procedure executes its database modifications within the caller's transaction.

If the procedure fails, its changes can be rolled back.

The sample validation section also demonstrates savepoint handling.

### 12.8 Database limitations

The relational model is an audit and governance representation.

It is not the authoritative Kubernetes configuration store.

The database does not implement:

- Kubernetes API authentication.
- The complete Kubernetes authorization chain.
- Token issuance and validation.
- Kubernetes admission webhook protocols.
- Every Pod Security Standard requirement.
- Live cluster synchronization.
- API-server concurrency and resource-version behavior.

A production integration would require controlled synchronization with Kubernetes API objects and reliable event ingestion.

## 13. Realistic Security Scenario

Consider a production application deployed using:

    Namespace: production
    Pod: api-service
    ServiceAccount: api-worker
    Role: pod-reader
    RoleBinding: api-pod-reader

The application requires permission to discover Pods.

Its permissions are:

| Operation | Decision |
|---|---|
| Get Pods | Allowed |
| List Pods | Allowed |
| Watch Pods | Allowed |
| Delete Pods | Denied |
| Create Secrets | Denied |
| Read unrelated resources | Denied |

The application is configured with:

| Security property | Configuration |
|---|---|
| runAsUser | 10001 |
| runAsGroup | 10001 |
| runAsNonRoot | true |
| privileged | false |
| allowPrivilegeEscalation | false |
| readOnlyRootFilesystem | true |
| capabilities.add | Empty |
| capabilities.drop | ALL |
| seccompProfile | RuntimeDefault |
| ServiceAccount token automount | Disabled |

This configuration demonstrates separation between workload identity, API permissions, and container execution security.

An insecure workload attempting privileged execution, UID 0, writable root filesystem access, or unrestricted capabilities is rejected by the demonstration validators.

## 14. Important Kubernetes Security Distinctions

### Authentication versus authorization

Authentication identifies the requesting principal.

Authorization determines whether the principal may perform an operation.

RBAC is an authorization mechanism, not an authentication mechanism.

### Role versus RoleBinding

A Role defines permissions.

A RoleBinding associates a subject with a Role or ClusterRole.

Neither object should be treated as a substitute for the other.

### Role versus ClusterRole

A Role defines namespace-scoped permissions.

A ClusterRole defines reusable cluster-level permissions.

The scope of the effective grant depends on the binding.

### ServiceAccount versus Role

A ServiceAccount provides workload identity.

A Role provides permissions.

A ServiceAccount does not inherently provide administrative privileges.

### Pod SecurityContext versus Container SecurityContext

Pod-level settings configure Pod-wide security properties and applicable defaults.

Container-level settings configure individual containers.

Both levels must be evaluated.

### Admission versus runtime security

Admission evaluates an object before it is accepted.

Runtime security addresses behavior after the workload starts.

A Pod that passes admission checks can still contain application vulnerabilities or exhibit malicious behavior.

## 15. Production Security Considerations

### RBAC governance

- Prefer namespace-scoped permissions.
- Avoid wildcard verbs and resources.
- Avoid unnecessary ClusterRoleBindings.
- Restrict permission to create or modify RBAC objects.
- Review permissions granted to default ServiceAccounts.
- Monitor changes to RoleBindings and ClusterRoleBindings.
- Regularly identify unused permissions.
- Restrict access to Secrets.

### ServiceAccount governance

- Use dedicated ServiceAccounts for distinct workloads.
- Disable unnecessary automatic token mounting.
- Prefer short-lived projected tokens.
- Avoid sharing highly privileged ServiceAccounts.
- Review workload identity permissions.
- Protect credential material.
- Monitor unusual ServiceAccount API requests.

### SecurityContext governance

- Run containers as non-root.
- Disable privilege escalation.
- Prohibit privileged containers unless explicitly justified.
- Drop unnecessary Linux capabilities.
- Use read-only root filesystems where feasible.
- Apply appropriate seccomp profiles.
- Restrict host networking and host namespaces.
- Validate init containers and ephemeral containers.
- Review volume mount permissions.

### Operational governance

- Apply Pod Security Admission policies.
- Use namespace-specific enforcement requirements.
- Keep policy definitions version-controlled.
- Record policy changes.
- Monitor admission denials.
- Review security audit events.
- Test workloads before restrictive enforcement.
- Evaluate the impact of policy changes on existing applications.

## 16. Execution Requirements

| Deliverable | Runtime | External dependencies |
|---|---|---|
| Python | Python 3.10+ | None |
| JavaScript | Node.js 18+ | None |
| C++17 | C++17 compiler | None |
| Java | Java 17 | None |
| PostgreSQL | PostgreSQL 14+ | None |

The programs are independent implementations.

The PostgreSQL script creates its own schema, sample data, functions, procedures, triggers, and views.

The Python, JavaScript, C++, and Java programs use in-memory registries and do not require a running Kubernetes cluster.

## 17. Limitations and Interpretation

The four application programs are security policy simulators.

They do not communicate with a live Kubernetes API server and cannot establish that a real cluster has the same configuration.

The demonstration validators implement selected restrictive security requirements. They do not reproduce every Kubernetes admission rule or the complete Restricted Pod Security Standard.

The database represents governance metadata and evaluation results. It is not a replacement for Kubernetes' native resource storage or security control plane.

Actual production security depends on the deployed Kubernetes version, runtime, authentication configuration, admission configuration, network controls, workload images, node configuration, and operational monitoring.

The key architectural principle is that workload identity, API authorization, and execution isolation are separate security responsibilities. A secure Kubernetes deployment must enforce each responsibility through its appropriate mechanism.
