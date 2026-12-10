#!/usr/bin/env python3
"""
GitOps: Declarative Deployment and Git as the Source of Truth.

A self-contained GitOps reconciliation simulator.

Features:
- Git repository and immutable deployment revisions
- Declarative application manifests
- Cluster resource state
- Continuous reconciliation
- Drift detection and correction
- Automated health checks
- Pruning of unmanaged resources
- Deployment history and rollback
- Retry handling and validation
- Idempotent reconciliation
- Audit logging

Python 3.10+
No external dependencies.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import logging
import sys
import time

from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)

logger = logging.getLogger("gitops")


class GitOpsError(Exception):
    """Base exception for GitOps operations."""


class ValidationError(GitOpsError):
    """Raised when a manifest is invalid."""


class ReconciliationError(GitOpsError):
    """Raised when reconciliation cannot complete."""


class DeploymentStatus(str, Enum):
    PENDING = "pending"
    APPLYING = "applying"
    HEALTHY = "healthy"
    DEGRADED = "degraded"
    FAILED = "failed"
    ROLLED_BACK = "rolled_back"


class ChangeType(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    UNCHANGED = "unchanged"


@dataclass(frozen=True)
class GitRevision:
    commit_id: str
    branch: str
    timestamp: str
    message: str
    manifest_hash: str


@dataclass
class Resource:
    kind: str
    name: str
    namespace: str
    spec: dict[str, Any]
    labels: dict[str, str] = field(default_factory=dict)

    @property
    def identity(self) -> str:
        return f"{self.namespace}/{self.kind}/{self.name}"

    def fingerprint(self) -> str:
        serialized = json.dumps(
            {
                "kind": self.kind,
                "name": self.name,
                "namespace": self.namespace,
                "spec": self.spec,
                "labels": self.labels,
            },
            sort_keys=True,
        )
        return hashlib.sha256(serialized.encode()).hexdigest()


@dataclass
class DeploymentRecord:
    revision: GitRevision
    status: DeploymentStatus
    changes: list[tuple[str, ChangeType]]
    timestamp: str
    error: str | None = None


@dataclass
class Application:
    name: str
    repository: str
    branch: str
    path: str
    namespace: str
    auto_sync: bool = True
    prune: bool = True
    self_heal: bool = True
    health_required: bool = True


class ManifestValidator:
    """Validates application resource definitions."""

    ALLOWED_KINDS = {
        "Deployment",
        "Service",
        "ConfigMap",
        "Secret",
        "Ingress",
    }

    def validate(self, resources: list[Resource]) -> None:
        if not resources:
            raise ValidationError("Manifest contains no resources.")

        identities: set[str] = set()

        for resource in resources:
            if resource.kind not in self.ALLOWED_KINDS:
                raise ValidationError(
                    f"Unsupported resource kind: {resource.kind}"
                )

            if not resource.name or not resource.name.strip():
                raise ValidationError("Resource name cannot be empty.")

            if not resource.namespace:
                raise ValidationError("Namespace is required.")

            if resource.identity in identities:
                raise ValidationError(
                    f"Duplicate resource: {resource.identity}"
                )

            identities.add(resource.identity)

            if not isinstance(resource.spec, dict):
                raise ValidationError("Resource spec must be an object.")

            if resource.kind == "Deployment":
                replicas = resource.spec.get("replicas", 1)

                if (
                    not isinstance(replicas, int)
                    or isinstance(replicas, bool)
                    or replicas < 0
                    or replicas > 10000
                ):
                    raise ValidationError(
                        f"Invalid replica count for {resource.name}"
                    )

                image = resource.spec.get("image")

                if not isinstance(image, str) or not image.strip():
                    raise ValidationError(
                        f"Deployment {resource.name} requires an image."
                    )

                if image.endswith(":latest"):
                    raise ValidationError(
                        "Production deployments must use immutable image tags."
                    )

            if resource.kind == "Secret":
                if resource.spec.get("data") is not None:
                    raise ValidationError(
                        "Secret values must not be stored in Git manifests. "
                        "Use an external secret manager or encrypted secrets."
                    )


class GitRepository:
    """Stores versioned declarative deployment configurations."""

    def __init__(self, repository_url: str):
        self.repository_url = repository_url
        self.branches: dict[str, list[tuple[GitRevision, list[Resource]]]] = {}

    def commit(
        self,
        branch: str,
        message: str,
        resources: list[Resource],
    ) -> GitRevision:
        if not branch.strip():
            raise ValidationError("Branch is required.")

        ManifestValidator().validate(resources)

        serialized = json.dumps(
            [
                {
                    "kind": r.kind,
                    "name": r.name,
                    "namespace": r.namespace,
                    "spec": r.spec,
                    "labels": r.labels,
                }
                for r in sorted(resources, key=lambda x: x.identity)
            ],
            sort_keys=True,
        )

        manifest_hash = hashlib.sha256(
            serialized.encode()
        ).hexdigest()

        timestamp = datetime.now(timezone.utc).isoformat()

        commit_id = hashlib.sha256(
            f"{branch}:{message}:{timestamp}:{manifest_hash}".encode()
        ).hexdigest()[:12]

        revision = GitRevision(
            commit_id=commit_id,
            branch=branch,
            timestamp=timestamp,
            message=message,
            manifest_hash=manifest_hash,
        )

        self.branches.setdefault(branch, []).append(
            (revision, copy.deepcopy(resources))
        )

        logger.info(
            "Git commit created: %s on %s",
            commit_id,
            branch,
        )

        return revision

    def get_revision(
        self,
        branch: str,
        commit_id: str | None = None,
    ) -> tuple[GitRevision, list[Resource]]:
        history = self.branches.get(branch)

        if not history:
            raise GitOpsError(f"Branch not found: {branch}")

        if commit_id is None:
            revision, resources = history[-1]
            return revision, copy.deepcopy(resources)

        for revision, resources in history:
            if revision.commit_id == commit_id:
                return revision, copy.deepcopy(resources)

        raise GitOpsError(f"Revision not found: {commit_id}")

    def history(self, branch: str) -> list[GitRevision]:
        return [
            revision
            for revision, _ in self.branches.get(branch, [])
        ]


class Cluster:
    """Represents the actual state of a Kubernetes-like cluster."""

    def __init__(self):
        self.resources: dict[str, Resource] = {}
        self.owners: dict[str, str] = {}
        self.audit_log: list[dict[str, Any]] = {}

    def apply(self, application: str, resource: Resource) -> ChangeType:
        identity = resource.identity
        existing = self.resources.get(identity)

        if existing is None:
            change = ChangeType.CREATE
        elif existing.fingerprint() != resource.fingerprint():
            change = ChangeType.UPDATE
        else:
            change = ChangeType.UNCHANGED

        self.resources[identity] = copy.deepcopy(resource)
        self.owners[identity] = application

        return change

    def delete(self, identity: str) -> bool:
        if identity not in self.resources:
            return False

        del self.resources[identity]
        self.owners.pop(identity, None)
        return True

    def get(self, identity: str) -> Resource | None:
        resource = self.resources.get(identity)
        return copy.deepcopy(resource) if resource else None

    def simulate_manual_change(
        self,
        identity: str,
        field_name: str,
        value: Any,
    ) -> None:
        """Simulates configuration drift outside Git."""

        resource = self.resources.get(identity)

        if resource is None:
            raise GitOpsError(f"Resource does not exist: {identity}")

        resource.spec[field_name] = value

        logger.warning("Manual cluster drift introduced: %s", identity)

    def snapshot(self) -> dict[str, Resource]:
        return copy.deepcopy(self.resources)


class HealthChecker:
    """Evaluates whether deployed resources satisfy health conditions."""

    def evaluate(self, resources: list[Resource]) -> tuple[bool, list[str]]:
        failures: list[str] = []

        for resource in resources:
            if resource.kind != "Deployment":
                continue

            desired = resource.spec.get("replicas", 1)
            available = resource.spec.get("availableReplicas", desired)

            if available < desired:
                failures.append(
                    f"{resource.name}: "
                    f"{available}/{desired} replicas available"
                )

        return not failures, failures


class GitOpsController:
    """Continuously reconciles cluster state against Git."""

    def __init__(
        self,
        repository: GitRepository,
        cluster: Cluster,
    ):
        self.repository = repository
        self.cluster = cluster
        self.validator = ManifestValidator()
        self.health_checker = HealthChecker()
        self.history: list[DeploymentRecord] = {}

    def reconcile(
        self,
        application: Application,
        commit_id: str | None = None,
    ) -> DeploymentRecord:
        revision, desired_resources = self.repository.get_revision(
            application.branch,
            commit_id,
        )

        self.validator.validate(desired_resources)

        previous_snapshot = self.cluster.snapshot()

        changes: list[tuple[str, ChangeType]] = []

        logger.info(
            "Reconciling %s against Git revision %s",
            application.name,
            revision.commit_id,
        )

        try:
            desired_map = {
                resource.identity: resource
                for resource in desired_resources
            }

            self._validate_namespace(application, desired_resources)

            for resource in desired_resources:
                change = self.cluster.apply(
                    application.name,
                    resource,
                )

                changes.append((resource.identity, change))

            if application.prune:
                for identity, owner in list(self.cluster.owners.items()):
                    if owner != application.name:
                        continue

                    if identity not in desired_map:
                        self.cluster.delete(identity)
                        changes.append(
                            (identity, ChangeType.DELETE)
                        )

            healthy, failures = self.health_checker.evaluate(
                desired_resources
            )

            if application.health_required and not healthy:
                raise ReconciliationError(
                    "; ".join(failures)
                )

            status = DeploymentStatus.HEALTHY

        except Exception as exc:
            # Restore the previous cluster snapshot on failure.
            self.cluster.resources = previous_snapshot
            self.cluster.owners = {
                identity: owner
                for identity, owner in self.cluster.owners.items()
                if identity in previous_snapshot
            }

            status = DeploymentStatus.FAILED

            record = DeploymentRecord(
                revision=revision,
                status=status,
                changes=changes,
                timestamp=datetime.now(timezone.utc).isoformat(),
                error=str(exc),
            )

            self.history.append(record)

            logger.exception("Reconciliation failed.")

            raise ReconciliationError(
                f"Deployment failed: {exc}"
            ) from exc

        record = DeploymentRecord(
            revision=revision,
            status=status,
            changes=changes,
            timestamp=datetime.now(timezone.utc).isoformat(),
        )

        self.history.append(record)

        logger.info(
            "Reconciliation completed: %s",
            status.value,
        )

        return record

    @staticmethod
    def _validate_namespace(
        application: Application,
        resources: list[Resource],
    ) -> None:
        for resource in resources:
            if resource.namespace != application.namespace:
                raise ValidationError(
                    f"Resource {resource.name} targets an unauthorized "
                    f"namespace: {resource.namespace}"
                )

    def detect_drift(self, application: Application) -> list[str]:
        _, desired_resources = self.repository.get_revision(
            application.branch
        )

        drift: list[str] = []

        for desired in desired_resources:
            actual = self.cluster.get(desired.identity)

            if actual is None:
                drift.append(
                    f"MISSING: {desired.identity}"
                )
            elif actual.fingerprint() != desired.fingerprint():
                drift.append(
                    f"MODIFIED: {desired.identity}"
                )

        return drift

    def self_heal(self, application: Application) -> DeploymentRecord | None:
        if not application.self_heal:
            logger.info("Self-healing disabled for %s", application.name)
            return None

        drift = self.detect_drift(application)

        if not drift:
            logger.info("No drift detected.")
            return None

        logger.warning("Drift detected: %s", drift)

        return self.reconcile(application)

    def rollback(
        self,
        application: Application,
        previous_commit: str,
    ) -> DeploymentRecord:
        logger.warning(
            "Rolling back %s to revision %s",
            application.name,
            previous_commit,
        )

        return self.reconcile(
            application,
            commit_id=previous_commit,
        )


def create_demo_resources(replicas: int = 3) -> list[Resource]:
    return [
        Resource(
            kind="Deployment",
            name="payment-api",
            namespace="production",
            spec={
                "replicas": replicas,
                "image": "registry.example.com/payment-api:v1.2.0",
                "availableReplicas": replicas,
                "port": 8080,
            },
            labels={"app": "payment-api"},
        ),
        Resource(
            kind="Service",
            name="payment-service",
            namespace="production",
            spec={
                "port": 80,
                "targetPort": 8080,
                "type": "ClusterIP",
            },
            labels={"app": "payment-api"},
        ),
        Resource(
            kind="ConfigMap",
            name="payment-config",
            namespace="production",
            spec={
                "environment": "production",
                "logLevel": "INFO",
            },
            labels={"app": "payment-api"},
        ),
    ]


def run_demo() -> None:
    repository = GitRepository(
        "https://git.example.com/platform/payment-gitops.git"
    )

    cluster = Cluster()

    application = Application(
        name="payment-api",
        repository=repository.repository_url,
        branch="main",
        path="applications/payment-api",
        namespace="production",
        auto_sync=True,
        prune=True,
        self_heal=True,
    )

    controller = GitOpsController(repository, cluster)

    print("\n1. Commit declarative configuration")

    first_revision = repository.commit(
        "main",
        "Deploy payment API v1.2.0",
        create_demo_resources(3),
    )

    print("\n2. Initial reconciliation")

    result = controller.reconcile(application)

    print("Status:", result.status.value)
    print("Changes:", len(result.changes))

    print("\n3. Verify idempotency")

    result = controller.reconcile(application)

    print(
        "Unchanged resources:",
        sum(
            change == ChangeType.UNCHANGED
            for _, change in result.changes
        ),
    )

    print("\n4. Simulate configuration drift")

    cluster.simulate_manual_change(
        "production/Deployment/payment-api",
        "replicas",
        1,
    )

    print("Detected drift:", controller.detect_drift(application))

    print("\n5. Automatic self-healing")

    controller.self_heal(application)

    print(
        "Actual replicas:",
        cluster.get(
            "production/Deployment/payment-api"
        ).spec["replicas"],
    )

    print("\n6. Deploy updated Git revision")

    second_revision = repository.commit(
        "main",
        "Scale payment API",
        create_demo_resources(5),
    )

    result = controller.reconcile(application)

    print("Revision:", second_revision.commit_id)
    print("Status:", result.status.value)

    print("\n7. Rollback")

    result = controller.rollback(
        application,
        first_revision.commit_id,
    )

    print("Rollback status:", result.status.value)

    print("\n8. Deployment history")

    for record in controller.history:
        print(
            record.revision.commit_id,
            record.revision.message,
            record.status.value,
        )

    print("\n9. Final cluster state")

    for identity, resource in sorted(cluster.resources.items()):
        print(
            identity,
            json.dumps(resource.spec, sort_keys=True),
        )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="GitOps declarative deployment simulator."
    )

    parser.add_argument(
        "--demo",
        action="store_true",
        help="Run the complete GitOps demonstration.",
    )

    args = parser.parse_args()

    try:
        if args.demo:
            run_demo()
        else:
            run_demo()

        return 0

    except (GitOpsError, OSError, ValueError) as exc:
        logger.error("Execution failed: %s", exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
