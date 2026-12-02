#!/usr/bin/env python3
"""
Kubernetes Configuration Management
ConfigMaps, Secrets, environment variables, configuration validation,
deployment simulation, configuration updates, and security controls.

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import tempfile
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


class ConfigurationError(Exception):
    """Raised when configuration is invalid or incomplete."""


class ResourceType(Enum):
    CONFIG_MAP = "ConfigMap"
    SECRET = "Secret"


class PodStatus(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"


@dataclass(frozen=True)
class ConfigMap:
    name: str
    namespace: str
    data: dict[str, str]
    immutable: bool = False

    def __post_init__(self) -> None:
        validate_resource_name(self.name)
        validate_resource_name(self.namespace)
        validate_key_value_pairs(self.data)

    def get(self, key: str) -> str:
        if key not in self.data:
            raise ConfigurationError(
                f"Missing ConfigMap key: {key}"
            )
        return self.data[key]


@dataclass(frozen=True)
class Secret:
    name: str
    namespace: str
    data: dict[str, bytes] = field(repr=False)
    secret_type: str = "Opaque"
    immutable: bool = False

    def __post_init__(self) -> None:
        validate_resource_name(self.name)
        validate_resource_name(self.namespace)
        validate_key_value_pairs(self.data)

    @classmethod
    def from_strings(
        cls,
        name: str,
        namespace: str,
        values: dict[str, str],
    ) -> "Secret":
        encoded = {
            key: value.encode("utf-8")
            for key, value in values.items()
        }
        return cls(name, namespace, encoded)

    def get(self, key: str) -> bytes:
        if key not in self.data:
            raise ConfigurationError(
                f"Missing Secret key: {key}"
            )
        return self.data[key]

    def encoded_data(self) -> dict[str, str]:
        return {
            key: base64.b64encode(value).decode("ascii")
            for key, value in self.data.items()
        }

    def fingerprint(self) -> str:
        """Create a non-reversible configuration change identifier."""
        digest = hashlib.sha256()
        for key, value in sorted(self.data.items()):
            digest.update(key.encode())
            digest.update(b"\0")
            digest.update(value)
            digest.update(b"\0")
        return digest.hexdigest()


def validate_resource_name(name: str) -> None:
    if not re.fullmatch(
        r"[a-z0-9](?:[-a-z0-9]*[a-z0-9])?",
        name,
    ):
        raise ConfigurationError(
            f"Invalid Kubernetes resource name: {name}"
        )


def validate_key_value_pairs(data: dict[str, Any]) -> None:
    if not data:
        raise ConfigurationError(
            "Configuration resource cannot be empty."
        )

    for key, value in data.items():
        if not isinstance(key, str) or not re.fullmatch(
            r"[A-Za-z0-9._-]+", key
        ):
            raise ConfigurationError(
                f"Invalid configuration key: {key}"
            )

        if not isinstance(value, (str, bytes)):
            raise ConfigurationError(
                f"Invalid value type for key: {key}"
            )


@dataclass
class EnvironmentBuilder:
    """
    Combines configuration sources using explicit precedence.

    Precedence:
    1. Explicit container environment variables.
    2. ConfigMap references.
    3. Secret references.
    """

    environment: dict[str, str] = field(default_factory=dict)

    def add_config_map(
        self,
        config_map: ConfigMap,
        mappings: dict[str, str] | None = None,
    ) -> None:
        selected = mappings or {
            key: key for key in config_map.data
        }

        for env_name, source_key in selected.items():
            validate_environment_name(env_name)
            self.environment[env_name] = config_map.get(
                source_key
            )

    def add_secret(
        self,
        secret: Secret,
        mappings: dict[str, str] | None = None,
    ) -> None:
        selected = mappings or {
            key: key for key in secret.data
        }

        for env_name, source_key in selected.items():
            validate_environment_name(env_name)
            self.environment[env_name] = secret.get(
                source_key
            ).decode("utf-8")

    def add_explicit(
        self,
        values: dict[str, str],
    ) -> None:
        for key, value in values.items():
            validate_environment_name(key)
            self.environment[key] = value

    def build(self) -> dict[str, str]:
        return dict(self.environment)


def validate_environment_name(name: str) -> None:
    if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name):
        raise ConfigurationError(
            f"Invalid environment variable: {name}"
        )


@dataclass
class ApplicationConfiguration:
    database_host: str
    database_port: int
    database_name: str
    database_user: str
    database_password: str = field(repr=False)
    log_level: str = "INFO"
    feature_enabled: bool = False

    @classmethod
    def from_environment(
        cls,
        env: dict[str, str],
    ) -> "ApplicationConfiguration":
        required = [
            "DB_HOST",
            "DB_PORT",
            "DB_NAME",
            "DB_USER",
            "DB_PASSWORD",
        ]

        missing = [
            key for key in required
            if not env.get(key)
        ]

        if missing:
            raise ConfigurationError(
                f"Missing required settings: {missing}"
            )

        try:
            port = int(env["DB_PORT"])
        except ValueError as exc:
            raise ConfigurationError(
                "DB_PORT must be an integer."
            ) from exc

        if not 1 <= port <= 65535:
            raise ConfigurationError(
                "DB_PORT must be between 1 and 65535."
            )

        log_level = env.get("LOG_LEVEL", "INFO").upper()

        if log_level not in {
            "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
        }:
            raise ConfigurationError(
                f"Unsupported log level: {log_level}"
            )

        feature_value = env.get(
            "FEATURE_ENABLED", "false"
        ).lower()

        if feature_value not in {"true", "false"}:
            raise ConfigurationError(
                "FEATURE_ENABLED must be true or false."
            )

        return cls(
            database_host=env["DB_HOST"],
            database_port=port,
            database_name=env["DB_NAME"],
            database_user=env["DB_USER"],
            database_password=env["DB_PASSWORD"],
            log_level=log_level,
            feature_enabled=feature_value == "true",
        )

    def safe_dict(self) -> dict[str, Any]:
        return {
            "database_host": self.database_host,
            "database_port": self.database_port,
            "database_name": self.database_name,
            "database_user": self.database_user,
            "database_password": "***REDACTED***",
            "log_level": self.log_level,
            "feature_enabled": self.feature_enabled,
        }


@dataclass
class Pod:
    name: str
    namespace: str
    status: PodStatus = PodStatus.PENDING
    environment: dict[str, str] = field(
        default_factory=dict,
        repr=False,
    )
    configuration: ApplicationConfiguration | None = None

    def start(self, environment: dict[str, str]) -> None:
        try:
            configuration = (
                ApplicationConfiguration.from_environment(
                    environment
                )
            )
            self.environment = dict(environment)
            self.configuration = configuration
            self.status = PodStatus.RUNNING
        except ConfigurationError:
            self.status = PodStatus.FAILED
            raise

    def restart(self, environment: dict[str, str]) -> None:
        self.status = PodStatus.PENDING
        self.start(environment)


class ConfigurationRegistry:
    """In-memory resource registry with immutable resource protection."""

    def __init__(self) -> None:
        self.config_maps: dict[tuple[str, str], ConfigMap] = {}
        self.secrets: dict[tuple[str, str], Secret] = {}

    def add_config_map(self, resource: ConfigMap) -> None:
        key = (resource.namespace, resource.name)
        previous = self.config_maps.get(key)

        if previous and previous.immutable:
            raise ConfigurationError(
                "Immutable ConfigMap cannot be modified."
            )

        self.config_maps[key] = resource

    def add_secret(self, resource: Secret) -> None:
        key = (resource.namespace, resource.name)
        previous = self.secrets.get(key)

        if previous and previous.immutable:
            raise ConfigurationError(
                "Immutable Secret cannot be modified."
            )

        self.secrets[key] = resource

    def get_config_map(
        self, namespace: str, name: str
    ) -> ConfigMap:
        try:
            return self.config_maps[(namespace, name)]
        except KeyError as exc:
            raise ConfigurationError(
                f"ConfigMap {namespace}/{name} not found."
            ) from exc

    def get_secret(
        self, namespace: str, name: str
    ) -> Secret:
        try:
            return self.secrets[(namespace, name)]
        except KeyError as exc:
            raise ConfigurationError(
                f"Secret {namespace}/{name} not found."
            ) from exc


def demonstrate_file_configuration() -> None:
    """Create a restricted temporary configuration file."""
    content = {
        "application": "inventory-service",
        "environment": "production",
        "replicas": 3,
    }

    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "application.json"
        path.write_text(
            json.dumps(content, indent=2),
            encoding="utf-8",
        )

        loaded = json.loads(path.read_text(encoding="utf-8"))

        assert loaded["replicas"] == 3
        print("File configuration validated.")


def run_demo() -> None:
    registry = ConfigurationRegistry()

    app_config = ConfigMap(
        name="inventory-config",
        namespace="production",
        data={
            "DB_HOST": "postgres.production.svc.cluster.local",
            "DB_PORT": "5432",
            "DB_NAME": "inventory",
            "DB_USER": "inventory_app",
            "LOG_LEVEL": "INFO",
            "FEATURE_ENABLED": "true",
        },
    )

    credentials = Secret.from_strings(
        name="inventory-credentials",
        namespace="production",
        values={
            "DB_PASSWORD": "Example-Only-Password-Change-Me",
        },
    )

    registry.add_config_map(app_config)
    registry.add_secret(credentials)

    builder = EnvironmentBuilder()

    builder.add_config_map(
        registry.get_config_map(
            "production", "inventory-config"
        )
    )

    builder.add_secret(
        registry.get_secret(
            "production", "inventory-credentials"
        )
    )

    # Explicit values override referenced values.
    builder.add_explicit({
        "LOG_LEVEL": "DEBUG",
    })

    environment = builder.build()

    pod = Pod("inventory-api-7f8c", "production")
    pod.start(environment)

    assert pod.status == PodStatus.RUNNING
    assert pod.configuration is not None

    print("Pod status:", pod.status.value)
    print(
        "Application configuration:",
        json.dumps(
            pod.configuration.safe_dict(),
            indent=2,
        ),
    )

    # Environment variables are snapshots. Restarting is required
    # to load updated values from environment-based configuration.
    updated_config = ConfigMap(
        name="inventory-config",
        namespace="production",
        data={
            **app_config.data,
            "LOG_LEVEL": "WARNING",
        },
    )

    registry.add_config_map(updated_config)

    print(
        "Existing Pod log level:",
        pod.configuration.log_level,
    )

    updated_builder = EnvironmentBuilder()
    updated_builder.add_config_map(updated_config)
    updated_builder.add_secret(credentials)

    pod.restart(updated_builder.build())

    print(
        "Log level after restart:",
        pod.configuration.log_level,
    )

    # Base64 is encoding, not encryption.
    print(
        "Secret fingerprint:",
        credentials.fingerprint()[:16],
    )

    try:
        invalid_environment = dict(environment)
        invalid_environment["DB_PORT"] = "70000"

        Pod("invalid-pod", "production").start(
            invalid_environment
        )
    except ConfigurationError as error:
        print("Expected validation failure:", error)

    try:
        registry.add_config_map(
            ConfigMap(
                "locked-config",
                "production",
                {"MODE": "strict"},
                immutable=True,
            )
        )

        registry.add_config_map(
            ConfigMap(
                "locked-config",
                "production",
                {"MODE": "permissive"},
            )
        )
    except ConfigurationError as error:
        print("Expected immutability failure:", error)

    demonstrate_file_configuration()


if __name__ == "__main__":
    run_demo()
