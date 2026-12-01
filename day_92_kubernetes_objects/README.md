# Kubernetes Objects: Pods, Deployments, ReplicaSets, and Services

## 1. Technical Scope

Kubernetes uses declarative objects to represent the desired configuration and observed state of containerized applications.

This project implements four fundamental workload and networking objects:

| Object | Primary responsibility | Main function |
|---|---|---|
| Pod | Run containers | Smallest deployable workload unit |
| ReplicaSet | Maintain Pod count | Replication and replacement |
| Deployment | Manage application releases | Declarative updates and rollback |
| Service | Provide stable network access | Pod discovery and traffic routing |

These objects have separate responsibilities but operate together through Kubernetes controllers, API resources, label selectors, and reconciliation.

The implementations provide a repository-independent model of these mechanisms using Python, JavaScript, C++17, Java 17, and PostgreSQL.

## 2. Kubernetes Object Architecture

### 2.1 Object relationships

The primary workload ownership relationship is:

Cluster
→ Namespace
→ Deployment
→ ReplicaSet
→ Pods

Service
→ Label Selector
→ Matching Ready Pods
→ Network Endpoints

A Deployment manages ReplicaSets. Each ReplicaSet maintains its own collection of Pods. A Service independently discovers Pods through labels and selectors.

A Service does not normally own Pods or create them. Its role is to provide a stable networking abstraction over changing Pod instances.

### 2.2 Declarative configuration

Kubernetes follows a declarative operating model.

An administrator specifies the desired state. Controllers observe the current state and perform operations to reduce the difference.

For example:

| Property | Desired state | Observed state |
|---|---:|---:|
| Replicas | 3 | 2 |
| Ready Pods | 3 | 2 |
| Available Pods | 3 | 2 |

The controller identifies a deficit and creates another Pod.

The desired state is configuration. The observed state is the actual condition of the cluster.

These values are not interchangeable.

## 3. Pods

### 3.1 Definition

A Pod is the smallest deployable unit in Kubernetes.

A Pod can contain one or multiple containers that share certain execution resources, including:

- Network namespace and Pod IP address.
- Storage volumes mounted into containers.
- Pod-level security and scheduling context.
- Lifecycle and placement on a worker node.

Containers inside a Pod are scheduled together.

A Pod is not equivalent to an individual container. A Pod provides the execution environment in which its containers operate.

### 3.2 Pod lifecycle

The implementations represent the following principal phases:

| Phase | Meaning |
|---|---|
| Pending | Pod has been accepted but is not yet running |
| Running | Pod has been bound to a node and its containers are running or starting |
| Succeeded | All containers have terminated successfully |
| Failed | All containers have terminated and at least one failed |
| Unknown | Pod state cannot be determined |

The simulation additionally represents readiness as a separate Boolean state.

A Running Pod is not automatically ready to receive application traffic.

Readiness indicates whether a Pod should be considered suitable for service traffic.

### 3.3 Container configuration

The source implementations represent:

- Container name.
- Container image and tag.
- Container port.
- CPU requests.
- Memory requests.
- Resource validation.

CPU requests are represented in millicores. Memory requests are represented in MiB.

A production Kubernetes configuration can also define CPU and memory limits, environment variables, volume mounts, security contexts, startup probes, readiness probes, and liveness probes.

The Python, C++, and Java implementations focus on the essential container configuration and resource validation mechanisms.

### 3.4 Pod failure and replacement

Pods are disposable workload instances.

A Pod may fail because of:

- Application crashes.
- Node failures.
- Resource exhaustion.
- Container image problems.
- Scheduling constraints.
- Probe failures.

A ReplicaSet can create a replacement Pod when the number of existing Pods falls below its desired count.

A replacement normally receives a different Pod identity and IP address.

An application must not rely on an individual Pod IP as a permanent address.

## 4. ReplicaSets

### 4.1 Definition

A ReplicaSet maintains a specified number of matching Pod replicas.

Its primary responsibilities are:

- Selecting Pods through labels.
- Comparing desired and actual replica counts.
- Creating missing Pods.
- Removing excess Pods.
- Maintaining the required number of replicas.

A ReplicaSet does not provide application release management equivalent to a Deployment.

### 4.2 Label selectors

Labels are key-value metadata attached to Kubernetes objects.

Example:

| Key | Value |
|---|---|
| app | web |
| tier | frontend |
| environment | production |

A selector can identify Pods whose labels satisfy all specified matching requirements.

For example:

`app=web`

matches Pods containing the label `app` with value `web`.

A selector containing both `app=web` and `tier=frontend` requires both conditions.

Selectors are essential to workload management and Service discovery.

### 4.3 Desired and actual replicas

The ReplicaSet reconciliation process follows:

1. Read the desired replica count.
2. Identify Pods matching the ReplicaSet selector and ownership.
3. Count existing Pods.
4. Calculate the difference.
5. Create missing Pods or remove excess Pods.
6. Update observed status.

The fundamental calculation is:

\[
\text{Difference} =
\text{Desired Replicas} -
\text{Actual Replicas}
\]

A positive result indicates that additional Pods are required.

A negative result indicates that excess Pods must be removed.

A zero result indicates that the replica count matches the desired count.

Readiness is a separate measurement from replica existence.

A ReplicaSet may have three existing Pods but only two ready Pods.

### 4.4 Ownership

A Deployment manages ReplicaSets, and a ReplicaSet manages its Pods.

Kubernetes represents these relationships using owner references.

The implementations use explicit owner identifiers and object relationships to represent this hierarchy.

This is important because matching labels alone do not establish ownership.

## 5. Deployments

### 5.1 Definition

A Deployment manages application releases through ReplicaSets.

It provides a higher-level abstraction for:

- Declarative application configuration.
- Replica management.
- Rolling updates.
- Revision history.
- Rollback.
- Deployment status.
- Desired-state reconciliation.

A Deployment is normally the preferred controller for stateless replicated applications.

### 5.2 Deployment specification

The principal configuration elements are:

| Property | Purpose |
|---|---|
| Replicas | Desired Pod count |
| Selector | Identifies the managed workload |
| Pod template | Defines new Pod configuration |
| Strategy | Determines how updates are performed |
| Max Surge | Permits temporary additional Pods during a rolling update |
| Max Unavailable | Controls the number of unavailable replicas permitted |

The selector must match the labels defined in the Pod template.

An invalid selector-template relationship can prevent correct workload management.

### 5.3 Rolling updates

A rolling update changes the Pod template, such as when a container image is updated.

Example:

| Revision | Container image |
|---|---|
| Revision 1 | nginx:1.27 |
| Revision 2 | nginx:1.28 |

The Deployment creates a new ReplicaSet for the updated template.

The old ReplicaSet is scaled down as the new ReplicaSet becomes active.

This preserves revision information and supports rollback.

Two important rolling update parameters are:

**Max Surge**

The maximum number of Pods permitted above the desired replica count during a rolling update.

**Max Unavailable**

The maximum number of unavailable Pods permitted during a rolling update.

For three desired replicas, a configuration with `maxSurge: 1` and `maxUnavailable: 0` allows temporary additional capacity while requiring the configured availability constraint to be respected.

The Python, JavaScript, C++, and Java programs represent these settings.

Their image-update operations illustrate revision creation and ReplicaSet replacement. They are simplified control-plane simulations rather than full implementations of Kubernetes rolling-update scheduling.

### 5.4 Rollback

A rollback returns an application to a previously recorded Pod template.

The Python implementation includes an explicit rollback operation.

Revision history is represented by separate ReplicaSets.

In actual Kubernetes, rollback is performed through Deployment revision management, for example with `kubectl rollout undo`.

A rollback restores an earlier workload template. It does not guarantee that external dependencies, database changes, or persistent data are automatically reversed.

### 5.5 Scaling

A Deployment can be scaled by changing its desired replica count.

For example:

`replicas: 3`

can be changed to:

`replicas: 5`

The Deployment updates the desired state, and the relevant ReplicaSet adjusts its Pod count.

The scaling operations in the implementations demonstrate this process.

In a real cluster, horizontal scaling can also be automated through the Horizontal Pod Autoscaler.

## 6. Services

### 6.1 Definition

A Service provides a stable networking abstraction for a group of Pods.

Pod instances can be created, deleted, replaced, and assigned different IP addresses.

A Service allows clients to access an application without depending on individual Pod addresses.

### 6.2 Selector-based discovery

A Service defines a selector that identifies its backend Pods.

Example:

`app=web`

The Service discovers Pods that:

- Belong to the relevant namespace.
- Match its selector.
- Are eligible for traffic.
- Have an appropriate ready state.

The implementations calculate Service endpoints from the current Pod collection.

A failed or non-ready Pod is excluded from the simulated ready endpoint list.

Actual Kubernetes uses EndpointSlice resources for scalable endpoint discovery. The SQL implementation uses a simplified service endpoint table.

### 6.3 Service ports

Three port concepts must be distinguished:

| Property | Meaning |
|---|---|
| Port | Port exposed by the Service |
| Target Port | Port receiving traffic on the backend Pod |
| Node Port | Port exposed on cluster nodes for NodePort Services |

Example:

| Setting | Value |
|---|---:|
| Service port | 80 |
| Target port | 8080 |
| Container port | 8080 |

Clients communicate with the Service on port 80. The Service forwards traffic to the selected Pod on port 8080.

The Service port and target port do not need to be identical.

### 6.4 Service types

**ClusterIP**

The default Service type. It provides a virtual IP address reachable within the cluster network.

**NodePort**

Exposes the Service through a port on each eligible node.

**LoadBalancer**

Requests an external load-balancing implementation, typically through integration with the infrastructure provider.

The JavaScript, C++, and Java programs represent these three types. The simulations do not provision real load balancers or configure real node networking.

## 7. Object Relationships and Operational Differences

| Characteristic | Pod | ReplicaSet | Deployment | Service |
|---|---|---|---|---|
| Runs containers | Yes | No | No | No |
| Maintains replica count | No | Yes | Indirectly | No |
| Manages revisions | No | No | Yes | No |
| Creates Pods | No | Yes | Through ReplicaSets | No |
| Uses selectors | Has labels | Yes | Yes | Yes |
| Provides stable networking | No | No | No | Yes |
| Supports rolling updates | No | No | Yes | No |
| Provides traffic endpoints | No | No | No | Yes |

The most important distinction is that workload management and networking are separate concerns.

Deployments and ReplicaSets manage application instances.

Services provide stable access to eligible application instances.

## 8. Control Plane and Reconciliation

### 8.1 Controller operation

Kubernetes controllers continuously observe cluster state.

A simplified reconciliation cycle is:

Desired configuration
→ Observe actual state
→ Calculate differences
→ Perform corrective operations
→ Update status
→ Repeat

For example:

Desired replicas = 4

Actual replicas = 3

Required action = Create one Pod.

The controller repeats reconciliation because the actual state can change independently of the configuration.

A Pod may fail immediately after a successful reconciliation. The controller must detect and correct the new discrepancy.

### 8.2 Idempotency

Reconciliation should be idempotent.

Running the same reconciliation operation repeatedly against an unchanged state should not continuously create additional resources.

The implementations use desired-versus-actual comparisons to represent this principle.

### 8.3 Generation and observed generation

The Deployment generation represents changes to its desired configuration.

The observed generation indicates the latest generation processed by the controller.

These values help distinguish a configuration update from successful observation of that update.

The PostgreSQL implementation stores both values and includes them in Deployment eligibility evaluation.

## 9. Python Implementation

The Python file implements a complete in-memory object-management simulator.

### Main components

| Component | Responsibility |
|---|---|
| `Container` | Container image, port, and resource validation |
| `Pod` | Pod lifecycle and readiness |
| `ReplicaSet` | Replica ownership and counting |
| `Deployment` | Desired application configuration |
| `Service` | Selector-based endpoint discovery |
| `KubernetesCluster` | Central object registry and reconciliation |

### Implemented operations

- Create Pods.
- Create Deployments.
- Create ReplicaSets.
- Reconcile desired and actual replicas.
- Scale Deployments.
- Update container images.
- Roll back to a previous revision.
- Create Services.
- Discover ready endpoints.
- Generate Deployment status.
- Detect operational problems.
- Export operational state as JSON.

Python dataclasses provide structured domain objects. Enums represent lifecycle states. Dictionaries provide object registries, while sets and comprehensions support validation and selection.

Exceptions distinguish validation failures, missing objects, and conflicting operations.

The implementation uses only Python standard-library modules.

The exported JSON file provides an operational snapshot, not a complete Kubernetes API backup.

## 10. JavaScript Implementation

The JavaScript file provides an event-driven model using Node.js.

### Main components

| Component | Responsibility |
|---|---|
| `Pod` | Runtime instance state |
| `ReplicaSet` | Pod replica management |
| `Deployment` | Desired workload configuration |
| `Service` | Network endpoint selection |
| `KubernetesCluster` | Object lifecycle and events |

The implementation uses:

- `Map` for object registries.
- `Set` for duplicate detection.
- `EventEmitter` for lifecycle events.
- Promises for asynchronous reconciliation.
- `structuredClone` for template isolation.
- `crypto.randomUUID()` for object identifiers.

### Event-driven behavior

The cluster emits events such as:

- `pod.created`
- `pod.deleted`
- `replicaset.created`
- `deployment.created`
- `deployment.scaled`
- `deployment.imageUpdated`
- `deployment.reconciled`
- `service.created`

Event listeners provide a way to observe object lifecycle transitions without embedding monitoring logic into each domain object.

The reconciliation queue prevents overlapping reconciliation operations for the same Deployment in this simulator.

The model does not reproduce the complete concurrency, API-server, work-queue, or watch semantics of Kubernetes controllers.

## 11. C++17 Implementation

The C++ implementation emphasizes explicit domain modeling and efficient state management.

### Main structures

- `Container`
- `Pod`
- `ReplicaSet`
- `Deployment`
- `Service`

The `KubernetesCluster` class manages the object registries.

The implementation uses:

| Mechanism | Purpose |
|---|---|
| `std::map` | Object registries |
| `std::vector` | Pod and ReplicaSet collections |
| `std::find_if` | Selecting a Pod for removal |
| `std::remove` | Cleaning ownership collections |
| `std::exception` | Error handling |
| `enum class` | Lifecycle and Service types |

### Engineering considerations

The cluster uses separate object registries and explicit owner relationships.

The reconciliation algorithm compares actual and desired Pod counts.

Service discovery evaluates label selectors against ready Pods.

The implementation validates:

- Object names.
- Label values.
- Image tags.
- Container ports.
- Resource requests.
- Replica counts.
- Selector-template consistency.

Map-based registries provide ordered lookup with logarithmic complexity.

Replica reconciliation requires additional traversal of the affected ReplicaSet's Pods.

This implementation focuses on predictable state transitions and explicit ownership rather than implementing Kubernetes networking or scheduling.

## 12. Java 17 Implementation

The Java implementation uses an enterprise-oriented domain model.

### Domain types

The implementation includes:

- Immutable container specifications.
- Pod templates.
- Deployment policies.
- Rolling update policies.
- ReplicaSets.
- Deployments.
- Services.
- Endpoint records.
- Deployment status records.
- Reconciliation listeners.

Java records represent immutable configuration and reporting data.

Collections represent object registries, while streams support endpoint selection, status aggregation, and filtering.

Custom exceptions distinguish validation errors, conflicts, and missing objects.

### Policy separation

Two separate policy objects represent different concerns.

`RollingUpdatePolicy` defines temporary capacity and availability constraints.

`DeploymentPolicy` defines application-level readiness expectations.

This separation prevents rollout configuration from being confused with application availability requirements.

The listener interface provides an extension point for reconciliation monitoring.

The implementation does not provide an actual Java Kubernetes API client or communicate with a running cluster.

## 13. PostgreSQL Data Model

The PostgreSQL implementation provides a relational representation of Kubernetes object management.

It creates a dedicated `kube` schema.

### Main relational entities

| Table | Purpose |
|---|---|
| `clusters` | Cluster identity and environment |
| `namespaces` | Namespace ownership |
| `containers` | Container configuration |
| `deployments` | Desired workload state |
| `deployment_containers` | Deployment container templates |
| `replica_sets` | ReplicaSet revisions and replica counts |
| `replicaset_selectors` | ReplicaSet selection criteria |
| `pods` | Pod identity and lifecycle |
| `pod_containers` | Pod container state |
| `pod_labels` | Pod metadata |
| `object_labels` | Object metadata |
| `services` | Stable network configuration |
| `service_selectors` | Service selection criteria |
| `service_endpoints` | Discovered backend endpoints |
| `object_events` | Operational event history |

### Data integrity

The database uses:

- Primary keys.
- Foreign keys.
- Unique constraints.
- Check constraints.
- Enum types.
- Partial indexes.
- Selector indexes.
- Lifecycle triggers.

These controls enforce important relational and domain-level invariants.

For example, a Pod cannot be marked ready unless its phase is Running.

A Running Pod must have an IP address.

A Service port must be within the valid TCP/UDP port range.

### Reconciliation procedure

The `reconcile_deployment` procedure:

1. Locks the selected Deployment row.
2. Reads its ReplicaSets.
3. Counts active Pods.
4. Calculates the replica deficit.
5. Creates missing Pods.
6. Marks excess Pods as deleted.
7. Updates ReplicaSet counts.
8. Updates Deployment observations.

The procedure executes within a transaction.

A database implementation of reconciliation is useful for studying desired-state persistence and relational integrity. In a real Kubernetes cluster, the API server and controllers own these operations. PostgreSQL should not replace the Kubernetes control plane.

### Service discovery

The `discover_service_endpoints` function identifies Pods matching every Service selector entry.

It excludes Pods that are:

- Not Running.
- Not Ready.
- Inactive.
- Outside the Service namespace.

This represents the essential logic of selector-based endpoint discovery.

Real Kubernetes uses EndpointSlice resources and additional networking components.

### Reporting

The SQL script includes queries for:

- Deployment status.
- Pod ownership.
- Service endpoints.
- ReplicaSet selector validation.
- Pod phase aggregation.
- Deployment eligibility.
- Services without ready endpoints.
- Resource request calculations.
- ReplicaSet revision history.
- Service health reporting.
- Operational diagnostics.

## 14. Deployment Workflow

The four Kubernetes objects participate in an application lifecycle as follows:

Application configuration
→ Deployment creation
→ ReplicaSet creation
→ Pod creation
→ Container execution
→ Readiness evaluation
→ Service endpoint discovery
→ Application traffic

An image update follows a different sequence:

New Pod template
→ New Deployment generation
→ New ReplicaSet
→ New Pods
→ Readiness evaluation
→ Old ReplicaSet reduction

A failure follows this sequence:

Pod failure
→ Readiness removed
→ Service endpoint exclusion
→ ReplicaSet detects replica deficit
→ Replacement Pod creation
→ New endpoint discovery

These sequences demonstrate the relationship between workload controllers and networking resources.

## 15. Execution

### Python

Requirements: Python 3.10 or later.

Run the source file using:

`python kubernetes_objects.py`

The program creates a simulated production namespace, deploys three replicas, creates a Service, scales the Deployment, updates an image, performs a rollback, and exports `kubernetes-state.json`.

### JavaScript

Requirements: Node.js 18 or later.

Run:

`node kubernetes_objects.js`

The program displays lifecycle events and asynchronous reconciliation results.

### C++17

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_objects.cpp -o kubernetes_objects`

Run:

`./kubernetes_objects`

On Windows:

`.\kubernetes_objects.exe`

### Java 17

Compile:

`javac KubernetesObjects.java`

Run:

`java KubernetesObjects`

### PostgreSQL

Execute the SQL script using:

`psql -U postgres -d postgres -f kubernetes_objects.sql`

The script creates the `kube` schema, database objects, sample records, functions, procedures, triggers, and operational queries.

It requires permission to create schemas, tables, types, functions, and procedures.

## 16. Validation and Failure Scenarios

The implementations cover several important failure conditions.

| Failure condition | Expected behavior |
|---|---|
| Invalid object name | Reject the operation |
| Invalid container port | Reject container configuration |
| Missing image tag | Reject container configuration |
| Negative replica count | Reject scaling |
| Duplicate object name | Report a conflict |
| Missing Deployment | Return a not-found error |
| Invalid selector | Reject workload configuration |
| Failed Pod | Remove it from ready Service endpoints |
| Insufficient replicas | Reconcile the replica deficit |
| Missing Service | Report a not-found error |
| IP allocation exhaustion | Stop Pod creation |
| Outdated observed generation | Report incomplete observation |

A production cluster also needs to handle scheduling failures, resource quotas, node pressure, image pull failures, probe failures, network policies, persistent volumes, and control-plane outages.

These are outside the scope of the in-memory simulations.

## 17. Security Considerations

Kubernetes object configuration has direct security implications.

### Container security

Production containers should use:

- Trusted image registries.
- Image digests where reproducibility is required.
- Non-root execution where practical.
- Read-only root filesystems where appropriate.
- Restricted Linux capabilities.
- Resource requests and limits.
- Explicit security contexts.

### Namespace isolation

Namespaces provide logical resource separation.

They are not complete security boundaries by themselves.

RBAC, NetworkPolicies, admission controls, and workload security settings provide additional enforcement.

### Service networking

A Service makes selected Pods reachable through a stable network abstraction.

NetworkPolicies can restrict communication between Pods and namespaces.

Service exposure should be limited to the intended application consumers.

### Secrets

Sensitive configuration should not be embedded in container images or committed as ordinary configuration data.

Kubernetes Secrets require suitable access restrictions and encryption-at-rest configuration.

### API access

Production applications should use appropriately scoped service accounts and RBAC permissions.

Administrative access should not be granted unnecessarily.

## 18. Performance Considerations

Kubernetes object management involves multiple independent performance concerns.

| Area | Performance consideration |
|---|---|
| Pods | Container startup time and resource consumption |
| ReplicaSets | Reconciliation overhead |
| Deployments | Rollout speed and temporary resource capacity |
| Services | Endpoint discovery and network routing |
| Labels | Selector complexity and query efficiency |
| API server | Request volume and object update frequency |
| Database | Index selectivity and transaction contention |

A large number of Pods increases the amount of state that controllers must observe and reconcile.

Poorly designed selectors can increase endpoint discovery costs.

Excessively frequent configuration changes can generate unnecessary reconciliation activity.

Resource requests are important for scheduling decisions. Resource limits constrain consumption and help protect shared cluster capacity.

## 19. Implementation Limitations

These programs are educational control-plane models, not Kubernetes replacements.

They do not implement:

- Kubernetes API-server authentication and authorization.
- Real container execution.
- Container runtimes such as containerd or CRI-O.
- Real node scheduling.
- Kubelet behavior.
- Container probes.
- PersistentVolumes and PersistentVolumeClaims.
- ConfigMaps and Secrets integration.
- Network plugins and CNI.
- Real ClusterIP networking.
- NodePort forwarding.
- External load-balancer provisioning.
- EndpointSlice controller behavior.
- Horizontal Pod Autoscaling.
- Admission webhooks.
- Full Deployment rollout availability guarantees.

The PostgreSQL model uses simplified IP allocation and endpoint persistence. A production implementation would need stronger allocation guarantees, transactional endpoint synchronization, and concurrency controls.

The Python, JavaScript, C++, and Java simulations use simplified immediate reconciliation. Actual Kubernetes controllers are asynchronous and continuously reconcile state through the Kubernetes API.

The rolling update implementations retain revision information and demonstrate ReplicaSet replacement, but they do not implement the complete Kubernetes rollout algorithm or all its availability constraints.

## 20. Core Technical Distinctions

The four objects solve different problems:

- A Pod executes containers.
- A ReplicaSet maintains the number of matching Pods.
- A Deployment manages ReplicaSets and application revisions.
- A Service provides stable access to selected Pods.

Their relationship is central to Kubernetes workload architecture.

The separation between workload execution, replication, release management, and networking allows Kubernetes applications to recover from failures, scale independently, and maintain stable service access while individual Pods are replaced.
