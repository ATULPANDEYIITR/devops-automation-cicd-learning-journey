# Kubernetes CI/CD: Build and Deploy Applications to Kubernetes

## Project Description

This project implements a complete educational model of a Kubernetes Continuous Integration and Continuous Delivery (CI/CD) workflow.

It demonstrates how source-code changes move through validation, compilation or application packaging, automated testing, container image creation, security scanning, registry publication, Kubernetes deployment, rollout verification, and rollback.

The project contains five independent implementations:

| File | Technology | Primary engineering perspective |
|---|---|---|
| Python | Python 3.10+ | Pipeline simulation and deployment orchestration |
| JavaScript | Node.js 18+ | Asynchronous and event-driven delivery |
| C++17 | Standard C++ | Governance and deployment eligibility engine |
| Java | Java 17 | Enterprise deployment domain and policy management |
| PostgreSQL | PostgreSQL 14+ | Relational CI/CD operations and audit management |

Each implementation is independently executable. The Python, JavaScript, C++, and Java implementations simulate Kubernetes operations in memory. The SQL implementation stores CI/CD workflow data and enforces selected database-level integrity rules.

The implementations do not require a live Kubernetes cluster.

---

## 1. Kubernetes and CI/CD Fundamentals

### Continuous Integration

Continuous Integration (CI) is the process of automatically validating source-code changes when developers commit or push changes to a repository.

A CI pipeline commonly performs:

- Source revision validation.
- Dependency installation.
- Application compilation or packaging.
- Unit testing.
- Integration testing.
- Static analysis.
- Container image construction.
- Software composition analysis.
- Container vulnerability scanning.
- Artifact generation.

The objective is to identify defects before an application reaches a deployment environment.

### Continuous Delivery

Continuous Delivery (CD) extends CI by preparing validated application artifacts for deployment.

A successful pipeline produces a deployable artifact and verifies that the artifact satisfies environment-specific deployment policies.

Production deployment may require a separate authorization or approval stage.

### Continuous Deployment

Continuous Deployment automates the production deployment of changes that satisfy all required quality, security, and governance conditions.

The distinction is:

| Concept | Main responsibility |
|---|---|
| CI | Validate and build software |
| Continuous Delivery | Prepare validated software for deployment |
| Continuous Deployment | Automatically release eligible changes |
| Kubernetes | Run and manage containerized workloads |

### End-to-End Architecture

The implemented workflow follows this logical structure:

Source Repository
    |
    v
Commit and Source Validation
    |
    v
CI Pipeline
    |
    +---- Build Application
    |
    +---- Automated Tests
    |
    +---- Security Scanning
    |
    v
Container Image
    |
    v
Container Registry
    |
    v
Deployment Policy Evaluation
    |
    v
Kubernetes Deployment
    |
    +---- ReplicaSet
    |
    +---- Pods
    |
    +---- Services
    |
    +---- Readiness Verification
    |
    v
Successful Rollout
    |
    +---- Deployment Monitoring
    |
    +---- Rollback if Required

A failed validation, test, or security gate prevents progression to the next applicable delivery stage.

---

## 2. Kubernetes Architecture

### Cluster

A Kubernetes cluster is the execution environment for containerized applications.

It consists of:

- Control plane components.
- Worker nodes.
- Kubernetes API server.
- Scheduler.
- Controller manager.
- Cluster data store.
- Container runtime.
- Networking components.

The control plane manages the desired state of applications and coordinates workload scheduling.

### Namespace

A namespace provides logical separation of Kubernetes resources.

Typical environments include:

| Namespace | Purpose |
|---|---|
| development | Development deployments |
| staging | Pre-production validation |
| production | Live application workloads |

Namespaces help organize workloads, policies, quotas, and access permissions.

A namespace alone does not provide complete security isolation. Network policies, RBAC, resource quotas, and admission controls provide additional enforcement.

### Pod

A Pod is the smallest deployable Kubernetes workload unit.

It contains one or more containers that share networking and selected storage resources.

Applications generally run inside containers managed by Pods.

### Deployment

A Kubernetes Deployment manages the desired state of replicated application Pods.

Important fields include:

- `replicas`: Desired number of Pods.
- `selector`: Identifies the Pods controlled by the Deployment.
- `template`: Defines the Pod specification.
- `strategy`: Determines the update strategy.
- `revisionHistoryLimit`: Controls retained ReplicaSet history.
- `progressDeadlineSeconds`: Defines the rollout progress deadline.

A Deployment controller continuously attempts to reconcile actual cluster state with the declared desired state.

### ReplicaSet

A ReplicaSet maintains the required number of matching Pods.

When a Deployment changes its Pod template, Kubernetes creates a new ReplicaSet and gradually replaces Pods managed by the previous ReplicaSet.

### Service

A Service provides a stable network endpoint for a group of Pods.

Common service types include:

- ClusterIP.
- NodePort.
- LoadBalancer.
- ExternalName.

A Service is generally used to expose application workloads independently of individual Pod addresses.

### ConfigMap and Secret

A ConfigMap stores non-confidential configuration.

A Secret stores confidential configuration such as credentials, tokens, and certificates.

Secrets require appropriate access controls and encryption at rest. Storing a value in a Kubernetes Secret does not automatically make it safe.

---

## 3. CI Pipeline Design

### Source Validation

The source validation stage checks whether the application metadata is valid.

The implementations validate:

- Application name.
- Application version.
- Source revision.
- Source branch.
- Container port.
- Replica count.
- Deployment environment.

The production policy requires the `main` branch.

A production deployment should use an immutable source revision rather than relying only on a mutable branch name.

### Build Stage

The build stage produces the application artifact and prepares its container image.

A typical container build process uses a Dockerfile.

A production-oriented multi-stage Dockerfile separates the build environment from the runtime environment.

The build process should:

- Use a controlled build environment.
- Pin important dependency versions.
- Avoid embedding credentials.
- Minimize the runtime image.
- Run the application as a non-root user.
- Exclude unnecessary files through `.dockerignore`.
- Record the source revision.
- Generate software bills of materials where required.

Build reproducibility is important because the same source revision should produce a verifiable artifact under controlled build conditions.

### Testing Stage

Testing verifies application behavior before publication.

| Test type | Purpose |
|---|---|
| Unit testing | Validates individual functions and components |
| Integration testing | Validates interactions between components |
| Contract testing | Validates communication interfaces |
| Container testing | Validates container behavior |
| Manifest validation | Checks Kubernetes resource definitions |
| End-to-end testing | Validates complete application workflows |

A failed required test prevents image publication and deployment.

The Python, JavaScript, C++, and Java programs represent required tests as pipeline gates.

The PostgreSQL implementation stores individual test results in `status_checks`.

### Security Scanning

Security scanning evaluates the risks associated with application dependencies and container images.

Common vulnerability classifications include:

- Critical.
- High.
- Medium.
- Low.

The implemented production policies reject images with critical or high vulnerabilities.

The Java implementation also demonstrates an optional policy that rejects medium vulnerabilities.

A complete security process should consider:

- Dependency vulnerabilities.
- Container operating-system vulnerabilities.
- Exposed credentials.
- Insecure configurations.
- Image provenance.
- Software supply-chain integrity.
- Runtime privileges.
- Kubernetes RBAC permissions.

A vulnerability scan is a point-in-time assessment. New vulnerabilities can be disclosed after an image has been published.

---

## 4. Container Images and Registries

### Container Image

A container image is an immutable package containing the application and its required runtime dependencies.

A typical reference has this structure:

`registry.example.com/payment-api:1.0.0`

Its components are:

| Component | Meaning |
|---|---|
| Registry | Image storage endpoint |
| Repository | Application image name |
| Tag | Human-readable version |
| Digest | Content-addressed image identifier |

### Image Tags and Digests

An image tag is a mutable reference.

For example, `payment-api:latest` can refer to different image contents at different times.

A digest identifies specific image content.

A production deployment should preferably reference an image using its digest:

`registry.example.com/payment-api@sha256:...`

This reduces ambiguity and helps ensure that the deployed image matches the validated artifact.

The Python, C++, and JavaScript implementations demonstrate image digest tracking. The Java implementation uses a simulated immutable image reference.

These implementations use demonstration fingerprints rather than executing a real container build or computing a production OCI image digest.

### Container Registry

A container registry stores published container images.

A typical workflow is:

1. Build the container image.
2. Run tests.
3. Scan the image.
4. Authenticate to the registry.
5. Push the image.
6. Verify the published artifact.
7. Record its digest.
8. Reference that digest during deployment.

Registry access should use short-lived credentials or workload identity where supported.

---

## 5. Kubernetes Deployment Strategies

### Rolling Update

A rolling update gradually replaces old Pods with new Pods.

It minimizes application interruption when sufficient healthy replicas and available capacity exist.

Two important configuration parameters are:

- `maxSurge`: Additional Pods permitted during an update.
- `maxUnavailable`: Pods allowed to be unavailable during an update.

For example, a Deployment with three replicas may temporarily create an additional Pod while replacing an existing Pod.

The deployment should not be considered successful merely because the Kubernetes API accepted the manifest.

The rollout must reach its required readiness state.

### Recreate Strategy

The Recreate strategy terminates existing Pods before creating replacement Pods.

This may cause temporary downtime.

It can be appropriate for applications that cannot safely run multiple versions simultaneously.

### Blue-Green Deployment

Blue-green deployment maintains two application environments:

- Blue: Current production version.
- Green: New candidate version.

Traffic is switched after the green environment passes verification.

This strategy supports controlled release switching but requires additional infrastructure capacity.

### Canary Deployment

Canary deployment gradually exposes a new application version to a limited portion of production traffic.

Traffic exposure increases when monitoring indicates acceptable behavior.

A canary release can use metrics such as:

- HTTP error rate.
- Request latency.
- CPU utilization.
- Memory utilization.
- Application-specific business failures.

The implementations model a rolling deployment and rollback. They do not implement actual blue-green traffic switching or progressive canary traffic allocation.

---

## 6. Readiness, Liveness and Startup Probes

Kubernetes probes determine the health and availability of application containers.

| Probe | Purpose |
|---|---|
| Readiness probe | Determines whether a container can receive traffic |
| Liveness probe | Determines whether a container should be restarted |
| Startup probe | Protects applications that require additional initialization time |

Readiness and liveness probes have different responsibilities.

A container can be running but not ready to receive traffic.

A failed readiness probe removes the Pod from normal Service traffic until it becomes ready again.

A failed liveness probe can trigger container restart behavior.

A production application should define realistic probe paths, timeouts, thresholds, and initial delays.

The implementations use simulated readiness checks and replica counts to demonstrate deployment verification.

---

## 7. Pipeline State Management

The four application implementations use an explicit pipeline lifecycle.

| Stage | Responsibility |
|---|---|
| PENDING | Pipeline created |
| VALIDATING | Validate source and application configuration |
| BUILDING | Prepare application image |
| TESTING | Evaluate automated tests |
| SCANNING | Evaluate security results |
| PUBLISHING | Publish container image |
| DEPLOYING | Apply Kubernetes deployment |
| VERIFYING | Check rollout readiness |
| SUCCEEDED | Delivery completed |
| FAILED | A required operation failed |

The stage sequence prevents deployment from proceeding after failed validation, testing, or security checks.

The implementations record errors and pipeline events to support debugging.

A production implementation should also persist pipeline events in durable storage.

---

## 8. Rollback and Deployment Recovery

Rollback restores a previously successful application version when a new deployment causes problems.

For example:

| Deployment revision | Image | State |
|---|---|---|
| 1 | payment-api:1.0.0 | READY |
| 2 | payment-api:2.0.0 | FAILED |
| 3 | payment-api:1.0.0 | READY after rollback |

The third revision represents a new deployment using the previous image.

Rollback does not necessarily mean deleting deployment history or rewriting previous records.

A Kubernetes Deployment can use its rollout history to restore a previous Pod template.

The application implementations maintain their own simplified deployment histories.

A production rollback process must also consider:

- Database schema compatibility.
- Data migration reversibility.
- Configuration changes.
- Persistent volumes.
- External service dependencies.
- Secret rotation.
- Backward-compatible API behavior.

Rolling back application containers cannot automatically reverse irreversible database changes.

---

## 9. Python Implementation

The Python program uses object-oriented modeling to represent the CI/CD workflow.

### Main Components

| Component | Responsibility |
|---|---|
| `Application` | Defines application metadata |
| `PipelineConfig` | Defines deployment environment rules |
| `PipelineRun` | Maintains execution state and audit events |
| `ContainerRegistry` | Simulates image publication |
| `KubernetesCluster` | Simulates deployment and rollback |
| `Pipeline` | Orchestrates the workflow |

### Important Mechanisms

**Dataclasses**

Dataclasses represent application specifications, deployment records, and pipeline execution information.

**Enums**

Enums prevent arbitrary values from being used for pipeline stages and deployment states.

**Exceptions**

Custom exceptions distinguish validation failures from deployment failures.

**Dictionaries**

Dictionaries maintain image references, pipeline executions, active deployments, and historical deployments.

**Assertions**

Assertions verify successful deployment, failed rollout handling, rollback, and test-gate enforcement.

### Demonstration Scenarios

The program executes:

1. A successful production deployment.
2. A failed Kubernetes rollout.
3. A rollback to the previous deployment.
4. A rejected deployment caused by failed tests.

The script uses Python's standard library and does not require external packages.

---

## 10. JavaScript Implementation

The JavaScript implementation emphasizes asynchronous orchestration and event-driven execution.

### Main Components

| Component | Responsibility |
|---|---|
| `PipelinePolicy` | Evaluates environment and security policies |
| `ImageRegistry` | Maintains published image references |
| `KubernetesController` | Manages deployment state and history |
| `CICDPipeline` | Executes asynchronous pipeline stages |

### JavaScript-Specific Mechanisms

**EventEmitter**

The `EventEmitter` class communicates pipeline events and deployment lifecycle changes.

Events include:

- `pipeline:stage`
- `deployment:started`
- `deployment:ready`
- `deployment:failed`
- `deployment:rollback`

**Promises and async/await**

Asynchronous execution represents build and deployment operations without blocking the entire application.

**Map and Set**

`Map` maintains deployment state and registry records.

`Set` stores unique required checks.

**Private Class Fields**

Private fields protect internal registry and controller state from direct external modification.

**structuredClone**

Deployment records are copied before being returned, reducing accidental external mutation of internal state.

### Demonstration Scenarios

The program demonstrates successful execution, deployment failure, rollback, and failed automated checks.

It also demonstrates event listeners for operational monitoring.

The implementation requires Node.js 18 or later.

---

## 11. C++17 Implementation

The C++ implementation emphasizes deterministic governance evaluation and explicit state management.

### Main Components

| Component | Responsibility |
|---|---|
| `Application` | Represents deployment metadata |
| `PipelinePolicy` | Stores required checks and environment rules |
| `ImageRegistry` | Maintains simulated image records |
| `KubernetesCluster` | Maintains deployment and rollback state |
| `GovernanceEngine` | Evaluates pipeline eligibility and execution |

### C++17-Specific Mechanisms

**Enums**

Strongly typed enumerations represent deployment environments, execution stages, and deployment states.

**Structs**

Application, image, deployment, and pipeline records use explicit data structures.

**STL Containers**

The implementation uses:

- `map` for registry and deployment state.
- `set` for unique required checks.
- `vector` for deployment history.
- `optional` for potentially unavailable values.

**Exception Handling**

The governance engine catches operational exceptions and converts them into recorded pipeline failures.

**Algorithms**

STL algorithms validate application identifiers and inspect collections.

### Complexity Considerations

Let:

- N represent the number of stored deployments.
- C represent the number of required checks.
- H represent the number of historical deployment revisions.

The principal operations have these approximate complexities:

| Operation | Complexity |
|---|---|
| Map-based deployment lookup | O(log N) |
| Required-check evaluation | O(C log C) for map-backed lookup |
| Deployment history insertion | Amortized O(1) |
| Rollback history retrieval | O(1) |
| Application-name validation | O(L), where L is name length |

The image fingerprint is deliberately a non-cryptographic demonstration mechanism. It must not be used as a real container image integrity or security control.

Compilation requires a C++17-compatible compiler.

---

## 12. Java 17 Implementation

The Java implementation emphasizes enterprise application architecture, immutable domain specifications, and explicit deployment policies.

### Main Components

| Component | Responsibility |
|---|---|
| `Application` | Immutable application specification |
| `DeploymentPolicy` | Environment-specific policy evaluation |
| `SecurityReport` | Vulnerability assessment |
| `ImageRegistry` | Image publication and lookup |
| `KubernetesService` | Deployment and rollback |
| `DeploymentService` | Pipeline orchestration |
| `PipelineRun` | Execution state and audit events |

### Java 17 Features

**Records**

Records represent immutable data structures such as application specifications, images, security reports, deployment policies, and audit events.

**Enums**

Enums constrain environment names, pipeline stages, and deployment states.

**Collections**

`Map`, `Set`, and `List` maintain policy, deployment, and audit information.

**Custom Exceptions**

`PipelineException` represents validation, policy, and operational failures.

**Synchronization**

Synchronized methods protect shared in-memory registry and deployment state when accessed concurrently.

**Immutable Collections**

`Set.copyOf` prevents callers from modifying required deployment checks after policy construction.

### Enterprise Policy Evaluation

The deployment policy evaluates:

- Source branch eligibility.
- Required automated checks.
- Security scan completion.
- Critical vulnerability count.
- High vulnerability count.
- Medium vulnerability acceptance.
- Minimum healthy replica count.

The service separates policy evaluation from Kubernetes deployment operations.

This separation makes deployment governance easier to test and maintain.

The simulated registry fingerprint is not a cryptographic security implementation.

---

## 13. PostgreSQL Data Architecture

The SQL implementation models CI/CD operations as relational data.

### Entity Relationship Model

Repository
    |
    +---- Branches
    |       |
    |       +---- Commits
    |
    +---- Pipeline Definitions
            |
            +---- Pipeline Runs
                    |
                    +---- Pipeline Stage Events
                    |
                    +---- Status Checks
                    |
                    +---- Build Artifacts
                            |
                            +---- Container Images
                                    |
                                    +---- Vulnerability Scans

Deployment Environments
    |
    +---- Deployment Policies
    |
    +---- Environment Clusters
    |
    +---- Deployments
            |
            +---- Rollout Checks
            |
            +---- Previous Deployment

### Core Tables

| Table | Purpose |
|---|---|
| `repositories` | Repository metadata |
| `branches` | Repository branch information |
| `commits` | Source revision records |
| `pipeline_definitions` | Pipeline configurations |
| `pipeline_runs` | Pipeline execution records |
| `pipeline_stage_events` | Stage-level audit events |
| `build_artifacts` | Produced application artifacts |
| `container_images` | Published container image references |
| `vulnerability_scans` | Security scan results |
| `deployment_environments` | Development, staging, and production environments |
| `kubernetes_clusters` | Cluster metadata |
| `environment_clusters` | Environment-to-cluster authorization |
| `deployment_policies` | Deployment requirements |
| `status_checks` | Automated validation results |
| `deployments` | Kubernetes deployment history |
| `rollout_checks` | Post-deployment verification results |

### Referential Integrity

Primary keys identify individual records.

Foreign keys maintain relationships between repositories, commits, pipelines, artifacts, images, and deployments.

Unique constraints prevent duplicate repository names, branch names within a repository, image references, and deployment revisions.

Check constraints enforce valid values for replica counts, vulnerability counts, and deployment readiness.

### Database Triggers

The `validate_pipeline_transition` trigger prevents changes to terminal pipeline states.

The `validate_deployment_state` trigger prevents a deployment from entering the READY state before all desired replicas are ready.

These database controls provide an additional layer of consistency.

They do not replace Kubernetes admission policies or controller-level validation.

### Deployment Eligibility Function

The `deployment_eligibility` function evaluates whether a pipeline run is eligible for deployment.

It verifies:

1. An active deployment policy exists.
2. The pipeline completed successfully.
3. The source branch matches the required branch.
4. Required automated checks passed.
5. The container image was published.
6. The security scan completed.
7. Vulnerability thresholds are satisfied.

The function returns a Boolean eligibility decision and an explanatory reason.

### Transactional Deployment Procedure

The `register_deployment` procedure registers a new deployment only after checking deployment eligibility.

It also verifies:

- Environment-to-cluster authorization.
- Required replica count.
- Published image availability.
- Previous deployment history.

The procedure uses transaction-compatible SQL operations.

Concurrent deployment registration in a production system should use appropriate transaction isolation, explicit locking, and a uniqueness strategy to prevent competing revisions.

### Reporting

The SQL implementation includes:

- Pipeline execution reporting.
- Automated test results.
- Deployment eligibility reporting.
- Pipeline success-rate aggregation.
- Vulnerability reporting.
- Deployment history.
- Replica readiness reporting.
- Rollback relationship inspection.

Indexes support common filtering and reporting operations.

---

## 14. Pull Requests, Code Review and Repository Governance

Repository governance controls how source changes become eligible for CI/CD execution.

These mechanisms have separate responsibilities.

| Mechanism | Responsibility |
|---|---|
| Pull Request | Proposes a source-code change |
| Code Review | Evaluates the proposed changes |
| Approval | Records a review decision |
| Branch Protection | Enforces repository-level merge requirements |
| CI Pipeline | Validates the proposed source revision |
| CD Pipeline | Publishes and deploys validated artifacts |

A Pull Request does not itself deploy an application.

A successful code review does not guarantee that automated tests pass.

An approval does not replace security scanning.

Branch protection does not verify that an application works correctly at runtime.

A governed production delivery workflow generally requires all applicable repository and deployment controls to pass before release.

The application implementations enforce a simplified production source-branch policy. The PostgreSQL model records source branches and pipeline execution history.

The implementations do not attempt to reproduce a complete Git hosting platform's Pull Request, review, or approval engine.

---

## 15. Production Security and Governance

A production Kubernetes CI/CD architecture must protect the complete software delivery chain.

### Identity and Access Management

Apply least-privilege access to:

- Source repositories.
- Build agents.
- Container registries.
- Kubernetes API endpoints.
- Deployment service accounts.
- Secrets.
- Production namespaces.

Use Kubernetes RBAC to limit access to the required resources and operations.

### Secrets Management

Do not embed credentials in:

- Dockerfiles.
- Source code.
- Container image layers.
- CI configuration files.
- Application logs.
- Public artifact metadata.

Use an appropriate secret-management mechanism and rotate credentials when necessary.

### Supply-Chain Security

A mature pipeline should verify:

- Trusted image provenance.
- Artifact integrity.
- Dependency security.
- Image signatures.
- Software bills of materials.
- Build isolation.
- Deployment authorization.

A container digest provides content identification, not proof that the image came from a trusted builder.

Image signing and provenance verification provide additional assurance.

### Kubernetes Runtime Security

Production workloads should consider:

- Non-root execution.
- Read-only root filesystems.
- Dropped Linux capabilities.
- Seccomp profiles.
- Resource requests and limits.
- Network policies.
- Pod security standards.
- Restricted service-account permissions.
- Admission control.

### Deployment Authorization

Separate build permissions from production deployment permissions.

A build agent should not automatically receive unrestricted cluster-administrator privileges.

Prefer narrowly scoped service accounts and environment-specific deployment identities.

---

## 16. Failure Modes and Recovery

| Failure | Detection | Expected response |
|---|---|---|
| Invalid source metadata | Validation stage | Reject pipeline |
| Build failure | Build stage | Stop artifact publication |
| Failed unit tests | Test stage | Reject release candidate |
| Failed integration tests | Test stage | Reject release candidate |
| Critical vulnerability | Security stage | Block image publication or deployment |
| Registry publication failure | Publishing stage | Retry according to policy |
| Image unavailable | Registry verification | Stop deployment |
| Insufficient cluster capacity | Kubernetes scheduler | Monitor pending Pods |
| Image pull failure | Pod events | Inspect registry access and image reference |
| Readiness failure | Readiness probes | Prevent traffic from reaching unready Pods |
| Rollout timeout | Deployment controller | Stop or recover rollout |
| Application regression | Monitoring | Execute controlled rollback |
| Database incompatibility | Application verification | Apply an explicit data recovery strategy |

A production system should distinguish between transient failures and permanent failures.

Transient failures may justify bounded retries with exponential backoff and jitter.

Permanent validation and policy failures should not be retried without changing the underlying conditions.

---

## 17. Performance and Scalability

CI/CD throughput depends on build duration, test execution, artifact transfer, registry performance, and deployment capacity.

Important optimization strategies include:

- Parallelizing independent tests.
- Caching dependency downloads.
- Using reproducible build caches.
- Avoiding unnecessarily large container images.
- Reusing build infrastructure.
- Limiting concurrent production deployments.
- Using incremental testing where appropriate.
- Retaining only necessary build artifacts.
- Separating deployment environments.
- Monitoring Kubernetes resource utilization.

Database indexes should support the actual query workload rather than being created indiscriminately.

The PostgreSQL implementation uses indexes on pipeline status, commit history, status checks, deployment history, and image digests.

For large installations, partitioning pipeline event and audit tables by time may improve retention and maintenance operations.

---

## 18. Execution and Compilation

All five source implementations are independent.

| Implementation | Runtime or compiler |
|---|---|
| Python | Python 3.10 or later |
| JavaScript | Node.js 18 or later |
| C++ | C++17-compatible compiler |
| Java | Java 17 |
| PostgreSQL | PostgreSQL 14 or later |

The Python implementation uses only standard-library modules.

The JavaScript implementation uses Node.js built-in modules.

The C++ implementation uses the standard library.

The Java implementation uses the Java 17 standard library.

The SQL implementation creates the `cicd` schema and its associated database objects.

The scripts include sample execution scenarios and assertions to demonstrate successful delivery, failed quality gates, security rejection, deployment failure, and rollback behavior.

---

## 19. Implementation Limitations and Technical Boundaries

The implementations are executable workflow simulations and relational governance models, not production Kubernetes deployment agents.

They do not execute real Docker builds, push images to external registries, authenticate against a cluster, or invoke the Kubernetes API.

The simulated image fingerprints in the Python, C++, and Java implementations are educational identifiers rather than production cryptographic attestations.

The JavaScript and Python implementations use SHA-256 to calculate deterministic demonstration fingerprints, but these fingerprints do not represent actual OCI image digests.

The database stores cluster endpoints as metadata and does not establish network connections to those clusters.

The PostgreSQL deployment eligibility function evaluates recorded pipeline evidence. It cannot independently prove that an external CI runner or Kubernetes cluster actually performed the claimed operations.

A production implementation must connect these models to actual source-control events, isolated build runners, artifact registries, security scanners, authenticated Kubernetes API operations, monitoring systems, and durable audit infrastructure.

The central engineering principle is that a successful build is not equivalent to a successful deployment. A reliable Kubernetes CI/CD system must validate source changes, preserve artifact identity, enforce security and environment policies, verify runtime readiness, and maintain a recoverable deployment history.
