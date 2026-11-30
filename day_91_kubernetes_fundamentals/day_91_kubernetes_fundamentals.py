#!/usr/bin/env python3
"""
Kubernetes Fundamentals: Cluster Architecture and Workload Simulator

Models:
- Kubernetes clusters
- Control plane components
- Worker nodes
- Pods and containers
- Deployments and ReplicaSets
- Services
- Scheduling
- Health checks
- Resource requests and limits
- Scaling and rolling updates
- Node failures and recovery
- Cluster state validation
"""

from __future__ import annotations

import json
import logging
import random
import uuid

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger("kubernetes-simulator")


# ---------------------------------------------------------
# ENUMERATIONS
# ---------------------------------------------------------

class NodeStatus(str, Enum):
    READY = "Ready"
    NOT_READY = "NotReady"
    SCHEDULING_DISABLED = "SchedulingDisabled"


class PodStatus(str, Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"
    SUCCEEDED = "Succeeded"
    TERMINATING = "Terminating"


class WorkloadStatus(str, Enum):
    ACTIVE = "Active"
    UPDATING = "Updating"
    DEGRADED = "Degraded"


class ComponentStatus(str, Enum):
    HEALTHY = "Healthy"
    UNHEALTHY = "Unhealthy"


# ---------------------------------------------------------
# EXCEPTIONS
# ---------------------------------------------------------

class KubernetesError(Exception):
    pass


class ValidationError(KubernetesError):
    pass


class SchedulingError(KubernetesError):
    pass


class ResourceError(KubernetesError):
    pass


class NotFoundError(KubernetesError):
    pass


# ---------------------------------------------------------
# RESOURCE MODEL
# ---------------------------------------------------------

@dataclass(frozen=True)
class ResourceRequirements:
    cpu_millicores: int
    memory_mb: int

    def __post_init__(self):
        if self.cpu_millicores <= 0:
            raise ValidationError("CPU request must be positive")

        if self.memory_mb <= 0:
            raise ValidationError("Memory request must be positive")


@dataclass
class Container:
    name: str
    image: str
    resources: ResourceRequirements
    ready: bool = True
    restart_count: int = 0

    def __post_init__(self):
        if not self.name.strip():
            raise ValidationError("Container name cannot be empty")

        if not self.image.strip():
            raise ValidationError("Container image cannot be empty")

    def restart(self):
        self.restart_count += 1
        self.ready = True


# ---------------------------------------------------------
# CONTROL PLANE
# ---------------------------------------------------------

@dataclass
class ControlPlaneComponent:
    name: str
    status: ComponentStatus = ComponentStatus.HEALTHY


class ControlPlane:
    def __init__(self):
        self.components = {
            "kube-apiserver": ControlPlaneComponent("kube-apiserver"),
            "etcd": ControlPlaneComponent("etcd"),
            "kube-scheduler": ControlPlaneComponent("kube-scheduler"),
            "kube-controller-manager": ControlPlaneComponent(
                "kube-controller-manager"
            )
        }

    def is_healthy(self):
        return all(
            component.status == ComponentStatus.HEALTHY
            for component in self.components.values()
        )

    def set_component_status(self, name, status):
        if name not in self.components:
            raise NotFoundError(f"Unknown component: {name}")

        self.components[name].status = status

    def require_api(self):
        if not self.is_healthy():
            raise KubernetesError(
                "Control plane is unhealthy; operation cannot proceed"
            )


# ---------------------------------------------------------
# WORKER NODES
# ---------------------------------------------------------

@dataclass
class Node:
    name: str
    cpu_capacity: int
    memory_capacity: int
    status: NodeStatus = NodeStatus.READY
    pods: dict[str, "Pod"] = field(default_factory=dict)

    def __post_init__(self):
        if self.cpu_capacity <= 0 or self.memory_capacity <= 0:
            raise ValidationError("Node capacity must be positive")

    @property
    def allocated_cpu(self):
        return sum(
            pod.resources.cpu_millicores
            for pod in self.pods.values()
            if pod.status in (PodStatus.PENDING, PodStatus.RUNNING)
        )

    @property
    def allocated_memory(self):
        return sum(
            pod.resources.memory_mb
            for pod in self.pods.values()
            if pod.status in (PodStatus.PENDING, PodStatus.RUNNING)
        )

    def can_schedule(self, resources):
        return (
            self.status == NodeStatus.READY
            and self.allocated_cpu + resources.cpu_millicores
            <= self.cpu_capacity
            and self.allocated_memory + resources.memory_mb
            <= self.memory_capacity
        )

    def add_pod(self, pod):
        if not self.can_schedule(pod.resources):
            raise ResourceError(
                f"Insufficient resources on node {self.name}"
            )

        self.pods[pod.uid] = pod

    def remove_pod(self, pod_id):
        return self.pods.pop(pod_id, None)


# ---------------------------------------------------------
# POD MODEL
# ---------------------------------------------------------

@dataclass
class Pod:
    name: str
    container: Container
    namespace: str
    labels: dict[str, str]
    resources: ResourceRequirements
    uid: str = field(default_factory=lambda: str(uuid.uuid4()))
    status: PodStatus = PodStatus.PENDING
    node_name: Optional[str] = None
    created_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )
    restart_count: int = 0

    def __post_init__(self):
        if not self.name or not self.namespace:
            raise ValidationError("Pod name and namespace are required")

        if self.resources != self.container.resources:
            raise ValidationError(
                "Pod and container resource requests must match"
            )

    def start(self):
        if self.status != PodStatus.PENDING:
            raise KubernetesError("Only pending pods can start")

        self.status = PodStatus.RUNNING

    def fail(self):
        self.status = PodStatus.FAILED

    def restart(self):
        if self.status != PodStatus.FAILED:
            raise KubernetesError("Only failed pods can restart")

        self.container.restart()
        self.restart_count += 1
        self.status = PodStatus.PENDING


# ---------------------------------------------------------
# DEPLOYMENT AND REPLICASET
# ---------------------------------------------------------

@dataclass
class Deployment:
    name: str
    namespace: str
    image: str
    replicas: int
    resources: ResourceRequirements
    labels: dict[str, str]
    status: WorkloadStatus = WorkloadStatus.ACTIVE
    pods: list[str] = field(default_factory=list)
    generation: int = 1

    def __post_init__(self):
        if self.replicas < 0:
            raise ValidationError("Replica count cannot be negative")

        if not self.name or not self.image:
            raise ValidationError("Deployment name and image are required")


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    port: int
    target_port: int
    cluster_ip: str

    def __post_init__(self):
        if not 1 <= self.port <= 65535:
            raise ValidationError("Invalid service port")

        if not 1 <= self.target_port <= 65535:
            raise ValidationError("Invalid target port")


# ---------------------------------------------------------
# SCHEDULER
# ---------------------------------------------------------

class Scheduler:

    @staticmethod
    def schedule(pod, nodes):
        candidates = [
            node for node in nodes.values()
            if node.can_schedule(pod.resources)
        ]

        if not candidates:
            raise SchedulingError(
                f"No suitable node for pod {pod.name}"
            )

        # Prefer the node with the lowest remaining CPU capacity
        # after placement, subject to memory availability.
        selected = min(
            candidates,
            key=lambda node: (
                node.cpu_capacity
                - node.allocated_cpu
                - pod.resources.cpu_millicores,
                node.memory_capacity
                - node.allocated_memory
                - pod.resources.memory_mb
            )
        )

        selected.add_pod(pod)
        pod.node_name = selected.name
        pod.start()

        logger.info(
            "Scheduled pod %s on node %s",
            pod.name,
            selected.name
        )

        return selected


# ---------------------------------------------------------
# KUBERNETES CLUSTER
# ---------------------------------------------------------

class KubernetesCluster:

    def __init__(self, name):
        self.name = name
        self.control_plane = ControlPlane()
        self.nodes: dict[str, Node] = {}
        self.pods: dict[str, Pod] = {}
        self.deployments: dict[str, Deployment] = {}
        self.services: dict[str, Service] = {}
        self.scheduler = Scheduler()
        self.events = []

    def record_event(self, event_type, message):
        self.events.append({
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "type": event_type,
            "message": message
        })

    def add_node(self, node):
        self.control_plane.require_api()

        if node.name in self.nodes:
            raise ValidationError("Duplicate node name")

        self.nodes[node.name] = node
        self.record_event("NodeAdded", node.name)

    def create_pod(self, pod):
        self.control_plane.require_api()

        if pod.uid in self.pods:
            raise ValidationError("Duplicate pod identifier")

        self.pods[pod.uid] = pod

        try:
            self.scheduler.schedule(pod, self.nodes)
            self.record_event("PodScheduled", pod.name)
        except SchedulingError:
            self.record_event("SchedulingFailed", pod.name)
            raise

    def create_deployment(self, deployment):
        self.control_plane.require_api()

        key = f"{deployment.namespace}/{deployment.name}"

        if key in self.deployments:
            raise ValidationError("Deployment already exists")

        self.deployments[key] = deployment

        try:
            for index in range(deployment.replicas):
                pod = self._build_pod(
                    deployment,
                    f"{deployment.name}-{index}"
                )
                self.create_pod(pod)
                deployment.pods.append(pod.uid)

        except KubernetesError:
            # Remove partially created resources to preserve
            # consistency in this in-memory simulation.
            self.delete_deployment(key)
            raise

        self.record_event("DeploymentCreated", key)

    def _build_pod(self, deployment, pod_name):
        container = Container(
            name=f"{pod_name}-container",
            image=deployment.image,
            resources=deployment.resources
        )

        return Pod(
            name=pod_name,
            container=container,
            namespace=deployment.namespace,
            labels=deployment.labels.copy(),
            resources=deployment.resources
        )

    def delete_deployment(self, key):
        deployment = self.deployments.pop(key, None)

        if deployment is None:
            return

        for pod_id in deployment.pods:
            self.delete_pod(pod_id)

    def delete_pod(self, pod_id):
        pod = self.pods.pop(pod_id, None)

        if pod is None:
            return

        if pod.node_name:
            self.nodes[pod.node_name].remove_pod(pod_id)

        self.record_event("PodDeleted", pod.name)

    def scale_deployment(self, key, desired_replicas):
        self.control_plane.require_api()

        if desired_replicas < 0:
            raise ValidationError("Replica count cannot be negative")

        deployment = self.deployments.get(key)

        if deployment is None:
            raise NotFoundError(key)

        current = len([
            self.pods[uid]
            for uid in deployment.pods
            if uid in self.pods
            and self.pods[uid].status == PodStatus.RUNNING
        ])

        deployment.replicas = desired_replicas

        if desired_replicas > current:
            for index in range(current, desired_replicas):
                pod = self._build_pod(
                    deployment,
                    f"{deployment.name}-scale-{index}"
                )
                self.create_pod(pod)
                deployment.pods.append(pod.uid)

        elif desired_replicas < current:
            running = [
                uid for uid in deployment.pods
                if uid in self.pods
                and self.pods[uid].status == PodStatus.RUNNING
            ]

            for uid in running[desired_replicas:]:
                self.delete_pod(uid)
                deployment.pods.remove(uid)

        self.record_event(
            "DeploymentScaled",
            f"{key}: {current} -> {desired_replicas}"
        )

    def rolling_update(self, key, new_image):
        self.control_plane.require_api()

        deployment = self.deployments.get(key)

        if deployment is None:
            raise NotFoundError(key)

        if not new_image.strip():
            raise ValidationError("Image cannot be empty")

        old_image = deployment.image
        deployment.status = WorkloadStatus.UPDATING
        created = []

        try:
            # New pods are created before old pods are removed.
            for index in range(deployment.replicas):
                pod_name = f"{deployment.name}-update-{deployment.generation}-{index}"

                container = Container(
                    name=f"{pod_name}-container",
                    image=new_image,
                    resources=deployment.resources
                )

                pod = Pod(
                    name=pod_name,
                    container=container,
                    namespace=deployment.namespace,
                    labels=deployment.labels.copy(),
                    resources=deployment.resources
                )

                self.create_pod(pod)
                created.append(pod.uid)

        except KubernetesError:
            for uid in created:
                self.delete_pod(uid)

            deployment.status = WorkloadStatus.DEGRADED
            raise

        old_ids = list(deployment.pods)

        deployment.pods = created
        deployment.image = new_image
        deployment.generation += 1
        deployment.status = WorkloadStatus.ACTIVE

        for uid in old_ids:
            self.delete_pod(uid)

        self.record_event(
            "RollingUpdateCompleted",
            f"{old_image} -> {new_image}"
        )

    def add_service(self, service):
        self.control_plane.require_api()

        key = f"{service.namespace}/{service.name}"

        if key in self.services:
            raise ValidationError("Service already exists")

        self.services[key] = service

    def service_endpoints(self, key):
        service = self.services.get(key)

        if service is None:
            raise NotFoundError(key)

        endpoints = []

        for pod in self.pods.values():
            if pod.namespace != service.namespace:
                continue

            if pod.status != PodStatus.RUNNING:
                continue

            if not pod.container.ready:
                continue

            if all(
                pod.labels.get(k) == v
                for k, v in service.selector.items()
            ):
                endpoints.append(pod.name)

        return endpoints

    def simulate_node_failure(self, node_name):
        self.control_plane.require_api()

        node = self.nodes.get(node_name)

        if node is None:
            raise NotFoundError(node_name)

        node.status = NodeStatus.NOT_READY

        affected = list(node.pods.values())

        for pod in affected:
            pod.fail()

        node.pods.clear()

        self.record_event(
            "NodeFailure",
            f"{node_name}: {len(affected)} pods affected"
        )

        return affected

    def recover_failed_pod(self, pod_id):
        self.control_plane.require_api()

        pod = self.pods.get(pod_id)

        if pod is None:
            raise NotFoundError(pod_id)

        if pod.status != PodStatus.FAILED:
            raise KubernetesError("Pod is not failed")

        pod.restart()
        self.scheduler.schedule(pod, self.nodes)

        self.record_event("PodRecovered", pod.name)

    def validate_cluster(self):
        problems = []

        for pod in self.pods.values():
            if pod.status == PodStatus.RUNNING:
                node = self.nodes.get(pod.node_name)

                if node is None:
                    problems.append(
                        f"Pod {pod.name} references missing node"
                    )
                elif pod.uid not in node.pods:
                    problems.append(
                        f"Pod {pod.name} missing from node allocation"
                    )

        for node in self.nodes.values():
            if node.allocated_cpu > node.cpu_capacity:
                problems.append(
                    f"CPU over-allocation on {node.name}"
                )

            if node.allocated_memory > node.memory_capacity:
                problems.append(
                    f"Memory over-allocation on {node.name}"
                )

        return problems

    def status_report(self):
        return {
            "cluster": self.name,
            "control_plane_healthy": self.control_plane.is_healthy(),
            "nodes": {
                name: {
                    "status": node.status.value,
                    "cpu_allocated": node.allocated_cpu,
                    "cpu_capacity": node.cpu_capacity,
                    "memory_allocated": node.allocated_memory,
                    "memory_capacity": node.memory_capacity,
                    "pods": len(node.pods)
                }
                for name, node in self.nodes.items()
            },
            "pod_status": {
                status.value: sum(
                    pod.status == status
                    for pod in self.pods.values()
                )
                for status in PodStatus
            },
            "deployment_count": len(self.deployments),
            "service_count": len(self.services),
            "validation_errors": self.validate_cluster()
        }

    def export_report(self, filename):
        path = Path(filename)
        path.write_text(
            json.dumps(self.status_report(), indent=2),
            encoding="utf-8"
        )


# ---------------------------------------------------------
# EXECUTABLE SCENARIO
# ---------------------------------------------------------

def main():
    random.seed(42)

    cluster = KubernetesCluster("production-cluster")

    cluster.add_node(Node(
        name="worker-01",
        cpu_capacity=4000,
        memory_capacity=8192
    ))

    cluster.add_node(Node(
        name="worker-02",
        cpu_capacity=4000,
        memory_capacity=8192
    ))

    resources = ResourceRequirements(
        cpu_millicores=500,
        memory_mb=512
    )

    deployment = Deployment(
        name="web-api",
        namespace="production",
        image="nginx:1.27",
        replicas=3,
        resources=resources,
        labels={
            "app": "web-api",
            "environment": "production"
        }
    )

    cluster.create_deployment(deployment)

    service = Service(
        name="web-service",
        namespace="production",
        selector={"app": "web-api"},
        port=80,
        target_port=8080,
        cluster_ip="10.96.0.10"
    )

    cluster.add_service(service)

    print("\nINITIAL CLUSTER REPORT")
    print(json.dumps(cluster.status_report(), indent=2))

    print("\nSERVICE ENDPOINTS")
    print(cluster.service_endpoints("production/web-service"))

    cluster.scale_deployment("production/web-api", 5)

    print("\nAFTER SCALING")
    print(json.dumps(cluster.status_report(), indent=2))

    cluster.rolling_update(
        "production/web-api",
        "nginx:1.28"
    )

    print("\nAFTER ROLLING UPDATE")
    print(json.dumps(cluster.status_report(), indent=2))

    affected = cluster.simulate_node_failure("worker-01")

    print("\nNODE FAILURE")
    print([pod.name for pod in affected])

    for pod in affected:
        cluster.recover_failed_pod(pod.uid)

    print("\nAFTER POD RECOVERY")
    print(json.dumps(cluster.status_report(), indent=2))

    # Resource exhaustion is handled explicitly.
    try:
        oversized = Pod(
            name="oversized-pod",
            container=Container(
                name="oversized-container",
                image="busybox:1.36",
                resources=ResourceRequirements(10000, 16000)
            ),
            namespace="production",
            labels={"app": "oversized"},
            resources=ResourceRequirements(10000, 16000)
        )

        cluster.create_pod(oversized)

    except KubernetesError as error:
        logger.warning("Expected scheduling failure: %s", error)

    assert cluster.validate_cluster() == []

    cluster.export_report("kubernetes_cluster_report.json")

    print("\nFinal validation passed.")
    print("Report: kubernetes_cluster_report.json")


if __name__ == "__main__":
    main()
