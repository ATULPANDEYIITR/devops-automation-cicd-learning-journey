# GitOps: Declarative Deployment and Git as the Source of Truth

## 1. GitOps Fundamentals

GitOps is an operational approach in which Git repositories contain the desired configuration of applications and infrastructure.

Instead of treating deployment commands as the authoritative record of infrastructure changes, GitOps defines the intended state declaratively. Automated controllers continuously compare this intended state with the actual state of the environment.

When differences are detected, the controller takes corrective action according to the configured deployment policies.

The central principle is:

**Git stores the desired state. The deployment controller reconciles the actual environment with that state.**

### 1.1 Declarative versus imperative deployment

| Characteristic | Imperative deployment | Declarative deployment |
|---|---|---|
| Primary instruction | Perform an operation | Maintain a specified state |
| Configuration | Deployment commands | Desired-state manifests |
| State management | Operation-oriented | State-oriented |
| Drift detection | Often separate | Integral to reconciliation |
| Recovery | Re-execute operations | Reconcile against desired state |
| Configuration history | Distributed across operations | Version-controlled in Git |

An imperative deployment might request that a deployment be scaled to five replicas.

A declarative configuration specifies that five replicas must exist. The controller continuously evaluates whether the actual environment satisfies this requirement.

### 1.2 Git as the source of truth

Git provides several capabilities that support GitOps:

- Version-controlled configuration.
- Commit history.
- Branch-based development.
- Change review and approval.
- Traceability of infrastructure modifications.
- Reproducible configuration revisions.
- Historical configuration recovery.

A Git commit identifies a particular configuration revision.

The deployment controller uses that revision to determine the desired state.

Git is the source of truth for intended configuration, not necessarily a live inventory of everything currently running in a cluster.

The actual environment must still be observed independently.

## 2. GitOps Architecture

A GitOps architecture typically contains the following components:

| Component | Responsibility |
|---|---|
| Git repository | Stores declarative configuration |
| Git branch | Identifies a configuration development line |
| Git commit | Identifies an immutable configuration revision |
| Manifest | Defines desired application or infrastructure resources |
| GitOps controller | Observes Git and initiates reconciliation |
| Cluster API | Provides access to actual infrastructure |
| Reconciliation engine | Compares and corrects resource state |
| Health evaluator | Determines deployment readiness |
| Monitoring system | Observes operational behavior |
| Audit system | Records deployment activity |

### 2.1 Architecture diagram

    Developer
        |
        v
    Git Repository
        |
        v
    Commit / Branch
        |
        v
    GitOps Controller
        |
        v
    Manifest Validation
        |
        v
    Desired-State Calculation
        |
        v
    Actual-State Observation
        |
        v
    Difference Detection
        |
        v
    Reconciliation
        |
        v
    Kubernetes / Infrastructure
        |
        v
    Health Evaluation
        |
        v
    Deployment Status and Audit

The controller repeats the observation and reconciliation process.

This continuous operation is what distinguishes GitOps from a deployment process that executes only when a developer manually initiates it.

## 3. Desired State and Actual State

Two distinct representations of infrastructure are fundamental to GitOps.

### 3.1 Desired state

Desired state describes what should exist.

For example:

| Resource | Property | Desired value |
|---|---|---|
| Deployment | Name | payment-api |
| Deployment | Namespace | production |
| Deployment | Replicas | 5 |
| Deployment | Image | payment:v1.1.0 |
| Service | Port | 80 |

These requirements are stored in version-controlled manifests.

### 3.2 Actual state

Actual state represents the environment as observed by the controller.

For example:

| Resource | Property | Actual value |
|---|---|---|
| Deployment | Name | payment-api |
| Deployment | Namespace | production |
| Deployment | Replicas | 3 |
| Deployment | Image | payment:v1.0.0 |
| Service | Port | 80 |

The actual state does not satisfy the latest desired state.

The controller identifies the differences and attempts to correct them.

### 3.3 State comparison

Let:

- \(D_t\) represent desired state at time \(t\).
- \(A_t\) represent actual state at time \(t\).
- \(R\) represent the reconciliation operation.

The reconciliation process can be represented as:

\[
A_{t+1}=R(A_t,D_t)
\]

The objective is:

\[
A_{t+1}\rightarrow D_t
\]

The arrow represents convergence toward the desired state.

Convergence is not guaranteed if the environment is unavailable, permissions are insufficient, configuration is invalid, or resources cannot become healthy.

## 4. GitOps Reconciliation

Reconciliation is the central operational mechanism.

It compares the desired configuration with observed infrastructure and applies the necessary changes.

### 4.1 Reconciliation workflow

1. Retrieve the latest approved Git revision.
2. Read the declarative manifests.
3. Validate configuration syntax and constraints.
4. Identify the resources belonging to the application.
5. Observe actual infrastructure state.
6. Compare desired and actual resource configurations.
7. Create missing resources.
8. Update modified resources.
9. Remove obsolete resources when pruning is enabled.
10. Evaluate resource health.
11. Record deployment status.
12. Repeat the process.

### 4.2 Reconciliation operations

| Operation | Condition | Action |
|---|---|---|
| Create | Resource is missing | Create resource |
| Update | Resource differs | Apply desired configuration |
| Delete | Resource is no longer declared | Remove if pruning is enabled |
| Unchanged | Resource already matches | No modification |
| Retry | Temporary operation failure | Retry according to policy |
| Rollback | Earlier revision selected | Reconcile against earlier configuration |

### 4.3 Idempotency

A reconciliation process should be idempotent.

Idempotency means repeatedly applying the same desired configuration should not produce unnecessary changes after the environment reaches the desired state.

Formally:

\[
R(R(A,D),D)=R(A,D)
\]

For example, if a deployment already has five replicas and the manifest specifies five replicas, reconciliation should not unnecessarily recreate the deployment.

Idempotency reduces operational disruption and makes repeated reconciliation safer.

## 5. Drift Detection and Self-Healing

### 5.1 Configuration drift

Configuration drift occurs when actual infrastructure differs from the declared configuration.

Possible causes include:

- Manual modifications to cluster resources.
- Changes performed through another automation system.
- Unexpected infrastructure operations.
- Failed deployment operations.
- Unauthorized configuration changes.
- Environmental failures.

Example:

| Property | Git configuration | Actual cluster |
|---|---:|---:|
| Replicas | 5 | 2 |
| Image version | v1.1.0 | v1.0.0 |
| Service port | 80 | 80 |

The replica count and image version contain drift.

### 5.2 Drift detection

The controller compares resource identities and configuration fingerprints.

A fingerprint can be calculated using a cryptographic hash of a canonical resource representation.

\[
H_D=SHA256(D)
\]

\[
H_A=SHA256(A)
\]

If:

\[
H_D\neq H_A
\]

the controller identifies a configuration difference.

Hash comparisons require consistent serialization and normalization. They should not replace semantic validation of resource configurations.

### 5.3 Self-healing

Self-healing automatically corrects detected drift by reapplying the desired configuration.

Example:

    Desired replicas: 5
    Actual replicas: 2
             |
             v
       Drift detected
             |
             v
      Reconciliation
             |
             v
      Update replicas
             |
             v
    Actual replicas: 5
             |
             v
      State synchronized

Self-healing should operate with appropriate access restrictions and ownership boundaries.

Not every actual-state difference should automatically be overwritten. Some fields may be controlled by other infrastructure controllers or external systems.

## 6. Resource Pruning

Pruning removes resources that were previously managed by an application but no longer appear in its desired configuration.

Example:

**Previous configuration**

- payment-api Deployment
- payment-service Service
- payment-config ConfigMap

**Updated configuration**

- payment-api Deployment
- payment-service Service

The payment-config resource is no longer declared.

With pruning enabled, the controller can delete the obsolete ConfigMap.

Pruning requires careful ownership tracking.

A controller must not delete resources belonging to another application or resources outside its authorized management scope.

A production implementation should distinguish between:

- Resources explicitly managed by the application.
- Resources shared across applications.
- Resources created independently.
- Resources intentionally excluded from pruning.

## 7. Synchronization Policies

GitOps controllers commonly support different synchronization policies.

| Policy | Behavior |
|---|---|
| Manual synchronization | Changes require an explicit synchronization operation |
| Automatic synchronization | New desired revisions are applied automatically |
| Pruning | Obsolete managed resources are deleted |
| Self-healing | Actual-state drift is corrected |
| Health-gated deployment | Deployment success depends on resource health |

These policies are independent configuration decisions.

Automatic synchronization does not necessarily imply automatic pruning or self-healing.

### 7.1 Manual synchronization

The controller detects a new Git revision but waits for an authorized synchronization request.

This approach provides an additional operational control point.

### 7.2 Automatic synchronization

The controller detects a new revision and begins reconciliation without a separate manual deployment operation.

This reduces the need for direct deployment commands.

### 7.3 Health-gated synchronization

A deployment can be considered unsuccessful even when the configuration was successfully submitted to the cluster.

For example:

- A deployment requests five replicas.
- Only two replicas become available.
- The health policy requires all five replicas.

The deployment is degraded or failed according to the configured health policy.

A successful API operation is not equivalent to a healthy application.

## 8. Deployment Lifecycle

A typical GitOps deployment lifecycle is:

    Configuration change
             |
             v
        Git commit
             |
             v
      Revision detected
             |
             v
      Manifest validation
             |
             v
       Policy evaluation
             |
             v
        Reconciliation
             |
             v
       Resource updates
             |
             v
       Health evaluation
             |
       +-----+-----+
       |           |
       v           v
    Healthy      Failed
       |           |
       v           v
     Audit      Recovery
       |
       v
  Continuous monitoring

A deployment may also be triggered by scheduled reconciliation, manual synchronization, drift detection, or rollback.

## 9. Deployment Failure and Recovery

GitOps provides a structured way to recover from configuration problems.

### 9.1 Common failure conditions

| Failure | Cause | Operational response |
|---|---|---|
| Invalid manifest | Incorrect resource configuration | Reject revision |
| Git unavailable | Repository connectivity failure | Retry retrieval |
| Authentication failure | Invalid credentials or permissions | Correct access configuration |
| API unavailable | Cluster API failure | Retry with backoff |
| Insufficient permissions | Controller RBAC restrictions | Correct authorized permissions |
| Image unavailable | Registry or image problem | Investigate image availability |
| Health-check failure | Resources are not ready | Mark deployment degraded or failed |
| Configuration drift | Actual state changed independently | Reconcile if policy permits |
| Pruning failure | Resource deletion rejected | Record failure and investigate |

### 9.2 Rollback

Rollback selects an earlier Git revision and reconciles the environment against that revision.

Example:

| Revision | Configuration | Status |
|---|---|---|
| Commit A | Three replicas, v1.0.0 | Healthy |
| Commit B | Five replicas, v1.1.0 | Healthy |
| Commit C | Five replicas, v1.2.0 | Failed |

Rollback to Commit B restores its desired configuration.

Rollback does not automatically reverse database migrations, external side effects, or irreversible data changes. Those require separate recovery procedures.

## 10. Security and Governance

GitOps moves deployment authority into a version-controlled operational workflow. This makes repository security and controller security essential.

### 10.1 Repository security

Important controls include:

- Authentication for repository access.
- Least-privilege write permissions.
- Protected production branches.
- Mandatory reviews for infrastructure changes.
- Commit traceability.
- Controlled deployment configuration changes.
- Separation of development and production environments.

### 10.2 Controller security

The GitOps controller should operate with the minimum Kubernetes permissions required for its assigned applications.

Important controls include:

- Kubernetes RBAC.
- Namespace-level isolation.
- Restricted service accounts.
- Secure repository credentials.
- Secret-manager integration.
- Encrypted communication.
- Audit logging.
- Restricted administrative overrides.

### 10.3 Secret management

Ordinary plaintext credentials should not be committed to Git.

Sensitive values should be supplied through mechanisms such as:

- External secret managers.
- Encrypted secret manifests.
- Workload identity.
- Short-lived credentials.
- Secure runtime injection.

A Git repository may contain references to secret-management resources without containing the underlying secret values.

### 10.4 Supply-chain security

Deployment configuration should identify trusted container images.

Production policies should consider:

- Immutable image digests.
- Image signature verification.
- Provenance verification.
- Registry access controls.
- Vulnerability assessment.
- Software bill of materials.
- Deployment admission policies.

GitOps establishes how desired configuration is managed. It does not independently guarantee that the application artifacts referenced by that configuration are trustworthy.

## 11. Push-Based and Pull-Based Deployment

GitOps architectures can differ in how deployment operations are initiated.

| Characteristic | Push-based deployment | Pull-based GitOps |
|---|---|---|
| Initiator | External deployment pipeline | In-environment controller |
| Git access | Pipeline accesses repository | Controller accesses repository |
| Cluster credentials | Often available to pipeline | Usually held by controller |
| Drift correction | Requires additional automation | Built into continuous reconciliation |
| Deployment execution | External orchestration | Internal reconciliation |

### 11.1 Push-based model

    Git Repository
          |
          v
    CI/CD Pipeline
          |
          v
    Cluster API
          |
          v
    Deployment

An external pipeline retrieves configuration and directly applies changes to the environment.

### 11.2 Pull-based model

    Git Repository
          |
          v
    GitOps Controller
          |
          v
    Cluster API
          |
          v
    Deployment

The controller observes repository changes and reconciles the environment.

Pull-based synchronization is a common GitOps architecture.

## 12. GitOps Tools and Ecosystem

Two widely used Kubernetes GitOps implementations are:

| Tool | Main function |
|---|---|
| Argo CD | Declarative continuous delivery and Kubernetes application synchronization |
| Flux CD | GitOps toolkit for Kubernetes configuration and application reconciliation |

These tools implement GitOps principles through controllers and Kubernetes resources.

Their capabilities include repository synchronization, desired-state comparison, health assessment, automated reconciliation, and configuration management.

The implementations in this project are educational simulations. They model the underlying mechanisms without depending on either product.

## 13. Python Implementation

**File:** `gitops.py`

The Python implementation models GitOps as a collection of cooperating domain classes.

| Class | Responsibility |
|---|---|
| `GitRevision` | Represents an immutable configuration revision |
| `Resource` | Represents a desired infrastructure resource |
| `Application` | Defines deployment scope and policies |
| `ManifestValidator` | Validates resource configuration |
| `GitRepository` | Maintains branch and revision history |
| `Cluster` | Represents actual infrastructure state |
| `HealthChecker` | Evaluates deployment health |
| `GitOpsController` | Executes reconciliation and recovery |

### Implemented mechanisms

**Revision management**

Each commit receives an identifier derived from the branch, message, timestamp, and manifest hash.

**Manifest validation**

The validator checks resource types, duplicate identities, namespace boundaries, image configuration, and replica limits.

**State comparison**

Resources are compared through SHA-256 fingerprints of canonicalized configuration.

**Reconciliation**

The controller creates, updates, and retains resources according to desired state.

**Pruning**

Obsolete application-owned resources are removed when pruning is enabled.

**Self-healing**

The controller identifies missing or modified resources and reconciles them.

**Rollback**

A previous Git revision can be selected as the desired state.

### Execution

Run:

`python gitops.py --demo`

The demonstration includes initial deployment, repeated reconciliation, drift simulation, automatic correction, scaling, rollback, and deployment history.

## 14. JavaScript Implementation

**File:** `gitops.js`

The JavaScript implementation emphasizes asynchronous execution and event-driven deployment management.

It uses Node.js standard-library modules.

| Component | Responsibility |
|---|---|
| `GitRepository` | Maintains Git revision records |
| `Cluster` | Maintains simulated cluster resources |
| `ManifestValidator` | Enforces manifest constraints |
| `HealthEvaluator` | Evaluates deployment readiness |
| `GitOpsController` | Coordinates reconciliation |

### Event-driven architecture

The controller extends `EventEmitter`.

It publishes events such as:

- `deployment:started`
- `resource:applied`
- `resource:deleted`
- `deployment:healthy`
- `deployment:failed`
- `drift:detected`

These events separate deployment operations from monitoring and notification logic.

### Concurrency management

A Promise-based reconciliation queue serializes deployment operations.

This prevents concurrent reconciliation requests from modifying the simulated cluster state simultaneously.

### Retry strategy

The controller uses exponential backoff.

For attempt \(n\), the delay is:

\[
T_n=\min(T_0\times 2^{n-1},T_{\max})
\]

The implementation uses a bounded number of attempts and a maximum delay.

Production systems should distinguish transient failures from permanent errors before retrying.

### Execution

Run:

`node gitops.js`

The program demonstrates asynchronous deployment, event notifications, drift detection, self-healing, and rollback.

## 15. C++17 Implementation

**File:** `gitops.cpp`

The C++ implementation focuses on domain modeling, explicit state management, and a strongly typed reconciliation engine.

### Domain types

| Type | Purpose |
|---|---|
| `Resource` | Infrastructure resource representation |
| `GitRevision` | Immutable revision metadata |
| `DeploymentPolicy` | Synchronization and resource policies |
| `DeploymentRecord` | Deployment outcome |
| `ChangeRecord` | Resource-level change |
| `GitRepository` | Revision storage |
| `Cluster` | Actual-state management |
| `GitOpsController` | Reconciliation engine |

### Important engineering decisions

**Strongly typed resources**

Enums represent resource kinds, deployment states, synchronization policies, and change categories.

**Efficient resource lookup**

`std::map` maintains resource identity mappings and supports deterministic iteration.

**Snapshot-based recovery**

The cluster state is copied before reconciliation.

If reconciliation fails, the previous snapshot is restored.

**Explicit policy evaluation**

The controller distinguishes automatic synchronization from manual synchronization.

**Resource ownership**

Each resource is associated with an application to prevent one application's pruning operation from deleting another application's resources.

### Execution

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops.cpp -o gitops`

Run:

`./gitops`

The implementation demonstrates resource creation, idempotency, drift correction, scaling, rollback, and deployment history.

## 16. Java 17 Implementation

**File:** `GitOpsEnterprise.java`

The Java implementation represents GitOps as an enterprise-oriented service architecture.

It uses records, enums, immutable collections, domain-specific exceptions, and synchronized service operations.

### Enterprise domain model

| Component | Responsibility |
|---|---|
| `Application` | Defines repository and deployment scope |
| `ResourceIdentity` | Provides resource identity |
| `Resource` | Stores declarative resource properties |
| `Manifest` | Groups validated resources |
| `GitRevision` | Identifies a configuration revision |
| `DeploymentPolicy` | Defines synchronization constraints |
| `GitRepository` | Maintains revision history |
| `Cluster` | Stores actual resources |
| `HealthService` | Evaluates readiness |
| `ReconciliationService` | Coordinates deployment operations |
| `DeploymentAudit` | Records operational outcomes |

### Immutability

Java records provide explicit domain data structures.

The implementation uses defensive copies and unmodifiable collections to reduce accidental modification of configuration data.

### Service boundaries

The repository manages revisions.

The cluster manages actual infrastructure state.

The health service evaluates readiness.

The reconciliation service coordinates these components.

This separation supports independent testing and extension.

### Failure handling

Domain exceptions distinguish general GitOps failures, manifest validation failures, and deployment failures.

The reconciliation service restores its previous cluster snapshot if an operation fails.

### Execution

Compile:

`javac --release 17 GitOpsEnterprise.java`

Run:

`java GitOpsEnterprise`

## 17. PostgreSQL Implementation

**File:** `gitops.sql`

The PostgreSQL implementation models GitOps as a relational operational system.

It separates repository metadata, desired configuration, actual cluster state, and reconciliation history.

### 17.1 Database entities

| Table | Purpose |
|---|---|
| `repositories` | Git repository information |
| `branches` | Repository branches |
| `git_revisions` | Immutable commit records |
| `applications` | Managed applications |
| `deployment_policies` | Synchronization rules |
| `manifests` | Versioned configuration documents |
| `desired_resources` | Declared infrastructure resources |
| `cluster_resources` | Observed infrastructure resources |
| `reconciliation_runs` | Reconciliation execution records |
| `resource_changes` | Resource-level modifications |
| `health_checks` | Resource health results |
| `drift_events` | Detected configuration differences |
| `deployment_audit` | Deployment audit history |

### 17.2 Relational architecture

    repositories
         |
         v
      branches
         |
         v
    git_revisions
         |
         v
     manifests
         |
         v
   desired_resources
         |
         v
    reconciliation_runs
         |
         +------------------+
         |                  |
         v                  v
    resource_changes    health_checks
         |
         v
    deployment_audit

The actual cluster state is maintained separately in `cluster_resources`.

### 17.3 Referential integrity

Primary keys uniquely identify records.

Foreign keys maintain relationships between repositories, branches, revisions, applications, manifests, and deployment operations.

Unique constraints prevent duplicate resource identities within a manifest.

Check constraints enforce basic data validity.

### 17.4 Indexing

The implementation includes indexes for:

- Repository and branch lookups.
- Commit history.
- Application-to-revision relationships.
- Desired resource identities.
- Cluster resource identities.
- Reconciliation history.
- Deployment status.
- Health-check results.
- Unresolved drift events.
- Audit history.

GIN indexes support JSONB document queries.

### 17.5 Database functions and procedures

`validate_manifest()` checks application namespace boundaries, replica limits, resource availability, and image configuration.

`reconcile_application()`:

1. Obtains an application-level advisory transaction lock.
2. Retrieves the deployment policy.
3. Identifies the selected manifest.
4. Validates desired resources.
5. Creates a reconciliation record.
6. Applies resource changes.
7. Records resource-level operations.
8. Evaluates health checks.
9. Prunes obsolete resources when enabled.
10. Records success or failure.

A savepoint provides transactional recovery for the simulated database operations.

The procedure does not directly execute Kubernetes API operations. A real GitOps controller must coordinate external infrastructure operations with persistent deployment records.

### 17.6 Reporting queries

The SQL file includes queries for:

- Repository and application retrieval.
- Git revision history.
- Manifest validation.
- Desired-versus-actual state comparison.
- Deployment eligibility.
- Reconciliation execution.
- Deployment history.
- Resource-level change reporting.
- Health-check aggregation.
- Unresolved drift.
- Deployment success rates.
- Current cluster resources.
- Audit events.
- Previous healthy revision identification.

### Execution

Execute the complete script using PostgreSQL:

`psql -U postgres -d postgres -f gitops.sql`

The script creates a dedicated `gitops` schema, initializes its database objects, inserts sample records, and executes the operational queries.

## 18. Important Technical Distinctions

The following mechanisms are related but should not be treated as interchangeable.

| Mechanism | Main concern | Result |
|---|---|---|
| Git version control | Configuration history | Traceable revisions |
| Declarative manifests | Desired configuration | Defined infrastructure state |
| Reconciliation | State convergence | Desired and actual state alignment |
| Drift detection | Configuration differences | Identification of unauthorized or unexpected changes |
| Self-healing | Drift correction | Restoration of declared state |
| Pruning | Resource lifecycle | Removal of obsolete managed resources |
| Health evaluation | Operational readiness | Deployment health classification |
| Rollback | Historical configuration recovery | Reconciliation against an earlier revision |
| Audit logging | Accountability | Traceable deployment activity |

A Git commit does not itself guarantee deployment success.

A successful synchronization does not guarantee application health.

A healthy application does not prove that its configuration is synchronized with Git.

These conditions require separate evaluation.

## 19. Performance and Scalability

The sample implementations use in-memory resource maps and collections to simplify state management.

Their complexity depends on the number of resources and the selected data structures.

Let:

- \(N\) represent the number of desired resources.
- \(M\) represent the number of actual resources.

Typical reconciliation operations include:

| Operation | Expected complexity |
|---|---|
| Resource lookup using a hash map | Average \(O(1)\) |
| Resource lookup using an ordered map | \(O(\log M)\) |
| Desired-resource traversal | \(O(N)\) |
| Drift comparison | \(O(N)\) with indexed lookup |
| Pruning with indexed ownership | \(O(M+N)\) |
| Sorting resources for deterministic processing | \(O(N\log N)\) |

Production GitOps systems require additional considerations:

- Incremental synchronization.
- Large repository handling.
- API request rate limits.
- Controller work queues.
- Parallel reconciliation across independent applications.
- Conflict detection.
- Cache invalidation.
- Retry scheduling.
- Backpressure.
- Resource dependency ordering.
- Distributed locking where necessary.

The implementations serialize operations within individual controller instances where needed. They do not implement distributed consensus or cross-controller locking.

## 20. Limitations of the Implementations

These five files demonstrate GitOps concepts and deployment-state management. They are not production Kubernetes controllers.

| Area | Implementation limitation |
|---|---|
| Git integration | Git revisions are simulated in memory or represented as database records |
| Manifest parsing | Resources are constructed programmatically or represented as JSONB |
| Kubernetes integration | No actual Kubernetes API calls |
| Authentication | Repository credentials and cluster identity are not fully implemented |
| Authorization | Basic namespace and ownership checks |
| Secrets | No complete external secret-manager integration |
| Health monitoring | Simplified deployment readiness evaluation |
| Distributed execution | No multi-controller leader election |
| Rollback | Configuration rollback only |
| Observability | Simplified audit and event records |
| SQL synchronization | Represents external cluster changes as database operations |

A production controller must also address partial external API failures, eventual consistency, admission policies, resource ownership, API version changes, server-side apply semantics, and reconciliation conflicts.

## 21. Integrated GitOps Workflow

The five implementations represent different engineering perspectives on the same operational model.

| Implementation | Engineering perspective |
|---|---|
| Python | Repository and cluster simulation |
| JavaScript | Asynchronous and event-driven reconciliation |
| C++17 | Typed resource and policy engine |
| Java 17 | Enterprise domain and service architecture |
| PostgreSQL | Persistent operational data and reporting |

The complete conceptual workflow is:

    Git Repository
          |
          v
    Versioned Configuration
          |
          v
    Manifest Validation
          |
          v
    Deployment Policy
          |
          v
    Desired-State Model
          |
          v
    Actual-State Observation
          |
          v
    Drift Comparison
          |
          v
    Reconciliation Engine
          |
          v
    Resource Application
          |
          v
    Pruning and Health Checks
          |
          v
    Deployment Audit
          |
          v
    Continuous Reconciliation

The key architectural distinction is that Git records what the infrastructure should become, while the GitOps controller continuously works to make the actual infrastructure match that declared state.
