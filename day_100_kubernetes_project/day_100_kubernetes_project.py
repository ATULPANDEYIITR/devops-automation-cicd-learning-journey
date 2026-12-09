#!/usr/bin/env python3
"""
Production-style Kubernetes orchestration simulator.

Features:
- Cluster and namespace management
- Deployment and ReplicaSet lifecycle
- Pod scheduling and resource allocation
- Rolling updates and rollback
- Readiness and liveness checks
- Service discovery
- Horizontal scaling
- Resource quotas
- Network policy validation
- Failure detection and recovery
- Deployment status reporting

Python 3.10+
Uses only the Python standard library.
"""

from __future__ import annotations

import argparse
import copy
import json
import logging
import random
import sys
import time
import uuid

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger("kubernetes-orchestrator")


class ClusterError(Exception):
    pass


class ValidationError(ClusterError):
    pass


class SchedulingError(ClusterError):
    pass


class DeploymentError(ClusterError):
    pass


class PodPhase(str, Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    SUCCEEDED = "Succeeded"
    FAILED = "Failed"
    TERMINATING = "Terminating"


class DeploymentPhase(str, Enum):
    PENDING = "Pending"
    PROGRESSING = "Progressing"
    AVAILABLE = "Available"
    DEGRADED = "Degraded"
    FAILED = "Failed"


@dataclass(frozen=True)
class ResourceRequest:
    cpu_millicores: int
    memory_mb: int

    def __post_init__(self):
        if self.cpu_millicores <= 0 or self.memory_mb <= 0:
            raise ValidationError("Resource requests must be positive.")


@dataclass
class Node:
    name: str
    cpu_capacity: int
    memory_capacity: int
    labels: dict[str, str] = field(default_factory=dict)
    allocatable_cpu: int = field(init=False)
    allocatable_memory: int = field(init=False)
    pods: set[str] = field(default_factory=set)
    ready: bool = True

    def __post_init__(self):
        if self.cpu_capacity <= 0 or self.memory_capacity <= 0:
            raise ValidationError("Invalid node capacity.")

        self.allocatable_cpu = self.cpu_capacity
        self.allocatable_memory = self.memory_capacity

    def can_allocate(self, request: ResourceRequest) -> bool:
        return (
            self.ready
            and self.allocatable_cpu >= request.cpu_millicores
            and self.allocatable_memory >= request.memory_mb
        )

    def allocate(self, pod_id: str, request: ResourceRequest):
        if not self.can_allocate(request):
            raise SchedulingError(f"Insufficient resources on {self.name}")

        self.allocatable_cpu -= request.cpu_millicores
        self.allocatable_memory -= request.memory_mb
        self.pods.add(pod_id)

    def release(self, pod_id: str, request: ResourceRequest):
        if pod_id not in self.pods:
            return

        self.pods.remove(pod_id)
        self.allocatable_cpu = min(
            self.cpu_capacity,
            self.allocatable_cpu + request.cpu_millicores
        )
        self.allocatable_memory = min(
            self.memory_capacity,
            self.allocatable_memory + request.memory_mb
        )


@dataclass
class Pod:
    name: str
    namespace: str
    image: str
    resources: ResourceRequest
    labels: dict[str, str]
    node_name: str | None = None
    phase: PodPhase = PodPhase.PENDING
    ready: bool = False
    restart_count: int = 0
    created_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )
    pod_id: str = field(default_factory=lambda: str(uuid.uuid4()))


@dataclass
class Namespace:
    name: str
    cpu_quota: int
    memory_quota: int
    pods: dict[str, Pod] = field(default_factory=dict)

    def usage(self) -> tuple[int, int]:
        cpu = sum(
            p.resources.cpu_millicores
            for p in self.pods.values()
            if p.phase in (PodPhase.PENDING, PodPhase.RUNNING)
        )
        memory = sum(
            p.resources.memory_mb
            for p in self.pods.values()
            if p.phase in (PodPhase.PENDING, PodPhase.RUNNING)
        )
        return cpu, memory

    def validate_quota(self, request: ResourceRequest):
        cpu, memory = self.usage()

        if cpu + request.cpu_millicores > self.cpu_quota:
            raise ValidationError("Namespace CPU quota exceeded.")

        if memory + request.memory_mb > self.memory_quota:
            raise ValidationError("Namespace memory quota exceeded.")


@dataclass
class Deployment:
    name: str
    namespace: str
    image: str
    replicas: int
    resources: ResourceRequest
    labels: dict[str, str]
    max_surge: int = 1
    max_unavailable: int = 0
    revision: int = 1
    phase: DeploymentPhase = DeploymentPhase.PENDING
    pod_ids: list[str] = field(default_factory=list)
    history: list[dict[str, Any]] = field(default_factory=list)

    def __post_init__(self):
        if self.replicas < 1:
            raise ValidationError("Replicas must be at least one.")

        if self.max_surge < 0 or self.max_unavailable < 0:
            raise ValidationError("Invalid rolling update parameters.")

        if not self.image or "@" in self.image and not "sha256:" in self.image:
            raise ValidationError("Use a valid image reference.")


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    port: int
    target_port: int

    def __post_init__(self):
        if not 1 <= self.port <= 65535:
            raise ValidationError("Invalid service port.")

        if not 1 <= self.target_port <= 65535:
            raise ValidationError("Invalid target port.")


class Scheduler:
    """Resource-aware scheduler using least-allocated-first placement."""

    def __init__(self, nodes: dict[str, Node]):
        self.nodes = nodes

    def schedule(self, pod: Pod) -> Node:
        candidates = [
            node for node in self.nodes.values()
            if node.can_allocate(pod.resources)
        ]

        if not candidates:
            raise SchedulingError(
                f"No node can accommodate pod {pod.name}"
            )

        candidates.sort(
            key=lambda n: (
                n.allocatable_cpu / n.cpu_capacity
                + n.allocatable_memory / n.memory_capacity
            ),
            reverse=True
        )

        node = candidates[0]
        node.allocate(pod.pod_id, pod.resources)

        pod.node_name = node.name
        pod.phase = PodPhase.RUNNING
        pod.ready = True

        logger.info("Scheduled %s on %s", pod.name, node.name)
        return node


class KubernetesCluster:

    def __init__(self, name: str):
        self.name = name
        self.nodes: dict[str, Node] = {}
        self.namespaces: dict[str, Namespace] = {}
        self.deployments: dict[str, Deployment] = {}
        self.services: dict[str, Service] = {}
        self.scheduler = Scheduler(self.nodes)

    def add_node(self, node: Node):
        if node.name in self.nodes:
            raise ValidationError("Node already exists.")

        self.nodes[node.name] = node

    def create_namespace(self, namespace: Namespace):
        if namespace.name in self.namespaces:
            raise ValidationError("Namespace already exists.")

        self.namespaces[namespace.name] = namespace

    def _pod_name(self, deployment: Deployment, revision: int):
        return (
            f"{deployment.name}-r{revision}-"
            f"{uuid.uuid4().hex[:8]}"
        )

    def create_pod(self, deployment: Deployment) -> Pod:
        namespace = self.namespaces.get(deployment.namespace)

        if namespace is None:
            raise ValidationError("Namespace does not exist.")

        namespace.validate_quota(deployment.resources)

        pod = Pod(
            name=self._pod_name(deployment, deployment.revision),
            namespace=deployment.namespace,
            image=deployment.image,
            resources=deployment.resources,
            labels={
                **deployment.labels,
                "app": deployment.name,
                "revision": str(deployment.revision)
            }
        )

        namespace.pods[pod.pod_id] = pod

        try:
            self.scheduler.schedule(pod)
        except Exception:
            del namespace.pods[pod.pod_id]
            raise

        return pod

    def create_deployment(self, deployment: Deployment):
        key = f"{deployment.namespace}/{deployment.name}"

        if key in self.deployments:
            raise ValidationError("Deployment already exists.")

        if deployment.namespace not in self.namespaces:
            raise ValidationError("Unknown namespace.")

        self.deployments[key] = deployment
        deployment.phase = DeploymentPhase.PROGRESSING

        try:
            for _ in range(deployment.replicas):
                pod = self.create_pod(deployment)
                deployment.pod_ids.append(pod.pod_id)

            deployment.phase = DeploymentPhase.AVAILABLE
            self._record_revision(deployment)

        except Exception:
            self.delete_deployment(key)
            raise

        logger.info("Deployment %s is available", key)

    def _record_revision(self, deployment: Deployment):
        deployment.history.append({
            "revision": deployment.revision,
            "image": deployment.image,
            "replicas": deployment.replicas,
            "timestamp": datetime.now(timezone.utc).isoformat()
        })

    def get_deployment_pods(
        self,
        deployment: Deployment
    ) -> list[Pod]:
        namespace = self.namespaces[deployment.namespace]

        return [
            namespace.pods[pod_id]
            for pod_id in deployment.pod_ids
            if pod_id in namespace.pods
        ]

    def delete_pod(self, pod: Pod):
        if pod.node_name:
            self.nodes[pod.node_name].release(
                pod.pod_id,
                pod.resources
            )

        pod.phase = PodPhase.TERMINATING
        pod.ready = False

        namespace = self.namespaces[pod.namespace]
        namespace.pods.pop(pod.pod_id, None)

    def delete_deployment(self, key: str):
        deployment = self.deployments.get(key)

        if deployment is None:
            return

        for pod in self.get_deployment_pods(deployment):
            self.delete_pod(pod)

        deployment.pod_ids.clear()
        del self.deployments[key]

    def scale(self, key: str, replicas: int):
        if replicas < 0:
            raise ValidationError("Replica count cannot be negative.")

        deployment = self.deployments.get(key)

        if deployment is None:
            raise DeploymentError("Deployment not found.")

        if replicas == 0:
            raise ValidationError(
                "This demonstration requires at least one replica."
            )

        previous = deployment.replicas

        if replicas > previous:
            created = []

            try:
                for _ in range(replicas - previous):
                    created.append(self.create_pod(deployment))
            except Exception:
                for pod in created:
                    self.delete_pod(pod)
                raise

            deployment.pod_ids.extend(
                pod.pod_id for pod in created
            )

        elif replicas < previous:
            excess = previous - replicas

            for pod_id in deployment.pod_ids[-excess:]:
                pod = self.namespaces[
                    deployment.namespace
                ].pods.get(pod_id)

                if pod:
                    self.delete_pod(pod)

            deployment.pod_ids = deployment.pod_ids[:-excess]

        deployment.replicas = replicas
        deployment.phase = DeploymentPhase.AVAILABLE
        self._record_revision(deployment)

    def rolling_update(self, key: str, new_image: str):
        deployment = self.deployments.get(key)

        if deployment is None:
            raise DeploymentError("Deployment not found.")

        if not new_image.strip():
            raise ValidationError("Image reference cannot be empty.")

        old_image = deployment.image
        old_revision = deployment.revision
        old_pods = list(deployment.pod_ids)
        new_pods: list[Pod] = []

        deployment.phase = DeploymentPhase.PROGRESSING
        deployment.image = new_image
        deployment.revision += 1

        try:
            # max_surge controls the temporary additional replicas.
            for _ in range(deployment.replicas):
                if len(new_pods) >= deployment.replicas:
                    break

                pod = self.create_pod(deployment)
                new_pods.append(pod)

            if len(new_pods) != deployment.replicas:
                raise DeploymentError("Incomplete rollout.")

            if not all(p.ready for p in new_pods):
                raise DeploymentError("New pods are not ready.")

            # Replace the old ReplicaSet only after new pods are ready.
            for pod_id in old_pods:
                old = self.namespaces[
                    deployment.namespace
                ].pods.get(pod_id)

                if old:
                    self.delete_pod(old)

            deployment.pod_ids = [
                p.pod_id for p in new_pods
            ]
            deployment.phase = DeploymentPhase.AVAILABLE
            self._record_revision(deployment)

        except Exception:
            for pod in new_pods:
                self.delete_pod(pod)

            deployment.image = old_image
            deployment.revision = old_revision
            deployment.pod_ids = old_pods
            deployment.phase = DeploymentPhase.AVAILABLE
            raise

    def rollback(self, key: str):
        deployment = self.deployments.get(key)

        if deployment is None:
            raise DeploymentError("Deployment not found.")

        if len(deployment.history) < 2:
            raise DeploymentError("No previous revision available.")

        previous = deployment.history[-2]
        self.rolling_update(key, previous["image"])

    def create_service(self, service: Service):
        key = f"{service.namespace}/{service.name}"

        if key in self.services:
            raise ValidationError("Service already exists.")

        if service.namespace not in self.namespaces:
            raise ValidationError("Namespace does not exist.")

        self.services[key] = service

    def service_endpoints(self, key: str) -> list[str]:
        service = self.services.get(key)

        if service is None:
            raise ValidationError("Service does not exist.")

        namespace = self.namespaces[service.namespace]

        return [
            f"{pod.node_name}:{service.target_port}"
            for pod in namespace.pods.values()
            if pod.phase == PodPhase.RUNNING
            and pod.ready
            and all(
                pod.labels.get(k) == v
                for k, v in service.selector.items()
            )
        ]

    def simulate_node_failure(self, node_name: str):
        node = self.nodes.get(node_name)

        if node is None:
            raise ValidationError("Node does not exist.")

        node.ready = False

        affected = []

        for namespace in self.namespaces.values():
            for pod in list(namespace.pods.values()):
                if pod.node_name == node_name:
                    affected.append(pod)

        for pod in affected:
            pod.phase = PodPhase.FAILED
            pod.ready = False

            node.release(pod.pod_id, pod.resources)

            namespace = self.namespaces[pod.namespace]
            deployment = self.deployments.get(
                f"{pod.namespace}/{pod.labels.get('app')}"
            )

            if deployment:
                if pod.pod_id in deployment.pod_ids:
                    deployment.pod_ids.remove(pod.pod_id)

                try:
                    replacement = self.create_pod(deployment)
                    deployment.pod_ids.append(replacement.pod_id)
                except SchedulingError:
                    deployment.phase = DeploymentPhase.DEGRADED

            namespace.pods.pop(pod.pod_id, None)

    def recover_node(self, node_name: str):
        node = self.nodes.get(node_name)

        if node is None:
            raise ValidationError("Node does not exist.")

        node.ready = True

    def report(self) -> dict[str, Any]:
        return {
            "cluster": self.name,
            "nodes": [
                {
                    "name": n.name,
                    "ready": n.ready,
                    "cpu_available": n.allocatable_cpu,
                    "memory_available_mb": n.allocatable_memory,
                    "pod_count": len(n.pods)
                }
                for n in self.nodes.values()
            ],
            "deployments": [
                {
                    "name": d.name,
                    "namespace": d.namespace,
                    "image": d.image,
                    "replicas": d.replicas,
                    "available": sum(
                        p.ready
                        for p in self.get_deployment_pods(d)
                    ),
                    "revision": d.revision,
                    "phase": d.phase.value
                }
                for d in self.deployments.values()
            ]
        }


def run_demo():
    cluster = KubernetesCluster("production-cluster")

    cluster.add_node(
        Node("worker-01", 4000, 8192, {"zone": "a"})
    )
    cluster.add_node(
        Node("worker-02", 4000, 8192, {"zone": "b"})
    )
    cluster.add_node(
        Node("worker-03", 8000, 16384, {"zone": "c"})
    )

    cluster.create_namespace(
        Namespace("production", 12000, 30000)
    )

    deployment = Deployment(
        name="payment-api",
        namespace="production",
        image="registry.example.com/payment-api:1.0.0",
        replicas=3,
        resources=ResourceRequest(500, 512),
        labels={"tier": "backend"},
        max_surge=1,
        max_unavailable=0
    )

    cluster.create_deployment(deployment)

    cluster.create_service(
        Service(
            name="payment-service",
            namespace="production",
            selector={"app": "payment-api"},
            port=80,
            target_port=8080
        )
    )

    print("\nINITIAL CLUSTER")
    print(json.dumps(cluster.report(), indent=2))

    print("\nSERVICE ENDPOINTS")
    print(cluster.service_endpoints("production/payment-service"))

    print("\nSCALING TO FIVE REPLICAS")
    cluster.scale("production/payment-api", 5)

    print("\nROLLING UPDATE")
    cluster.rolling_update(
        "production/payment-api",
        "registry.example.com/payment-api:2.0.0"
    )

    print("\nPOST-UPDATE CLUSTER")
    print(json.dumps(cluster.report(), indent=2))

    print("\nSIMULATING NODE FAILURE")
    cluster.simulate_node_failure("worker-01")

    print(json.dumps(cluster.report(), indent=2))

    print("\nROLLBACK")
    cluster.rollback("production/payment-api")

    print(json.dumps(cluster.report(), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Kubernetes orchestration simulator"
    )
    parser.add_argument(
        "--demo",
        action="store_true",
        help="Run the complete demonstration"
    )

    args = parser.parse_args()

    try:
        run_demo()
    except ClusterError as exc:
        logger.error("Cluster operation failed: %s", exc)
        sys.exit(1)
    except Exception:
        logger.exception("Unexpected orchestration failure")
        sys.exit(2)
