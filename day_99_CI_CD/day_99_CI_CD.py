#!/usr/bin/env python3
"""
Kubernetes CI/CD Pipeline Simulator

Models:
- Source validation and build stages
- Container image creation and registry publishing
- Kubernetes deployment configuration
- Automated testing and security checks
- Rolling deployments and readiness probes
- Deployment history and rollback
- Pipeline state transitions and failure handling

Python 3.10+
Uses only the Python standard library.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
import time
import uuid

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger("kubernetes-cicd")


class PipelineError(Exception):
    """Base exception for pipeline failures."""


class ValidationError(PipelineError):
    """Invalid application or deployment configuration."""


class DeploymentError(PipelineError):
    """Deployment operation failed."""


class PipelineStage(str, Enum):
    PENDING = "PENDING"
    VALIDATING = "VALIDATING"
    BUILDING = "BUILDING"
    TESTING = "TESTING"
    SCANNING = "SCANNING"
    PUBLISHING = "PUBLISHING"
    DEPLOYING = "DEPLOYING"
    VERIFYING = "VERIFYING"
    SUCCEEDED = "SUCCEEDED"
    FAILED = "FAILED"
    ROLLED_BACK = "ROLLED_BACK"


class DeploymentStatus(str, Enum):
    CREATED = "CREATED"
    PROGRESSING = "PROGRESSING"
    READY = "READY"
    FAILED = "FAILED"
    ROLLED_BACK = "ROLLED_BACK"


@dataclass(frozen=True)
class Application:
    name: str
    version: str
    source_revision: str
    source_branch: str
    container_port: int
    replicas: int = 3
    cpu_request: str = "100m"
    memory_request: str = "128Mi"

    def validate(self) -> None:
        if not re.fullmatch(r"[a-z0-9]([-a-z0-9]*[a-z0-9])?", self.name):
            raise ValidationError("Invalid Kubernetes application name.")

        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}", self.version):
            raise ValidationError("Invalid application version.")

        if not re.fullmatch(r"[a-f0-9]{7,40}", self.source_revision):
            raise ValidationError("Invalid source revision.")

        if not self.source_branch:
            raise ValidationError("Source branch cannot be empty.")

        if not 1 <= self.container_port <= 65535:
            raise ValidationError("Container port must be between 1 and 65535.")

        if not 1 <= self.replicas <= 100:
            raise ValidationError("Replica count must be between 1 and 100.")

        if not re.fullmatch(r"\d+m", self.cpu_request):
            raise ValidationError("CPU request must use millicores.")

        if not re.fullmatch(r"\d+Mi", self.memory_request):
            raise ValidationError("Memory request must use Mi units.")


@dataclass(frozen=True)
class PipelineConfig:
    registry: str
    namespace: str
    cluster: str
    environment: str
    required_tests: int = 3
    minimum_healthy_replicas: int = 2
    require_security_scan: bool = True
    allow_latest_tag: bool = False

    def validate(self) -> None:
        if not re.fullmatch(
            r"[a-z0-9]+(?:[.-][a-z0-9]+)*(?::\d+)?",
            self.registry
        ):
            raise ValidationError("Invalid container registry.")

        if not re.fullmatch(r"[a-z0-9](?:[-a-z0-9]*[a-z0-9])?", self.namespace):
            raise ValidationError("Invalid Kubernetes namespace.")

        if not self.cluster:
            raise ValidationError("Cluster must be specified.")

        if self.environment not in {"development", "staging", "production"}:
            raise ValidationError("Unsupported deployment environment.")

        if self.required_tests < 1:
            raise ValidationError("At least one test is required.")


@dataclass
class PipelineRun:
    run_id: str
    application: Application
    stage: PipelineStage = PipelineStage.PENDING
    image: Optional[str] = None
    image_digest: Optional[str] = None
    deployment_id: Optional[str] = None
    error: Optional[str] = None
    started_at: str = field(
        default_factory=lambda: datetime.now(timezone.utc).isoformat()
    )
    completed_at: Optional[str] = None
    events: list[str] = field(default_factory=list)

    def transition(self, stage: PipelineStage) -> None:
        self.stage = stage
        self.events.append(stage.value)
        logger.info("Pipeline %s: %s", self.run_id, stage.value)


@dataclass
class Deployment:
    deployment_id: str
    application: str
    namespace: str
    image: str
    image_digest: str
    replicas: int
    ready_replicas: int
    revision: int
    status: DeploymentStatus
    created_at: str = field(
        default_factory=lambda: datetime.now(timezone.utc).isoformat()
    )


class ContainerRegistry:
    """In-memory registry using immutable image digests."""

    def __init__(self, endpoint: str):
        self.endpoint = endpoint
        self.images: dict[str, str] = {}

    def publish(self, image: str, source_revision: str) -> str:
        digest = "sha256:" + hashlib.sha256(
            f"{image}:{source_revision}".encode()
        ).hexdigest()

        if image in self.images and self.images[image] != digest:
            raise PipelineError("Image tag collision detected.")

        self.images[image] = digest
        return digest

    def contains(self, image: str, digest: str) -> bool:
        return self.images.get(image) == digest


class KubernetesCluster:
    """
    Simplified Kubernetes deployment controller.

    A real deployment uses Kubernetes API resources, ReplicaSets,
    readiness probes, rollout status, and controller reconciliation.
    """

    def __init__(self, name: str):
        self.name = name
        self.deployments: dict[str, Deployment] = {}
        self.history: dict[str, list[Deployment]] = {}

    def deploy(
        self,
        application: Application,
        config: PipelineConfig,
        image: str,
        digest: str,
        simulate_failure: bool = False
    ) -> Deployment:

        key = f"{config.namespace}/{application.name}"

        previous = self.deployments.get(key)
        revision = previous.revision + 1 if previous else 1

        deployment = Deployment(
            deployment_id=str(uuid.uuid4()),
            application=application.name,
            namespace=config.namespace,
            image=image,
            image_digest=digest,
            replicas=application.replicas,
            ready_replicas=0,
            revision=revision,
            status=DeploymentStatus.PROGRESSING
        )

        self.history.setdefault(key, [])

        if previous:
            self.history[key].append(previous)

        self.deployments[key] = deployment

        if simulate_failure:
            deployment.status = DeploymentStatus.FAILED
            raise DeploymentError("Deployment rollout failed.")

        # Simulate successful readiness checks.
        deployment.ready_replicas = application.replicas
        deployment.status = DeploymentStatus.READY

        return deployment

    def rollback(self, namespace: str, application: str) -> Deployment:
        key = f"{namespace}/{application}"

        history = self.history.get(key, [])

        if not history:
            raise DeploymentError("No previous deployment is available.")

        previous = history.pop()
        previous.deployment_id = str(uuid.uuid4())
        previous.revision = self.deployments[key].revision + 1
        previous.status = DeploymentStatus.READY

        self.deployments[key] = previous
        return previous

    def get_deployment(self, namespace: str, application: str) -> Deployment:
        key = f"{namespace}/{application}"

        if key not in self.deployments:
            raise DeploymentError("Deployment does not exist.")

        return self.deployments[key]


class Pipeline:
    """Orchestrates the complete application delivery workflow."""

    def __init__(
        self,
        config: PipelineConfig,
        registry: ContainerRegistry,
        cluster: KubernetesCluster
    ):
        config.validate()
        self.config = config
        self.registry = registry
        self.cluster = cluster
        self.runs: dict[str, PipelineRun] = {}

    def validate_source(self, application: Application) -> None:
        application.validate()

        if (
            self.config.environment == "production"
            and application.source_branch != "main"
        ):
            raise ValidationError(
                "Production deployments must originate from main."
            )

    def build_image(self, application: Application) -> tuple[str, str]:
        image = (
            f"{self.config.registry}/"
            f"{application.name}:{application.version}"
        )

        digest = hashlib.sha256(
            (
                application.name
                + application.version
                + application.source_revision
            ).encode()
        ).hexdigest()

        return image, digest

    def execute_tests(self, test_results: list[bool]) -> None:
        if len(test_results) < self.config.required_tests:
            raise PipelineError("Insufficient automated test coverage.")

        if not all(test_results):
            raise PipelineError("One or more automated tests failed.")

    def security_scan(self, vulnerabilities: list[str]) -> None:
        if self.config.require_security_scan and vulnerabilities:
            raise PipelineError(
                "Security scan rejected deployment: "
                + ", ".join(vulnerabilities)
            )

    def execute(
        self,
        application: Application,
        test_results: Optional[list[bool]] = None,
        vulnerabilities: Optional[list[str]] = None,
        simulate_deployment_failure: bool = False
    ) -> PipelineRun:

        run = PipelineRun(
            run_id=str(uuid.uuid4()),
            application=application
        )

        self.runs[run.run_id] = run

        try:
            run.transition(PipelineStage.VALIDATING)
            self.validate_source(application)

            run.transition(PipelineStage.BUILDING)
            image, local_digest = self.build_image(application)

            run.transition(PipelineStage.TESTING)
            self.execute_tests(test_results or [True, True, True])

            run.transition(PipelineStage.SCANNING)
            self.security_scan(vulnerabilities or [])

            run.transition(PipelineStage.PUBLISHING)

            digest = self.registry.publish(
                image,
                application.source_revision
            )

            if not self.registry.contains(image, digest):
                raise PipelineError("Registry image verification failed.")

            run.image = image
            run.image_digest = digest

            run.transition(PipelineStage.DEPLOYING)

            deployment = self.cluster.deploy(
                application,
                self.config,
                image,
                digest,
                simulate_deployment_failure
            )

            run.deployment_id = deployment.deployment_id

            run.transition(PipelineStage.VERIFYING)

            if (
                deployment.ready_replicas
                < self.config.minimum_healthy_replicas
            ):
                raise DeploymentError("Minimum healthy replicas not reached.")

            if deployment.status != DeploymentStatus.READY:
                raise DeploymentError("Deployment is not ready.")

            run.transition(PipelineStage.SUCCEEDED)

        except Exception as exc:
            run.error = str(exc)
            run.transition(PipelineStage.FAILED)
            logger.exception("Pipeline execution failed.")

        finally:
            run.completed_at = datetime.now(timezone.utc).isoformat()

        return run

    def rollback(self, application: str) -> Deployment:
        return self.cluster.rollback(
            self.config.namespace,
            application
        )


def demonstration() -> None:
    config = PipelineConfig(
        registry="registry.example.com",
        namespace="production",
        cluster="production-cluster",
        environment="production",
        required_tests=3,
        minimum_healthy_replicas=2
    )

    registry = ContainerRegistry(config.registry)
    cluster = KubernetesCluster(config.cluster)

    pipeline = Pipeline(config, registry, cluster)

    application = Application(
        name="payment-api",
        version="2.1.0",
        source_revision="a1b2c3d4e5f6",
        source_branch="main",
        container_port=8080,
        replicas=3
    )

    first_run = pipeline.execute(application)

    print("\nFIRST PIPELINE RUN")
    print(json.dumps(asdict(first_run), indent=2, default=str))

    assert first_run.stage == PipelineStage.SUCCEEDED

    second_application = Application(
        name="payment-api",
        version="2.2.0",
        source_revision="b1c2d3e4f5a6",
        source_branch="main",
        container_port=8080,
        replicas=3
    )

    failed_run = pipeline.execute(
        second_application,
        simulate_deployment_failure=True
    )

    print("\nFAILED DEPLOYMENT")
    print(json.dumps(asdict(failed_run), indent=2, default=str))

    assert failed_run.stage == PipelineStage.FAILED

    restored = pipeline.rollback("payment-api")

    print("\nROLLBACK RESULT")
    print(json.dumps(asdict(restored), indent=2, default=str))

    assert restored.status == DeploymentStatus.READY

    # A failed test must prevent image publication and deployment.
    invalid_run = pipeline.execute(
        application,
        test_results=[True, False, True]
    )

    assert invalid_run.stage == PipelineStage.FAILED
    assert invalid_run.image is None

    print("\nAll demonstration assertions passed.")


if __name__ == "__main__":
    demonstration()
