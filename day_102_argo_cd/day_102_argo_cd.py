#!/usr/bin/env python3
"""
Argo CD Application Delivery and GitOps Reconciliation Simulator.

Models:
- Argo CD Applications and ApplicationProjects
- Git repositories and desired-state revisions
- Kubernetes live-state resources
- Application synchronization and reconciliation
- Automated sync, pruning, and self-healing
- Application health assessment
- Sync waves and deployment ordering
- Drift detection and failure handling
- Deployment history and JSON reporting

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import argparse
import json
import logging
import hashlib
from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)
logger = logging.getLogger("argocd")


class ArgoError(Exception):
    pass


class ValidationError(ArgoError):
    pass


class SyncError(ArgoError):
    pass


class HealthError(ArgoError):
    pass


class SyncStatus(str, Enum):
    SYNCED = "Synced"
    OUT_OF_SYNC = "OutOfSync"
    UNKNOWN = "Unknown"


class HealthStatus(str, Enum):
    HEALTHY = "Healthy"
    PROGRESSING = "Progressing"
    DEGRADED = "Degraded"
    SUSPENDED = "Suspended"
    MISSING = "Missing"
    UNKNOWN = "Unknown"


class OperationStatus(str, Enum):
    SUCCEEDED = "Succeeded"
    FAILED = "Failed"
    RUNNING = "Running"


@dataclass(frozen=True)
class Resource:
    group: str
    version: str
    kind: str
    namespace: str
    name: str
    specification: dict
    wave: int = 0

    def __post_init__(self):
        if not all([
            self.group,
            self.version,
            self.kind,
            self.name
        ]):
            raise ValidationError("Resource identity fields are required.")

        if not isinstance(self.specification, dict):
            raise ValidationError("Resource specification must be a dictionary.")

        if self.wave < -100 or self.wave > 100:
            raise ValidationError("Sync wave must be between -100 and 100.")

    @property
    def identity(self) -> tuple:
        return (
            self.group,
            self.version,
            self.kind,
            self.namespace,
            self.name
        )

    def fingerprint(self) -> str:
        content = json.dumps(
            self.specification,
            sort_keys=True,
            separators=(",", ":")
        )
        return hashlib.sha256(content.encode()).hexdigest()


@dataclass
class Repository:
    url: str
    revisions: dict[str, list[Resource]] = field(default_factory=dict)
    current_revision: Optional[str] = None

    def add_revision(self, revision: str, resources: list[Resource]):
        if not revision or len(revision) > 100:
            raise ValidationError("Invalid Git revision.")

        identities = [resource.identity for resource in resources]

        if len(identities) != len(set(identities)):
            raise ValidationError("Duplicate resource identities in revision.")

        self.revisions[revision] = list(resources)
        self.current_revision = revision

    def checkout(self, revision: str) -> list[Resource]:
        if revision not in self.revisions:
            raise ArgoError(f"Revision not found: {revision}")

        return list(self.revisions[revision])


@dataclass
class ApplicationProject:
    name: str
    allowed_repositories: set[str]
    allowed_namespaces: set[str]
    allowed_kinds: set[str]

    def validate(self, repository: Repository, resources: list[Resource]):
        if repository.url not in self.allowed_repositories:
            raise ValidationError("Repository is not permitted by project.")

        for resource in resources:
            if resource.namespace not in self.allowed_namespaces:
                raise ValidationError(
                    f"Namespace not permitted: {resource.namespace}"
                )

            if resource.kind not in self.allowed_kinds:
                raise ValidationError(
                    f"Resource kind not permitted: {resource.kind}"
                )


@dataclass
class SyncPolicy:
    automated: bool = False
    prune: bool = False
    self_heal: bool = False
    allow_empty: bool = False
    retry_limit: int = 3

    def __post_init__(self):
        if self.prune and not self.automated:
            raise ValidationError(
                "This simulator requires automated sync for automatic pruning."
            )

        if self.retry_limit < 0 or self.retry_limit > 10:
            raise ValidationError("Retry limit must be between 0 and 10.")


@dataclass
class DeploymentRecord:
    revision: str
    status: str
    timestamp: str
    message: str
    applied_resources: int


@dataclass
class Application:
    name: str
    project: ApplicationProject
    repository: Repository
    target_revision: str
    destination_namespace: str
    policy: SyncPolicy
    desired_resources: dict[tuple, Resource] = field(default_factory=dict)
    live_resources: dict[tuple, Resource] = field(default_factory=dict)
    resource_health: dict[tuple, HealthStatus] = field(default_factory=dict)
    sync_status: SyncStatus = SyncStatus.UNKNOWN
    health_status: HealthStatus = HealthStatus.UNKNOWN
    history: list[DeploymentRecord] = field(default_factory=list)
    operation_status: OperationStatus = OperationStatus.SUCCEEDED
    last_error: Optional[str] = None

    def __post_init__(self):
        if not self.name or len(self.name) > 63:
            raise ValidationError("Invalid application name.")

        if not self.destination_namespace:
            raise ValidationError("Destination namespace is required.")

        self.refresh_desired_state()

    def refresh_desired_state(self):
        resources = self.repository.checkout(self.target_revision)

        for resource in resources:
            if resource.namespace != self.destination_namespace:
                raise ValidationError(
                    f"Resource {resource.name} targets an unexpected namespace."
                )

        self.project.validate(self.repository, resources)

        self.desired_resources = {
            resource.identity: resource
            for resource in resources
        }

        if not resources and not self.policy.allow_empty:
            raise ValidationError("Empty applications are not permitted.")

    def detect_drift(self) -> dict:
        desired_keys = set(self.desired_resources)
        live_keys = set(self.live_resources)

        missing = desired_keys - live_keys
        extra = live_keys - desired_keys

        modified = {
            key
            for key in desired_keys & live_keys
            if self.desired_resources[key].fingerprint()
            != self.live_resources[key].fingerprint()
        }

        return {
            "missing": missing,
            "extra": extra,
            "modified": modified
        }

    def calculate_sync_status(self) -> SyncStatus:
        drift = self.detect_drift()

        if any(drift.values()):
            self.sync_status = SyncStatus.OUT_OF_SYNC
        else:
            self.sync_status = SyncStatus.SYNCED

        return self.sync_status

    def assess_health(self) -> HealthStatus:
        if not self.live_resources:
            self.health_status = HealthStatus.MISSING
            return self.health_status

        states = [
            self.resource_health.get(
                key,
                HealthStatus.UNKNOWN
            )
            for key in self.live_resources
        ]

        if HealthStatus.DEGRADED in states:
            result = HealthStatus.DEGRADED
        elif HealthStatus.MISSING in states:
            result = HealthStatus.MISSING
        elif HealthStatus.PROGRESSING in states:
            result = HealthStatus.PROGRESSING
        elif HealthStatus.SUSPENDED in states:
            result = HealthStatus.SUSPENDED
        elif all(state == HealthStatus.HEALTHY for state in states):
            result = HealthStatus.HEALTHY
        else:
            result = HealthStatus.UNKNOWN

        self.health_status = result
        return result

    def set_resource_health(
        self,
        identity: tuple,
        status: HealthStatus
    ):
        if identity not in self.live_resources:
            raise HealthError("Cannot assess health of a nonexistent resource.")

        self.resource_health[identity] = status
        self.assess_health()

    def sync(
        self,
        prune: Optional[bool] = None,
        dry_run: bool = False
    ) -> DeploymentRecord:

        effective_prune = self.policy.prune if prune is None else prune

        if effective_prune and not self.policy.prune:
            raise SyncError("Pruning is not authorized by the application policy.")

        if not self.desired_resources and not self.policy.allow_empty:
            raise SyncError("Refusing to synchronize an empty application.")

        if self.operation_status == OperationStatus.RUNNING:
            raise SyncError("Another synchronization is already running.")

        self.project.validate(
            self.repository,
            list(self.desired_resources.values())
        )

        self.operation_status = OperationStatus.RUNNING

        try:
            drift = self.detect_drift()

            changes = (
                len(drift["missing"])
                + len(drift["modified"])
                + (len(drift["extra"]) if effective_prune else 0)
            )

            if dry_run:
                self.operation_status = OperationStatus.SUCCEEDED

                return DeploymentRecord(
                    self.target_revision,
                    "DryRun",
                    datetime.now(timezone.utc).isoformat(),
                    f"{changes} resource changes detected.",
                    0
                )

            # Apply resources in ascending sync-wave order.
            ordered = sorted(
                self.desired_resources.values(),
                key=lambda resource: (
                    resource.wave,
                    resource.kind,
                    resource.name
                )
            )

            updated_live = dict(self.live_resources)
            updated_health = dict(self.resource_health)

            for resource in ordered:
                updated_live[resource.identity] = resource

                if resource.identity not in updated_health:
                    updated_health[resource.identity] = (
                        HealthStatus.PROGRESSING
                    )

            if effective_prune:
                desired_keys = set(self.desired_resources)

                for identity in set(updated_live) - desired_keys:
                    del updated_live[identity]
                    updated_health.pop(identity, None)

            # Replace state only after all validation and processing succeeds.
            self.live_resources = updated_live
            self.resource_health = updated_health

            self.calculate_sync_status()
            self.assess_health()

            record = DeploymentRecord(
                self.target_revision,
                "Succeeded",
                datetime.now(timezone.utc).isoformat(),
                f"Applied {len(ordered)} desired resources.",
                len(ordered)
            )

            self.history.append(record)
            self.operation_status = OperationStatus.SUCCEEDED
            self.last_error = None

            return record

        except Exception as exc:
            self.operation_status = OperationStatus.FAILED
            self.last_error = str(exc)
            logger.exception("Synchronization failed.")
            raise

    def reconcile(self) -> Optional[DeploymentRecord]:
        self.calculate_sync_status()

        if not self.policy.automated:
            return None

        if self.sync_status != SyncStatus.OUT_OF_SYNC:
            return None

        return self.sync()

    def synchronize_revision(self, revision: str):
        # Validate the new revision before changing application state.
        resources = self.repository.checkout(revision)
        self.project.validate(self.repository, resources)

        if not resources and not self.policy.allow_empty:
            raise ValidationError("Empty revision is not permitted.")

        for resource in resources:
            if resource.namespace != self.destination_namespace:
                raise ValidationError("Revision contains an invalid namespace.")

        old_revision = self.target_revision
        old_desired = self.desired_resources

        try:
            self.target_revision = revision
            self.refresh_desired_state()
        except Exception:
            self.target_revision = old_revision
            self.desired_resources = old_desired
            raise

        self.calculate_sync_status()

        if self.policy.automated:
            return self.reconcile()

        return None

    def close(self):
        self.operation_status = OperationStatus.SUCCEEDED

    def reopen(self):
        self.operation_status = OperationStatus.SUCCEEDED

    def report(self) -> dict:
        drift = self.detect_drift()

        return {
            "application": self.name,
            "project": self.project.name,
            "repository": self.repository.url,
            "target_revision": self.target_revision,
            "destination": self.destination_namespace,
            "sync_status": self.calculate_sync_status().value,
            "health_status": self.assess_health().value,
            "desired_resources": len(self.desired_resources),
            "live_resources": len(self.live_resources),
            "drift": {
                key: len(value)
                for key, value in drift.items()
            },
            "operation_status": self.operation_status.value,
            "last_error": self.last_error,
            "deployment_history": [
                asdict(record)
                for record in self.history
            ]
        }


def build_demo() -> Application:
    repository = Repository(
        url="https://github.com/example/platform-manifests.git"
    )

    deployment = Resource(
        group="apps",
        version="v1",
        kind="Deployment",
        namespace="production",
        name="payment-api",
        specification={
            "replicas": 3,
            "image": "registry.example.com/payment:v1.2.0"
        },
        wave=0
    )

    service = Resource(
        group="",
        version="v1",
        kind="Service",
        namespace="production",
        name="payment-api",
        specification={
            "port": 8080,
            "targetPort": 8080
        },
        wave=1
    )

    config = Resource(
        group="",
        version="v1",
        kind="ConfigMap",
        namespace="production",
        name="payment-config",
        specification={
            "environment": "production",
            "log_level": "INFO"
        },
        wave=-1
    )

    repository.add_revision(
        "a1b2c3d",
        [config, deployment, service]
    )

    project = ApplicationProject(
        name="production-platform",
        allowed_repositories={repository.url},
        allowed_namespaces={"production"},
        allowed_kinds={
            "Deployment",
            "Service",
            "ConfigMap"
        }
    )

    application = Application(
        name="payment-production",
        project=project,
        repository=repository,
        target_revision="a1b2c3d",
        destination_namespace="production",
        policy=SyncPolicy(
            automated=True,
            prune=True,
            self_heal=True,
            allow_empty=False
        )
    )

    return application


def run_tests():
    app = build_demo()

    assert app.calculate_sync_status() == SyncStatus.OUT_OF_SYNC

    app.sync()

    assert app.calculate_sync_status() == SyncStatus.SYNCED

    for identity in app.live_resources:
        app.set_resource_health(identity, HealthStatus.HEALTHY)

    assert app.assess_health() == HealthStatus.HEALTHY

    # Simulate manual cluster drift.
    deployment_key = next(
        key for key in app.live_resources
        if key[2] == "Deployment"
    )

    original = app.live_resources[deployment_key]

    app.live_resources[deployment_key] = Resource(
        group=original.group,
        version=original.version,
        kind=original.kind,
        namespace=original.namespace,
        name=original.name,
        specification={"replicas": 1},
        wave=original.wave
    )

    assert app.calculate_sync_status() == SyncStatus.OUT_OF_SYNC

    # Self-healing reconciliation restores Git-defined configuration.
    app.reconcile()

    assert app.calculate_sync_status() == SyncStatus.SYNCED

    print("All Argo CD simulation tests passed.")


def main():
    parser = argparse.ArgumentParser(
        description="Argo CD GitOps deployment simulator"
    )

    parser.add_argument(
        "--output",
        type=Path,
        default=Path("argocd_report.json")
    )

    parser.add_argument(
        "--test",
        action="store_true"
    )

    args = parser.parse_args()

    if args.test:
        run_tests()
        return

    application = build_demo()

    logger.info("Initial application state: %s",
                application.calculate_sync_status().value)

    application.reconcile()

    for identity in application.live_resources:
        application.set_resource_health(
            identity,
            HealthStatus.HEALTHY
        )

    report = application.report()

    args.output.write_text(
        json.dumps(report, indent=2),
        encoding="utf-8"
    )

    print(json.dumps(report, indent=2))
    logger.info("Report saved to %s", args.output.resolve())


if __name__ == "__main__":
    try:
        main()
    except (ArgoError, OSError, ValueError) as error:
        logger.error("Execution failed: %s", error)
        raise SystemExit(1)
