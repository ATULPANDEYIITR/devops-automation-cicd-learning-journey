# Kubernetes Fundamentals: Cluster Architecture, Control Plane, Nodes and Workloads

## 1. Technical Scope

Kubernetes is an open-source container orchestration platform that automates the deployment, scheduling, scaling and management of containerized applications.

A Kubernetes cluster consists of two major architectural areas:

1. **Control plane:** Maintains the desired state of the cluster and coordinates cluster operations.
2. **Worker nodes:** Execute application workloads inside Pods.

The implementations model the relationship between cluster architecture, resource allocation, workload management and service discovery.

The five source files provide complementary perspectives:

| File | Implementation perspective | Primary responsibility |
|---|---|---|
| Python | Cluster simulation | Model cluster objects and operational workflows |
| JavaScript | Event-driven architecture | Model asynchronous reconciliation and cluster events |
| C++17 | Resource management engine | Implement resource-aware scheduling and state validation |
| Java 17 | Enterprise domain model | Represent cluster components using explicit domain types |
| PostgreSQL | Relational architecture | Persist cluster state, enforce integrity and generate reports |

These are independent implementations. They do not share runtime state or communicate with an actual Kubernetes cluster.

---

## 2. Kubernetes Cluster Architecture

<text></text>

The cluster architecture can be represented as follows:

    KUBERNETES CLUSTER
    |
    +-- CONTROL PLANE
    |   |
    |   +-- kube-apiserver
    |   +-- etcd
    |   +-- kube-scheduler
    |   +-- kube-controller-manager
    |   +-- cloud-controller-manager
    |
    +-- WORKER NODES
        |
        +-- Node 1
        |   |
        |   +-- kubelet
        |   +-- container runtime
        |   +-- kube-proxy (where deployed)
        |   +-- Pods
        |
        +-- Node 2
            |
            +-- kubelet
            +-- container runtime
            +-- kube-proxy (where deployed)
            +-- Pods

The control plane manages the cluster's desired state. Worker nodes execute workloads and report their operational state.

The implementations explicitly model the control-plane components and worker nodes. Kubelet, the container runtime and kube-proxy are architectural concepts rather than independently simulated processes.

### 2.1 kube-apiserver

The API server is the primary interface to the Kubernetes control plane.

Its responsibilities include:

- Receiving Kubernetes API requests.
- Authenticating API clients.
- Authorizing operations.
- Applying admission controls.
- Validating API objects.
- Coordinating access to cluster state.

The API server provides the interface through which clients and controllers interact with cluster resources.

The Python and Java implementations use a control-plane health check before accepting important cluster-management operations.

The PostgreSQL implementation represents API availability through the `cluster_control_plane_healthy()` function.

### 2.2 etcd

etcd is a distributed key-value store used by Kubernetes to persist cluster state.

It stores information such as:

- Cluster configuration.
- Kubernetes API objects.
- Workload specifications.
- Node information.
- Resource metadata.

The Kubernetes API server interacts with etcd to persist and retrieve cluster state.

The PostgreSQL implementation uses relational tables to represent similar domain information for educational purposes. PostgreSQL is not a replacement for Kubernetes etcd.

### 2.3 kube-scheduler

The scheduler assigns newly created, unscheduled Pods to suitable worker nodes.

Scheduling considers several factors:

- Available CPU.
- Available memory.
- Node readiness.
- Resource requests.
- Scheduling constraints.
- Affinity and anti-affinity.
- Taints and tolerations.
- Other scheduling policies.

The scheduler does not execute application containers. It selects an appropriate node for a Pod.

The implementations use resource-aware scheduling based on CPU and memory requests.

### 2.4 kube-controller-manager

The controller manager executes control loops that monitor cluster state and attempt to reconcile actual state with desired state.

Examples include:

- Node lifecycle management.
- Deployment-related reconciliation through controllers.
- Replica management.
- Endpoint-related control.
- Namespace management.

A controller repeatedly compares the desired and observed states.

The Python, JavaScript and Java implementations simulate Deployment reconciliation by comparing desired replicas with running replicas.

### 2.5 cloud-controller-manager

The cloud controller manager integrates Kubernetes with supported cloud-provider functionality.

Its responsibilities can include:

- Cloud-node integration.
- Load balancer provisioning.
- Cloud routes.
- Storage-related integration.

It is represented in the PostgreSQL component model but is not required to be present in every cluster architecture.

---

## 3. Worker Nodes

A worker node is a machine that provides the compute resources required to execute Pods.

A node normally contains:

| Component | Responsibility |
|---|---|
| kubelet | Ensures assigned Pods and containers run as specified |
| Container runtime | Runs and manages containers |
| kube-proxy | Implements Service networking behavior where deployed |
| Operating system | Provides the underlying execution environment |
| Compute resources | Supplies CPU, memory and other required resources |

### 3.1 Node capacity

Node capacity describes the resources available on a worker node.

The implementations represent CPU using millicores and memory using megabytes.

For example:

| Resource | Capacity |
|---|---:|
| CPU | 4,000 millicores |
| Memory | 8,192 MB |

One CPU core is equivalent to 1,000 millicores.

A Pod requesting 500 millicores requires half a CPU core.

The basic allocation equations are:

\[
CPU_{available}=CPU_{capacity}-CPU_{allocated}
\]

\[
Memory_{available}=Memory_{capacity}-Memory_{allocated}
\]

The scheduling implementations reject workloads that exceed available requested-resource capacity.

### 3.2 Node states

The implementations represent three node states:

| State | Meaning |
|---|---|
| Ready | Node is considered available for scheduling |
| NotReady | Node is not considered healthy |
| SchedulingDisabled | Node is cordoned and unavailable for new scheduling |

A cordoned node can continue running existing Pods. Cordon and drain are different operations.

A drain operation attempts to evict eligible workloads according to Kubernetes eviction and disruption rules.

The failure scenarios in the source files demonstrate how a NotReady node affects the Pods assigned to it.

---

## 4. Kubernetes Workload Objects

Kubernetes uses declarative workload objects to describe application execution.

The central distinction is between declaring the desired state and observing the actual state.

### 4.1 Containers

A container is an isolated execution environment containing an application and its required runtime dependencies.

Container images provide the filesystem and application content used to start containers.

An image reference commonly contains:

- Registry.
- Repository.
- Tag or digest.

Example:

    registry.example.internal/inventory-api:1.0

Image tags are convenient identifiers but can be mutable. Production deployments benefit from digest-based image references and verified image provenance.

The implementations model container names, image references, readiness and restart counts.

### 4.2 Pods

A Pod is the smallest deployable unit in Kubernetes.

A Pod can contain one or multiple containers.

Containers within the same Pod share:

- Network namespace and Pod IP.
- Port space.
- Configured volumes.
- A common scheduling location.

A Pod can also contain init containers and other supported container types.

The source files implement single-container Pods to keep the resource and lifecycle model explicit.

A Pod's lifecycle includes states such as:

| State | Meaning |
|---|---|
| Pending | Accepted but not yet running |
| Running | At least one container is running |
| Succeeded | All containers completed successfully |
| Failed | Execution completed unsuccessfully |
| Unknown | The system cannot determine the Pod state |

`Terminating` is represented in the implementations as an operational deletion state.

The Kubernetes Pod phase and the user-visible lifecycle details are not identical. For example, `Terminating` is not a standard Pod phase.

### 4.3 Deployments

A Deployment manages application replicas through ReplicaSets.

Its specification defines:

- Application Pod template.
- Desired replica count.
- Container image.
- Update strategy.
- Selector.
- Other Pod configuration.

A Deployment controller manages the corresponding ReplicaSets.

Example:

    Deployment: inventory-api
    Desired replicas: 3
    Image: inventory-api:1.0

The controller attempts to maintain three appropriate replicas.

If a Pod fails, the workload controllers attempt to restore the desired state.

The Python, JavaScript and Java implementations provide replica reconciliation and scaling operations.

### 4.4 ReplicaSets

A ReplicaSet maintains a specified number of matching Pods.

Its primary purpose is replica maintenance.

Deployments normally manage ReplicaSets rather than requiring administrators to manage ReplicaSets directly.

During a Deployment rollout, a new ReplicaSet can be created while the previous ReplicaSet is scaled down according to the update strategy.

The PostgreSQL model represents this relationship through:

- `deployments`
- `replica_sets`
- `pods`

### 4.5 StatefulSets

A StatefulSet manages workloads that require stable identities and persistent storage characteristics.

Typical use cases include:

- Distributed databases.
- Stateful application clusters.
- Systems requiring predictable Pod identities.
- Applications requiring ordered deployment or termination.

Unlike a typical Deployment, StatefulSet Pods have stable ordinal identities.

The five implementations focus on Deployments and ReplicaSets. StatefulSet behavior is outside their simulated workflow.

### 4.6 DaemonSets

A DaemonSet ensures that a Pod runs on each eligible node, or on a selected subset of nodes.

Typical applications include:

- Node monitoring agents.
- Log collection agents.
- Network components.
- Security agents.

DaemonSets are node-oriented rather than replica-count-oriented.

### 4.7 Jobs and CronJobs

A Job manages Pods that perform finite tasks and eventually complete.

A CronJob creates Jobs according to a schedule.

Examples include:

- Database backups.
- Batch processing.
- Scheduled reporting.
- Data migration.

These workloads differ from continuously running Deployments.

---

## 5. Scheduling and Resource Management

Kubernetes scheduling involves selecting a node that can accommodate a Pod and satisfies its scheduling constraints.

### 5.1 Resource requests

A resource request describes the amount of a resource required for scheduling.

For example:

| Resource | Request |
|---|---:|
| CPU | 500m |
| Memory | 512Mi |

The scheduler uses requests when evaluating node suitability.

### 5.2 Resource limits

A resource limit defines an upper resource boundary.

CPU and memory limits have different runtime behavior:

- CPU limits are enforced through CPU throttling.
- Memory limits can result in termination due to an out-of-memory condition.

Requests and limits are not interchangeable.

The implementations focus on resource requests and node allocation. They do not simulate operating-system-level resource enforcement or CPU throttling.

### 5.3 Scheduling algorithm

The simplified scheduling process is:

    Pod Created
        |
        v
    Check Pod Requirements
        |
        v
    Identify Eligible Nodes
        |
        v
    Evaluate Available CPU and Memory
        |
        v
    Select a Node
        |
        v
    Assign Pod to Node
        |
        v
    Pod Starts

A real Kubernetes scheduler has filtering, scoring, binding and additional scheduling stages.

The provided implementations use a simplified resource-based selection algorithm.

The complexity of evaluating N nodes is approximately \(O(N)\), excluding the cost of resource accounting.

The Python and JavaScript implementations calculate allocations from assigned Pods. The PostgreSQL implementation maintains explicit allocation records and uses indexes for retrieval.

### 5.4 Resource exhaustion

A scheduling failure occurs when no eligible node can accommodate the requested resources or satisfy other scheduling constraints.

A Pod can remain Pending when scheduling is unsuccessful.

The source files include oversized workload scenarios to demonstrate scheduling rejection.

---

## 6. Kubernetes Services and Networking

Pods are replaceable workload instances. Their IP addresses can change when they are recreated.

A Service provides a stable networking abstraction for accessing a group of Pods.

### 6.1 Service selectors

A Service selector identifies matching Pods using labels.

Example:

    app = inventory-api

A Service selects Pods whose labels match the selector.

The Python, JavaScript and Java implementations provide endpoint discovery through label matching.

The PostgreSQL implementation uses:

- `services`
- `service_selectors`
- `pod_labels`
- `service_endpoints`

### 6.2 Service types

| Service type | Function |
|---|---|
| ClusterIP | Exposes an application through an internal cluster address |
| NodePort | Exposes a Service through a port on eligible nodes |
| LoadBalancer | Integrates with supported external load-balancing infrastructure |
| ExternalName | Maps a Service name to an external DNS name |

The SQL model includes ClusterIP, NodePort and LoadBalancer.

ExternalName is not implemented.

### 6.3 Endpoint discovery

A Service routes traffic to eligible endpoints.

The simplified model considers:

1. Namespace compatibility.
2. Label selector compatibility.
3. Pod running state.
4. Readiness state.

Real Kubernetes endpoint management also involves EndpointSlices and additional networking behavior.

---

## 7. Kubernetes Reconciliation

Reconciliation is a central Kubernetes operating principle.

A controller observes actual state, compares it with desired state and performs operations to reduce the difference.

For a Deployment:

\[
ReplicaDifference =
DesiredReplicas - RunningReplicas
\]

If the difference is positive, additional Pods are required.

If the difference is negative, excess replicas can be removed.

Example:

| Measurement | Value |
|---|---:|
| Desired replicas | 5 |
| Running replicas | 3 |
| Difference | 2 |
| Required action | Create 2 replicas |

Reconciliation is continuous in real Kubernetes.

It is not a one-time deployment command.

The implementations model reconciliation using:

- Python: `scale_deployment()`
- JavaScript: `reconcile()`
- C++17: `scaleDeployment()`
- Java 17: `scaleDeployment()`
- PostgreSQL: `reconcile_deployment()`

The database procedure performs its operations transactionally.

---

## 8. Rolling Updates and Rollbacks

A rolling update changes an application's version while attempting to maintain workload availability.

Example:

    Previous image: inventory-api:1.0
    New image: inventory-api:2.0

A Deployment can create replacement Pods and gradually remove previous Pods.

Important parameters include:

- `maxSurge`: Maximum additional Pods permitted during the update.
- `maxUnavailable`: Maximum unavailable Pods permitted during the update.

The implementations create replacement Pods before deleting the old Pods.

This illustrates the principle of maintaining application availability during version changes.

The simplified implementations do not reproduce the complete Kubernetes Deployment controller algorithm.

They do not fully model:

- Readiness probe delays.
- Startup probes.
- Progress deadlines.
- MinReadySeconds.
- Deployment rollback history.
- All combinations of surge and unavailability.
- PodDisruptionBudget interactions.

The Python, JavaScript, C++17 and Java 17 implementations also require sufficient temporary node capacity for their create-before-delete strategy.

A production Kubernetes Deployment can use different rollout configurations.

---

## 9. Failure Detection and Recovery

Kubernetes continuously monitors node and workload conditions.

A node can become unavailable because of:

- Machine failure.
- Network disconnection.
- Kubelet failure.
- Resource exhaustion.
- Operating-system failure.

The control plane can identify an unhealthy node through node status and heartbeat mechanisms.

Workload controllers can then attempt to restore the desired number of replicas.

### 9.1 Node failure workflow

    Worker Node Failure
        |
        v
    Node Becomes NotReady
        |
        v
    Existing Pod State Becomes Uncertain
        |
        v
    Control Plane Evaluates Node and Workloads
        |
        v
    Eligible Workloads Are Recreated or Rescheduled
        |
        v
    Desired Replica Count Is Restored

An important distinction is that Kubernetes does not simply transfer an existing running container from one machine to another.

A replacement Pod is generally created according to the workload specification.

The source files simulate failed Pods and subsequent scheduling.

### 9.2 Restart counts

Container restart counts provide useful operational information.

Repeated restarts can indicate:

- Application crashes.
- Configuration errors.
- Dependency failures.
- Resource-related termination.
- Failed health checks.

The implementations maintain restart counters.

### 9.3 Readiness and liveness probes

Readiness probes determine whether a container should receive application traffic.

Liveness probes determine whether a container should be restarted.

Startup probes provide additional time for applications with slow initialization.

These mechanisms are conceptually related but serve different operational purposes.

The implementations use a simplified readiness flag. They do not execute HTTP, TCP or command-based probes.

---

## 10. Implementation Architecture

### 10.1 Python

The Python implementation uses dataclasses, enumerations, dictionaries and object-oriented modeling.

Its principal classes are:

| Class | Responsibility |
|---|---|
| `ControlPlane` | Control-plane component health |
| `Node` | Worker-node capacity and Pod allocation |
| `Container` | Container image and readiness |
| `Pod` | Pod lifecycle |
| `Deployment` | Desired replica state |
| `Service` | Label-based workload selection |
| `Scheduler` | Resource-aware node selection |
| `KubernetesCluster` | Cluster operations and reporting |

Important operations include:

- `create_pod()`
- `create_deployment()`
- `scale_deployment()`
- `rolling_update()`
- `simulate_node_failure()`
- `recover_failed_pod()`
- `validate_cluster()`

The Python implementation also exports a JSON cluster report.

It uses standard-library modules and does not require external packages.

### 10.2 JavaScript

The JavaScript implementation provides an event-driven perspective.

It uses:

- `EventEmitter`
- `Map`
- `Set`
- Promises
- `async` and `await`
- Node.js filesystem operations
- UUID generation

The `KubernetesCluster` class emits events when cluster operations occur.

Examples include:

- `NodeAdded`
- `PodScheduled`
- `PodFailed`
- `NodeNotReady`
- `PodRecovered`
- `DeploymentReconciled`
- `RollingUpdateCompleted`

The asynchronous reconciliation process uses `setImmediate()` to yield to the event loop.

This demonstrates the distinction between event notification and actual cluster-state reconciliation.

The implementation requires Node.js 18 or later.

### 10.3 C++17

The C++ implementation focuses on resource accounting and explicit state management.

It uses:

- Strongly modeled enumerations.
- Structs for domain objects.
- Classes for cluster management.
- STL maps and vectors.
- Algorithms for filtering and validation.
- Exceptions for failure handling.
- Optional values for node assignments.

The `WorkerNode` class calculates resource allocations.

The `Scheduler` evaluates candidate nodes.

The `KubernetesCluster` class manages workloads and verifies cluster invariants.

This implementation emphasizes explicit ownership relationships and the cost of maintaining consistent references between Pods and nodes.

It uses no third-party libraries.

### 10.4 Java 17

The Java implementation provides an enterprise-oriented domain model.

It uses:

- Records for immutable resource values.
- Enums for workload states.
- Classes for mutable cluster objects.
- Collections for object relationships.
- Streams for reporting and filtering.
- Generics for type-safe data structures.
- AtomicInteger for identifier sequencing.
- Custom exceptions for operational errors.

The `ControlPlane`, `WorkerNode`, `Deployment`, `ClusterService`, `Scheduler` and `KubernetesCluster` classes separate domain responsibilities.

The implementation distinguishes desired replica counts, observed running Pods, scheduling state and operational failures.

It requires Java 17.

### 10.5 PostgreSQL

The SQL implementation models the cluster using relational entities.

The main relationships are:

    clusters
        |
        +-- control_plane_components
        |
        +-- worker_nodes
        |
        +-- namespaces
              |
              +-- deployments
              |     |
              |     +-- replica_sets
              |            |
              |            +-- pods
              |                 |
              |                 +-- pod_labels
              |
              +-- services
                    |
                    +-- service_selectors

    worker_nodes
        |
        +-- node_resource_allocations
        |
        +-- pods

    clusters
        |
        +-- cluster_events

The schema uses primary keys, foreign keys, unique constraints, checks and indexes.

It includes functions, procedures, triggers, views and transactional workflows.

The SQL model requires PostgreSQL 15 or later and uses `gen_random_uuid()` for Pod identifiers.

---

## 11. Database Design Decisions

### 11.1 Referential integrity

Foreign keys preserve relationships between cluster objects.

For example:

- A worker node belongs to a cluster.
- A namespace belongs to a cluster.
- A Deployment belongs to a namespace.
- A ReplicaSet belongs to a Deployment.
- A Pod belongs to a namespace and can reference a ReplicaSet and node.
- A Service belongs to a namespace.

Deletion behavior is explicitly configured using `CASCADE` or `SET NULL` where appropriate.

### 11.2 Resource allocation records

The `node_resource_allocations` table records resource reservations for scheduled Pods.

This separates resource allocation from the static capacity of a worker node.

A trigger validates whether a new allocation exceeds node capacity.

The trigger locks the corresponding node row to reduce conflicting concurrent allocation decisions.

For production-grade concurrent scheduling, transaction isolation, lock ordering, retry behavior and allocation consistency require additional testing.

### 11.3 Pod state validation

The `validate_pod_transition()` trigger restricts invalid Pod state transitions.

For example:

- Pending can become Running.
- Pending can become Failed.
- Running can become Failed.
- Failed can return to Pending during the modeled recovery workflow.
- Succeeded and Terminating are treated as terminal states.

This is a simplified application-level lifecycle model, not a complete representation of Kubernetes API validation.

### 11.4 Views

The database provides three principal reporting views.

| View | Purpose |
|---|---|
| `service_endpoints` | Identifies ready Pods selected by Services |
| `node_capacity_report` | Reports allocated and available node resources |
| `deployment_health_report` | Compares desired and observed replicas |

Views reduce repeated query logic and provide consistent reporting interfaces.

### 11.5 Transactions

Deployment reconciliation uses a transaction to group changes.

If scheduling fails during the transaction, database changes can be rolled back.

This prevents a partially committed database workflow.

---

## 12. Security and Operational Considerations

A production Kubernetes environment requires controls beyond the simplified models.

### 12.1 Authentication and authorization

Kubernetes uses authentication mechanisms and authorization policies to control API access.

Role-Based Access Control (RBAC) associates users, groups and service accounts with permissions.

Important considerations include:

- Least-privilege access.
- Namespace-scoped permissions.
- Restricted administrative privileges.
- Service account management.
- Secure API communication.

### 12.2 Network security

NetworkPolicies can control communication between selected Pods.

A production design should consider:

- Ingress restrictions.
- Egress restrictions.
- Namespace boundaries.
- Service exposure.
- Network plugin capabilities.

### 12.3 Image security

Container image security should include:

- Trusted registries.
- Image provenance.
- Vulnerability scanning.
- Image signing and verification.
- Digest-based deployment references.
- Restricted image-pull credentials.

The PostgreSQL model includes image verification metadata but does not implement image-signature verification.

### 12.4 Secrets

Kubernetes Secrets store sensitive configuration data.

Appropriate controls include:

- Restricted RBAC access.
- Encryption at rest.
- Secure external secret integration.
- Credential rotation.
- Avoiding secret exposure through logs.

The source files do not store actual credentials or secret values.

### 12.5 Monitoring and observability

A production cluster requires monitoring across:

- Control-plane health.
- Node availability.
- Pod readiness.
- Container restarts.
- CPU and memory utilization.
- Scheduling failures.
- Application availability.
- Network performance.

The implementations provide operational events and structured reports, but they do not implement a full monitoring or alerting system.

---

## 13. Edge Cases and Failure Handling

The five implementations include scenarios involving:

| Scenario | Expected behavior |
|---|---|
| Duplicate node | Reject registration |
| Duplicate Deployment | Reject creation |
| Negative replica count | Reject validation |
| Empty container image | Reject validation |
| Invalid service port | Reject creation |
| Insufficient node capacity | Reject scheduling |
| Unhealthy control plane | Reject protected operations |
| Missing Pod | Report not found |
| Missing node | Report not found |
| Node failure | Mark affected Pods failed |
| Failed Pod recovery | Attempt scheduling again |
| Rolling-update scheduling failure | Remove newly created replacements |
| Resource over-allocation | Reject allocation |
| Invalid Pod transition | Reject state update |

A production implementation must also address additional situations:

- Duplicate scheduling requests.
- Concurrent controller operations.
- API request retries.
- Stale resource versions.
- Pod eviction.
- Persistent volume attachment.
- Image-pull failures.
- Admission webhook failures.
- Network partition recovery.
- PodDisruptionBudgets.
- Affinity and anti-affinity conflicts.
- Taints and tolerations.
- Quotas and LimitRanges.

---

## 14. Execution Requirements

### Python

Requirements:

- Python 3.10 or later.
- No external dependencies.

Run:

    python kubernetes_fundamentals.py

The script creates `kubernetes_cluster_report.json` in the current working directory.

### JavaScript

Requirements:

- Node.js 18 or later.
- No npm dependencies.

Run:

    node kubernetes_fundamentals.js

The script creates `kubernetes_cluster_report.json` in the current working directory.

### C++17

Requirements:

- C++17-compatible compiler.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes.cpp -o kubernetes

Run:

    ./kubernetes

### Java 17

Requirements:

- JDK 17.

Compile:

    javac KubernetesFundamentals.java

Run:

    java KubernetesFundamentals

### PostgreSQL

Requirements:

- PostgreSQL 15 or later.
- Permission to create a schema and database objects.

Execute:

    psql -U postgres -d postgres -f kubernetes_fundamentals.sql

The script creates the `kube_lab` schema, database objects and sample records, then executes operational and reporting queries.

The script uses a transaction for its initial schema and data creation. Subsequent demonstration operations are executed as separate database statements and transactional blocks.

---

## 15. Technical Limitations

These implementations are educational models of Kubernetes concepts rather than Kubernetes-compatible control planes.

| Feature | Implementation status |
|---|---|
| Control-plane components | Modeled |
| Worker nodes | Modeled |
| Resource requests | Modeled |
| Resource limits | Not enforced |
| Pod lifecycle | Simplified |
| Deployments | Modeled |
| ReplicaSets | Modeled |
| StatefulSets | Not implemented |
| DaemonSets | Not implemented |
| Jobs and CronJobs | Not implemented |
| Services | Simplified |
| EndpointSlices | Not implemented |
| kubelet | Not executed |
| Container runtime | Not executed |
| kube-proxy | Not executed |
| CNI networking | Not implemented |
| CSI storage | Not implemented |
| RBAC | Not implemented |
| NetworkPolicies | Not implemented |
| Admission controllers | Not implemented |
| Horizontal Pod Autoscaler | Not implemented |
| Vertical Pod Autoscaler | Not implemented |
| Persistent volumes | Not implemented |
| Helm deployment | Not implemented |
| Kubernetes API integration | Not implemented |
| Distributed etcd storage | Not implemented |

The rolling-update implementations use simplified replacement logic and do not implement every Kubernetes availability and rollout policy.

The in-memory implementations do not provide durable storage or distributed concurrency control.

The PostgreSQL model provides relational persistence but does not reproduce etcd's storage semantics, Kubernetes resource versions, watch streams or API-server concurrency mechanisms.

---

## 16. Core Technical Distinctions

The following distinctions are fundamental to understanding Kubernetes architecture.

| Concept | Primary function |
|---|---|
| Cluster | Complete orchestration environment |
| Control plane | Manages cluster state |
| API server | Provides the Kubernetes API |
| etcd | Persists cluster state |
| Scheduler | Assigns Pods to nodes |
| Controller manager | Runs reconciliation controllers |
| Worker node | Executes workloads |
| Container | Runs an application process |
| Pod | Smallest deployable Kubernetes unit |
| Deployment | Manages stateless application rollouts |
| ReplicaSet | Maintains the required Pod replicas |
| StatefulSet | Manages stateful workload identities |
| DaemonSet | Runs Pods on eligible nodes |
| Job | Executes finite workloads |
| CronJob | Schedules Jobs |
| Service | Provides stable network access to selected Pods |
| Namespace | Provides logical resource separation |
| Resource request | Declares scheduling requirements |
| Resource limit | Defines an upper resource boundary |
| Readiness probe | Determines traffic eligibility |
| Liveness probe | Determines whether a container should restart |
| Reconciliation | Reduces differences between desired and actual state |

The relationship between these concepts can be represented as:

    Cluster
       |
       +-- Control Plane
       |      |
       |      +-- API and State Management
       |      +-- Scheduling
       |      +-- Reconciliation
       |
       +-- Worker Nodes
              |
              +-- Resource Allocation
              |
              +-- Pods
                     |
                     +-- Containers
                     |
                     +-- Application Processes

    Deployments
       |
       +-- ReplicaSets
              |
              +-- Pods
                     |
                     +-- Worker Nodes

    Services
       |
       +-- Select Matching Pods
       |
       +-- Provide Stable Network Access

This architecture establishes the separation between desired-state management, scheduling, workload execution, service discovery and operational recovery.
