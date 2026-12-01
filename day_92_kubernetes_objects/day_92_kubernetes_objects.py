#!/usr/bin/env python3
"""
Kubernetes Objects: Pods, Deployments, ReplicaSets, and Services.

A self-contained Kubernetes object lifecycle simulator.
Python 3.10+
"""

from __future__ import annotations

import copy
import json
import logging
import re
import time
import uuid

from dataclasses import dataclass, field, asdict
from enum import Enum
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("kubernetes-simulator")


class KubernetesError(Exception):
    """Base exception for Kubernetes simulation errors."""


class ValidationError(KubernetesError):
    pass


class NotFoundError(KubernetesError):
    pass


class ConflictError(KubernetesError):
    pass


class PodPhase(str, Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    SUCCEEDED = "Succeeded"
    FAILED = "Failed"
    UNKNOWN = "Unknown"


class ObjectStatus(str, Enum):
    ACTIVE = "Active"
    DELETING = "Deleting"


class ServiceType(str, Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


def validate_name(name: str) -> None:
    if not isinstance(name, str):
        raise ValidationError("Name must be a string")

    if not re.fullmatch(r"[a-z0-9]([-a-z0-9]*[a-z0-9])?", name):
        raise ValidationError(f"Invalid Kubernetes name: {name}")

    if len(name) > 63:
        raise ValidationError("Kubernetes names cannot exceed 63 characters")


def validate_labels(labels: dict[str, str]) -> None:
    if not isinstance(labels, dict):
        raise ValidationError("Labels must be a dictionary")

    for key, value in labels.items():
        if not key or not isinstance(key, str):
            raise ValidationError("Label keys must be nonempty strings")
        if not isinstance(value, str):
            raise ValidationError("Label values must be strings")
        if len(key) > 253 or len(value) > 63:
            raise ValidationError("Label key or value exceeds its limit")


@dataclass
class Container:
    name: str
    image: str
    port: int
    cpu_request: str = "100m"
    memory_request: str = "128Mi"
    cpu_limit: str = "500m"
    memory_limit: str = "512Mi"

    def validate(self) -> None:
        validate_name(self.name)

        if not self.image or ":" not in self.image:
            raise ValidationError("Container image must specify a tag")

        if not 1 <= self.port <= 65535:
            raise ValidationError("Container port must be between 1 and 65535")


@dataclass
class Pod:
    name: str
    labels: dict[str, str]
    containers: list[Container]
    phase: PodPhase = PodPhase.PENDING
    ready: bool = False
    ip: str | None = None
    restart_count: int = 0
    owner_replicaset: str | None = None
    created_at: float = field(default_factory=time.time)
    uid: str = field(default_factory=lambda: str(uuid.uuid4()))

    def validate(self) -> None:
        validate_name(self.name)
        validate_labels(self.labels)

        if not self.containers:
            raise ValidationError("A Pod must contain at least one container")

        container_names = set()

        for container in self.containers:
            container.validate()

            if container.name in container_names:
                raise ValidationError("Duplicate container name")

            container_names.add(container.name)

    def start(self, ip: str) -> None:
        if self.phase in (PodPhase.FAILED, PodPhase.SUCCEEDED):
            raise ConflictError("Terminal Pods cannot be restarted in place")

        self.ip = ip
        self.phase = PodPhase.RUNNING
        self.ready = True

    def fail(self) -> None:
        self.phase = PodPhase.FAILED
        self.ready = False

    def restart(self) -> None:
        self.restart_count += 1
        self.phase = PodPhase.RUNNING
        self.ready = True

    def terminate(self) -> None:
        self.ready = False
        self.phase = PodPhase.FAILED


@dataclass
class ReplicaSet:
    name: str
    selector: dict[str, str]
    template_labels: dict[str, str]
    containers: list[Container]
    desired_replicas: int
    pods: dict[str, Pod] = field(default_factory=dict)
    generation: int = 1

    def validate(self) -> None:
        validate_name(self.name)
        validate_labels(self.selector)
        validate_labels(self.template_labels)

        if self.desired_replicas < 0:
            raise ValidationError("Replica count cannot be negative")

        if not self.selector:
            raise ValidationError("ReplicaSet selector cannot be empty")

        if not all(
            self.template_labels.get(key) == value
            for key, value in self.selector.items()
        ):
            raise ValidationError(
                "Pod template labels must satisfy ReplicaSet selector"
            )

        if not self.containers:
            raise ValidationError("ReplicaSet requires containers")

        for container in self.containers:
            container.validate()

    def matches(self, pod: Pod) -> bool:
        return all(
            pod.labels.get(key) == value
            for key, value in self.selector.items()
        )

    @property
    def ready_replicas(self) -> int:
        return sum(
            1 for pod in self.pods.values()
            if pod.ready and pod.phase == PodPhase.RUNNING
        )


@dataclass
class Deployment:
    name: str
    selector: dict[str, str]
    template_labels: dict[str, str]
    containers: list[Container]
    replicas: int
    max_surge: int = 1
    max_unavailable: int = 0
    replica_sets: dict[str, ReplicaSet] = field(default_factory=dict)
    generation: int = 1
    observed_generation: int = 1

    def validate(self) -> None:
        validate_name(self.name)
        validate_labels(self.selector)
        validate_labels(self.template_labels)

        if self.replicas < 0:
            raise ValidationError("Replicas cannot be negative")

        if self.max_surge < 0 or self.max_unavailable < 0:
            raise ValidationError("Rolling update values cannot be negative")

        if not self.selector:
            raise ValidationError("Deployment selector cannot be empty")

        if not all(
            self.template_labels.get(key) == value
            for key, value in self.selector.items()
        ):
            raise ValidationError(
                "Deployment template must match its selector"
            )

        for container in self.containers:
            container.validate()


@dataclass
class Service:
    name: str
    selector: dict[str, str]
    port: int
    target_port: int
    service_type: ServiceType = ServiceType.CLUSTER_IP
    cluster_ip: str | None = None

    def validate(self) -> None:
        validate_name(self.name)
        validate_labels(self.selector)

        if not self.selector:
            raise ValidationError("Service selector cannot be empty")

        if not 1 <= self.port <= 65535:
            raise ValidationError("Invalid Service port")

        if not 1 <= self.target_port <= 65535:
            raise ValidationError("Invalid target port")

    def endpoints(self, pods: list[Pod]) -> list[Pod]:
        return [
            pod for pod in pods
            if pod.ready
            and pod.phase == PodPhase.RUNNING
            and all(
                pod.labels.get(key) == value
                for key, value in self.selector.items()
            )
        ]


class KubernetesCluster:
    """
    Simulates a small Kubernetes control plane.

    Deployments own ReplicaSets.
    ReplicaSets own Pods.
    Services discover ready Pods through label selectors.
    """

    def __init__(self, namespace: str = "default"):
        validate_name(namespace)

        self.namespace = namespace
        self.deployments: dict[str, Deployment] = {}
        self.replicasets: dict[str, ReplicaSet] = {}
        self.pods: dict[str, Pod] = {}
        self.services: dict[str, Service] = {}
        self._ip_counter = 10

    def _allocate_ip(self) -> str:
        if self._ip_counter > 250:
            raise KubernetesError("Pod IP allocation exhausted")

        ip = f"10.244.0.{self._ip_counter}"
        self._ip_counter += 1
        return ip

    def create_pod(self, pod: Pod) -> Pod:
        pod.validate()

        if pod.name in self.pods:
            raise ConflictError(f"Pod {pod.name} already exists")

        pod.start(self._allocate_ip())
        self.pods[pod.name] = pod

        logger.info("Pod created: %s", pod.name)
        return pod

    def delete_pod(self, name: str) -> None:
        pod = self.pods.get(name)

        if pod is None:
            raise NotFoundError(f"Pod {name} does not exist")

        pod.terminate()
        del self.pods[name]

        for rs in self.replicasets.values():
            rs.pods.pop(name, None)

        logger.info("Pod deleted: %s", name)

    def create_deployment(self, deployment: Deployment) -> None:
        deployment.validate()

        if deployment.name in self.deployments:
            raise ConflictError("Deployment already exists")

        self.deployments[deployment.name] = deployment

        self._create_replicaset(
            deployment,
            deployment.template_labels,
            deployment.containers,
            deployment.replicas,
            deployment.generation
        )

        self.reconcile(deployment.name)

    def _create_replicaset(
        self,
        deployment: Deployment,
        labels: dict[str, str],
        containers: list[Container],
        replicas: int,
        generation: int
    ) -> ReplicaSet:
        rs_name = f"{deployment.name}-rs-{generation}"

        if rs_name in self.replicasets:
            return self.replicasets[rs_name]

        rs = ReplicaSet(
            name=rs_name,
            selector=copy.deepcopy(deployment.selector),
            template_labels=copy.deepcopy(labels),
            containers=copy.deepcopy(containers),
            desired_replicas=replicas,
            generation=generation
        )

        rs.validate()

        self.replicasets[rs.name] = rs
        deployment.replica_sets[rs.name] = rs

        return rs

    def reconcile(self, deployment_name: str) -> None:
        """
        Reconciliation compares desired and actual state.

        Missing Pods are created. Excess Pods are removed.
        """
        deployment = self.deployments.get(deployment_name)

        if deployment is None:
            raise NotFoundError("Deployment not found")

        for rs in deployment.replica_sets.values():
            rs.validate()

            owned = [
                pod for pod in rs.pods.values()
                if pod.name in self.pods
            ]

            actual = len(owned)
            desired = rs.desired_replicas

            while actual < desired:
                pod_name = f"{rs.name}-pod-{uuid.uuid4().hex[:8]}"

                pod = Pod(
                    name=pod_name,
                    labels=copy.deepcopy(rs.template_labels),
                    containers=copy.deepcopy(rs.containers),
                    owner_replicaset=rs.name
                )

                self.create_pod(pod)
                rs.pods[pod.name] = pod
                actual += 1

            while actual > desired:
                candidates = sorted(
                    owned,
                    key=lambda p: (p.ready, p.created_at)
                )

                pod = candidates[0]
                self.delete_pod(pod.name)
                actual -= 1

        deployment.observed_generation = deployment.generation

    def scale(self, deployment_name: str, replicas: int) -> None:
        if replicas < 0:
            raise ValidationError("Replicas cannot be negative")

        deployment = self.deployments.get(deployment_name)

        if deployment is None:
            raise NotFoundError("Deployment not found")

        deployment.replicas = replicas

        # Scale the current active ReplicaSet.
        active = max(
            deployment.replica_sets.values(),
            key=lambda rs: rs.generation
        )

        active.desired_replicas = replicas
        deployment.generation += 1
        self.reconcile(deployment_name)

    def update_image(
        self,
        deployment_name: str,
        container_name: str,
        image: str
    ) -> None:
        deployment = self.deployments.get(deployment_name)

        if deployment is None:
            raise NotFoundError("Deployment not found")

        updated = copy.deepcopy(deployment.containers)
        found = False

        for container in updated:
            if container.name == container_name:
                container.image = image
                container.validate()
                found = True

        if not found:
            raise NotFoundError(
                f"Container {container_name} not found"
            )

        deployment.generation += 1

        # Retain the old ReplicaSet for rollback and history.
        for rs in deployment.replica_sets.values():
            rs.desired_replicas = 0

        deployment.containers = updated

        new_rs = self._create_replicaset(
            deployment,
            deployment.template_labels,
            updated,
            deployment.replicas,
            deployment.generation
        )

        new_rs.desired_replicas = deployment.replicas
        self.reconcile(deployment_name)

    def rollback(self, deployment_name: str, generation: int) -> None:
        deployment = self.deployments.get(deployment_name)

        if deployment is None:
            raise NotFoundError("Deployment not found")

        previous = deployment.replica_sets.get(
            f"{deployment_name}-rs-{generation}"
        )

        if previous is None:
            raise NotFoundError("ReplicaSet revision not found")

        for rs in deployment.replica_sets.values():
            rs.desired_replicas = 0

        deployment.generation += 1
        deployment.containers = copy.deepcopy(previous.containers)

        restored = self._create_replicaset(
            deployment,
            previous.template_labels,
            previous.containers,
            deployment.replicas,
            deployment.generation
        )

        restored.desired_replicas = deployment.replicas
        self.reconcile(deployment_name)

    def create_service(self, service: Service) -> None:
        service.validate()

        if service.name in self.services:
            raise ConflictError("Service already exists")

        service.cluster_ip = f"10.96.0.{len(self.services) + 10}"
        self.services[service.name] = service

        logger.info("Service created: %s", service.name)

    def get_service_endpoints(self, service_name: str) -> list[str]:
        service = self.services.get(service_name)

        if service is None:
            raise NotFoundError("Service not found")

        endpoints = service.endpoints(list(self.pods.values()))

        return [
            pod.ip for pod in endpoints
            if pod.ip is not None
        ]

    def deployment_status(self, name: str) -> dict[str, Any]:
        deployment = self.deployments.get(name)

        if deployment is None:
            raise NotFoundError("Deployment not found")

        replicas = [
            pod
            for rs in deployment.replica_sets.values()
            for pod in rs.pods.values()
            if pod.name in self.pods
        ]

        ready = sum(pod.ready for pod in replicas)

        return {
            "deployment": name,
            "namespace": self.namespace,
            "generation": deployment.generation,
            "observed_generation": deployment.observed_generation,
            "desired_replicas": deployment.replicas,
            "actual_replicas": len(replicas),
            "ready_replicas": ready,
            "available": ready == deployment.replicas,
            "replicasets": {
                rs.name: {
                    "desired": rs.desired_replicas,
                    "ready": rs.ready_replicas
                }
                for rs in deployment.replica_sets.values()
            }
        }

    def list_pods(self, selector: dict[str, str] | None = None) -> list[Pod]:
        selector = selector or {}

        return [
            pod for pod in self.pods.values()
            if all(
                pod.labels.get(key) == value
                for key, value in selector.items()
            )
        ]

    def export_state(self, filename: str) -> None:
        """Export a read-only operational snapshot."""

        snapshot = {
            "namespace": self.namespace,
            "pods": [
                {
                    "name": pod.name,
                    "labels": pod.labels,
                    "phase": pod.phase.value,
                    "ready": pod.ready,
                    "ip": pod.ip,
                    "owner": pod.owner_replicaset
                }
                for pod in self.pods.values()
            ],
            "deployments": {
                name: self.deployment_status(name)
                for name in self.deployments
            },
            "services": {
                name: {
                    "cluster_ip": service.cluster_ip,
                    "endpoints": self.get_service_endpoints(name)
                }
                for name, service in self.services.items()
            }
        }

        with open(filename, "w", encoding="utf-8") as file:
            json.dump(snapshot, file, indent=2)

    def diagnostics(self) -> list[str]:
        problems = []

        for deployment in self.deployments.values():
            status = self.deployment_status(deployment.name)

            if not status["available"]:
                problems.append(
                    f"{deployment.name}: desired "
                    f"{status['desired_replicas']}, ready "
                    f"{status['ready_replicas']}"
                )

        for service in self.services.values():
            if not service.endpoints(list(self.pods.values())):
                problems.append(
                    f"{service.name}: no ready service endpoints"
                )

        return problems


def demonstrate() -> None:
    cluster = KubernetesCluster(namespace="production")

    container = Container(
        name="web",
        image="nginx:1.27",
        port=8080,
        cpu_request="100m",
        memory_request="128Mi",
        cpu_limit="500m",
        memory_limit="512Mi"
    )

    deployment = Deployment(
        name="web-app",
        selector={"app": "web"},
        template_labels={
            "app": "web",
            "tier": "frontend"
        },
        containers=[container],
        replicas=3,
        max_surge=1,
        max_unavailable=0
    )

    cluster.create_deployment(deployment)

    service = Service(
        name="web-service",
        selector={"app": "web"},
        port=80,
        target_port=8080,
        service_type=ServiceType.CLUSTER_IP
    )

    cluster.create_service(service)

    print("\nINITIAL DEPLOYMENT")
    print(json.dumps(cluster.deployment_status("web-app"), indent=2))

    print("\nSERVICE ENDPOINTS")
    print(cluster.get_service_endpoints("web-service"))

    print("\nSCALING TO FOUR REPLICAS")
    cluster.scale("web-app", 4)
    print(json.dumps(cluster.deployment_status("web-app"), indent=2))

    print("\nIMAGE UPDATE")
    cluster.update_image("web-app", "web", "nginx:1.28")
    print(json.dumps(cluster.deployment_status("web-app"), indent=2))

    print("\nROLLBACK TO FIRST REVISION")
    cluster.rollback("web-app", 1)
    print(json.dumps(cluster.deployment_status("web-app"), indent=2))

    print("\nDIAGNOSTICS")
    print(cluster.diagnostics() or "No detected problems")

    # A failed Pod is excluded from Service endpoints.
    current_pod = next(iter(cluster.pods.values()))
    current_pod.fail()

    print("\nAFTER POD FAILURE")
    print("Endpoints:", cluster.get_service_endpoints("web-service"))

    # Reconciliation replaces failed Pods when necessary.
    cluster.reconcile("web-app")

    print("\nAFTER RECONCILIATION")
    print(json.dumps(cluster.deployment_status("web-app"), indent=2))

    cluster.export_state("kubernetes-state.json")
    print("\nState exported to kubernetes-state.json")


if __name__ == "__main__":
    try:
        demonstrate()
    except KubernetesError as error:
        logger.error("Kubernetes operation failed: %s", error)
        raise SystemExit(1)
