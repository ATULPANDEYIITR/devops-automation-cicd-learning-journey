#!/usr/bin/env python3
"""
Kubernetes Storage Management Simulator

Demonstrates:
- Volumes and Pod volume mounts
- PersistentVolumes (PV)
- PersistentVolumeClaims (PVC)
- StorageClasses
- Static and dynamic provisioning
- PV/PVC binding
- Access modes and capacity validation
- Reclaim policies
- Volume expansion
- Pod mounting and unmounting
- Storage lifecycle and failure handling

Python standard library only.
"""

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional
import json
import logging
import re


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-storage")


class StorageError(Exception):
    """Base exception for storage operations."""


class ValidationError(StorageError):
    pass


class BindingError(StorageError):
    pass


class ProvisioningError(StorageError):
    pass


class CapacityError(StorageError):
    pass


class VolumeStatus(Enum):
    AVAILABLE = "Available"
    BOUND = "Bound"
    RELEASED = "Released"
    DELETING = "Deleting"


class ClaimStatus(Enum):
    PENDING = "Pending"
    BOUND = "Bound"
    LOST = "Lost"


class ReclaimPolicy(Enum):
    RETAIN = "Retain"
    DELETE = "Delete"


class AccessMode(Enum):
    RWO = "ReadWriteOnce"
    ROX = "ReadOnlyMany"
    RWX = "ReadWriteMany"
    RWOP = "ReadWriteOncePod"


class VolumeMode(Enum):
    FILESYSTEM = "Filesystem"
    BLOCK = "Block"


@dataclass
class StorageClass:
    name: str
    provisioner: str
    reclaim_policy: ReclaimPolicy = ReclaimPolicy.DELETE
    allow_volume_expansion: bool = False
    volume_binding_mode: str = "Immediate"
    parameters: dict = field(default_factory=dict)

    def validate(self):
        if not self.name or not self.provisioner:
            raise ValidationError("StorageClass name and provisioner are required.")

        if self.volume_binding_mode not in ("Immediate", "WaitForFirstConsumer"):
            raise ValidationError("Invalid volume binding mode.")

        if self.provisioner != "kubernetes.io/no-provisioner":
            if not re.fullmatch(r"[a-z0-9.-]+/[a-z0-9.-]+", self.provisioner):
                raise ValidationError("Provisioner must use a valid domain/name format.")


@dataclass
class PersistentVolume:
    name: str
    capacity_gi: int
    access_modes: set
    storage_class: str
    reclaim_policy: ReclaimPolicy
    volume_mode: VolumeMode = VolumeMode.FILESYSTEM
    status: VolumeStatus = VolumeStatus.AVAILABLE
    claim_name: Optional[str] = None
    storage_id: Optional[str] = None

    def validate(self):
        if not self.name:
            raise ValidationError("PV name is required.")

        if self.capacity_gi <= 0:
            raise CapacityError("PV capacity must be positive.")

        if not self.access_modes:
            raise ValidationError("At least one access mode is required.")

        if not all(isinstance(mode, AccessMode) for mode in self.access_modes):
            raise ValidationError("Invalid PV access mode.")


@dataclass
class PersistentVolumeClaim:
    name: str
    namespace: str
    requested_capacity_gi: int
    access_modes: set
    storage_class: Optional[str]
    volume_mode: VolumeMode = VolumeMode.FILESYSTEM
    status: ClaimStatus = ClaimStatus.PENDING
    bound_volume: Optional[str] = None

    def validate(self):
        if not self.name or not self.namespace:
            raise ValidationError("PVC name and namespace are required.")

        if self.requested_capacity_gi <= 0:
            raise CapacityError("PVC requested capacity must be positive.")

        if not self.access_modes:
            raise ValidationError("PVC must request an access mode.")

        if not all(isinstance(mode, AccessMode) for mode in self.access_modes):
            raise ValidationError("Invalid PVC access mode.")


@dataclass
class Pod:
    name: str
    namespace: str
    mounted_claims: list = field(default_factory=list)


class StorageCluster:
    def __init__(self):
        self.storage_classes = {}
        self.volumes = {}
        self.claims = {}
        self.pods = {}
        self.events = []

    def record(self, event, details):
        self.events.append({
            "event": event,
            "details": details
        })
        logger.info("%s: %s", event, details)

    def add_storage_class(self, storage_class):
        storage_class.validate()

        if storage_class.name in self.storage_classes:
            raise ValidationError("StorageClass already exists.")

        self.storage_classes[storage_class.name] = storage_class
        self.record("StorageClassCreated", storage_class.name)

    def add_persistent_volume(self, volume):
        volume.validate()

        if volume.name in self.volumes:
            raise ValidationError("PersistentVolume already exists.")

        if volume.storage_class and volume.storage_class not in self.storage_classes:
            raise ValidationError("Unknown StorageClass.")

        self.volumes[volume.name] = volume
        self.record("PersistentVolumeCreated", volume.name)

    def add_claim(self, claim):
        claim.validate()

        key = (claim.namespace, claim.name)

        if key in self.claims:
            raise ValidationError("PersistentVolumeClaim already exists.")

        if claim.storage_class is not None:
            if claim.storage_class not in self.storage_classes:
                raise ValidationError("Unknown StorageClass.")

        self.claims[key] = claim
        self.record("PersistentVolumeClaimCreated", f"{claim.namespace}/{claim.name}")

    def compatible(self, volume, claim):
        """
        Kubernetes access-mode matching is based on requested modes
        being supported by the PV.
        """
        return (
            volume.status == VolumeStatus.AVAILABLE
            and volume.capacity_gi >= claim.requested_capacity_gi
            and claim.access_modes.issubset(volume.access_modes)
            and volume.storage_class == (claim.storage_class or "")
            and volume.volume_mode == claim.volume_mode
        )

    def provision_dynamic_volume(self, claim):
        if not claim.storage_class:
            raise ProvisioningError("Dynamic provisioning requires a StorageClass.")

        storage_class = self.storage_classes[claim.storage_class]

        if storage_class.provisioner == "kubernetes.io/no-provisioner":
            raise ProvisioningError("Static provisioner cannot create volumes.")

        name = f"dynamic-{claim.namespace}-{claim.name}"

        if name in self.volumes:
            raise ProvisioningError("Generated volume name already exists.")

        volume = PersistentVolume(
            name=name,
            capacity_gi=claim.requested_capacity_gi,
            access_modes=set(claim.access_modes),
            storage_class=storage_class.name,
            reclaim_policy=storage_class.reclaim_policy,
            volume_mode=claim.volume_mode,
            storage_id=f"backend-{name}"
        )

        volume.validate()
        self.volumes[name] = volume
        self.record("DynamicProvisioning", name)

        return volume

    def bind_claim(self, namespace, claim_name):
        key = (namespace, claim_name)

        if key not in self.claims:
            raise BindingError("PVC does not exist.")

        claim = self.claims[key]

        if claim.status == ClaimStatus.BOUND:
            raise BindingError("PVC is already bound.")

        candidates = [
            volume
            for volume in self.volumes.values()
            if self.compatible(volume, claim)
        ]

        if candidates:
            # Deterministic selection: smallest suitable volume first.
            volume = min(
                candidates,
                key=lambda item: (item.capacity_gi, item.name)
            )
        elif claim.storage_class:
            storage_class = self.storage_classes[claim.storage_class]

            if storage_class.volume_binding_mode == "WaitForFirstConsumer":
                self.record("WaitingForConsumer", claim.name)
                return None

            volume = self.provision_dynamic_volume(claim)
        else:
            self.record("ClaimPending", claim.name)
            return None

        volume.status = VolumeStatus.BOUND
        volume.claim_name = f"{namespace}/{claim_name}"

        claim.status = ClaimStatus.BOUND
        claim.bound_volume = volume.name

        self.record("ClaimBound", f"{claim.name} -> {volume.name}")

        return volume

    def create_pod(self, pod):
        if not pod.name or not pod.namespace:
            raise ValidationError("Pod name and namespace are required.")

        key = (pod.namespace, pod.name)

        if key in self.pods:
            raise ValidationError("Pod already exists.")

        self.pods[key] = pod
        self.record("PodCreated", f"{pod.namespace}/{pod.name}")

    def mount_claim(self, namespace, pod_name, claim_name):
        pod_key = (namespace, pod_name)
        claim_key = (namespace, claim_name)

        if pod_key not in self.pods:
            raise StorageError("Pod does not exist.")

        if claim_key not in self.claims:
            raise StorageError("PVC does not exist.")

        pod = self.pods[pod_key]
        claim = self.claims[claim_key]

        if claim.status != ClaimStatus.BOUND:
            raise BindingError("Cannot mount an unbound PVC.")

        if claim_name in pod.mounted_claims:
            raise StorageError("Claim is already mounted by this Pod.")

        volume = self.volumes[claim.bound_volume]

        if volume.volume_mode == VolumeMode.BLOCK:
            raise StorageError(
                "Block volumes require a raw block device mapping, "
                "not a filesystem mount."
            )

        # ReadWriteOncePod permits one Pod across the cluster.
        if AccessMode.RWOP in claim.access_modes:
            for existing_pod in self.pods.values():
                if (
                    claim_name in existing_pod.mounted_claims
                    and existing_pod is not pod
                ):
                    raise StorageError("ReadWriteOncePod access conflict.")

        pod.mounted_claims.append(claim_name)

        self.record(
            "VolumeMounted",
            f"{namespace}/{pod_name} -> {claim_name}"
        )

    def unmount_claim(self, namespace, pod_name, claim_name):
        pod_key = (namespace, pod_name)

        if pod_key not in self.pods:
            raise StorageError("Pod does not exist.")

        pod = self.pods[pod_key]

        if claim_name not in pod.mounted_claims:
            raise StorageError("Claim is not mounted.")

        pod.mounted_claims.remove(claim_name)
        self.record("VolumeUnmounted", claim_name)

    def expand_claim(self, namespace, claim_name, new_capacity_gi):
        key = (namespace, claim_name)

        if key not in self.claims:
            raise StorageError("PVC does not exist.")

        claim = self.claims[key]

        if new_capacity_gi <= claim.requested_capacity_gi:
            raise CapacityError("Expansion must increase requested capacity.")

        if claim.status != ClaimStatus.BOUND:
            raise StorageError("Only bound PVCs can be expanded.")

        storage_class = self.storage_classes[claim.storage_class]

        if not storage_class.allow_volume_expansion:
            raise StorageError("StorageClass does not permit expansion.")

        volume = self.volumes[claim.bound_volume]

        if new_capacity_gi < volume.capacity_gi:
            raise CapacityError("Requested capacity is smaller than PV capacity.")

        # A production cluster must also confirm backend expansion.
        volume.capacity_gi = new_capacity_gi
        claim.requested_capacity_gi = new_capacity_gi

        self.record("VolumeExpanded", volume.name)

    def delete_claim(self, namespace, claim_name):
        key = (namespace, claim_name)

        if key not in self.claims:
            raise StorageError("PVC does not exist.")

        claim = self.claims[key]

        if claim.status == ClaimStatus.BOUND:
            volume = self.volumes[claim.bound_volume]

            if any(
                claim_name in pod.mounted_claims
                and pod.namespace == namespace
                for pod in self.pods.values()
            ):
                raise StorageError("Cannot delete PVC while mounted by a Pod.")

            volume.claim_name = None

            if volume.reclaim_policy == ReclaimPolicy.DELETE:
                volume.status = VolumeStatus.DELETING
                del self.volumes[volume.name]
                self.record("VolumeDeleted", volume.name)
            else:
                volume.status = VolumeStatus.RELEASED
                self.record("VolumeRetained", volume.name)

        del self.claims[key]
        self.record("ClaimDeleted", f"{namespace}/{claim_name}")

    def report(self):
        return {
            "storage_classes": len(self.storage_classes),
            "persistent_volumes": {
                name: {
                    "capacity_gi": volume.capacity_gi,
                    "status": volume.status.value,
                    "reclaim_policy": volume.reclaim_policy.value,
                    "claim": volume.claim_name
                }
                for name, volume in self.volumes.items()
            },
            "persistent_volume_claims": {
                f"{namespace}/{name}": {
                    "status": claim.status.value,
                    "requested_capacity_gi": claim.requested_capacity_gi,
                    "bound_volume": claim.bound_volume
                }
                for (namespace, name), claim in self.claims.items()
            },
            "events": self.events
        }


def run_tests():
    cluster = StorageCluster()

    fast = StorageClass(
        name="fast-ssd",
        provisioner="example.com/ssd",
        reclaim_policy=ReclaimPolicy.DELETE,
        allow_volume_expansion=True
    )

    retained = StorageClass(
        name="archive",
        provisioner="example.com/archive",
        reclaim_policy=ReclaimPolicy.RETAIN
    )

    cluster.add_storage_class(fast)
    cluster.add_storage_class(retained)

    static_volume = PersistentVolume(
        name="pv-static-01",
        capacity_gi=20,
        access_modes={AccessMode.RWO},
        storage_class="archive",
        reclaim_policy=ReclaimPolicy.RETAIN
    )

    cluster.add_persistent_volume(static_volume)

    claim = PersistentVolumeClaim(
        name="database-data",
        namespace="production",
        requested_capacity_gi=10,
        access_modes={AccessMode.RWO},
        storage_class="archive"
    )

    cluster.add_claim(claim)

    bound = cluster.bind_claim("production", "database-data")
    assert bound is not None
    assert bound.name == "pv-static-01"

    pod = Pod(
        name="postgres-primary",
        namespace="production"
    )

    cluster.create_pod(pod)
    cluster.mount_claim(
        "production",
        "postgres-primary",
        "database-data"
    )

    try:
        cluster.delete_claim("production", "database-data")
    except StorageError as error:
        print("Expected deletion protection:", error)

    cluster.unmount_claim(
        "production",
        "postgres-primary",
        "database-data"
    )

    # Demonstrate dynamic provisioning.
    dynamic_claim = PersistentVolumeClaim(
        name="application-data",
        namespace="production",
        requested_capacity_gi=50,
        access_modes={AccessMode.RWO},
        storage_class="fast-ssd"
    )

    cluster.add_claim(dynamic_claim)
    dynamic_volume = cluster.bind_claim(
        "production",
        "application-data"
    )

    assert dynamic_volume is not None

    cluster.expand_claim(
        "production",
        "application-data",
        100
    )

    assert dynamic_volume.capacity_gi == 100

    # Demonstrate an unsatisfied static claim.
    pending_claim = PersistentVolumeClaim(
        name="large-archive",
        namespace="production",
        requested_capacity_gi=500,
        access_modes={AccessMode.RWO},
        storage_class="archive"
    )

    cluster.add_claim(pending_claim)
    assert cluster.bind_claim(
        "production",
        "large-archive"
    ) is None

    # Demonstrate reclaim behavior.
    cluster.delete_claim("production", "database-data")

    assert static_volume.status == VolumeStatus.RELEASED

    print("\nKubernetes Storage Report")
    print(json.dumps(cluster.report(), indent=2))


if __name__ == "__main__":
    run_tests()
