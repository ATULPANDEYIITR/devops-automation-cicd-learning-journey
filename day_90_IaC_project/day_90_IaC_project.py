#!/usr/bin/env python3
"""
Infrastructure as Code Project
Terraform Infrastructure Provisioning + Ansible Configuration Automation

Demonstrates:
- Infrastructure lifecycle management
- Terraform plan JSON validation
- Resource dependency management
- Infrastructure drift detection
- Ansible inventory validation
- Configuration automation
- Idempotent configuration execution
- Deployment orchestration
- State management and audit logging
- Security and failure handling

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import json
import logging
import hashlib
import subprocess
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(message)s"
)

logger = logging.getLogger("iac-automation")


# ============================================================
# DOMAIN ENUMERATIONS
# ============================================================

class InfrastructureStatus(Enum):
    PLANNED = "planned"
    PROVISIONED = "provisioned"
    FAILED = "failed"
    DESTROYED = "destroyed"


class ConfigurationStatus(Enum):
    PENDING = "pending"
    APPLIED = "applied"
    FAILED = "failed"
    SKIPPED = "skipped"


class ChangeAction(Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    REPLACE = "replace"
    NO_CHANGE = "no_change"


# ============================================================
# DOMAIN MODELS
# ============================================================

@dataclass
class Resource:
    address: str
    resource_type: str
    action: ChangeAction
    dependencies: list[str] = field(default_factory=list)
    attributes: dict[str, Any] = field(default_factory=dict)

    def validate(self) -> None:
        if not self.address or "." not in self.address:
            raise ValueError(f"Invalid Terraform resource address: {self.address}")

        if not self.resource_type:
            raise ValueError("Resource type cannot be empty")

        if self.action == ChangeAction.DELETE:
            logger.warning("Resource scheduled for deletion: %s", self.address)


@dataclass
class InfrastructurePlan:
    plan_id: str
    resources: list[Resource]
    created_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )

    def validate(self) -> None:
        addresses = set()

        for resource in self.resources:
            resource.validate()

            if resource.address in addresses:
                raise ValueError(
                    f"Duplicate resource address: {resource.address}"
                )

            addresses.add(resource.address)

        for resource in self.resources:
            for dependency in resource.dependencies:
                if dependency not in addresses:
                    raise ValueError(
                        f"Unknown dependency {dependency} "
                        f"for {resource.address}"
                    )

    def summary(self) -> dict[str, int]:
        result = {action.value: 0 for action in ChangeAction}

        for resource in self.resources:
            result[resource.action.value] += 1

        return result


@dataclass
class ManagedHost:
    hostname: str
    private_ip: str
    groups: list[str]
    desired_packages: set[str]
    desired_services: set[str]
    installed_packages: set[str] = field(default_factory=set)
    running_services: set[str] = field(default_factory=set)
    configuration_status: ConfigurationStatus = (
        ConfigurationStatus.PENDING
    )


@dataclass
class AuditEvent:
    timestamp: str
    component: str
    operation: str
    status: str
    details: str


# ============================================================
# TERRAFORM PLAN PROCESSING
# ============================================================

class TerraformPlanManager:

    ACTION_MAP = {
        "create": ChangeAction.CREATE,
        "update": ChangeAction.UPDATE,
        "delete": ChangeAction.DELETE,
        "no-op": ChangeAction.NO_CHANGE,
    }

    def parse_plan(self, plan_data: dict[str, Any]) -> InfrastructurePlan:
        resource_changes = plan_data.get("resource_changes", [])

        if not isinstance(resource_changes, list):
            raise ValueError("resource_changes must be a list")

        resources = []

        for item in resource_changes:
            change = item.get("change", {})
            actions = change.get("actions", [])

            if not actions:
                raise ValueError("Terraform resource has no actions")

            if "delete" in actions and "create" in actions:
                action = ChangeAction.REPLACE
            elif len(actions) == 1:
                action = self.ACTION_MAP.get(actions[0])

                if action is None:
                    raise ValueError(
                        f"Unsupported Terraform action: {actions[0]}"
                    )
            else:
                raise ValueError(f"Invalid action sequence: {actions}")

            resources.append(
                Resource(
                    address=item.get("address", ""),
                    resource_type=item.get("type", ""),
                    action=action,
                    dependencies=item.get("depends_on", []),
                    attributes=change.get("after") or {},
                )
            )

        plan = InfrastructurePlan(
            plan_id=plan_data.get("format_version", "local-plan"),
            resources=resources
        )

        plan.validate()
        return plan

    def load_plan(self, filename: str) -> InfrastructurePlan:
        path = Path(filename)

        if not path.is_file():
            raise FileNotFoundError(f"Plan file not found: {filename}")

        with path.open("r", encoding="utf-8") as file:
            data = json.load(file)

        return self.parse_plan(data)

    @staticmethod
    def topological_order(
        resources: list[Resource]
    ) -> list[str]:
        """
        Return dependency-first ordering using Kahn's algorithm.
        Complexity: O(V + E).
        """
        resource_map = {r.address: r for r in resources}

        indegree = {r.address: 0 for r in resources}
        dependents = {r.address: [] for r in resources}

        for resource in resources:
            for dependency in resource.dependencies:
                indegree[resource.address] += 1
                dependents[dependency].append(resource.address)

        queue = [
            address for address, degree in indegree.items()
            if degree == 0
        ]

        ordered = []

        while queue:
            current = queue.pop(0)
            ordered.append(current)

            for dependent in dependents[current]:
                indegree[dependent] -= 1

                if indegree[dependent] == 0:
                    queue.append(dependent)

        if len(ordered) != len(resource_map):
            raise ValueError("Circular infrastructure dependency detected")

        return ordered


# ============================================================
# INFRASTRUCTURE POLICY ENGINE
# ============================================================

class InfrastructurePolicy:

    FORBIDDEN_RESOURCE_TYPES = {
        "aws_iam_access_key",
        "aws_db_instance",
    }

    SENSITIVE_ATTRIBUTES = {
        "password",
        "secret",
        "private_key",
        "access_key",
    }

    def evaluate(self, plan: InfrastructurePlan) -> list[str]:
        violations = []

        for resource in plan.resources:

            if resource.resource_type in self.FORBIDDEN_RESOURCE_TYPES:
                violations.append(
                    f"Restricted resource type: {resource.resource_type}"
                )

            if resource.action == ChangeAction.DELETE:
                violations.append(
                    f"Destructive operation requires approval: "
                    f"{resource.address}"
                )

            for attribute in resource.attributes:
                if attribute.lower() in self.SENSITIVE_ATTRIBUTES:
                    violations.append(
                        f"Sensitive attribute requires secure handling: "
                        f"{resource.address}.{attribute}"
                    )

        return violations


# ============================================================
# ANSIBLE INVENTORY MANAGEMENT
# ============================================================

class AnsibleInventory:

    def __init__(self, hosts: list[ManagedHost]):
        self.hosts = hosts
        self.validate()

    def validate(self) -> None:
        names = set()
        addresses = set()

        for host in self.hosts:
            if not host.hostname or host.hostname in names:
                raise ValueError(
                    f"Invalid or duplicate hostname: {host.hostname}"
                )

            if host.private_ip in addresses:
                raise ValueError(
                    f"Duplicate host IP: {host.private_ip}"
                )

            names.add(host.hostname)
            addresses.add(host.private_ip)

            if not host.groups:
                raise ValueError(
                    f"Host must belong to a group: {host.hostname}"
                )

    def to_ansible_json(self) -> dict[str, Any]:
        """
        Produce dynamic inventory compatible with Ansible.
        """
        result: dict[str, Any] = {
            "_meta": {"hostvars": {}}
        }

        for host in self.hosts:
            result["_meta"]["hostvars"][host.hostname] = {
                "ansible_host": host.private_ip
            }

            for group in host.groups:
                result.setdefault(group, {"hosts": []})
                result[group]["hosts"].append(host.hostname)

        return result

    def export(self, filename: str) -> None:
        path = Path(filename)

        with path.open("w", encoding="utf-8") as file:
            json.dump(
                self.to_ansible_json(),
                file,
                indent=4
            )


# ============================================================
# CONFIGURATION AUTOMATION
# ============================================================

class AnsibleConfigurationEngine:

    def __init__(self):
        self.execution_history: list[dict[str, Any]] = []

    def converge(self, host: ManagedHost) -> ConfigurationStatus:
        """
        Simulate idempotent Ansible package and service tasks.

        Only missing packages and stopped services are changed.
        """
        try:
            missing_packages = (
                host.desired_packages - host.installed_packages
            )

            stopped_services = (
                host.desired_services - host.running_services
            )

            for package in sorted(missing_packages):
                host.installed_packages.add(package)

                self.execution_history.append({
                    "host": host.hostname,
                    "task": "install_package",
                    "target": package,
                    "changed": True
                })

            for service in sorted(stopped_services):
                host.running_services.add(service)

                self.execution_history.append({
                    "host": host.hostname,
                    "task": "start_service",
                    "target": service,
                    "changed": True
                })

            host.configuration_status = ConfigurationStatus.APPLIED

            return host.configuration_status

        except Exception as exc:
            host.configuration_status = ConfigurationStatus.FAILED

            logger.exception(
                "Configuration failed on %s: %s",
                host.hostname,
                exc
            )

            return host.configuration_status

    def check_drift(self, host: ManagedHost) -> dict[str, list[str]]:
        return {
            "missing_packages": sorted(
                host.desired_packages - host.installed_packages
            ),
            "unexpected_packages": sorted(
                host.installed_packages - host.desired_packages
            ),
            "stopped_services": sorted(
                host.desired_services - host.running_services
            ),
        }


# ============================================================
# DEPLOYMENT ORCHESTRATOR
# ============================================================

class DeploymentOrchestrator:

    def __init__(self):
        self.infrastructure_status = InfrastructureStatus.PLANNED
        self.audit_events: list[AuditEvent] = []

    def audit(
        self,
        component: str,
        operation: str,
        status: str,
        details: str
    ) -> None:
        self.audit_events.append(
            AuditEvent(
                timestamp=datetime.now(timezone.utc).isoformat(),
                component=component,
                operation=operation,
                status=status,
                details=details
            )
        )

    def provision(self, plan: InfrastructurePlan) -> None:
        if self.infrastructure_status == InfrastructureStatus.DESTROYED:
            raise RuntimeError("Destroyed infrastructure cannot be reused")

        plan.validate()

        if any(
            r.action == ChangeAction.DELETE
            for r in plan.resources
        ):
            raise PermissionError(
                "Destructive plan requires a separate approval workflow"
            )

        self.infrastructure_status = InfrastructureStatus.PROVISIONED

        self.audit(
            "Terraform",
            "apply",
            "success",
            f"Applied validated plan containing {len(plan.resources)} resources"
        )

    def configure(
        self,
        inventory: AnsibleInventory,
        engine: AnsibleConfigurationEngine
    ) -> bool:

        if self.infrastructure_status != InfrastructureStatus.PROVISIONED:
            raise RuntimeError(
                "Ansible execution requires provisioned infrastructure"
            )

        failed_hosts = []

        for host in inventory.hosts:
            status = engine.converge(host)

            if status != ConfigurationStatus.APPLIED:
                failed_hosts.append(host.hostname)

        success = not failed_hosts

        self.audit(
            "Ansible",
            "configure",
            "success" if success else "failed",
            f"Failed hosts: {failed_hosts}"
        )

        return success


# ============================================================
# OPTIONAL REAL TOOL EXECUTION
# ============================================================

def run_command(
    command: list[str],
    timeout: int = 120
) -> subprocess.CompletedProcess[str]:
    """
    Execute an explicitly supplied executable without a shell.
    Avoid passing untrusted command strings.
    """
    if not command or timeout <= 0:
        raise ValueError("Invalid command or timeout")

    return subprocess.run(
        command,
        check=True,
        capture_output=True,
        text=True,
        timeout=timeout,
        shell=False
    )


def terraform_plan_json(
    working_directory: str
) -> dict[str, Any]:

    directory = Path(working_directory).resolve()

    if not directory.is_dir():
        raise NotADirectoryError(directory)

    plan_file = directory / "automation.tfplan"

    try:
        run_command(
            ["terraform", "init", "-input=false"],
            timeout=300
        )

        run_command(
            [
                "terraform",
                "plan",
                "-input=false",
                "-out=automation.tfplan"
            ],
            timeout=600
        )

        result = run_command(
            [
                "terraform",
                "show",
                "-json",
                str(plan_file)
            ],
            timeout=120
        )

        return json.loads(result.stdout)

    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
        logger.exception("Terraform planning failed")
        raise


# ============================================================
# SAMPLE INFRASTRUCTURE
# ============================================================

def build_sample_plan() -> InfrastructurePlan:

    return InfrastructurePlan(
        plan_id="development-environment-v1",
        resources=[
            Resource(
                address="aws_vpc.main",
                resource_type="aws_vpc",
                action=ChangeAction.CREATE,
                attributes={
                    "cidr_block": "10.20.0.0/16"
                }
            ),
            Resource(
                address="aws_subnet.application",
                resource_type="aws_subnet",
                action=ChangeAction.CREATE,
                dependencies=["aws_vpc.main"],
                attributes={
                    "cidr_block": "10.20.1.0/24"
                }
            ),
            Resource(
                address="aws_instance.application",
                resource_type="aws_instance",
                action=ChangeAction.CREATE,
                dependencies=["aws_subnet.application"],
                attributes={
                    "instance_type": "t3.micro"
                }
            )
        ]
    )


def build_sample_inventory() -> AnsibleInventory:

    hosts = [
        ManagedHost(
            hostname="application-01",
            private_ip="10.20.1.10",
            groups=["application", "production"],
            desired_packages={"nginx", "curl"},
            desired_services={"nginx"}
        ),
        ManagedHost(
            hostname="application-02",
            private_ip="10.20.1.11",
            groups=["application", "production"],
            desired_packages={"nginx", "curl"},
            desired_services={"nginx"}
        )
    ]

    return AnsibleInventory(hosts)


# ============================================================
# EXECUTION AND TESTING
# ============================================================

def main() -> None:

    print("\n=== TERRAFORM + ANSIBLE AUTOMATION ===")

    plan_manager = TerraformPlanManager()
    policy = InfrastructurePolicy()
    orchestrator = DeploymentOrchestrator()
    configuration_engine = AnsibleConfigurationEngine()

    plan = build_sample_plan()

    print("\n1. Terraform plan validation")

    plan.validate()
    print("Plan:", plan.plan_id)
    print("Changes:", plan.summary())

    print("\n2. Infrastructure dependency ordering")

    order = plan_manager.topological_order(plan.resources)

    for resource in order:
        print("  ", resource)

    print("\n3. Infrastructure security policy")

    violations = policy.evaluate(plan)

    if violations:
        for violation in violations:
            print("BLOCKED:", violation)

        raise PermissionError("Infrastructure policy validation failed")

    print("Policy validation passed")

    print("\n4. Terraform infrastructure provisioning")

    orchestrator.provision(plan)
    print("Infrastructure:", orchestrator.infrastructure_status.value)

    print("\n5. Ansible inventory")

    inventory = build_sample_inventory()

    print(
        json.dumps(
            inventory.to_ansible_json(),
            indent=2
        )
    )

    print("\n6. Ansible configuration")

    success = orchestrator.configure(
        inventory,
        configuration_engine
    )

    if not success:
        raise RuntimeError("One or more hosts failed configuration")

    for host in inventory.hosts:
        print(
            host.hostname,
            host.configuration_status.value
        )

    print("\n7. Drift detection")

    for host in inventory.hosts:
        drift = configuration_engine.check_drift(host)
        print(host.hostname, drift)

    print("\n8. Idempotency verification")

    first_execution_count = len(
        configuration_engine.execution_history
    )

    for host in inventory.hosts:
        configuration_engine.converge(host)

    second_execution_count = len(
        configuration_engine.execution_history
    )

    assert first_execution_count == second_execution_count

    print("Idempotency verified")

    print("\n9. Deployment audit")

    for event in orchestrator.audit_events:
        print(
            event.timestamp,
            event.component,
            event.operation,
            event.status
        )

    print("\n10. Dependency cycle validation")

    cyclic_resources = [
        Resource(
            "aws_vpc.a",
            "aws_vpc",
            ChangeAction.CREATE,
            ["aws_subnet.b"]
        ),
        Resource(
            "aws_subnet.b",
            "aws_subnet",
            ChangeAction.CREATE,
            ["aws_vpc.a"]
        )
    ]

    try:
        plan_manager.topological_order(cyclic_resources)
        raise AssertionError("Cycle detection failed")
    except ValueError as exc:
        print("Expected validation error:", exc)

    print("\nDeployment workflow completed successfully.")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        logger.error("Deployment stopped: %s", error)
        sys.exit(1)
