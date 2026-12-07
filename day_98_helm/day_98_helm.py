#!/usr/bin/env python3
"""
Helm Chart Engineering and Release Management
Python 3.10+

Demonstrates:
- Helm chart structure and metadata validation
- Chart.yaml and values.yaml management
- Template generation
- Values overrides and environment configuration
- Helm lint and template rendering
- Chart packaging
- Release lifecycle management
- Install, upgrade, rollback and history
- Subprocess security and failure handling

Requires Helm CLI for actual rendering and cluster operations.
The script creates and validates a complete sample Helm chart.
"""

from __future__ import annotations

import argparse
import json
import logging
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("helm-engineering")


class HelmError(Exception):
    """Base exception for Helm operations."""


class ValidationError(HelmError):
    """Invalid chart metadata or configuration."""


class CommandError(HelmError):
    """Helm command execution failure."""


class ReleaseState(Enum):
    PENDING = "pending"
    DEPLOYED = "deployed"
    FAILED = "failed"
    SUPERSEDED = "superseded"
    UNINSTALLED = "uninstalled"


@dataclass(frozen=True)
class ChartMetadata:
    name: str
    version: str
    app_version: str
    description: str
    api_version: str = "v2"
    chart_type: str = "application"

    def validate(self) -> None:
        if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", self.name):
            raise ValidationError("Invalid chart name")

        semver = r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"

        if not re.fullmatch(semver, self.version):
            raise ValidationError("Chart version must follow SemVer")

        if not self.app_version.strip():
            raise ValidationError("Application version cannot be empty")

        if self.api_version != "v2":
            raise ValidationError("This implementation requires Helm API v2")

        if self.chart_type not in {"application", "library"}:
            raise ValidationError("Unsupported chart type")


@dataclass
class Release:
    name: str
    namespace: str
    revision: int
    chart_version: str
    values: dict[str, Any]
    state: ReleaseState
    description: str = ""


@dataclass
class HelmConfiguration:
    image_repository: str = "nginx"
    image_tag: str = "1.27"
    replica_count: int = 2
    service_type: str = "ClusterIP"
    service_port: int = 80
    container_port: int = 8080
    environment: str = "development"
    resources: dict[str, Any] = field(
        default_factory=lambda: {
            "requests": {"cpu": "100m", "memory": "128Mi"},
            "limits": {"cpu": "500m", "memory": "256Mi"},
        }
    )

    def validate(self) -> None:
        if not re.fullmatch(
            r"[a-zA-Z0-9][a-zA-Z0-9._/-]*",
            self.image_repository,
        ):
            raise ValidationError("Invalid image repository")

        if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*", self.image_tag):
            raise ValidationError("Invalid image tag")

        if not 1 <= self.replica_count <= 100:
            raise ValidationError("Replicas must be between 1 and 100")

        if self.service_type not in {
            "ClusterIP",
            "NodePort",
            "LoadBalancer",
        }:
            raise ValidationError("Unsupported service type")

        if not 1 <= self.service_port <= 65535:
            raise ValidationError("Invalid service port")

        if not 1 <= self.container_port <= 65535:
            raise ValidationError("Invalid container port")

        if self.environment not in {
            "development",
            "staging",
            "production",
        }:
            raise ValidationError("Invalid environment")


class HelmCLI:
    """Secure wrapper around the Helm executable."""

    def __init__(self, executable: str = "helm") -> None:
        self.executable = shutil.which(executable)

    def require_helm(self) -> None:
        if not self.executable:
            raise CommandError(
                "Helm CLI was not found. Install Helm and add it to PATH."
            )

    def run(
        self,
        arguments: list[str],
        cwd: Path | None = None,
        check: bool = True,
    ) -> subprocess.CompletedProcess[str]:
        self.require_helm()

        if any("\x00" in argument for argument in arguments):
            raise ValidationError("Null bytes are not allowed in arguments")

        command = [self.executable, *arguments]

        logger.info("Executing Helm operation: %s", arguments[0])

        try:
            result = subprocess.run(
                command,
                cwd=cwd,
                capture_output=True,
                text=True,
                timeout=180,
                check=False,
                shell=False,
            )
        except subprocess.TimeoutExpired as exc:
            raise CommandError("Helm command timed out") from exc
        except OSError as exc:
            raise CommandError(f"Helm execution failed: {exc}") from exc

        if check and result.returncode != 0:
            raise CommandError(
                f"Helm command failed:\n{result.stderr.strip()}"
            )

        return result

    def version(self) -> str:
        result = self.run(["version", "--short"])
        return result.stdout.strip()


class ChartBuilder:
    """Creates a real Helm v3 chart using Helm chart conventions."""

    def __init__(
        self,
        metadata: ChartMetadata,
        configuration: HelmConfiguration,
    ) -> None:
        metadata.validate()
        configuration.validate()

        self.metadata = metadata
        self.configuration = configuration

    def create(self, root: Path) -> Path:
        chart = root / self.metadata.name

        directories = [
            chart / "templates",
            chart / "templates" / "tests",
        ]

        for directory in directories:
            directory.mkdir(parents=True, exist_ok=True)

        self._write(chart / "Chart.yaml", self.chart_yaml())
        self._write(chart / "values.yaml", self.values_yaml())
        self._write(chart / ".helmignore", self.helmignore())
        self._write(
            chart / "templates" / "_helpers.tpl",
            self.helpers_template(),
        )
        self._write(
            chart / "templates" / "deployment.yaml",
            self.deployment_template(),
        )
        self._write(
            chart / "templates" / "service.yaml",
            self.service_template(),
        )
        self._write(
            chart / "templates" / "NOTES.txt",
            self.notes_template(),
        )
        self._write(
            chart / "templates" / "tests" / "test-connection.yaml",
            self.test_template(),
        )

        return chart

    @staticmethod
    def _write(path: Path, content: str) -> None:
        path.write_text(content, encoding="utf-8")

    def chart_yaml(self) -> str:
        return (
            "apiVersion: v2\n"
            f"name: {self.metadata.name}\n"
            f"description: {self.metadata.description!r}\n"
            f"type: {self.metadata.chart_type}\n"
            f"version: {self.metadata.version}\n"
            f"appVersion: {self.metadata.app_version!r}\n"
            "keywords:\n"
            "  - kubernetes\n"
            "  - deployment\n"
            "  - application\n"
        )

    def values_yaml(self) -> str:
        c = self.configuration

        return f"""replicaCount: {c.replica_count}

image:
  repository: {c.image_repository}
  tag: "{c.image_tag}"
  pullPolicy: IfNotPresent

service:
  type: {c.service_type}
  port: {c.service_port}
  targetPort: {c.container_port}

environment: {c.environment}

resources:
  requests:
    cpu: {c.resources["requests"]["cpu"]}
    memory: {c.resources["requests"]["memory"]}
  limits:
    cpu: {c.resources["limits"]["cpu"]}
    memory: {c.resources["limits"]["memory"]}

nameOverride: ""
fullnameOverride: ""

podAnnotations: {{}}

podSecurityContext:
  runAsNonRoot: true
  runAsUser: 101
  seccompProfile:
    type: RuntimeDefault

securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop:
      - ALL

serviceAccount:
  create: true
  automount: false

livenessProbe:
  httpGet:
    path: /
    port: http

readinessProbe:
  httpGet:
    path: /
    port: http
"""

    @staticmethod
    def helmignore() -> str:
        return """*.swp
*.bak
*.tmp
.DS_Store
.git/
.gitignore
*.tgz
"""

    @staticmethod
    def helpers_template() -> str:
        return """{{- define "demo-chart.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "demo-chart.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name (include "demo-chart.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "demo-chart.labels" -}}
app.kubernetes.io/name: {{ include "demo-chart.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end }}

{{- define "demo-chart.selectorLabels" -}}
app.kubernetes.io/name: {{ include "demo-chart.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
"""

    @staticmethod
    def deployment_template() -> str:
        return """apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "demo-chart.fullname" . }}
  labels:
    {{- include "demo-chart.labels" . | nindent 4 }}
spec:
  replicas: {{ .Values.replicaCount }}
  selector:
    matchLabels:
      {{- include "demo-chart.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "demo-chart.selectorLabels" . | nindent 8 }}
      annotations:
        checksum/config: {{ .Values.environment | sha256sum }}
    spec:
      serviceAccountName: {{ include "demo-chart.fullname" . }}
      automountServiceAccountToken: {{ .Values.serviceAccount.automount }}
      securityContext:
        {{- toYaml .Values.podSecurityContext | nindent 8 }}
      containers:
        - name: application
          image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          ports:
            - name: http
              containerPort: {{ .Values.service.targetPort }}
              protocol: TCP
          env:
            - name: APP_ENVIRONMENT
              value: {{ .Values.environment | quote }}
          securityContext:
            {{- toYaml .Values.securityContext | nindent 12 }}
          resources:
            {{- toYaml .Values.resources | nindent 12 }}
          livenessProbe:
            {{- toYaml .Values.livenessProbe | nindent 12 }}
          readinessProbe:
            {{- toYaml .Values.readinessProbe | nindent 12 }}
          volumeMounts:
            - name: temporary
              mountPath: /tmp
      volumes:
        - name: temporary
          emptyDir: {}
"""

    @staticmethod
    def service_template() -> str:
        return """apiVersion: v1
kind: Service
metadata:
  name: {{ include "demo-chart.fullname" . }}
  labels:
    {{- include "demo-chart.labels" . | nindent 4 }}
spec:
  type: {{ .Values.service.type }}
  ports:
    - port: {{ .Values.service.port }}
      targetPort: http
      protocol: TCP
      name: http
  selector:
    {{- include "demo-chart.selectorLabels" . | nindent 4 }}
"""

    @staticmethod
    def notes_template() -> str:
        return """Deployment: {{ include "demo-chart.fullname" . }}

Namespace: {{ .Release.Namespace }}

Environment: {{ .Values.environment }}

Service port: {{ .Values.service.port }}
"""

    @staticmethod
    def test_template() -> str:
        return """apiVersion: v1
kind: Pod
metadata:
  name: "{{ include "demo-chart.fullname" . }}-test-connection"
  labels:
    {{- include "demo-chart.labels" . | nindent 4 }}
  annotations:
    "helm.sh/hook": test
spec:
  restartPolicy: Never
  containers:
    - name: wget
      image: busybox:1.36
      command: ["wget"]
      args:
        - "{{ include "demo-chart.fullname" . }}:{{ .Values.service.port }}"
"""


class ChartManager:
    def __init__(self, cli: HelmCLI) -> None:
        self.cli = cli

    def lint(self, chart: Path) -> str:
        result = self.cli.run(["lint", str(chart)])
        return result.stdout

    def render(
        self,
        chart: Path,
        release: str,
        namespace: str,
        values_file: Path | None = None,
    ) -> str:
        arguments = [
            "template",
            release,
            str(chart),
            "--namespace",
            namespace,
        ]

        if values_file:
            if not values_file.is_file():
                raise ValidationError("Values file does not exist")

            arguments.extend(["-f", str(values_file)])

        return self.cli.run(arguments).stdout

    def package(self, chart: Path, destination: Path) -> Path:
        destination.mkdir(parents=True, exist_ok=True)

        self.cli.run([
            "package",
            str(chart),
            "--destination",
            str(destination),
        ])

        package = destination / (
            f"{chart.name}-"
            f"{self._chart_version(chart)}.tgz"
        )

        if not package.is_file():
            raise CommandError("Helm package output was not found")

        return package

    @staticmethod
    def _chart_version(chart: Path) -> str:
        content = (chart / "Chart.yaml").read_text(encoding="utf-8")
        match = re.search(r"(?m)^version:\s*(\S+)", content)

        if not match:
            raise ValidationError("Chart version is missing")

        return match.group(1)


class ReleaseManager:
    """Tracks release revisions and delegates real operations to Helm."""

    def __init__(self, cli: HelmCLI) -> None:
        self.cli = cli
        self.releases: dict[str, list[Release]] = {}

    @staticmethod
    def _validate_identifier(value: str, field_name: str) -> None:
        if not re.fullmatch(r"[a-z0-9](?:[-a-z0-9]*[a-z0-9])?", value):
            raise ValidationError(f"Invalid {field_name}: {value}")

    def install(
        self,
        name: str,
        chart: Path,
        namespace: str,
    ) -> None:
        self._validate_identifier(name, "release name")
        self._validate_identifier(namespace, "namespace")

        if name in self.releases:
            raise ValidationError("Release already tracked")

        self.cli.run([
            "install",
            name,
            str(chart),
            "--namespace",
            namespace,
            "--create-namespace",
            "--wait",
            "--atomic",
            "--timeout",
            "5m",
        ])

        self.releases[name] = [
            Release(
                name=name,
                namespace=namespace,
                revision=1,
                chart_version=ChartManager._chart_version(chart),
                values={},
                state=ReleaseState.DEPLOYED,
                description="Initial installation",
            )
        ]

    def upgrade(
        self,
        name: str,
        chart: Path,
        namespace: str,
        values_file: Path | None = None,
    ) -> None:
        self._validate_identifier(name, "release name")

        if name not in self.releases:
            raise ValidationError("Release is not tracked")

        arguments = [
            "upgrade",
            name,
            str(chart),
            "--namespace",
            namespace,
            "--wait",
            "--atomic",
            "--timeout",
            "5m",
        ]

        if values_file:
            arguments.extend(["-f", str(values_file)])

        self.cli.run(arguments)

        history = self.releases[name]

        history[-1].state = ReleaseState.SUPERSEDED

        history.append(
            Release(
                name=name,
                namespace=namespace,
                revision=len(history) + 1,
                chart_version=ChartManager._chart_version(chart),
                values={},
                state=ReleaseState.DEPLOYED,
                description="Successful upgrade",
            )
        )

    def rollback(
        self,
        name: str,
        namespace: str,
        revision: int,
    ) -> None:
        self._validate_identifier(name, "release name")

        if name not in self.releases:
            raise ValidationError("Unknown release")

        history = self.releases[name]

        if revision < 1 or revision > len(history):
            raise ValidationError("Invalid rollback revision")

        self.cli.run([
            "rollback",
            name,
            str(revision),
            "--namespace",
            namespace,
            "--wait",
            "--cleanup-on-fail",
            "--timeout",
            "5m",
        ])

        history[-1].state = ReleaseState.SUPERSEDED

        restored = history[revision - 1]

        history.append(
            Release(
                name=name,
                namespace=namespace,
                revision=len(history) + 1,
                chart_version=restored.chart_version,
                values=dict(restored.values),
                state=ReleaseState.DEPLOYED,
                description=f"Rollback to revision {revision}",
            )
        )

    def history(self, name: str) -> list[Release]:
        if name not in self.releases:
            raise ValidationError("Unknown release")

        return list(self.releases[name])

    def show_history(self, name: str, namespace: str) -> str:
        return self.cli.run([
            "history",
            name,
            "--namespace",
            namespace,
            "--output",
            "json",
        ]).stdout


def demonstrate() -> None:
    cli = HelmCLI()

    metadata = ChartMetadata(
        name="enterprise-web",
        version="1.0.0",
        app_version="2.4.0",
        description="Enterprise web application deployment",
    )

    configuration = HelmConfiguration()

    with tempfile.TemporaryDirectory(prefix="helm-learning-") as temp:
        root = Path(temp)

        chart = ChartBuilder(metadata, configuration).create(root)

        manager = ChartManager(cli)

        print("\nHELM VERSION")
        print(cli.version())

        print("\nCHART STRUCTURE")
        for path in sorted(chart.rglob("*")):
            print(path.relative_to(root))

        print("\nCHART LINT")
        print(manager.lint(chart))

        print("\nRENDERED KUBERNETES MANIFESTS")
        manifest = manager.render(
            chart,
            release="enterprise-web",
            namespace="development",
        )
        print(manifest)

        print("\nCHART PACKAGE")
        package = manager.package(chart, root / "packages")
        print(package.name)

        print("\nDEPLOYMENT COMMANDS")
        print("helm install enterprise-web ./enterprise-web")
        print("helm upgrade enterprise-web ./enterprise-web")
        print("helm history enterprise-web")
        print("helm rollback enterprise-web 1")

        # Actual installation requires an accessible Kubernetes cluster.
        if "--deploy" in sys.argv:
            releases = ReleaseManager(cli)

            releases.install(
                "enterprise-web",
                chart,
                "development",
            )

            print(releases.show_history(
                "enterprise-web",
                "development",
            ))


def run_tests() -> None:
    valid = ChartMetadata(
        "web-service",
        "1.0.0",
        "2.0.0",
        "Test chart",
    )
    valid.validate()

    configuration = HelmConfiguration()
    configuration.validate()

    invalid = HelmConfiguration(replica_count=0)

    try:
        invalid.validate()
        raise AssertionError("Invalid replicas were accepted")
    except ValidationError:
        pass

    try:
        ChartMetadata(
            "INVALID NAME",
            "1.0.0",
            "2.0.0",
            "Invalid chart",
        ).validate()
        raise AssertionError("Invalid chart name was accepted")
    except ValidationError:
        pass

    assert ReleaseState.DEPLOYED.value == "deployed"

    print("All Python validation tests passed.")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Helm chart and release engineering"
    )
    parser.add_argument(
        "--test",
        action="store_true",
        help="Run validation tests without Helm",
    )
    parser.add_argument(
        "--deploy",
        action="store_true",
        help="Install the generated chart into Kubernetes",
    )

    args = parser.parse_args()

    try:
        if args.test:
            run_tests()
        else:
            demonstrate()

        return 0

    except (HelmError, OSError) as exc:
        logger.error("%s", exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
