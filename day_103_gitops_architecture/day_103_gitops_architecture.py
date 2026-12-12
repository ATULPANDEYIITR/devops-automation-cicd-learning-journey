#!/usr/bin/env python3
"""
GitOps Architecture Validator
Supports App-of-Apps, repositories, environments, and applications.

Usage:
    python gitops_validator.py
    python gitops_validator.py architecture.gitops
"""

from __future__ import annotations

import re
import sys
from dataclasses import dataclass
from pathlib import Path
from collections import defaultdict


@dataclass(frozen=True)
class Environment:
    name: str
    cluster: str
    root_repository: str
    root_path: str


@dataclass(frozen=True)
class Repository:
    name: str
    url: str
    branch: str
    kind: str


@dataclass(frozen=True)
class Application:
    name: str
    environment: str
    repository: str
    path: str
    sync_wave: int


class GitOpsValidator:
    VALID_KINDS = {"app-of-apps", "application"}
    MAX_FILE_SIZE = 1_000_000

    NAME_PATTERN = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$")
    BRANCH_PATTERN = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$")
    PATH_PATTERN = re.compile(
        r"^[a-zA-Z0-9._-]+(?:/[a-zA-Z0-9._-]+)*$"
    )

    def __init__(self):
        self.environments = {}
        self.repositories = {}
        self.applications = []
        self.errors = []
        self.warnings = []

    @staticmethod
    def valid_url(url):
        return (
            url.startswith("https://")
            or url.startswith("ssh://")
            or bool(re.match(
                r"^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+:.+$",
                url
            ))
        )

    @classmethod
    def valid_path(cls, path):
        if not cls.PATH_PATTERN.fullmatch(path):
            return False

        segments = path.split("/")
        return all(segment not in {".", ".."} for segment in segments)

    def load(self, filename):
        file_path = Path(filename)

        if not file_path.is_file():
            raise FileNotFoundError(f"Configuration file not found: {filename}")

        if file_path.stat().st_size > self.MAX_FILE_SIZE:
            raise ValueError("Configuration file exceeds maximum size.")

        with file_path.open("r", encoding="utf-8") as file:
            for line_number, raw_line in enumerate(file, 1):
                line = raw_line.strip()

                if not line or line.startswith("#"):
                    continue

                fields = line.split("|")

                try:
                    self._parse_record(fields)
                except (ValueError, TypeError) as exc:
                    self.errors.append(
                        f"Line {line_number}: {exc}"
                    )

    def _parse_record(self, fields):
        record_type = fields[0]

        if record_type == "ENV":
            if len(fields) != 5:
                raise ValueError("ENV requires 5 fields.")

            _, name, cluster, root_repository, root_path = fields

            self._validate_name(name, "environment")
            self._validate_name(cluster, "cluster")

            if name in self.environments:
                raise ValueError(f"Duplicate environment: {name}")

            if not self.valid_path(root_path):
                raise ValueError("Invalid environment root path.")

            self.environments[name] = Environment(
                name, cluster, root_repository, root_path
            )

        elif record_type == "REPO":
            if len(fields) != 5:
                raise ValueError("REPO requires 5 fields.")

            _, name, url, branch, kind = fields

            self._validate_name(name, "repository")

            if name in self.repositories:
                raise ValueError(f"Duplicate repository: {name}")

            if not self.valid_url(url):
                raise ValueError(f"Invalid repository URL: {url}")

            if not self.BRANCH_PATTERN.fullmatch(branch):
                raise ValueError("Invalid repository branch.")

            if kind not in self.VALID_KINDS:
                raise ValueError(f"Invalid repository type: {kind}")

            self.repositories[name] = Repository(
                name, url, branch, kind
            )

        elif record_type == "APP":
            if len(fields) != 6:
                raise ValueError("APP requires 6 fields.")

            _, name, environment, repository, path, wave = fields

            self._validate_name(name, "application")

            if not self.valid_path(path):
                raise ValueError("Invalid application path.")

            sync_wave = int(wave)

            if not -100 <= sync_wave <= 100:
                raise ValueError("Sync wave must be between -100 and 100.")

            self.applications.append(
                Application(
                    name, environment, repository, path, sync_wave
                )
            )

        else:
            raise ValueError(f"Unknown record type: {record_type}")

    @classmethod
    def _validate_name(cls, name, field):
        if not cls.NAME_PATTERN.fullmatch(name):
            raise ValueError(f"Invalid {field} name: {name}")

    def validate(self):
        if not self.environments:
            self.errors.append("At least one environment is required.")

        if not self.repositories:
            self.errors.append("At least one repository is required.")

        if not self.applications:
            self.warnings.append("No applications are configured.")

        for environment in self.environments.values():
            repository = self.repositories.get(
                environment.root_repository
            )

            if repository is None:
                self.errors.append(
                    f"Environment {environment.name}: "
                    f"root repository does not exist."
                )
            elif repository.kind != "app-of-apps":
                self.errors.append(
                    f"Environment {environment.name}: "
                    f"root repository must have app-of-apps type."
                )

        seen_applications = set()
        application_count = defaultdict(int)

        for application in self.applications:
            identity = (application.name, application.environment)

            if identity in seen_applications:
                self.errors.append(
                    f"Duplicate application {application.name} "
                    f"in {application.environment}."
                )
            seen_applications.add(identity)

            environment = self.environments.get(
                application.environment
            )

            if environment is None:
                self.errors.append(
                    f"Application {application.name}: "
                    f"unknown environment {application.environment}."
                )

            repository = self.repositories.get(
                application.repository
            )

            if repository is None:
                self.errors.append(
                    f"Application {application.name}: "
                    f"unknown repository {application.repository}."
                )
            elif repository.kind != "application":
                self.errors.append(
                    f"Application {application.name}: "
                    f"repository must have application type."
                )

            if environment is not None:
                application_count[application.environment] += 1

        for name in self.environments:
            if application_count[name] == 0:
                self.warnings.append(
                    f"Environment {name} has no applications."
                )

        return not self.errors

    def report(self):
        print("\n========== GITOPS ARCHITECTURE REPORT ==========")
        print(f"Environments: {len(self.environments)}")
        print(f"Repositories: {len(self.repositories)}")
        print(f"Applications: {len(self.applications)}")

        for environment in sorted(self.environments.values(),
                                  key=lambda item: item.name):
            print(f"\nEnvironment: {environment.name}")
            print(f"  Cluster: {environment.cluster}")
            print(f"  App-of-Apps repository: {environment.root_repository}")
            print(f"  Root path: {environment.root_path}")

            applications = [
                app for app in self.applications
                if app.environment == environment.name
            ]

            for app in sorted(
                applications,
                key=lambda item: (item.sync_wave, item.name)
            ):
                print(
                    f"  Application: {app.name} | "
                    f"Repository: {app.repository} | "
                    f"Path: {app.path} | "
                    f"Sync wave: {app.sync_wave}"
                )

        if self.warnings:
            print("\nWARNINGS:")
            for warning in self.warnings:
                print(f"  WARNING: {warning}")

        if self.errors:
            print("\nVALIDATION ERRORS:")
            for error in self.errors:
                print(f"  ERROR: {error}")

        print("\nRESULT:", "VALID" if not self.errors else "INVALID")


def create_sample(filename):
    sample = """# GitOps Architecture Configuration
# ENV|name|cluster|root_repository|root_path
# REPO|name|url|branch|kind
# APP|name|environment|repository|path|sync_wave

REPO|platform-config|https://github.com/example/platform-config.git|main|app-of-apps
REPO|payments-service|https://github.com/example/payments.git|main|application
REPO|identity-service|https://github.com/example/identity.git|main|application
REPO|monitoring-service|https://github.com/example/monitoring.git|main|application

ENV|development|cluster-dev|platform-config|clusters/development
ENV|staging|cluster-staging|platform-config|clusters/staging
ENV|production|cluster-production|platform-config|clusters/production

APP|payments-api|development|payments-service|deploy/development|-1
APP|identity-api|development|identity-service|deploy/development|0
APP|monitoring|development|monitoring-service|deploy/development|1

APP|payments-api|staging|payments-service|deploy/staging|-1
APP|identity-api|staging|identity-service|deploy/staging|0
APP|monitoring|staging|monitoring-service|deploy/staging|1

APP|payments-api|production|payments-service|deploy/production|-1
APP|identity-api|production|identity-service|deploy/production|0
APP|monitoring|production|monitoring-service|deploy/production|1
"""

    Path(filename).write_text(sample, encoding="utf-8")


def main():
    filename = sys.argv[1] if len(sys.argv) > 1 else "architecture.gitops"

    try:
        if not Path(filename).exists() and filename == "architecture.gitops":
            create_sample(filename)
            print(f"Created sample configuration: {filename}")

        validator = GitOpsValidator()
        validator.load(filename)
        valid = validator.validate()
        validator.report()

        sys.exit(0 if valid else 1)

    except (OSError, UnicodeError, ValueError) as exc:
        print(f"FATAL ERROR: {exc}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
