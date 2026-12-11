# Argo CD: Applications, Synchronization, Health and Automated Deployment

## 1. Domain and Architecture

Argo CD is a declarative continuous delivery controller for Kubernetes. It implements GitOps by comparing the desired application configuration stored in a Git repository with the actual state of Kubernetes resources.

Git acts as the authoritative source of desired configuration. Argo CD continuously observes the repository and cluster, identifies differences, and performs reconciliation according to application synchronization policies.

The architecture represented by these implementations is:

Repository and Git revision
        |
        v
Application configuration
        |
        v
ApplicationProject authorization
        |
        v
Desired-state resource inventory
        |
        v
Live Kubernetes resource inventory
        |
        v
Drift detection and synchronization
        |
        v
Health assessment
        |
        v
Deployment history and reporting

The implementations use an in-memory Kubernetes simulation. They model the controller's application-management and reconciliation concepts without requiring a Kubernetes cluster.

## 2. Core Terminology

| Term | Meaning |
|---|---|
| GitOps | Operational approach in which version-controlled configuration defines the desired infrastructure and application state. |
| Repository | Source containing Kubernetes manifests, Helm charts, or Kustomize configurations. |
| Revision | Git commit, tag, or branch reference identifying repository content. |
| Application | Argo CD resource connecting a source configuration to a Kubernetes destination. |
| ApplicationProject | Organizational and security boundary controlling repositories, destinations, and permitted resource types. |
| Desired state | Configuration that should exist in Kubernetes according to the selected Git revision. |
| Live state | Actual resource configuration observed in the Kubernetes cluster. |
| Reconciliation | Process of comparing desired and live state and taking corrective action. |
| Sync | Operation that applies desired configuration to the destination cluster. |
| Drift | Difference between desired and live resource configurations. |
| Pruning | Removal of previously managed resources that are no longer defined in the desired configuration. |
| Self-healing | Automatic correction of live-state changes that differ from Git-defined configuration. |
| Health | Assessment of whether deployed resources are operational and progressing as expected. |
| Sync wave | Ordering mechanism that controls the sequence in which resources are synchronized. |
| Deployment history | Recorded history of application synchronization operations. |

## 3. Argo CD Applications

An Argo CD Application is the central deployment-management object.

It defines four important configuration areas:

1. Source: repository URL, revision, and manifest path.
2. Destination: Kubernetes cluster and namespace.
3. Project: authorization and organizational boundaries.
4. Sync policy: automated or manual synchronization behavior.

An Application does not represent an independent copy of the Git repository. It references a selected revision and evaluates the configuration associated with that revision.

An example application configuration has the following conceptual structure:

| Property | Example |
|---|---|
| Application name | inventory-production |
| Project | production-platform |
| Repository | platform-manifests |
| Revision | release-3 |
| Manifest path | applications/inventory/overlays/production |
| Cluster | https://kubernetes.default.svc |
| Namespace | production |
| Automated sync | Enabled |
| Pruning | Enabled |
| Self-healing | Enabled |

The Python implementation uses the `Application` dataclass. JavaScript implements an event-driven `Application` class. C++ uses an explicit domain model, while Java separates application behavior from repository, project, and health-evaluation services.

The SQL implementation stores application configuration in the `applications` table.

## 4. Git Repositories and Desired State

Git stores the declarative configuration that Argo CD uses to determine the intended Kubernetes configuration.

A repository can contain:

- Kubernetes YAML manifests.
- Kustomize bases and overlays.
- Helm charts and values.
- Application configuration.
- Environment-specific deployment definitions.

A revision identifies a particular configuration state.

For example:

| Revision | Deployment image | Replicas |
|---|---|---:|
| release-1 | inventory:1.0 | 2 |
| release-2 | inventory:2.0 | 3 |
| release-3 | inventory:3.0 | 3 |

When the Application target revision changes, its desired state changes. The Kubernetes live state does not automatically change merely because the Git reference changes. A synchronization operation must apply the new configuration.

This distinction is fundamental:

- Git revision represents the selected desired configuration.
- Desired resources represent the manifests rendered from that configuration.
- Live resources represent the actual cluster configuration.

The implementations maintain separate desired and live resource collections.

The SQL model uses `desired_spec`, `live_spec`, `desired_present`, and `live_present` to preserve this distinction.

## 5. Synchronization

Synchronization applies the desired configuration to the destination cluster.

The conceptual workflow is:

1. Identify the Application.
2. Resolve its selected repository revision.
3. Load and render the desired manifests.
4. Validate project permissions and destination constraints.
5. Compare desired and live resources.
6. Determine required resource operations.
7. Apply resources in the configured order.
8. Prune eligible obsolete resources when authorized.
9. Recalculate synchronization status.
10. Record the deployment operation.

Argo CD supports manual and automated synchronization.

### Manual synchronization

A manual sync requires an operator or external automation to request deployment.

The Application may remain `OutOfSync` while the new desired configuration awaits approval or operational action.

### Automated synchronization

Automated sync allows Argo CD to initiate synchronization when the desired configuration differs from the live state.

The Python and Java implementations model automated reconciliation. JavaScript adds asynchronous operation handling and event notifications.

The C++ implementation evaluates whether automated synchronization is enabled before initiating reconciliation.

### Dry-run synchronization

A dry run evaluates the expected changes without applying them.

It is useful for identifying resource changes and detecting potential operational problems before modifying the cluster.

The implementations provide a dry-run operation in their synchronization interfaces.

## 6. Sync Status and Drift Detection

Synchronization status describes whether the live configuration matches the desired configuration.

| Status | Meaning |
|---|---|
| Synced | Managed live resources match the desired configuration. |
| OutOfSync | At least one managed resource differs from the desired state. |
| Unknown | Synchronization status has not been established or cannot be evaluated. |

Three important forms of drift are modeled:

**Missing resource**

A resource exists in Git but is absent from the cluster.

**Modified resource**

A resource exists in both locations, but its relevant configuration differs.

**Extra resource**

A resource exists in the cluster but is no longer defined in the desired configuration.

For example:

| Resource | Git desired state | Cluster live state | Result |
|---|---|---|---|
| Deployment | 3 replicas | 3 replicas | Synced |
| Service | Port 8080 | Port 8080 | Synced |
| ConfigMap | Current configuration | Older configuration | Modified |
| Ingress | Present | Missing | Missing |
| Old ConfigMap | Absent | Present | Extra |

The implementations compare resource identities and specifications.

Python uses dictionaries and sets. JavaScript uses `Map` and `Set`. C++ uses ordered maps and STL algorithms. Java uses typed records and collections.

The SQL implementation calculates SHA-256 hashes of JSONB specifications and uses them to identify modified resources.

In a production controller, resource comparison must account for Kubernetes API defaulting, normalization, ignored fields, admission-controller mutations, and managed-field ownership. A simple JSON comparison is an educational approximation.

## 7. Automated Deployment Policies

Argo CD provides multiple synchronization policy controls.

| Policy | Function |
|---|---|
| Automated sync | Starts synchronization automatically when appropriate. |
| Prune | Removes resources no longer present in the desired configuration. |
| Self-heal | Corrects changes made directly to managed live resources. |
| Allow empty | Permits synchronization when the desired resource set is empty. |
| Retry | Reattempts eligible failed operations. |

These controls have different operational consequences.

### Automated sync

Automated sync reduces the need for manual deployment requests.

It does not guarantee that an application becomes healthy. Successful resource application and application health are separate conditions.

### Pruning

Suppose Git previously defined three ConfigMaps, but a new revision defines only two.

With pruning enabled, Argo CD can delete the obsolete managed ConfigMap during synchronization.

Pruning must be controlled carefully because an incorrect Git change can result in deletion of live resources.

### Self-healing

Suppose Git defines a Deployment with three replicas, but an operator manually changes the cluster to one replica.

Self-healing detects the difference and attempts to restore the Git-defined value.

This helps maintain declarative consistency.

Self-healing and pruning are not interchangeable:

- Self-healing corrects modifications to managed resources.
- Pruning removes resources that are no longer part of the desired state.

### Allow empty

An empty desired resource set can have destructive consequences when pruning is enabled.

The implementations explicitly validate empty desired configurations rather than assuming that an empty manifest set is intentional.

## 8. Health Assessment

Synchronization status and application health describe different properties.

An Application can be `Synced` but `Degraded`.

For example, Kubernetes may contain exactly the Deployment specification declared in Git, but the Deployment may fail to create ready Pods.

Likewise, an Application can be `OutOfSync` while the currently deployed resources are healthy.

| Sync status | Health status | Interpretation |
|---|---|---|
| Synced | Healthy | Desired configuration is applied and resources are healthy. |
| Synced | Progressing | Desired configuration matches, but workloads are still progressing. |
| Synced | Degraded | Configuration matches, but one or more resources are unhealthy. |
| OutOfSync | Healthy | Existing workloads are healthy, but configuration drift exists. |
| OutOfSync | Degraded | Configuration drift and operational problems coexist. |
| Unknown | Unknown | State has not been established or evaluated. |

The health evaluator in each implementation aggregates resource-level health information into application-level health.

The sample health categories are:

- Healthy
- Progressing
- Degraded
- Suspended
- Missing
- Unknown

Actual Argo CD health assessment depends on built-in Kubernetes resource health checks and any configured custom health assessments.

The sample programs use explicit resource-health values instead of implementing the full Kubernetes health model.

## 9. Sync Waves and Resource Ordering

Some Kubernetes resources must be applied before others.

For example:

1. Configuration resources must exist before application workloads use them.
2. Deployments must be applied before dependent operational verification.
3. Services and other dependent resources may require ordering according to application requirements.

Argo CD supports sync waves through the `argocd.argoproj.io/sync-wave` annotation.

Resources with lower wave numbers are processed before resources with higher wave numbers.

Example:

| Resource | Sync wave |
|---|---:|
| ConfigMap | -1 |
| Deployment | 0 |
| Service | 1 |

The Python, JavaScript, C++, and Java implementations sort resources by wave before applying them.

The SQL implementation stores the ordering value in `resources.sync_wave` and provides ordered reporting.

The examples model resource ordering, not the complete Argo CD sync-wave execution algorithm. Production deployments also need to account for hook phases, health-based progression, wave delays, and failure behavior.

## 10. ApplicationProject and Security Boundaries

ApplicationProjects provide authorization boundaries for Argo CD Applications.

They can control:

- Permitted source repositories.
- Permitted destination clusters.
- Permitted destination namespaces.
- Permitted Kubernetes resource kinds.
- Cluster-scoped resource access.

The implementations validate repository, namespace, and resource-kind authorization before synchronization.

The SQL implementation uses:

- `application_projects`
- `project_repository_access`
- `project_destinations`
- `project_resource_permissions`

These tables represent the project's authorization model.

A production environment should also apply appropriate Kubernetes RBAC, repository credential controls, secret management, network restrictions, and separation of duties.

ApplicationProject authorization is not a replacement for Kubernetes authorization.

## 11. Python Implementation

**File role:** Repository workflow simulation and operational state management.

The Python program provides a complete in-memory simulation of the Application lifecycle.

| Component | Responsibility |
|---|---|
| `Resource` | Represents a Kubernetes resource and its specification. |
| `Repository` | Stores and retrieves Git revisions. |
| `ApplicationProject` | Validates repository, namespace, and resource permissions. |
| `SyncPolicy` | Defines automated synchronization controls. |
| `Application` | Coordinates desired state, live state, drift, health, and synchronization. |
| `DeploymentRecord` | Records completed deployment operations. |

Important implementation decisions:

- Dataclasses provide explicit domain structures.
- Enums prevent inconsistent status values.
- Dictionaries provide efficient resource lookup.
- Sets identify missing, extra, and modified resources.
- SHA-256 fingerprints support configuration comparison.
- Temporary dictionaries stage resource updates before committing simulated state.
- JSON reporting supports inspection and debugging.
- Assertions verify synchronization and self-healing behavior.

Run the program using Python 3.10 or later.

The default execution writes `argocd_report.json`.

Use `--test` to execute the included assertions.

The program uses only the Python standard library.

## 12. JavaScript Implementation

**File role:** Asynchronous, event-driven deployment management.

The JavaScript implementation models an event-oriented controller.

| Component | Responsibility |
|---|---|
| `Resource` | Validates and represents Kubernetes resource definitions. |
| `GitRepository` | Stores immutable revision snapshots. |
| `ApplicationProject` | Enforces project authorization. |
| `Application` | Coordinates deployment and reconciliation. |
| `ArgoController` | Manages multiple Applications. |
| `EventEmitter` | Publishes deployment and health events. |

Important mechanisms include:

- `Map` for resource and revision management.
- `Set` for authorization and identity validation.
- `async` and `await` for synchronization operations.
- Promises for concurrent application reconciliation.
- `Promise.allSettled` for independent application failures.
- Exponential retry delays for failed synchronization.
- EventEmitter for deployment lifecycle notifications.
- Private class fields for internal application state.

The controller can reconcile multiple Applications without requiring one application failure to terminate the entire reconciliation batch.

Run with Node.js 18 or later.

The implementation uses no external npm packages.

## 13. C++17 Implementation

**File role:** Repository reconciliation and resource-governance engine.

The C++ implementation emphasizes explicit domain modeling and efficient resource comparison.

| Component | Responsibility |
|---|---|
| `ResourceKey` | Provides a stable resource identity. |
| `Resource` | Represents resource specifications and sync waves. |
| `SyncPolicy` | Validates deployment policy combinations. |
| `ApplicationProject` | Enforces source and destination permissions. |
| `GitRepository` | Manages repository revisions. |
| `DriftReport` | Tracks missing, modified, and extra resources. |
| `Application` | Performs reconciliation, synchronization, and health evaluation. |

The implementation uses:

- `std::map` for deterministic resource indexing.
- `std::set` for authorization and duplicate detection.
- `std::optional` for optional operation results.
- `std::stable_sort` for deterministic sync-wave ordering.
- STL containers for state management.
- Exceptions for validation and operational failures.
- Staged resource maps for atomic in-memory state replacement.

Compile using a C++17-compatible compiler.

The program requires no external libraries.

## 14. Java 17 Implementation

**File role:** Enterprise-oriented application governance and deployment services.

The Java implementation emphasizes explicit domain types, immutable configuration, service interfaces, and synchronized application operations.

Important domain structures include:

- `ResourceKey`
- `Resource`
- `SyncPolicy`
- `DeploymentRecord`
- `DriftReport`

The `ResourceHealthEvaluator` interface separates resource-health evaluation from application synchronization.

`DefaultHealthEvaluator` supplies a simple sample implementation.

The `ApplicationProject` class manages authorization. `GitRepository` provides revision access. The `Application` class coordinates state transitions and synchronization.

Java records provide immutable data structures for configuration and deployment records.

The synchronization method stages resource updates in temporary collections before replacing the existing live state.

The `synchronized` methods protect application state from concurrent modifications within the same Java process.

This is an in-memory concurrency control mechanism, not a substitute for distributed locking in a multi-controller production environment.

Run using Java 17.

The program requires no third-party dependencies.

## 15. PostgreSQL Database Architecture

**File role:** Persistent relational representation of the Argo CD workflow.

The PostgreSQL implementation separates application configuration, repository metadata, desired resources, live resources, and deployment operations.

### Main relational entities

| Table | Purpose |
|---|---|
| `git_repositories` | Repository registration. |
| `repository_revisions` | Git revision metadata. |
| `application_projects` | ApplicationProject configuration. |
| `project_repository_access` | Repository authorization. |
| `project_destinations` | Authorized clusters and namespaces. |
| `project_resource_permissions` | Resource-kind permissions. |
| `applications` | Application configuration and synchronization policy. |
| `resources` | Desired and live resource specifications. |
| `deployment_operations` | Individual synchronization operations. |
| `deployment_history` | Completed deployment records. |
| `application_events` | Resource-related audit events. |

### Database integrity

The schema uses:

- Primary keys for entity identity.
- Foreign keys for referential integrity.
- Unique constraints for repository and resource identities.
- Check constraints for valid policy combinations.
- JSONB for Kubernetes resource specifications.
- Indexes for application lookup, reconciliation, and deployment history.
- Triggers for configuration validation and resource hash maintenance.
- Functions for drift detection and health assessment.
- Procedures for synchronization and reconciliation.
- Views for deployment reporting.

### Resource hashing

The `calculate_resource_hashes()` trigger calculates SHA-256 hashes for desired and live JSONB specifications.

The resulting values allow the database to identify resource modifications without repeatedly comparing complete JSON documents in reporting queries.

### Transaction behavior

The synchronization procedure runs resource modifications and deployment-history updates within the caller's transaction.

If a statement fails, the transaction must be rolled back to avoid partial database changes.

The application row is locked during synchronization to serialize competing operations against the same Application.

For production use, the workflow would also need stronger operation lifecycle handling, including durable failure recording outside a rolled-back transaction.

### Reporting

The `application_deployment_overview` view provides application-level deployment information.

The `latest_deployment_status` view identifies the most recent deployment record.

The SQL script also demonstrates:

- Resource-level drift retrieval.
- Synchronization eligibility.
- Dry-run execution.
- Actual synchronization.
- Pruning.
- Health aggregation.
- Deployment-history reporting.
- Audit-event retrieval.
- Identification of Applications requiring reconciliation.

## 16. Relationship Between the Five Implementations

| Concern | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Application modeling | Dataclass | Class | Class | Class | Table |
| Repository revisions | Dictionary | Map | Map | Map | Tables |
| Project authorization | Validation | Authorization class | Authorization class | Project service | Relational constraints and function |
| Desired state | Dictionary | Map | Map | Map | JSONB |
| Live state | Dictionary | Map | Map | Map | JSONB |
| Drift detection | Sets and fingerprints | Maps and fingerprints | Ordered maps | Typed records and maps | Hash comparison |
| Synchronization | Method | Async method | Method | Synchronized service method | Procedure |
| Automated reconciliation | Method | Controller | Method | Service method | Procedure |
| Health evaluation | Method | Method | Method | Evaluator interface | Function |
| Deployment history | Dataclass list | Array | Vector | List of records | Table |
| Audit reporting | JSON | JSON-compatible objects | Console report | Structured map | Views and queries |

The implementations share the same domain concepts but use different engineering approaches.

Python emphasizes rapid modeling and validation. JavaScript emphasizes asynchronous operations and event-driven control. C++ emphasizes deterministic resource processing and explicit state management. Java emphasizes enterprise domain boundaries and service separation. PostgreSQL provides persistent records, relational integrity, and transactional operations.

## 17. Failure Conditions and Operational Edge Cases

| Failure condition | Expected behavior |
|---|---|
| Repository unavailable | Desired state cannot be retrieved. |
| Invalid Git revision | Application cannot load the requested revision. |
| Unauthorized repository | Project validation rejects the configuration. |
| Unauthorized namespace | Deployment is rejected before applying resources. |
| Duplicate resource identity | Desired-state validation fails. |
| Empty desired state | Synchronization is rejected unless explicitly permitted. |
| Concurrent synchronization | A conflicting operation is rejected or serialized. |
| Missing live resource | Drift is reported as Missing. |
| Modified live resource | Drift is reported as Modified. |
| Obsolete live resource | Drift is reported as Extra. |
| Pruning disabled | Obsolete resources remain in the cluster. |
| Failed resource application | Synchronization must not be reported as successful. |
| Unhealthy workload | Health is reported separately from sync status. |
| Manual cluster modification | Self-healing can restore Git-defined configuration. |
| Invalid destination | ApplicationProject authorization rejects deployment. |

A production Argo CD installation must also handle Kubernetes API errors, admission-webhook failures, resource dependency problems, manifest-rendering errors, credential expiration, repository access failures, timeouts, network interruptions, and cluster availability.

The sample programs model core deployment-state behavior rather than the complete production Argo CD controller.

## 18. Technical Limitations and Production Distinctions

These implementations are educational workflow models, not replacements for an actual Argo CD installation.

They do not implement the complete Kubernetes API or the full Argo CD controller architecture.

In particular:

- Repository content is represented by in-memory revision snapshots or database metadata.
- Manifest rendering through Helm, Kustomize, and plugins is not implemented.
- Kubernetes API requests are simulated.
- Resource health is represented through simplified states.
- Sync waves are modeled through sorting rather than complete hook and health-based orchestration.
- Real Kubernetes admission, RBAC, and managed-field behavior are not reproduced.
- Repository authentication and secret storage are not implemented.
- Distributed reconciliation and multi-controller coordination are outside the in-memory implementations.
- Retry behavior is simplified compared with production operation controllers.

The PostgreSQL database is a supporting workflow model. Its records do not automatically synchronize an actual Kubernetes cluster.

For real deployments, the authoritative reconciliation and Kubernetes resource-management behavior belongs to Argo CD itself.
