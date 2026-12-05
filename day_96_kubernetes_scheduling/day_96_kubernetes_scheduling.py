#!/usr/bin/env python3
"""
Kubernetes Scheduling Simulator
Topics: Resource Requests, Resource Limits, Node Affinity,
Taints, Tolerations, Scheduling Decisions, and Resource Allocation.

Compatible with Python 3.10+.
Uses only the Python standard library.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional
import json
import logging


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-scheduler")


class SchedulingError(Exception):
    """Base exception for scheduling failures."""


class ValidationError(SchedulingError):
    """Invalid resource or scheduling configuration."""


class NoSuitableNodeError(SchedulingError):
    """No node satisfies the scheduling constraints."""


class PodStatus(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"


class Operator(Enum):
    IN = "In"
    NOT_IN = "NotIn"
    EXISTS = "Exists"
    DOES_NOT_EXIST = "DoesNotExist"


@dataclass(frozen=True)
class Resources:
    cpu_millicores: int
    memory_mib: int

    def __post_init__(self):
        if self.cpu_millicores < 0 or self.memory_mib < 0:
            raise ValidationError("Resource quantities cannot be negative.")

    def fits(self, other: Resources) -> bool:
        return (
            self.cpu_millicores >= other.cpu_millicores
            and self.memory_mib >= other.memory_mib
        )

    def add(self, other: Resources) -> Resources:
        return Resources(
            self.cpu_millicores + other.cpu_millicores,
            self.memory_mib + other.memory_mib
        )

    def subtract(self, other: Resources) -> Resources:
        if not self.fits(other):
            raise ValidationError("Insufficient resources.")
        return Resources(
            self.cpu_millicores - other.cpu_millicores,
            self.memory_mib - other.memory_mib
        )


@dataclass(frozen=True)
class MatchExpression:
    key: str
    operator: Operator
    values: tuple[str, ...] = ()

    def __post_init__(self):
        if not self.key:
            raise ValidationError("Affinity key cannot be empty.")
        if self.operator in (Operator.IN, Operator.NOT_IN) and not self.values:
            raise ValidationError("In and NotIn require values.")
        if self.operator in (Operator.EXISTS, Operator.DOES_NOT_EXIST) and self.values:
            raise ValidationError("Exists and DoesNotExist do not accept values.")

    def matches(self, labels: dict[str, str]) -> bool:
        exists = self.key in labels
        value = labels.get(self.key)

        if self.operator == Operator.IN:
            return exists and value in self.values

        if self.operator == Operator.NOT_IN:
            return not exists or value not in self.values

        if self.operator == Operator.EXISTS:
            return exists

        if self.operator == Operator.DOES_NOT_EXIST:
            return not exists

        return False


@dataclass(frozen=True)
class AffinityTerm:
    expressions: tuple[MatchExpression, ...]

    def matches(self, labels: dict[str, str]) -> bool:
        return all(expression.matches(labels) for expression in self.expressions)


@dataclass(frozen=True)
class Taint:
    key: str
    value: str
    effect: str

    def __post_init__(self):
        if self.effect not in {"NoSchedule", "PreferNoSchedule", "NoExecute"}:
            raise ValidationError(f"Invalid taint effect: {self.effect}")


@dataclass(frozen=True)
class Toleration:
    key: str
    operator: str = "Equal"
    value: str = ""
    effect: str = ""

    def __post_init__(self):
        if self.operator not in {"Equal", "Exists"}:
            raise ValidationError("Toleration operator must be Equal or Exists.")
        if self.effect not in {"", "NoSchedule", "PreferNoSchedule", "NoExecute"}:
            raise ValidationError("Invalid toleration effect.")
        if self.operator == "Exists" and self.value:
            raise ValidationError("Exists toleration cannot specify a value.")

    def tolerates(self, taint: Taint) -> bool:
        if self.effect and self.effect != taint.effect:
            return False

        if self.key == "":
            if self.operator != "Exists":
                return False
        elif self.key != taint.key:
            return False

        if self.operator == "Exists":
            return True

        return self.value == taint.value


@dataclass
class Pod:
    name: str
    requests: Resources
    limits: Resources
    node_selector: dict[str, str] = field(default_factory=dict)
    required_affinity: tuple[AffinityTerm, ...] = ()
    preferred_affinity: tuple[AffinityTerm, ...] = ()
    tolerations: tuple[Toleration, ...] = ()
    priority: int = 0
    status: PodStatus = PodStatus.PENDING
    assigned_node: Optional[str] = None

    def __post_init__(self):
        if not self.name.strip():
            raise ValidationError("Pod name cannot be empty.")

        if not self.limits.fits(self.requests):
            raise ValidationError("Pod limits must be at least its requests.")

        if self.priority < 0:
            raise ValidationError("Priority cannot be negative.")


@dataclass
class Node:
    name: str
    capacity: Resources
    labels: dict[str, str]
    taints: list[Taint] = field(default_factory=list)
    allocated: Resources = field(default_factory=lambda: Resources(0, 0))
    unschedulable: bool = False
    pods: list[str] = field(default_factory=list)

    @property
    def allocatable_remaining(self) -> Resources:
        return self.capacity.subtract(self.allocated)

    def reserve(self, pod: Pod) -> None:
        if not self.allocatable_remaining.fits(pod.requests):
            raise ValidationError("Node does not have enough resources.")

        self.allocated = self.allocated.add(pod.requests)
        self.pods.append(pod.name)


@dataclass(frozen=True)
class SchedulingDecision:
    pod_name: str
    selected_node: Optional[str]
    rejected_nodes: dict[str, list[str]]
    scores: dict[str, int]


class Scheduler:
    def __init__(self, nodes: list[Node]):
        if not nodes:
            raise ValidationError("At least one node is required.")

        self.nodes = {node.name: node for node in nodes}

        if len(self.nodes) != len(nodes):
            raise ValidationError("Node names must be unique.")

    @staticmethod
    def _matches_affinity(pod: Pod, node: Node) -> bool:
        if not pod.required_affinity:
            return True

        # Required node affinity terms are ORed.
        # Expressions inside each term are ANDed.
        return any(
            term.matches(node.labels)
            for term in pod.required_affinity
        )

    @staticmethod
    def _matches_selector(pod: Pod, node: Node) -> bool:
        return all(
            node.labels.get(key) == value
            for key, value in pod.node_selector.items()
        )

    @staticmethod
    def _tolerates(pod: Pod, taint: Taint) -> bool:
        return any(
            toleration.tolerates(taint)
            for toleration in pod.tolerations
        )

    def evaluate(self, pod: Pod, node: Node) -> list[str]:
        reasons = []

        if node.unschedulable:
            reasons.append("Node is marked unschedulable.")

        if not node.allocatable_remaining.fits(pod.requests):
            reasons.append("Insufficient allocatable CPU or memory.")

        if not self._matches_selector(pod, node):
            reasons.append("Node selector does not match.")

        if not self._matches_affinity(pod, node):
            reasons.append("Required node affinity does not match.")

        for taint in node.taints:
            if taint.effect in {"NoSchedule", "NoExecute"}:
                if not self._tolerates(pod, taint):
                    reasons.append(
                        f"Untolerated taint: {taint.key}={taint.value}:{taint.effect}"
                    )

        return reasons

    @staticmethod
    def score(pod: Pod, node: Node) -> int:
        score = 0

        # Preferred affinity contributes a scheduling preference,
        # not a mandatory placement condition.
        for term in pod.preferred_affinity:
            if term.matches(node.labels):
                score += 10

        remaining = node.allocatable_remaining

        # Reward balanced remaining CPU and memory.
        cpu_ratio = (
            remaining.cpu_millicores / node.capacity.cpu_millicores
            if node.capacity.cpu_millicores else 0
        )
        memory_ratio = (
            remaining.memory_mib / node.capacity.memory_mib
            if node.capacity.memory_mib else 0
        )

        score += int(min(cpu_ratio, memory_ratio) * 100)

        # Prefer nodes without PreferNoSchedule taints.
        score -= sum(
            20 for taint in node.taints
            if taint.effect == "PreferNoSchedule"
            and not Scheduler._tolerates(pod, taint)
        )

        return score

    def schedule(self, pod: Pod) -> SchedulingDecision:
        if pod.status != PodStatus.PENDING:
            raise SchedulingError("Only pending pods can be scheduled.")

        rejected = {}
        scores = {}

        for node in self.nodes.values():
            reasons = self.evaluate(pod, node)

            if reasons:
                rejected[node.name] = reasons
            else:
                scores[node.name] = self.score(pod, node)

        if not scores:
            raise NoSuitableNodeError(
                f"No suitable node found for pod {pod.name}: "
                f"{json.dumps(rejected)}"
            )

        # Deterministic tie-breaking by node name.
        selected = max(
            scores,
            key=lambda name: (scores[name], name)
        )

        node = self.nodes[selected]

        # Reservation occurs only after all filters and scoring complete.
        node.reserve(pod)
        pod.assigned_node = selected
        pod.status = PodStatus.RUNNING

        logger.info("Scheduled pod %s on node %s", pod.name, selected)

        return SchedulingDecision(
            pod.name,
            selected,
            rejected,
            scores
        )

    def simulate(self, pods: list[Pod]) -> list[SchedulingDecision]:
        decisions = []

        # Higher-priority pods are attempted first.
        for pod in sorted(pods, key=lambda item: (-item.priority, item.name)):
            try:
                decisions.append(self.schedule(pod))
            except NoSuitableNodeError as error:
                logger.warning("%s", error)

        return decisions


def build_cluster() -> list[Node]:
    return [
        Node(
            name="worker-general-01",
            capacity=Resources(8000, 16384),
            labels={
                "kubernetes.io/hostname": "worker-general-01",
                "zone": "north",
                "workload": "general",
                "disk": "ssd"
            }
        ),
        Node(
            name="worker-general-02",
            capacity=Resources(4000, 8192),
            labels={
                "kubernetes.io/hostname": "worker-general-02",
                "zone": "south",
                "workload": "general",
                "disk": "ssd"
            }
        ),
        Node(
            name="worker-gpu-01",
            capacity=Resources(16000, 32768),
            labels={
                "kubernetes.io/hostname": "worker-gpu-01",
                "zone": "north",
                "workload": "gpu",
                "disk": "nvme"
            },
            taints=[
                Taint("dedicated", "gpu", "NoSchedule")
            ]
        ),
        Node(
            name="worker-maintenance-01",
            capacity=Resources(4000, 8192),
            labels={"workload": "general"},
            unschedulable=True
        )
    ]


def main() -> None:
    scheduler = Scheduler(build_cluster())

    pods = [
        Pod(
            name="web-api",
            requests=Resources(1000, 1024),
            limits=Resources(2000, 2048),
            node_selector={"workload": "general"},
            priority=10
        ),
        Pod(
            name="analytics-worker",
            requests=Resources(2000, 4096),
            limits=Resources(4000, 8192),
            required_affinity=(
                AffinityTerm((
                    MatchExpression(
                        "zone",
                        Operator.IN,
                        ("north",)
                    ),
                )),
            ),
            priority=20
        ),
        Pod(
            name="gpu-training",
            requests=Resources(6000, 12288),
            limits=Resources(8000, 16384),
            node_selector={"workload": "gpu"},
            tolerations=(
                Toleration(
                    key="dedicated",
                    operator="Equal",
                    value="gpu",
                    effect="NoSchedule"
                ),
            ),
            priority=50
        ),
        Pod(
            name="gpu-without-toleration",
            requests=Resources(1000, 1024),
            limits=Resources(2000, 2048),
            node_selector={"workload": "gpu"}
        ),
        Pod(
            name="oversized-pod",
            requests=Resources(32000, 64000),
            limits=Resources(32000, 64000)
        )
    ]

    print("\nKUBERNETES SCHEDULING SIMULATION")
    print("=" * 60)

    decisions = scheduler.simulate(pods)

    for decision in decisions:
        print(f"\nPod: {decision.pod_name}")
        print(f"Selected node: {decision.selected_node}")
        print(f"Scores: {decision.scores}")

        if decision.rejected_nodes:
            print("Rejected nodes:")
            for node, reasons in decision.rejected_nodes.items():
                print(f"  {node}: {'; '.join(reasons)}")

    print("\nFINAL NODE RESOURCE ALLOCATION")
    print("=" * 60)

    for node in scheduler.nodes.values():
        print(f"\nNode: {node.name}")
        print(f"Capacity: {node.capacity}")
        print(f"Allocated: {node.allocated}")
        print(f"Remaining: {node.allocatable_remaining}")
        print(f"Running pods: {node.pods}")

    # Validate important scheduling outcomes.
    assert scheduler.nodes["worker-gpu-01"].pods == ["gpu-training"]
    assert next(p for p in pods if p.name == "gpu-without-toleration").status == PodStatus.PENDING
    assert next(p for p in pods if p.name == "oversized-pod").status == PodStatus.PENDING

    print("\nScheduling assertions passed.")


if __name__ == "__main__":
    main()
