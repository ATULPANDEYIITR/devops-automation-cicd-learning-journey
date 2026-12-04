# Kubernetes Storage Management

## 1. Storage Architecture

Kubernetes storage separates the lifecycle of storage infrastructure from the lifecycle of Pods.

A Pod is temporary. It can be terminated, recreated, rescheduled, or moved to another node. Data stored only in the Pod's writable container layer is not a reliable mechanism for maintaining application state.

Kubernetes provides storage abstractions that allow applications to use storage independently of individual Pod lifecycles.

The four principal concepts implemented in this project are:

| Concept | Responsibility |
|---|---|
| Volume | Makes storage available to a container or Pod |
| PersistentVolume (PV) | Represents a provisioned storage resource |
| PersistentVolumeClaim (PVC) | Requests storage for an application |
| StorageClass | Defines storage provisioning and management characteristics |

The relationship is:

StorageClass
    |
    v
Storage Provisioning
    |
    v
PersistentVolume
    |
    | Binding
    v
PersistentVolumeClaim
    |
    | Pod reference
    v
Pod
    |
    v
Container Volume Mount

These objects have separate lifecycles. A Pod can be replaced without necessarily deleting its PVC or the underlying persistent storage.

## 2. Kubernetes Volumes

A Kubernetes Volume is a storage resource exposed to containers through a Pod specification.

Volumes can provide temporary or persistent storage.

### 2.1 Ephemeral Volumes

Ephemeral volumes have lifecycles associated with Pods or their associated volume-management mechanisms.

Examples include:

- `emptyDir`: Temporary storage shared between containers in a Pod.
- `configMap`: Exposes configuration data.
- `secret`: Exposes sensitive configuration data.
- Generic ephemeral volumes: Provide temporary storage using supported storage provisioning mechanisms.

An `emptyDir` is created when a Pod is assigned to a node and normally survives container restarts within that Pod. It does not survive the deletion of the Pod.

### 2.2 Persistent Volumes

Persistent storage is managed separately from the application container.

A Pod references a PVC rather than directly managing the physical storage resource.

This separation permits storage to outlive a particular Pod instance.

### 2.3 Container Mounting

A Pod declares its volumes and containers declare their mount points.

Important configuration attributes include:

- Volume name.
- Volume source.
- Container mount path.
- Read-only configuration.
- Subpath configuration.
- Filesystem or block-device usage.

A volume declaration alone does not guarantee that storage can be mounted. The storage resource must be provisioned, compatible, accessible, and successfully attached or mounted.

## 3. PersistentVolumes

A PersistentVolume represents storage available to a Kubernetes cluster.

A PV is a cluster-scoped resource rather than a namespaced resource.

It can represent storage backed by:

- Cloud block storage.
- Network filesystems.
- Distributed storage systems.
- Local disks.
- Other supported storage implementations.

### 3.1 PV Attributes

| Attribute | Meaning |
|---|---|
| `capacity.storage` | Advertised storage capacity |
| `accessModes` | Supported access patterns |
| `storageClassName` | StorageClass association |
| `persistentVolumeReclaimPolicy` | Behavior following claim release |
| `volumeMode` | Filesystem or Block |
| `mountOptions` | Storage-specific mount options |
| `nodeAffinity` | Node-placement constraints where applicable |

The Python, C++, and Java implementations model these properties using structured objects.

The PostgreSQL implementation stores corresponding properties in relational tables.

### 3.2 PV Lifecycle

The primary lifecycle states are:

| State | Meaning |
|---|---|
| Available | PV is available for binding |
| Bound | PV is associated with a PVC |
| Released | Previous claim has been released |
| Failed | PV has encountered a failure |

The implementations use the principal Available, Bound, Released, and Deleting states.

A Released PV is not automatically equivalent to an Available PV. Its previous claim may have contained data that requires administrative recovery.

A production environment must account for the underlying storage system's cleanup and recovery procedures.

### 3.3 Static Provisioning

Static provisioning begins with an administrator or storage-management process creating a PV.

The PV advertises its capacity, access modes, storage class, and other relevant characteristics.

A compatible PVC can subsequently bind to that PV.

The implementations demonstrate this using an archive volume with a capacity of 200 GiB and a claim requesting 100 GiB.

The binding process checks capacity, access modes, storage class, and volume mode.

### 3.4 Dynamic Provisioning

Dynamic provisioning creates storage in response to a PVC request.

The StorageClass identifies the provisioner responsible for creating the underlying storage.

The general sequence is:

PVC Created
    |
    v
StorageClass Identified
    |
    v
Provisioner Invoked
    |
    v
Backend Storage Created
    |
    v
PV Registered
    |
    v
PVC Bound

Dynamic provisioning reduces the need for administrators to create every PV manually.

The Python implementation uses a deterministic provisioner simulator.

The JavaScript implementation models asynchronous provisioning.

The C++ implementation uses a dedicated provisioning method.

The Java implementation defines a `VolumeProvisioner` interface, allowing different provisioning implementations to be substituted.

The SQL implementation creates a modeled PV through `provision_and_bind_claim`.

These implementations simulate control-plane behavior. They do not create actual cloud disks or communicate with CSI drivers.

## 4. PersistentVolumeClaims

A PersistentVolumeClaim is a namespaced request for storage.

An application specifies the storage characteristics it needs without having to manage the underlying storage resource directly.

A PVC commonly declares:

- Requested storage capacity.
- Access modes.
- StorageClass.
- Volume mode.

### 4.1 PVC Binding

The Kubernetes control plane attempts to find a compatible PV.

Important compatibility conditions include:

1. The PV must have sufficient advertised capacity.
2. Its access modes must satisfy the claim.
3. Its StorageClass must match.
4. Its volume mode must be compatible.
5. The PV must be available for binding.

A claim that cannot be satisfied remains Pending.

The sample implementations select the smallest suitable available PV to reduce unnecessary capacity allocation.

This is a simulator-specific selection policy, not a guarantee of Kubernetes' internal selection order.

### 4.2 PVC Lifecycle

The principal states represented in this project are:

| State | Meaning |
|---|---|
| Pending | Storage has not been bound |
| Bound | A compatible PV has been assigned |
| Lost | The previously associated volume is unavailable |

The Python and JavaScript simulators demonstrate an unmatched claim that remains Pending.

### 4.3 Binding Is Not Mounting

Binding and mounting are separate operations.

Binding establishes the relationship between a PVC and a PV.

Mounting makes the storage available to a Pod.

A Bound claim does not necessarily mean that the storage has been successfully attached or mounted.

A workload may still encounter:

- Node scheduling restrictions.
- Storage attachment failures.
- Mount failures.
- Access-mode conflicts.
- Filesystem errors.
- Backend availability problems.

## 5. StorageClasses

A StorageClass provides a mechanism for describing different storage configurations.

It allows administrators to define storage provisioning characteristics that applications can request through PVCs.

### 5.1 Important Properties

| Property | Purpose |
|---|---|
| `provisioner` | Identifies the storage provisioner |
| `parameters` | Supplies provider-specific configuration |
| `reclaimPolicy` | Defines PV reclamation behavior |
| `allowVolumeExpansion` | Controls whether claims can request expansion |
| `volumeBindingMode` | Controls the timing of binding |

### 5.2 Provisioners

A provisioner is responsible for creating storage resources.

A CSI-based environment commonly uses a provisioner associated with a Container Storage Interface driver.

The example names `example.com/ssd` and `example.com/archive` represent simulated provisioners.

They are not actual installed Kubernetes drivers.

A StorageClass using `kubernetes.io/no-provisioner` represents a static provisioning arrangement. It does not dynamically create storage.

### 5.3 Immediate Binding

With Immediate binding, provisioning and binding can occur without waiting for a consuming Pod to be scheduled.

This is suitable for many storage systems that do not require knowledge of the eventual Pod placement.

### 5.4 WaitForFirstConsumer

With WaitForFirstConsumer, binding or provisioning is delayed until a consuming Pod is considered for scheduling.

This supports topology-aware storage allocation.

For example, a local storage resource may only be accessible from a particular node or availability zone.

Delaying binding allows storage placement to be coordinated with Pod scheduling.

The Python, JavaScript, C++, and Java examples represent this state as a claim waiting for a consumer.

A complete Kubernetes scheduler also evaluates node affinity, topology, resource availability, and other scheduling constraints.

## 6. Access Modes and Volume Modes

Access modes describe the access patterns supported by a volume.

They are not interchangeable with filesystem permissions or application-level locking.

### 6.1 Access Modes

| Access mode | Meaning |
|---|---|
| ReadWriteOnce (RWO) | Read-write mounting from one node |
| ReadOnlyMany (ROX) | Read-only mounting from multiple nodes |
| ReadWriteMany (RWX) | Read-write mounting from multiple nodes |
| ReadWriteOncePod (RWOP) | Read-write mounting by one Pod |

Important distinctions:

- ReadWriteOnce is a node-level access constraint, not a universal one-Pod restriction.
- Multiple Pods on the same node may use a ReadWriteOnce volume where supported.
- ReadWriteMany requires support from the storage implementation.
- ReadWriteOncePod imposes a stricter single-Pod mounting restriction.
- Access-mode support depends on the volume type and storage driver.

The simulators enforce a simplified access-mode model. Their attachment checks should not be treated as complete implementations of Kubernetes CSI attachment semantics.

### 6.2 Volume Modes

Kubernetes supports two primary volume modes.

| Mode | Description |
|---|---|
| Filesystem | Presents a filesystem that can be mounted |
| Block | Presents a raw block device |

Filesystem volumes are appropriate for common application data directories.

Block volumes are used when an application needs direct access to a block device.

The examples reject filesystem mounting operations against Block volumes. Such resources require a device-mapping workflow.

## 7. Reclaim Policies

A reclaim policy determines what happens to the PV after its PVC is deleted and the claim is released.

### 7.1 Retain

Retain preserves the underlying storage for manual recovery or administrative handling.

The PV enters Released state.

The administrator must determine whether the data should be recovered, securely erased, or made available for another workload.

A Released PV does not automatically become Available.

This policy is suitable for storage containing important database or backup information.

### 7.2 Delete

Delete requests deletion of the underlying storage resource through the relevant storage provisioner.

The PV is removed as part of the deletion lifecycle after the necessary controller operations succeed.

The SQL implementation models deletion by removing the corresponding PV record.

Actual storage deletion requires successful interaction with the storage backend.

### 7.3 Policy Comparison

| Characteristic | Retain | Delete |
|---|---|---|
| Preserve underlying data | Yes, subject to backend behavior | Normally no |
| Administrative recovery | Required | Generally not expected |
| Automatic cleanup | No | Yes, when supported |
| Data-loss risk | Lower during claim deletion | Higher |
| Typical use | Archives and important data | Disposable application storage |

A production deployment must also consider storage-provider deletion failures, finalizers, backup requirements, and data-retention policies.

## 8. Volume Expansion

Persistent storage may require additional capacity as an application grows.

Kubernetes supports PVC expansion when the StorageClass and underlying storage implementation permit it.

The principal requirements include:

- The StorageClass must permit expansion.
- The PVC must use a compatible provisioned volume.
- The requested capacity must increase.
- The storage backend must support the operation.

The Python and Java implementations demonstrate policy validation before expansion.

The JavaScript implementation performs an event-driven state update.

The C++ implementation validates the expansion request and updates the modeled capacity.

The SQL function `expand_persistent_volume_claim` performs a transactional capacity update.

The examples treat backend expansion as successful. Real deployments must verify the provider operation and any filesystem-resizing requirements.

Shrinking a PVC is not implemented because Kubernetes does not generally support reducing an existing PVC request.

## 9. Storage Lifecycle and Application Workflow

A typical stateful application follows this sequence:

1. An administrator configures a StorageClass.
2. An application creates a PVC.
3. The storage control plane evaluates the claim.
4. A compatible PV is selected or dynamically provisioned.
5. The PVC becomes Bound.
6. A Pod references the PVC.
7. The scheduler places the Pod.
8. Storage attachment and mounting occur.
9. The application reads and writes data.
10. The Pod may be replaced without necessarily deleting the PVC.
11. The application can reuse the existing claim.
12. PVC deletion initiates the reclaim lifecycle.

For a PostgreSQL workload, the PVC can represent the persistent data directory.

The Pod can be recreated while the claim continues to reference the persistent storage resource.

This separates application scheduling from storage persistence.

## 10. Python Implementation

The Python implementation models the storage workflow using classes and dataclasses.

### Main components

| Component | Responsibility |
|---|---|
| `StorageClass` | Stores provisioning and reclaim configuration |
| `PersistentVolume` | Models provisioned storage |
| `PersistentVolumeClaim` | Represents an application storage request |
| `Pod` | Tracks volume mounting |
| `StorageCluster` | Coordinates storage operations |

### Main mechanisms

The `compatible` method evaluates whether a PV can satisfy a PVC.

It considers capacity, access modes, StorageClass, status, and volume mode.

The `bind_claim` method chooses a suitable PV or initiates dynamic provisioning.

The `provision_dynamic_volume` method simulates backend provisioning.

The `mount_claim` and `unmount_claim` methods manage Pod-level relationships.

The `expand_claim` method enforces StorageClass expansion policy.

The `delete_claim` method applies Retain or Delete behavior.

The `report` method produces a structured operational report.

### Error handling

Custom exceptions distinguish:

- Invalid storage configuration.
- Capacity errors.
- Provisioning failures.
- Binding failures.
- General storage-operation failures.

Assertions validate important successful operations.

The example also verifies that an active mount prevents claim deletion.

### Design decision

Python is used as a storage-workflow simulation environment.

Its dataclasses, dictionaries, sets, and exception hierarchy make resource relationships and lifecycle transitions explicit.

## 11. JavaScript Implementation

The JavaScript implementation emphasizes event-driven storage operations and asynchronous provisioning.

### Main components

| Component | Responsibility |
|---|---|
| `StorageClass` | Storage configuration |
| `PersistentVolume` | Storage resource state |
| `PersistentVolumeClaim` | Storage request |
| `StorageController` | Event-driven control plane |

### Event-driven behavior

The controller extends Node.js `EventEmitter`.

It emits events such as:

- `StorageClassCreated`
- `PersistentVolumeCreated`
- `PersistentVolumeClaimCreated`
- `VolumeProvisioned`
- `ClaimBound`
- `VolumeMounted`
- `VolumeExpanded`
- `VolumeDeleted`

An event subscriber can receive these events and forward them to a monitoring or audit system.

The event history records identifiers, timestamps, event types, and associated resource information.

### Asynchronous provisioning

The `provision` method uses asynchronous execution to model an external storage-provider operation.

The `bind` method waits for provisioning before completing the binding process.

This reflects the asynchronous nature of infrastructure operations more closely than a purely synchronous workflow.

### Design decision

JavaScript demonstrates how storage controllers can communicate state changes through events and asynchronous operations.

The implementation uses `Map` for resource registries and `Set` for access modes and Pod attachments.

## 12. C++17 Implementation

The C++17 program implements a storage-management engine with explicit resource state.

### Main components

| Component | Responsibility |
|---|---|
| `StorageClass` | Provisioning policy |
| `PersistentVolume` | Storage resource |
| `PersistentVolumeClaim` | Storage request |
| `Pod` | Mount relationships |
| `StorageEngine` | Binding and lifecycle processing |

### Algorithms

The binding process searches available PV records.

Compatible candidates are collected and sorted by:

1. Ascending capacity.
2. Volume name for deterministic tie-breaking.

The smallest compatible volume is selected.

This uses STL containers and algorithms rather than external libraries.

### State management

Enumerations represent:

- Access modes.
- PV states.
- PVC states.
- Volume modes.
- Reclaim policies.
- Binding modes.

The implementation also models attachment tracking and capacity expansion.

### Design decision

C++17 emphasizes deterministic processing, explicit state transitions, and efficient in-memory resource management.

The ordered maps provide predictable resource lookup and reporting.

The candidate selection process requires sorting, giving a complexity of approximately O(V log V) for V candidate volumes.

A production scheduler would require additional indexes and topology-aware scheduling.

## 13. Java 17 Implementation

The Java implementation uses an enterprise-oriented service and repository architecture.

### Architectural layers

StorageService
    |
    v
StorageRepository
    |
    +---- StorageClasses
    |
    +---- PersistentVolumes
    |
    +---- PersistentVolumeClaims
    |
    +---- Pods
    |
    +---- Audit Events

### Domain model

The implementation uses:

- Enums for lifecycle and policy states.
- Records for immutable audit events.
- Immutable access-mode sets.
- A `VolumeProvisioner` interface.
- A dedicated default provisioner.
- Repository classes for resource management.
- A service class for application-facing operations.
- Custom exceptions for validation and policy violations.

### StoragePolicy

The `StoragePolicy` record enforces minimum and maximum storage capacities and permitted access modes.

The policy is checked before provisioning and expansion.

This separates storage configuration from the operational logic.

### VolumeProvisioner

The `VolumeProvisioner` interface abstracts storage creation.

A different implementation can be supplied without changing the binding service's public interface.

The included implementation simulates dynamic provisioning.

### Audit records

The `AuditEvent` record stores:

- Event identifier.
- Event type.
- Resource name.
- Description.
- Timestamp.

This provides a basic operational history.

### Design decision

Java is suitable for demonstrating explicit domain boundaries and enterprise service architecture.

The repository, provisioning interface, policy object, and service layer separate storage responsibilities.

The example uses concurrent collections for resource registries. A production implementation would still need carefully defined transactional and synchronization guarantees for concurrent binding operations.

## 14. PostgreSQL Data Model

The SQL implementation provides a relational representation of Kubernetes storage resources.

### Main tables

| Table | Purpose |
|---|---|
| `clusters` | Kubernetes cluster information |
| `namespaces` | Namespaced resource ownership |
| `storage_classes` | Storage provisioning policies |
| `persistent_volumes` | PV inventory |
| `pv_access_modes` | Supported PV access modes |
| `persistent_volume_claims` | PVC requests and binding state |
| `pvc_access_modes` | Requested access modes |
| `pods` | Pod inventory |
| `volume_attachments` | Active and historical mount relationships |
| `storage_events` | Storage audit history |

### Entity relationships

Clusters
    |
    v
Namespaces
    |
    +---- Pods
    |
    +---- PersistentVolumeClaims
                 |
                 +---- PVC Access Modes
                 |
                 +---- PersistentVolumes
                              |
                              +---- PV Access Modes
                              |
                              +---- StorageClasses

Pods
    |
    v
Volume Attachments
    |
    v
PersistentVolumeClaims

### Integrity mechanisms

The database uses:

- Primary keys.
- Foreign keys.
- Unique constraints.
- Check constraints.
- Partial indexes.
- Enumerated types.
- Triggers.
- Stored functions.
- Transactions.
- JSONB configuration data.

The PV/PVC relationship is represented through corresponding identifiers.

The binding validation trigger checks capacity, StorageClass, cluster ownership, volume mode, and access-mode compatibility.

The synchronization trigger updates the PV when a PVC becomes Bound.

### Dynamic provisioning

The `provision_and_bind_claim` function:

1. Locks the PVC record.
2. Checks its current state.
3. Identifies the StorageClass.
4. Rejects unsupported static provisioning.
5. Checks for a suitable existing PV.
6. Creates a dynamic PV when required.
7. Copies requested access modes.
8. Binds the claim.
9. Records the associated events.

The operation is designed to execute inside a database transaction.

### Volume expansion

The `expand_persistent_volume_claim` function locks the PVC and verifies its expansion policy before updating capacity.

### Reclaim processing

The `reclaim_persistent_volume` function checks for active attachments.

It then applies the PV reclaim policy.

Retain changes the PV state to Released.

Delete removes the modeled PV record.

### Reporting

The SQL script includes views and queries for:

- PV inventory.
- PVC inventory.
- Pending claims.
- Active attachments.
- Storage capacity.
- StorageClass utilization.
- Access-mode compatibility.
- Provisioning state.
- Audit events.
- Reclaim policies.

### Database limitations

The SQL implementation is a relational simulation of the storage control plane.

PostgreSQL cannot independently determine whether a cloud disk has been physically created, attached, formatted, or deleted.

The real Kubernetes control plane and storage drivers remain responsible for those operations.

The SQL model also simplifies certain Kubernetes resource semantics and should not be treated as a replacement for Kubernetes API validation.

## 15. Important Operational Failure Conditions

| Failure | Cause | Expected handling |
|---|---|---|
| PVC remains Pending | No suitable PV | Check capacity, class, and access modes |
| Dynamic provisioning fails | Provisioner unavailable | Inspect controller and provisioner events |
| PVC cannot bind | PV is already Bound | Identify another compatible PV |
| Pod cannot mount | Storage attachment failure | Inspect node and storage-driver events |
| Access conflict | Incompatible mounting pattern | Verify access-mode support |
| Expansion rejected | StorageClass prohibits expansion | Review expansion policy |
| Expansion incomplete | Backend or filesystem resizing failure | Verify storage-provider operation |
| PVC deletion rejected | Active attachment exists | Unmount before reclamation |
| PV remains Released | Retain policy applied | Perform administrative recovery |
| Local volume cannot schedule | Node topology mismatch | Review node affinity and scheduling |

## 16. Security and Reliability Considerations

### Access control

Kubernetes RBAC should restrict who can:

- Create StorageClasses.
- Create and delete PVCs.
- Modify PV resources.
- Change reclaim policies.
- Attach or detach storage.
- Modify storage-related Pod specifications.

Storage administration should be separated from ordinary application deployment permissions.

### Data protection

Persistent storage may contain credentials, business information, personal data, and application databases.

Appropriate controls include:

- Encryption at rest.
- Encryption in transit where supported.
- Restricted storage access.
- Backup and restoration testing.
- Secure deletion procedures.
- Audit logging.
- Data-retention enforcement.

### Availability

A successfully Bound PVC does not guarantee that the underlying storage is available.

Reliability depends on the storage backend, network connectivity, storage driver, node health, and application recovery mechanisms.

### Data consistency

Applications remain responsible for their own consistency requirements.

A database should use appropriate transaction and recovery mechanisms.

Volume attachment alone does not provide application-level data consistency.

### Backup and recovery

A Retain reclaim policy is not a backup mechanism.

A production storage design should include backup scheduling, snapshot management where supported, restoration testing, and recovery objectives.

## 17. Performance and Scalability

Storage performance depends on more than advertised capacity.

Important factors include:

- Read and write throughput.
- IOPS.
- Latency.
- Queue depth.
- Network bandwidth.
- Storage-node topology.
- Filesystem characteristics.
- Concurrent workloads.
- Provisioner performance.

Dynamic provisioning introduces additional operations during workload creation.

A high-volume environment should monitor provisioning latency and storage-controller backlogs.

The in-memory simulators use resource registries and deterministic candidate selection. Their computational complexity is suitable for learning and controlled examples, not for managing an actual large Kubernetes cluster.

The PostgreSQL implementation uses indexes for common resource lookup, attachment retrieval, and audit reporting.

## 18. Implementation Comparison

| Area | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Resource modeling | Dataclasses | Classes | Structs | Domain classes | Relational tables |
| Binding | Cluster method | Controller | Engine | Repository | Function and trigger |
| Provisioning | Simulator | Async operation | Engine method | Interface | SQL function |
| State management | Enums | Constants | Enums | Enums | SQL enums |
| Events | Logging | EventEmitter | Console | Audit records | Event table |
| Validation | Exceptions | Custom errors | Exceptions | Custom exceptions | Constraints and triggers |
| Persistence | In-memory | In-memory | In-memory | In-memory | Database |
| Policy handling | StorageClass | StorageClass | StorageClass | StoragePolicy | StorageClass records |

The implementations share the same storage concepts but demonstrate different engineering approaches.

Python emphasizes workflow simulation.

JavaScript emphasizes asynchronous and event-driven processing.

C++17 emphasizes deterministic resource selection and state management.

Java 17 emphasizes enterprise domain modeling and service separation.

PostgreSQL emphasizes relational integrity, transactional operations, and reporting.

## 19. Practical Scope and Limitations

These programs implement simplified Kubernetes storage-management models.

They do not replace the actual Kubernetes API server, scheduler, persistent-volume controller, attach/detach controller, kubelet, CSI controller, or CSI node plugin.

Several behaviors are intentionally simplified:

- Storage provisioning is simulated.
- Node topology and affinity are not fully evaluated.
- Volume attachment is represented through application-level state.
- Access-mode enforcement does not implement every Kubernetes and CSI rule.
- Backend failures are not connected to actual infrastructure.
- Filesystem resizing is not performed.
- Snapshot and cloning workflows are not implemented.
- Production concurrency and distributed reconciliation are not fully modeled.

The implementations are intended to make the relationships among Volumes, PersistentVolumes, PersistentVolumeClaims, and StorageClasses explicit through executable resource models, lifecycle operations, policy checks, and database constraints.
