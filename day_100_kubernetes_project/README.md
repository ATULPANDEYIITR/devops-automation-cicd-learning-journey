# Kubernetes Production-Style Container Orchestration Project

## 1. Project Overview

This project implements a production-oriented Kubernetes orchestration learning environment through five independent technical implementations:

1. Python: cluster and deployment lifecycle simulator.
2. JavaScript: event-driven deployment controller.
3. C++17: resource-aware cluster scheduling and recovery engine.
4. Java 17: enterprise deployment governance model.
5. PostgreSQL: relational orchestration inventory, admission controls, and audit database.

The project examines how containerized applications are scheduled, deployed, exposed, monitored, scaled, updated, and recovered in a Kubernetes-style environment.

The implementations model important Kubernetes control-plane responsibilities. They are independent educational models rather than replacements for an actual Kubernetes control plane.

## 2. Kubernetes Architecture

Kubernetes is a container orchestration platform that manages application workloads across a cluster of machines.

A cluster consists of a control plane and worker nodes.

### Control plane

The control plane manages the desired state of the cluster.

| Component | Responsibility |
|---|---|
| kube-apiserver | Exposes the Kubernetes API |
| etcd | Stores cluster state |
| kube-scheduler | Assigns unscheduled Pods to suitable nodes |
| kube-controller-manager | Runs controllers that reconcile desired and actual state |
| cloud-controller-manager | Integrates supported cloud infrastructure |

### Worker node components

| Component | Responsibility |
|---|---|
| kubelet | Ensures assigned Pods run on the node |
| Container runtime | Runs containers |
| kube-proxy | Implements Service networking where configured |

The actual networking implementation can use different CNI and dataplane technologies. kube-proxy is not mandatory in every cluster architecture.

### Control-plane workflow

Desired configuration
        |
        v
Kubernetes API Server
        |
        v
Persistent Cluster State
        |
        v
Controllers and Scheduler
        |
        v
Worker Nodes
        |
        v
Pods and Containers
        |
        v
Health and Status Feedback
        |
        v
Reconciliation

The central architectural principle is declarative management. Operators specify the desired state, and Kubernetes controllers repeatedly attempt to make the actual state match it.

## 3. Core Kubernetes Objects

### Cluster

A cluster is the collection of control-plane services and worker nodes that execute containerized workloads.

The project models clusters using node inventories, resource capacities, deployment records, and namespace policies.

### Node

A Node represents a machine participating in the cluster.

Nodes have:

- CPU capacity.
- Memory capacity.
- Allocatable resources.
- Readiness state.
- Labels.
- Scheduled workloads.

CPU is represented in millicores in the implementations. A request of 500 millicores represents half a CPU core.

Memory is represented in MiB.

A node can accept a Pod only when it is eligible and has sufficient available resources.

### Namespace

A Namespace logically separates resources within a cluster.

Namespaces support:

- Workload isolation.
- Resource quotas.
- Access-control boundaries.
- Environment separation.
- Operational organization.

The project uses `production` as its primary namespace.

### Pod

A Pod is the smallest deployable unit in Kubernetes.

It contains one or more closely related containers that share networking and storage resources.

A Pod is not equivalent to a container. A container executes within a Pod, while the Pod represents the Kubernetes workload and scheduling unit.

Pod states represented in the implementations include:

| State | Meaning |
|---|---|
| Pending | Waiting for scheduling or initialization |
| Running | Assigned to a node and executing |
| Succeeded | Completed successfully |
| Failed | Execution terminated unsuccessfully |
| Terminating | Being removed |

The Python, JavaScript, C++, and Java implementations maintain Pod identity, resource requests, labels, node placement, and readiness.

### Deployment

A Deployment manages replicated application workloads.

It provides declarative management of:

- Desired replica count.
- Container image.
- Pod configuration.
- Update revisions.
- Rolling update behavior.
- Replacement of unavailable Pods.

A Deployment manages ReplicaSets, which maintain the required number of matching Pods.

The relationship is:

Deployment
    |
    +-- ReplicaSet: Revision 1
    |       |
    |       +-- Pod 1
    |       +-- Pod 2
    |       +-- Pod 3
    |
    +-- ReplicaSet: Revision 2
            |
            +-- Pod 4
            +-- Pod 5
            +-- Pod 6

The older ReplicaSet can be retained to support rollout history and rollback operations.

### Service

A Service provides a stable network abstraction for accessing a group of Pods.

Pod IP addresses can change during replacement and rescheduling. A Service uses selectors to identify eligible Pods and provides a stable service endpoint.

The project implements:

- Service names.
- Namespace association.
- Label selectors.
- Service ports.
- Target ports.
- Ready endpoint discovery.

A Service is not itself a container or Deployment.

## 4. Resource Scheduling and Admission

### Resource requests

Resource requests represent the minimum resources requested by a workload for scheduling and resource accounting.

The implementations model:

- CPU requests.
- Memory requests.
- Node resource availability.
- Namespace resource quotas.

A Pod requesting 500 millicores and 512 MiB requires a node with at least those available resources.

### Scheduling algorithm

The scheduling models use a resource-aware placement strategy.

The scheduling process is:

1. Identify eligible nodes.
2. Exclude unavailable nodes.
3. Compare available CPU and memory.
4. Select a node that satisfies the resource request.
5. Reserve the requested resources.
6. Mark the Pod as scheduled and running.

The example schedulers use available-resource scoring rather than the complete Kubernetes scheduling framework.

Actual Kubernetes scheduling also supports affinity, anti-affinity, taints, tolerations, topology spread constraints, volumes, priorities, and other scheduling plugins.

### Namespace quotas

ResourceQuota limits aggregate resource consumption within a namespace.

For example:

| Resource | Quota |
|---|---:|
| CPU | 12,000 millicores |
| Memory | 30,000 MiB |

The admission models reject resource allocations that exceed the configured quota.

The PostgreSQL implementation enforces quota checks through a trigger and namespace-row locking.

In a real cluster, Kubernetes ResourceQuota and admission control perform this enforcement.

## 5. Deployment Lifecycle

A typical Deployment lifecycle is:

Deployment Specification
        |
        v
Admission Validation
        |
        v
Deployment Creation
        |
        v
ReplicaSet Creation
        |
        v
Pod Creation
        |
        v
Scheduling
        |
        v
Container Startup
        |
        v
Readiness Verification
        |
        v
Available Deployment

The desired replica count is compared with the actual available replicas.

For example, a Deployment configured for three replicas should maintain three available Pods under normal operating conditions.

The implementations demonstrate:

- Initial deployment.
- Replica creation.
- Resource admission.
- Scheduling.
- Deployment status.
- Scaling.
- Replacement of failed workloads.

## 6. Rolling Updates and Rollbacks

### Rolling updates

A rolling update replaces existing application versions with a new version while attempting to maintain service availability.

The project uses these configuration concepts:

- `maxSurge`: Maximum additional Pods permitted during an update.
- `maxUnavailable`: Maximum Pods that may be unavailable during an update.

For a Deployment with three replicas:

| Parameter | Value |
|---|---:|
| Desired replicas | 3 |
| maxSurge | 1 |
| maxUnavailable | 0 |

The conceptual workflow is:

Old ReplicaSet
      |
      v
Create Replacement Pods
      |
      v
Readiness Verification
      |
      v
Remove Old Pods
      |
      v
New ReplicaSet Available

The source implementations demonstrate replacement and failure recovery.

The simulators do not reproduce the complete Kubernetes rolling-update controller algorithm. Their simplified replacement procedures should not be interpreted as guarantees of actual Kubernetes rollout availability.

### Rollbacks

A rollback restores a previously recorded application image revision.

The project records deployment image history and uses earlier revisions to demonstrate rollback.

Actual Kubernetes rollback behavior is implemented through Deployment rollout history and revision management.

A rollback can fail if the required image is unavailable, the previous configuration is incompatible, or cluster resources are insufficient.

## 7. Health Monitoring

Kubernetes uses health probes to determine container and application health.

### Liveness probe

Determines whether a container should be restarted.

### Readiness probe

Determines whether a container should receive normal Service traffic.

### Startup probe

Provides additional startup time for applications that require longer initialization.

| Probe | Primary purpose |
|---|---|
| Liveness | Detect an unhealthy container |
| Readiness | Control traffic eligibility |
| Startup | Verify successful initialization |

A running Pod is not necessarily ready.

The project distinguishes between execution state and readiness state.

The PostgreSQL implementation stores health-check history, response times, failure reasons, and timestamps.

The simulations use simplified readiness values. Actual Kubernetes probe configuration is defined in the Pod specification and evaluated by kubelet.

## 8. Failure Detection and Recovery

Distributed systems must handle failures at multiple levels.

Relevant failure scenarios include:

- Node failure.
- Insufficient CPU.
- Insufficient memory.
- Namespace quota exhaustion.
- Pod failure.
- Readiness failure.
- Container restart.
- Deployment admission failure.
- Image update failure.

### Node failure workflow

Node becomes unavailable
        |
        v
Identify affected Pods
        |
        v
Mark affected workloads failed
        |
        v
Release obsolete resource allocations
        |
        v
Reconcile desired replicas
        |
        v
Schedule replacement Pods
        |
        v
Update deployment health

The four programming implementations demonstrate node failure and replacement scheduling.

The PostgreSQL database records node status, Pod placement, health information, and cluster events.

Actual Kubernetes recovery depends on controller behavior, node detection thresholds, available capacity, storage constraints, and scheduling policies.

A database inventory alone cannot perform cluster recovery.

## 9. Python Implementation

The Python program provides an object-oriented cluster simulator.

### Main classes

| Class | Responsibility |
|---|---|
| `ResourceRequest` | Validates workload resource requirements |
| `Node` | Tracks node capacity and allocations |
| `Pod` | Represents an individual workload |
| `Namespace` | Enforces resource quotas |
| `Deployment` | Stores desired workload state |
| `Service` | Defines endpoint selection |
| `Scheduler` | Selects eligible nodes |
| `KubernetesCluster` | Coordinates cluster operations |

### Important mechanisms

The scheduler uses least-allocated-first scoring to select nodes.

Namespace accounting tracks active resource consumption.

Deployment operations include:

- `create_deployment()`
- `scale()`
- `rolling_update()`
- `rollback()`
- `create_service()`
- `service_endpoints()`
- `simulate_node_failure()`
- `recover_node()`
- `report()`

The implementation uses dictionaries for cluster inventories, sets for node allocations, dataclasses for domain entities, and enums for lifecycle states.

Failed deployment creation releases resources and removes partially created workloads.

### Execution

Run with Python 3.10 or later:

`python kubernetes_orchestrator.py --demo`

The demonstration creates a cluster, deploys a payment API, creates a Service, scales replicas, performs an image update, simulates node failure, and executes a rollback.

## 10. JavaScript Implementation

The JavaScript program demonstrates an event-driven orchestration controller.

### Main classes

| Class | Responsibility |
|---|---|
| `ResourceVector` | Validates CPU and memory requests |
| `NodeResource` | Tracks node resources |
| `Pod` | Represents workload state |
| `DeploymentSpec` | Validates deployment configuration |
| `NamespaceQuota` | Controls namespace resource usage |
| `Scheduler` | Selects a node |
| `DeploymentController` | Coordinates asynchronous operations |

### Event-driven architecture

The controller extends Node.js `EventEmitter`.

It emits events for:

- Node creation.
- Pod scheduling.
- Pod deletion.
- Deployment reconciliation.
- Deployment updates.
- Node failures.

This separates orchestration actions from event consumers.

Asynchronous methods use Promises and `async`/`await`.

The implementation also uses Maps for cluster inventories, Sets for resource allocations, immutable configuration objects, and UUIDs for Pod identities.

### Execution

`node kubernetes_orchestrator.js`

The program runs a deployment lifecycle and prints event notifications and cluster reports.

## 11. C++17 Implementation

The C++ program focuses on resource accounting, scheduling, and failure recovery.

### Main components

| Component | Responsibility |
|---|---|
| `ResourceVector` | CPU and memory representation |
| `Node` | Resource reservation and release |
| `Pod` | Workload domain model |
| `NamespaceQuota` | Namespace resource policy |
| `Deployment` | Desired workload configuration |
| `Service` | Service selector and ports |
| `Cluster` | Cluster orchestration |

### Engineering decisions

The implementation uses:

- `std::map` for ordered inventories.
- `std::set` for unique Pod allocations.
- `std::vector` for deployment revisions and Pod lists.
- `std::sort` for scheduling candidates.
- Exceptions for invalid configurations and failed operations.
- Explicit resource reservation and release.

The scheduling engine considers available CPU and memory.

Deployment operations preserve previous state when replacement creation fails.

### Complexity considerations

Let:

- N represent the number of nodes.
- P represent the number of Pods.
- D represent the number of Deployments.

| Operation | Approximate complexity |
|---|---|
| Node lookup | O(log N) |
| Pod inventory lookup | O(log P) |
| Scheduling candidate selection | O(N log N) |
| Namespace resource accounting | O(P) |
| Service endpoint discovery | O(P × S) |
| Deployment report | O(D + P) |

Here, S represents the number of selector conditions.

The implementation prioritizes understandable resource accounting over the advanced indexing and scheduling optimizations used by production Kubernetes components.

### Compilation

Compile with:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic main.cpp -o kubernetes_engine`

Execute:

`./kubernetes_engine`

## 12. Java 17 Implementation

The Java implementation models enterprise-oriented deployment management using immutable records, explicit domain classes, and controlled state transitions.

### Main components

| Component | Responsibility |
|---|---|
| `ResourceRequest` | Immutable resource request |
| `NamespacePolicy` | Namespace quota |
| `DeploymentSpec` | Validated deployment configuration |
| `Pod` | Workload lifecycle |
| `Node` | Resource accounting |
| `Deployment` | Deployment revisions and state |
| `Service` | Endpoint selection |
| `Cluster` | Orchestration service |

### Enterprise engineering characteristics

The implementation uses Java records for immutable configuration.

It uses immutable collections to prevent uncontrolled configuration changes.

The cluster service coordinates:

- Admission validation.
- Scheduling.
- Deployment creation.
- Replica scaling.
- Rolling updates.
- Rollbacks.
- Service endpoint discovery.
- Node failure handling.

Custom exceptions distinguish admission, scheduling, and deployment failures.

The deployment service preserves previous configuration when an operation fails.

### Compilation

`javac --release 17 Main.java`

Execution:

`java Main`

## 13. PostgreSQL Implementation

The PostgreSQL script provides a relational model for Kubernetes workload inventory and operational governance.

The database is organized under the `k8s` schema.

### Entity relationships

Clusters
  |
  +-- Nodes
  |
  +-- Namespaces
        |
        +-- Deployments
        |     |
        |     +-- Deployment Revisions
        |     |       |
        |     |       +-- ReplicaSets
        |     |               |
        |     |               +-- Pods
        |     |
        |     +-- Releases
        |
        +-- Services
        |       |
        |       +-- Service Endpoints
        |
        +-- Health Checks

Clusters
  |
  +-- Cluster Events

Audit Logs
  |
  +-- Deployment Operations

### Database entities

| Table | Purpose |
|---|---|
| `clusters` | Cluster inventory |
| `nodes` | Worker node capacities and status |
| `namespaces` | Namespace configuration |
| `container_images` | Registry and image metadata |
| `deployments` | Desired workload configuration |
| `deployment_revisions` | Versioned deployment specifications |
| `replicasets` | ReplicaSet inventory |
| `pods` | Pod placement and lifecycle |
| `services` | Service configuration |
| `service_endpoints` | Endpoint observations |
| `health_checks` | Probe observations |
| `releases` | Deployment release operations |
| `cluster_events` | Operational events |
| `audit_logs` | Administrative activity history |

### Data integrity

The database uses:

- Primary keys.
- Foreign keys.
- Unique constraints.
- Check constraints.
- JSONB selectors and labels.
- Operational indexes.
- State validation triggers.
- Namespace resource quota enforcement.
- Deployment audit triggers.

The namespace quota trigger locks the relevant namespace row during admission. This serializes competing quota checks for the same namespace.

### Database views

`deployment_health` reports desired replicas, running Pods, ready Pods, and failed Pods.

`ready_service_endpoints` identifies ready Pods matching Service selectors.

`namespace_quota_report` compares resource consumption against configured limits.

### Database functions

`namespace_resource_usage()` calculates namespace resource consumption.

`register_release()` validates revision ownership and creates a release record.

`deployment_is_eligible()` evaluates whether the stored Deployment satisfies its availability conditions.

### Execution

Run the complete SQL script against PostgreSQL:

`psql -U postgres -d kubernetes_db -f kubernetes.sql`

The script creates the schema, database objects, triggers, views, sample records, and demonstration queries within a transaction.

## 14. Production Kubernetes Configuration

The programming implementations simulate orchestration behavior. An actual production deployment requires Kubernetes manifests and container images.

The following configuration represents the corresponding application deployment.

### Production Deployment manifest

``
apiVersion: apps/v1
kind: Deployment
metadata:
  name: payment-api
  namespace: production
  labels:
    app: payment-api
spec:
  replicas: 3
  revisionHistoryLimit: 5
  progressDeadlineSeconds: 600
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 0
  selector:
    matchLabels:
      app: payment-api
  template:
    metadata:
      labels:
        app: payment-api
        tier: backend
    spec:
      terminationGracePeriodSeconds: 30
      securityContext:
        runAsNonRoot: true
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: payment-api
          image: registry.example.com/payment-api:1.0.0
          imagePullPolicy: IfNotPresent
          ports:
            - name: http
              containerPort: 8080
          resources:
            requests:
              cpu: 500m
              memory: 512Mi
            limits:
              cpu: "1"
              memory: 1Gi
          readinessProbe:
            httpGet:
              path: /health/ready
              port: http
            initialDelaySeconds: 5
            periodSeconds: 10
            timeoutSeconds: 2
            failureThreshold: 3
          livenessProbe:
            httpGet:
              path: /health/live
              port: http
            initialDelaySeconds: 15
            periodSeconds: 20
            timeoutSeconds: 2
            failureThreshold: 3
          startupProbe:
            httpGet:
              path: /health/startup
              port: http
            periodSeconds: 5
            failureThreshold: 30
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL


This manifest demonstrates the desired replica count, rolling update strategy, container resource limits, security context, and health probes.

The image must be available from the configured container registry.
Production Service manifest
apiVersion: v1
kind: Service
metadata:
  name: payment-service
  namespace: production
spec:
  type: ClusterIP
  selector:
    app: payment-api
  ports:
    - name: http
      protocol: TCP
      port: 80
      targetPort: 8080


The Service selects ready matching Pods through Kubernetes endpoint management.
Namespace manifest
apiVersion: v1
kind: Namespace
metadata:
  name: production
  labels:
    environment: production


Resource quota manifest
apiVersion: v1
kind: ResourceQuota
metadata:
  name: production-resource-quota
  namespace: production
spec:
  hard:
    requests.cpu: "12"
    requests.memory: 30000Mi
    limits.cpu: "24"
    limits.memory: 60000Mi
    pods: "50"


Horizontal Pod Autoscaler
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: payment-api-hpa
  namespace: production
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: payment-api
  minReplicas: 3
  maxReplicas: 10
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 70


The HPA adjusts replica counts according to observed metrics. CPU utilization-based scaling requires suitable resource requests and a functioning metrics pipeline.
Pod Disruption Budget
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: payment-api-pdb
  namespace: production
spec:
  minAvailable: 2
  selector:
    matchLabels:
      app: payment-api


A Pod Disruption Budget limits voluntary disruptions that Kubernetes can approve. It does not guarantee availability during involuntary failures.
15. Production Security and Reliability
Container security
Production workloads should use:
- Trusted container registries.
- Immutable image digests.
- Image vulnerability scanning.
- Non-root container execution.
- Read-only root filesystems where possible.
- Dropped Linux capabilities.
- Restricted privilege escalation.
- Resource requests and limits.
- Kubernetes Secret management.
A mutable image tag does not guarantee that the same image will be deployed on every execution.

Image digests provide stronger artifact identity.
RBAC
Role-Based Access Control controls access to Kubernetes API resources.

Production environments should follow least privilege.

Separate service accounts should be used for workloads that require API access.

Broad cluster-admin privileges should not be assigned to ordinary application workloads.
Network security
NetworkPolicies can restrict communication between Pods and namespaces.

Their enforcement depends on support from the cluster networking implementation.

Services provide discovery and connectivity, but they do not independently provide application-level authentication or authorization.
High availability
Production availability depends on:
- Multiple worker nodes.
- Sufficient spare capacity.
- Appropriate topology spread.
- Pod anti-affinity where justified.
- Replicated control-plane components.
- Reliable persistent storage.
- Health monitoring.
- Backup and recovery procedures.
- Tested deployment and rollback procedures.
Three replicas on one worker node do not provide the same failure tolerance as replicas distributed across independent failure domains.
Observability
A production monitoring environment should collect:
Category	Operational information
Metrics	CPU, memory, latency, request rate
Logs	Container and application events
Traces	Distributed request execution
Events	Kubernetes operational changes
Alerts	Availability and resource incidents

Monitoring should include both application-level and infrastructure-level indicators.
16. Operational Workflow
A production deployment follows a controlled sequence.

Application Source
|
v
Container Image Build
|
v
Image Security Scanning
|
v
Registry Publication
|
v
Kubernetes Manifest Validation
|
v
Deployment Application
|
v
Admission and Scheduling
|
v
Container Startup
|
v
Readiness Verification
|
v
Service Traffic
|
v
Monitoring and Scaling

A failed rollout should be investigated before rollback. Restoring an earlier image does not automatically resolve incompatible database changes, external dependencies, or configuration errors.
17. Testing and Failure Scenarios
The project covers the following scenarios.
Scenario	Expected behavior
Valid deployment	Desired Pods are created
Duplicate deployment	Validation rejects the operation
Missing namespace	Admission fails
Invalid resource request	Configuration rejected
Insufficient node capacity	Scheduling fails
Namespace quota exceeded	Admission rejects additional Pods
Replica scaling	Pod count changes
Rolling update	Replacement Pods are created
Replacement failure	Previous deployment state is preserved
Node failure	Affected Pods are replaced when capacity permits
Missing Service	Endpoint lookup fails
No ready Pods	Service endpoint collection is empty
Missing revision	Rollback is rejected

The simulations use synchronous resource accounting and simplified readiness checks. They do not reproduce Kubernetes API concurrency, distributed consensus, container runtime behavior, network dataplanes, or the complete controller reconciliation algorithm.
18. Important Technical Distinctions
Concept	Meaning
Container	Runtime execution environment
Pod	Kubernetes scheduling and deployment unit
Node	Machine hosting Pods
Cluster	Control plane and worker infrastructure
Namespace	Logical resource boundary
ReplicaSet	Maintains a specified number of matching Pods
Deployment	Manages replicated application releases
Service	Stable network abstraction
EndpointSlice	Scalable representation of Service endpoints
ConfigMap	Non-confidential configuration
Secret	Confidential configuration data
ResourceQuota	Namespace-level resource constraints
LimitRange	Default and boundary resource constraints
HPA	Metric-based horizontal scaling
PDB	Voluntary disruption protection
Readiness probe	Determines traffic readiness
Liveness probe	Detects container health failure
Startup probe	Protects slow-starting applications

These objects have different responsibilities. A Deployment manages workload replicas, a Service provides network discovery, and an HPA adjusts workload scale. None replaces the others.
19. Limitations and Engineering Trade-offs
The five source implementations are deliberately simplified models.

They do not implement the complete Kubernetes API, etcd persistence protocol, container runtime interface, CNI, CSI, kubelet, production admission chain, or distributed scheduling framework.

Their resource schedulers use simplified node selection.

The rolling-update examples prioritize demonstrating revision changes and recovery rather than reproducing every Kubernetes availability guarantee.

The PostgreSQL database is an operational inventory and audit model. It does not become the Kubernetes cluster's authoritative state store.

The JavaScript, Python, C++, and Java implementations are separate demonstrations and do not share a live control plane.

A real Kubernetes environment should use the Kubernetes API and native controllers for workload execution, with external databases reserved for application-specific inventory, reporting, and audit requirements.
20. Project Execution Matrix
Deliverable	Runtime	Primary engineering focus
Python	Python 3.10+	Cluster lifecycle simulation
JavaScript	Node.js 18+	Event-driven reconciliation
C++17	GCC or Clang	Resource scheduling and recovery
Java	JDK 17	Enterprise deployment management
PostgreSQL	PostgreSQL 15+	Relational state and governance

The implementations use standard-library capabilities wherever possible. PostgreSQL is the only deliverable requiring an external database server.
21. Engineering Concepts Demonstrated
The project connects container orchestration with several broader computer science and software engineering concepts:
- Declarative state management.
- Distributed systems.
- Resource allocation.
- Scheduling algorithms.
- Admission control.
- State machines.
- Event-driven programming.
- Reconciliation loops.
- Failure detection.
- Fault recovery.
- Service discovery.
- Horizontal scalability.
- Database transactions.
- Data integrity.
- Auditability.
- Infrastructure security.
- High availability.
- Deployment versioning.
These concepts explain the relationship between application workloads, cluster resources, orchestration controllers, and operational governance.
