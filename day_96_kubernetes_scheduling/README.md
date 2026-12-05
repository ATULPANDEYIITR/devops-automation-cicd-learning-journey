# Kubernetes Scheduling: Resource Requests, Limits, Affinity, Taints and Tolerations

## 1. Technical Scope

Kubernetes scheduling determines which worker node should run a newly created Pod. The scheduler evaluates available node resources, placement constraints, node conditions and workload priorities before selecting a node.

Scheduling is divided into two principal operations:

- **Filtering:** Removes nodes that cannot satisfy mandatory scheduling conditions.
- **Scoring:** Ranks the remaining eligible nodes according to placement preferences and resource distribution.

The scheduler assigns a Pod to a node through the Kubernetes control plane. The kubelet on the selected node subsequently manages the Pod's execution.

The five implementations demonstrate scheduling through different engineering approaches:

| Implementation | Primary responsibility |
|---|---|
| Python | Repository-independent scheduling simulation and resource accounting |
| JavaScript | Event-driven scheduling and asynchronous workload processing |
| C++17 | Resource-efficient scheduling and placement evaluation engine |
| Java 17 | Enterprise scheduling services and explicit domain policies |
| PostgreSQL | Persistent scheduling records, relational constraints and transactional resource allocation |

All implementations use CPU millicores and memory MiB for their internal resource calculations.

## 2. Kubernetes Scheduling Architecture

The scheduling process begins when a Pod is created without an assigned node.

The scheduler identifies pending workloads and evaluates available nodes.

A simplified workflow is:

Pod creation
    |
    v
Pending Pod
    |
    v
Scheduling Queue
    |
    v
Node Filtering
    |
    +---- No eligible node ----> Pod remains Pending
    |
    v
Node Scoring
    |
    v
Best eligible node selected
    |
    v
Binding and node assignment
    |
    v
Kubelet starts workload
    |
    v
Running Pod

The scheduling decision does not mean that the application has successfully started. Image-pulling failures, container startup failures, volume problems and runtime errors can prevent a successfully assigned Pod from becoming operational.

### 2.1 Scheduling queue

The scheduling queue contains workloads awaiting placement.

Priority influences scheduling order. Higher-priority Pods are generally considered before lower-priority Pods.

A scheduler can encounter several queue-related conditions:

- A Pod has not yet been considered.
- A Pod has been considered but no node is suitable.
- A Pod becomes eligible after cluster resources or configuration change.
- A previously scheduled workload requires rescheduling following eviction or node failure.

The Python and Java implementations sort their simulated workloads by priority. The JavaScript implementation uses a dedicated queue.

### 2.2 Filtering

Filtering evaluates mandatory placement conditions.

Typical filters include:

- Sufficient CPU and memory.
- Node readiness.
- Node schedulability.
- Node selector compatibility.
- Required node affinity.
- Untolerated scheduling taints.

A node that fails a mandatory condition cannot become the scheduling destination, regardless of its score.

### 2.3 Scoring

Scoring evaluates the relative suitability of nodes that passed filtering.

A higher score represents a stronger preference within the implemented policy.

The implementations use:

- Preferred node affinity.
- Remaining CPU capacity.
- Remaining memory capacity.
- Penalties for untolerated `PreferNoSchedule` taints.

The scoring algorithm in these programs is an educational policy model. It is not an exact reproduction of the default Kubernetes scheduler scoring framework.

## 3. Resource Requests

A resource request represents the amount of a resource that a container requires for scheduling.

The scheduler uses Pod resource requests when determining whether a node has sufficient allocatable capacity.

For example:

| Resource | Request |
|---|---:|
| CPU | 1,000 millicores |
| Memory | 1,024 MiB |

A CPU request of 1,000 millicores represents one CPU core.

A CPU request of 500 millicores represents half a CPU core.

Memory requests are measured in bytes in Kubernetes resource specifications. The implementations convert memory quantities into MiB for their internal calculations.

### 3.1 Requests and node allocation

Consider a node with:

- 8,000 millicores of allocatable CPU.
- 16,384 MiB of allocatable memory.

Suppose three Pods request:

| Pod | CPU request | Memory request |
|---|---:|---:|
| web-api | 1,000m | 1,024 MiB |
| analytics | 2,000m | 4,096 MiB |
| monitoring | 500m | 512 MiB |
| Total | 3,500m | 5,632 MiB |

The remaining allocatable capacity becomes:

- CPU: 4,500m.
- Memory: 10,752 MiB.

The scheduler evaluates the remaining allocatable resources rather than assuming that the entire physical node capacity is available to workloads.

### 3.2 Requests are not actual utilization

A request is a scheduling reservation, not a measurement of actual resource consumption.

A container requesting 1 CPU may consume substantially less or more CPU during execution, subject to its runtime constraints.

Requests influence:

- Placement eligibility.
- Resource accounting.
- Scheduling density.
- Capacity planning.
- Resource contention.

Underestimating requests can cause node contention. Excessively high requests can produce inefficient utilization and unschedulable workloads.

## 4. Resource Limits

A resource limit defines the maximum resource consumption permitted for a container.

Requests and limits have different operational responsibilities.

| Property | Request | Limit |
|---|---|---|
| Primary purpose | Scheduling and resource reservation | Runtime resource constraint |
| CPU | Scheduling reservation | CPU throttling boundary |
| Memory | Scheduling reservation | Memory enforcement boundary |
| Used directly for node placement | Yes | Not as the ordinary resource reservation |
| Can exceed physical node capacity | May make placement impossible | Does not create additional capacity |

### 4.1 CPU limits

CPU is a compressible resource.

When a container approaches its CPU limit, the Linux CPU controller can throttle execution.

CPU throttling affects application performance and response time.

### 4.2 Memory limits

Memory is generally treated as a non-compressible resource.

A container that exceeds its enforced memory limit can be terminated by the operating system's out-of-memory handling.

A memory limit is not an additional scheduling reservation.

### 4.3 Request-to-limit relationship

The implementations enforce:

- CPU limit greater than or equal to CPU request.
- Memory limit greater than or equal to memory request.

This validation prevents invalid configurations within the simulated domain.

Kubernetes also supports configurations in which requests are omitted or defaulted. The implementations deliberately use explicit values to make resource accounting predictable.

## 5. Node Selectors and Node Affinity

Node placement constraints determine which nodes can host a workload.

Node labels provide key-value metadata about nodes.

Example node labels:

| Key | Value |
|---|---|
| zone | north |
| workload | general |
| disk | ssd |
| architecture | amd64 |

### 5.1 Node selector

A node selector is a straightforward key-value matching mechanism.

A Pod specifying:

- `workload = general`
- `zone = north`

requires a node containing both matching labels.

All selector entries must match.

Node selectors are suitable for simple placement requirements.

### 5.2 Required node affinity

Required node affinity provides more expressive placement constraints.

It supports operators such as:

| Operator | Meaning |
|---|---|
| In | Key must exist and have one of the specified values |
| NotIn | Key must not have one of the specified values |
| Exists | Key must exist |
| DoesNotExist | Key must not exist |

The implementations model required affinity as a collection of terms.

The evaluation rules are:

- Expressions within a term use AND logic.
- Separate terms use OR logic.

For example:

Term 1:
- zone = north
- disk = ssd

Term 2:
- zone = south
- disk = nvme

A node can satisfy either complete term.

A node satisfying only one expression inside a term does not qualify.

### 5.3 Preferred node affinity

Preferred affinity expresses a placement preference rather than a mandatory condition.

A node matching a preferred term receives an additional scheduling score.

If no node matches the preference, a Pod can still be scheduled on another eligible node.

This distinction is important:

- Required affinity participates in filtering.
- Preferred affinity participates in scoring.

Preferred affinity should not be treated as a hard placement restriction.

## 6. Taints and Tolerations

Taints and tolerations control which workloads may use particular nodes.

They provide a mechanism for restricting node placement.

A taint is assigned to a node.

A toleration is assigned to a Pod.

A Pod tolerating a taint becomes eligible to pass that particular taint restriction. It does not automatically become scheduled on that node.

Other scheduling constraints still apply.

### 6.1 Taint effects

| Effect | Scheduling behavior |
|---|---|
| NoSchedule | Prevents new Pods without matching tolerations from being scheduled |
| PreferNoSchedule | Expresses a preference against placing non-tolerating Pods |
| NoExecute | Prevents new non-tolerating placement and can cause existing non-tolerating Pods to be evicted |

`NoExecute` also supports toleration durations through `tolerationSeconds` in Kubernetes. The supplied implementations do not simulate time-based eviction.

### 6.2 Example: Dedicated GPU node

Consider a node with:

`dedicated=gpu:NoSchedule`

A general-purpose workload without the corresponding toleration cannot be placed on this node.

A GPU workload can declare a matching toleration.

The matching toleration must satisfy:

- The taint key.
- The taint value when using the `Equal` operator.
- The taint effect when an effect is specified.

The GPU workload must still satisfy the node's resource requirements and placement constraints.

### 6.3 Toleration operators

| Operator | Behavior |
|---|---|
| Equal | Matches the specified key and value |
| Exists | Matches the specified key regardless of its value |

An empty key with the `Exists` operator can tolerate taints with different keys, subject to the specified effect.

Broad tolerations should be used carefully because they can permit workloads to enter nodes intended for restricted workloads.

### 6.4 Taints are not node selectors

Taints and node selectors perform different functions.

A node selector describes where a Pod is permitted to run based on node labels.

A taint describes which Pods a node repels.

A toleration removes the corresponding taint-based restriction. It does not require placement on that node.

For dedicated infrastructure, a common configuration uses both a node label and a matching taint:

- The label attracts workloads through node selection or affinity.
- The taint repels workloads without appropriate tolerations.

## 7. Resource Allocation and Scheduling Decisions

The implementations use a two-stage placement model.

### Filtering conditions

A candidate node is rejected when:

- It is marked unschedulable.
- It is not ready.
- Its remaining CPU is insufficient.
- Its remaining memory is insufficient.
- Its node labels fail the Pod selector.
- Its required affinity does not match.
- It contains an untolerated `NoSchedule` taint.
- It contains an untolerated `NoExecute` taint.

### Scoring conditions

Eligible nodes are evaluated using:

- Preferred affinity matches.
- Remaining CPU ratio.
- Remaining memory ratio.
- `PreferNoSchedule` penalties.

The sample implementations use a simplified balanced-capacity scoring method:

Score = Preferred Affinity Bonus + Capacity Score - Taint Penalty

Capacity Score is based on the smaller of the remaining CPU and memory ratios.

This approach discourages placements that leave one resource type heavily consumed while another remains available.

### 7.1 Deterministic selection

The implementations use node names to break equal-score ties.

Deterministic tie-breaking makes simulation results reproducible.

Real Kubernetes scheduling includes multiple plugins, configurable weights, filtering phases, scoring phases, extension points and other considerations.

The simplified scoring calculation should not be interpreted as the complete default Kubernetes scheduling algorithm.

## 8. Python Implementation

The Python program models scheduling using dataclasses, enums, immutable resource values, classes and explicit validation.

### Main domain types

| Type | Responsibility |
|---|---|
| Resources | CPU and memory quantities |
| Pod | Workload configuration and execution state |
| Node | Capacity, labels, taints and allocation |
| MatchExpression | Affinity condition evaluation |
| AffinityTerm | Combined placement expressions |
| Taint | Node scheduling restriction |
| Toleration | Pod permission to tolerate a taint |
| Scheduler | Filtering, scoring and resource reservation |
| SchedulingDecision | Recorded placement result |

### Scheduling mechanisms

The `evaluate()` method identifies rejected nodes and records their rejection reasons.

The `score()` method calculates placement preferences for eligible nodes.

The `schedule()` method selects the highest-scoring node and reserves requested resources.

The `simulate()` method processes workloads by descending priority.

The implementation separates validation, placement evaluation and resource reservation. This makes the scheduling process easier to inspect and test.

### Failure handling

The simulator distinguishes:

- Invalid resource configurations.
- Duplicate node names.
- Insufficient capacity.
- Untolerated taints.
- Failed affinity conditions.
- Pods that cannot be scheduled.

An unschedulable Pod remains Pending. It does not consume node resources.

## 9. JavaScript Implementation

The JavaScript implementation uses an event-driven architecture.

Its main engineering distinction is the use of an event emitter and asynchronous scheduling queue.

### Important components

| Component | Responsibility |
|---|---|
| Node | Node capacity and resource reservation |
| Pod | Workload configuration and state |
| SchedulingPolicy | Filtering and scoring |
| SchedulingQueue | Priority-based pending workload processing |
| KubernetesScheduler | Scheduling orchestration |
| EventEmitter | Scheduling lifecycle notifications |

### Event-driven operation

The scheduler publishes events when:

- A Pod is scheduled.
- A Pod cannot be scheduled.
- A Pod is evicted.
- A scheduling operation encounters an error.

Event consumers can process these notifications without embedding monitoring logic directly into the placement algorithm.

The `schedule()` method accepts asynchronous scheduling requests and processes the pending queue.

The implementation uses a synchronous resource reservation operation after candidate selection. JavaScript's single-threaded execution model makes this operation atomic with respect to other JavaScript callbacks in the same event loop, although external distributed schedulers still require coordination.

### Resource release

The `evict()` method releases the original requested CPU and memory allocation.

It then resets the Pod to Pending.

This demonstrates why allocation accounting must be paired with a corresponding release operation.

## 10. C++17 Implementation

The C++ program focuses on a compact scheduling and resource governance engine.

It uses:

- Structs for resource quantities and domain data.
- Enums for affinity operators and taint effects.
- Maps for node labels.
- Sets for assigned Pod tracking.
- Vectors for nodes, affinity terms and tolerations.
- STL algorithms for filtering and candidate sorting.
- Exceptions for invalid operations.

### Resource management

The `Resources` structure implements:

- Capacity comparisons.
- Resource addition.
- Resource subtraction.
- Overflow detection.
- Underflow protection.

The `Node` class owns resource allocation state.

Its `reserve()` method checks remaining capacity before updating allocations.

Its `release()` method prevents accidental double release.

### Scheduling engine

The `Scheduler` class evaluates all nodes, calculates scores and sorts eligible candidates.

The selected node is reserved only after the candidate evaluation is complete.

This separates decision-making from allocation state changes.

### Complexity

Let:

- N represent the number of nodes.
- P represent the number of Pods.
- L represent the number of node labels.
- A represent the number of affinity expressions.
- T represent the number of node taints.
- R represent the number of tolerations.

A scheduling evaluation is approximately O(N × (L + A + T × R)) under the implementation's straightforward lookup and comparison approach.

Candidate sorting adds O(N log N).

The implementation uses ordered STL containers, so some lookups have logarithmic rather than constant-time complexity.

## 11. Java 17 Enterprise Implementation

The Java implementation models scheduling as a collection of domain policies and services.

It separates resource validation, placement validation and taint evaluation.

### Enterprise domain structure

| Component | Responsibility |
|---|---|
| Resources | Immutable resource quantities |
| Pod | Workload state and scheduling configuration |
| Node | Node capacity and allocation |
| SchedulingRule | Policy evaluation contract |
| ResourceRule | Capacity validation |
| PlacementRule | Node selector and affinity evaluation |
| TaintRule | Taint and toleration validation |
| PolicyEngine | Combined policy evaluation and scoring |
| SchedulingService | Scheduling, eviction and reporting |
| Decision | Immutable scheduling result |

### Policy separation

The `SchedulingRule` interface defines a common evaluation contract.

Individual rules implement separate scheduling responsibilities.

This allows an enterprise scheduling system to introduce additional policy classes without concentrating every validation condition inside a single method.

### Immutable domain values

Java records represent:

- Resource quantities.
- Affinity expressions.
- Affinity terms.
- Taints.
- Tolerations.
- Scheduling evaluations.
- Scheduling decisions.

Immutable values reduce unintended modification of configuration during scheduling.

Mutable allocation state remains inside the Node and Pod domain objects.

### Audit records

The service maintains scheduling decisions for operational inspection.

These records include:

- Pod identity.
- Selected node.
- Scheduling score.
- Rejection information.

A production implementation would persist these records and correlate them with Kubernetes events and control-plane observations.

## 12. PostgreSQL Implementation

The database implementation models the scheduling domain relationally.

It separates cluster configuration, workload requirements, node properties, placement constraints and scheduling outcomes.

### Relational model

clusters
    |
    +---- nodes
             |
             +---- node_labels
             |
             +---- node_taints

namespaces
    |
    +---- pods
             |
             +---- pod_node_selectors
             |
             +---- pod_affinity_terms
             |         |
             |         +---- affinity_expressions
             |
             +---- pod_tolerations
             |
             +---- scheduling_attempts
             |
             +---- scheduling_events

### Main tables

| Table | Purpose |
|---|---|
| clusters | Cluster identity and environment |
| namespaces | Workload namespaces |
| nodes | Node capacity and allocation |
| node_labels | Node placement metadata |
| node_taints | Node scheduling restrictions |
| pods | Pod resource requirements and state |
| pod_node_selectors | Exact node label requirements |
| pod_affinity_terms | Required and preferred affinity groups |
| affinity_expressions | Individual affinity conditions |
| pod_tolerations | Pod taint tolerations |
| scheduling_attempts | Placement attempt history |
| scheduling_events | Scheduling event records |

### Integrity constraints

The database uses primary keys, foreign keys, unique constraints and check constraints.

Important enforced conditions include:

- Unique node names within a cluster.
- Non-negative resource quantities.
- Allocations cannot exceed allocatable capacity.
- Pod limits cannot be smaller than requests.
- Running Pods must have assigned nodes.
- Non-running Pods cannot retain node assignments.
- Affinity operators must have appropriate expression values.
- `Exists` tolerations cannot specify values.

### Affinity evaluation

The `affinity_matches()` function evaluates stored affinity expressions.

It preserves the distinction between OR-connected affinity terms and AND-connected expressions within a term.

### Toleration evaluation

The `pod_tolerates_taint()` function compares the Pod's tolerations against a node taint.

It evaluates the key, value, operator and effect.

### Eligibility determination

The `node_eligibility()` function evaluates a Pod against a candidate node.

It returns:

- An eligibility Boolean.
- An array of rejection reasons.

This provides an auditable explanation of why a particular node was rejected.

### Transactional resource reservation

The `schedule_pod()` procedure performs resource reservation and Pod state updates within a database transaction.

It locks the Pod and selected node to reduce conflicting allocation operations.

The database check constraints provide additional protection against resource over-allocation.

A production scheduler must still handle concurrent scheduling attempts, node state changes, transaction retries and consistency between database records and actual Kubernetes control-plane state.

The SQL implementation is a scheduling-domain model, not a replacement for Kubernetes API operations or the Kubernetes scheduler.

## 13. Important Scheduling Distinctions

The following concepts must remain separate.

| Concept | Meaning |
|---|---|
| Requests | Resources reserved for scheduling calculations |
| Limits | Runtime resource consumption boundaries |
| Node selector | Exact node label matching |
| Required affinity | Mandatory placement condition |
| Preferred affinity | Placement preference |
| Taint | Restriction imposed by a node |
| Toleration | Permission to pass a matching taint restriction |
| Filtering | Removal of ineligible nodes |
| Scoring | Ranking of eligible nodes |
| Binding | Assignment of a Pod to a selected node |

A toleration does not guarantee scheduling.

Preferred affinity does not guarantee placement.

A node with sufficient CPU can still be rejected because of insufficient memory.

A Pod with valid resource requests can remain Pending because no node satisfies its placement restrictions.

A Pod successfully assigned to a node can still fail during container startup.

## 14. Edge Cases and Failure Conditions

| Condition | Expected behavior |
|---|---|
| Negative resource quantity | Reject configuration |
| Limit below request | Reject configuration |
| Insufficient CPU | Reject node |
| Insufficient memory | Reject node |
| Missing required label | Reject node |
| Required affinity mismatch | Reject node |
| Missing toleration | Reject node with applicable taint |
| `PreferNoSchedule` taint | Penalize node rather than automatically rejecting it |
| Unschedulable node | Reject node |
| No eligible nodes | Keep Pod Pending |
| Duplicate Pod name | Reject registration |
| Duplicate node name | Reject registration |
| Resource arithmetic overflow | Reject operation |
| Resource release without assignment | Reject operation |
| Pod eviction | Release requested resources and reset state |

### Resource overcommitment

The simulations do not implement CPU or memory overcommitment.

They reserve the full requested quantities against allocatable node capacity.

Kubernetes has additional resource accounting behavior, including Pod overhead, init containers, extended resources and ephemeral storage. These are not modeled here.

### Priority and preemption

The implementations process workloads by priority but do not implement Kubernetes preemption.

In Kubernetes, priority can influence whether lower-priority Pods are removed to make room for a higher-priority Pod when preemption is enabled and suitable victims exist.

Sorting a queue by priority alone does not implement preemption.

### Topology constraints

The examples use zone labels to demonstrate node affinity.

They do not implement Pod topology spread constraints, inter-Pod affinity, inter-Pod anti-affinity or topology-aware volume placement.

### DaemonSet and static Pods

DaemonSet placement and static Pod management involve additional control-plane and kubelet behavior. They are outside the simulated scheduler's scope.

## 15. Performance and Security Considerations

### Performance

Scheduling efficiency depends on the size of the cluster and the number of placement constraints.

Relevant considerations include:

- Efficient label indexing.
- Limiting unnecessary affinity expressions.
- Avoiding repeated expensive policy calculations.
- Maintaining accurate resource accounting.
- Prioritizing scheduling queues.
- Preventing duplicate scheduling operations.
- Keeping event processing independent of placement decisions.

The PostgreSQL implementation uses indexes for node readiness, Pod state, node labels, taints and scheduling history.

The application implementations use in-memory data structures. They are suitable for controlled simulations rather than distributed production scheduling.

### Security

Scheduling configuration affects workload isolation and infrastructure utilization.

Important controls include:

- Restricting who can modify node labels.
- Restricting who can add or remove node taints.
- Applying appropriate namespace and RBAC policies.
- Avoiding unrestricted tolerations.
- Protecting dedicated GPU and infrastructure nodes.
- Validating resource quantities.
- Preventing unauthorized resource reservations.
- Maintaining scheduling audit records.
- Restricting access to database scheduling procedures.
- Preventing untrusted workloads from modifying placement metadata.

Taints and tolerations are scheduling controls, not complete security boundaries.

Workload isolation also requires appropriate RBAC, admission controls, namespaces, security contexts, network policies and node-level protections.

## 16. Practical Implications

Resource requests and limits influence cluster utilization and workload performance.

Node affinity and selectors influence workload placement.

Taints and tolerations provide node-level scheduling restrictions.

Filtering determines whether a placement is permitted.

Scoring determines which eligible node is preferred.

These mechanisms work together rather than independently.

A production scheduling design should evaluate resource availability, workload isolation, topology, priority, operational availability and the consequences of scheduling failure.

The five implementations demonstrate these relationships through executable simulations, policy evaluation, resource accounting, enterprise domain modeling and transactional database operations.
