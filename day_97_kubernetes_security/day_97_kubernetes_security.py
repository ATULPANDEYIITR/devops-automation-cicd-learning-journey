#!/usr/bin/env python3
"""
Kubernetes Security Governance Simulator
Topics: RBAC, Service Accounts, Security Contexts, Pod Security,
         Least Privilege, Admission Validation, and Audit Logging.

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import json
import logging
import re
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-security")


class SecurityError(Exception):
    """Base exception for security policy failures."""


class ValidationError(SecurityError):
    pass


class AuthorizationError(SecurityError):
    pass


class ResourceNotFoundError(SecurityError):
    pass


class Scope(Enum):
    NAMESPACE = "namespace"
    CLUSTER = "cluster"


class Effect(Enum):
    ALLOW = "ALLOW"
    DENY = "DENY"


@dataclass(frozen=True)
class Subject:
    kind: str
    name: str
    namespace: str | None = None

    def __post_init__(self):
        if self.kind not in {"User", "Group", "ServiceAccount"}:
            raise ValidationError("Unsupported subject kind")
        validate_name(self.name, "subject name")
        if self.kind == "ServiceAccount" and not self.namespace:
            raise ValidationError("Service accounts require a namespace")


@dataclass(frozen=True)
class PolicyRule:
    api_groups: frozenset[str]
    resources: frozenset[str]
    verbs: frozenset[str]
    resource_names: frozenset[str] = frozenset()

    def matches(
        self,
        verb: str,
        api_group: str,
        resource: str,
        resource_name: str | None = None
    ) -> bool:
        return (
            ("*" in self.verbs or verb in self.verbs)
            and ("*" in self.api_groups or api_group in self.api_groups)
            and ("*" in self.resources or resource in self.resources)
            and (
                not self.resource_names
                or resource_name in self.resource_names
            )
        )


@dataclass
class Role:
    name: str
    namespace: str
    rules: list[PolicyRule]

    def __post_init__(self):
        validate_name(self.name, "role name")
        validate_name(self.namespace, "role namespace")
        if not self.rules:
            raise ValidationError("Role must contain at least one rule")


@dataclass
class ClusterRole:
    name: str
    rules: list[PolicyRule]

    def __post_init__(self):
        validate_name(self.name, "cluster role name")
        if not self.rules:
            raise ValidationError("ClusterRole must contain at least one rule")


@dataclass(frozen=True)
class RoleBinding:
    name: str
    namespace: str
    subjects: tuple[Subject, ...]
    role_name: str
    role_kind: str = "Role"

    def __post_init__(self):
        validate_name(self.name, "binding name")
        if self.role_kind not in {"Role", "ClusterRole"}:
            raise ValidationError("Invalid role reference kind")
        if not self.subjects:
            raise ValidationError("Binding requires subjects")


@dataclass(frozen=True)
class ClusterRoleBinding:
    name: str
    subjects: tuple[Subject, ...]
    cluster_role_name: str

    def __post_init__(self):
        validate_name(self.name, "cluster binding name")
        if not self.subjects:
            raise ValidationError("Binding requires subjects")


@dataclass
class ServiceAccount:
    name: str
    namespace: str
    automount_service_account_token: bool = False
    image_pull_secrets: list[str] = field(default_factory=list)

    def __post_init__(self):
        validate_name(self.name, "service account name")
        validate_name(self.namespace, "service account namespace")


@dataclass
class SecurityContext:
    run_as_user: int | None = None
    run_as_group: int | None = None
    run_as_non_root: bool = True
    read_only_root_filesystem: bool = True
    allow_privilege_escalation: bool = False
    privileged: bool = False
    capabilities_add: set[str] = field(default_factory=set)
    capabilities_drop: set[str] = field(default_factory=lambda: {"ALL"})
    seccomp_profile: str = "RuntimeDefault"


@dataclass
class Container:
    name: str
    image: str
    security_context: SecurityContext

    def __post_init__(self):
        validate_name(self.name, "container name")
        if not self.image or len(self.image) > 256:
            raise ValidationError("Invalid container image")


@dataclass
class Pod:
    name: str
    namespace: str
    service_account_name: str
    containers: list[Container]
    pod_security_context: SecurityContext
    host_network: bool = False
    host_pid: bool = False
    host_ipc: bool = False

    def __post_init__(self):
        validate_name(self.name, "pod name")
        validate_name(self.namespace, "pod namespace")
        validate_name(self.service_account_name, "service account")
        if not self.containers:
            raise ValidationError("Pod requires at least one container")


@dataclass
class AuditEvent:
    timestamp: str
    subject: str
    verb: str
    resource: str
    namespace: str | None
    allowed: bool
    reason: str


def validate_name(value: str, label: str) -> None:
    if not isinstance(value, str) or not re.fullmatch(
        r"[a-z0-9](?:[-a-z0-9.]*[a-z0-9])?", value
    ):
        raise ValidationError(f"Invalid {label}: {value!r}")


class KubernetesSecurityEngine:
    def __init__(self):
        self.roles: dict[tuple[str, str], Role] = {}
        self.cluster_roles: dict[str, ClusterRole] = {}
        self.role_bindings: list[RoleBinding] = []
        self.cluster_role_bindings: list[ClusterRoleBinding] = []
        self.service_accounts: dict[tuple[str, str], ServiceAccount] = {}
        self.audit_log: list[AuditEvent] = []

    def add_role(self, role: Role) -> None:
        key = (role.namespace, role.name)
        if key in self.roles:
            raise ValidationError("Role already exists")
        self.roles[key] = role

    def add_cluster_role(self, role: ClusterRole) -> None:
        if role.name in self.cluster_roles:
            raise ValidationError("ClusterRole already exists")
        self.cluster_roles[role.name] = role

    def add_service_account(self, account: ServiceAccount) -> None:
        key = (account.namespace, account.name)
        if key in self.service_accounts:
            raise ValidationError("ServiceAccount already exists")
        self.service_accounts[key] = account

    def add_role_binding(self, binding: RoleBinding) -> None:
        if any(
            b.name == binding.name and b.namespace == binding.namespace
            for b in self.role_bindings
        ):
            raise ValidationError("RoleBinding already exists")

        if binding.role_kind == "Role":
            key = (binding.namespace, binding.role_name)
            if key not in self.roles:
                raise ResourceNotFoundError("Referenced Role does not exist")
        elif binding.role_name not in self.cluster_roles:
            raise ResourceNotFoundError("Referenced ClusterRole does not exist")

        self.role_bindings.append(binding)

    def add_cluster_role_binding(
        self, binding: ClusterRoleBinding
    ) -> None:
        if any(b.name == binding.name for b in self.cluster_role_bindings):
            raise ValidationError("ClusterRoleBinding already exists")

        if binding.cluster_role_name not in self.cluster_roles:
            raise ResourceNotFoundError("Referenced ClusterRole does not exist")

        self.cluster_role_bindings.append(binding)

    @staticmethod
    def subject_matches(
        actual: Subject,
        requested: Subject,
        groups: set[str]
    ) -> bool:
        if requested.kind == "User":
            return actual.kind == "User" and actual.name == requested.name

        if requested.kind == "Group":
            return requested.name in groups

        return (
            actual.kind == "ServiceAccount"
            and requested.kind == "ServiceAccount"
            and actual.name == requested.name
            and actual.namespace == requested.namespace
        )

    def authorize(
        self,
        subject: Subject,
        verb: str,
        api_group: str,
        resource: str,
        namespace: str | None,
        resource_name: str | None = None,
        groups: set[str] | None = None
    ) -> bool:
        """
        RBAC authorization is additive.
        A matching rule grants access; no matching rule means denial.
        Kubernetes RBAC does not provide explicit deny rules.
        """
        groups = groups or set()
        allowed = False
        reason = "No matching RBAC rule"

        def matches_subjects(subjects: tuple[Subject, ...]) -> bool:
            return any(
                self.subject_matches(subject, candidate, groups)
                for candidate in subjects
            )

        for binding in self.role_bindings:
            if binding.namespace != namespace:
                continue
            if not matches_subjects(binding.subjects):
                continue

            if binding.role_kind == "Role":
                role = self.roles.get((namespace, binding.role_name))
            else:
                role = self.cluster_roles.get(binding.role_name)

            if role and any(
                rule.matches(verb, api_group, resource, resource_name)
                for rule in role.rules
            ):
                allowed = True
                reason = f"Granted by RoleBinding {binding.name}"
                break

        if not allowed:
            for binding in self.cluster_role_bindings:
                if not matches_subjects(binding.subjects):
                    continue
                role = self.cluster_roles[binding.cluster_role_name]
                if any(
                    rule.matches(verb, api_group, resource, resource_name)
                    for rule in role.rules
                ):
                    allowed = True
                    reason = f"Granted by ClusterRoleBinding {binding.name}"
                    break

        self.audit_log.append(
            AuditEvent(
                timestamp=datetime.now(timezone.utc).isoformat(),
                subject=f"{subject.kind}:{subject.namespace or ''}:{subject.name}",
                verb=verb,
                resource=resource,
                namespace=namespace,
                allowed=allowed,
                reason=reason
            )
        )

        return allowed

    def require_authorization(self, *args, **kwargs) -> None:
        if not self.authorize(*args, **kwargs):
            raise AuthorizationError(
                "Access denied by Kubernetes RBAC policy"
            )

    def validate_pod(self, pod: Pod) -> list[str]:
        """
        Educational Pod Security validation.
        Implements a restrictive subset of the Kubernetes Restricted profile.
        """
        violations: list[str] = []

        account = self.service_accounts.get(
            (pod.namespace, pod.service_account_name)
        )

        if account is None:
            violations.append("Referenced ServiceAccount does not exist")

        if pod.host_network:
            violations.append("Host networking is prohibited")

        if pod.host_pid:
            violations.append("Host PID namespace is prohibited")

        if pod.host_ipc:
            violations.append("Host IPC namespace is prohibited")

        contexts = [pod.pod_security_context]
        contexts.extend(c.security_context for c in pod.containers)

        for context in contexts:
            if context.privileged:
                violations.append("Privileged execution is prohibited")

            if context.allow_privilege_escalation:
                violations.append("Privilege escalation must be disabled")

            if context.run_as_non_root is not True:
                violations.append("Containers must run as non-root")

            if context.run_as_user == 0:
                violations.append("UID 0 is prohibited")

            if not context.read_only_root_filesystem:
                violations.append("Root filesystem must be read-only")

            if "ALL" not in context.capabilities_drop:
                violations.append("All Linux capabilities must be dropped")

            if context.capabilities_add:
                violations.append("Additional capabilities are prohibited")

            if context.seccomp_profile not in {
                "RuntimeDefault",
                "Localhost"
            }:
                violations.append("A valid seccomp profile is required")

        # Remove duplicate messages while preserving their order.
        return list(dict.fromkeys(violations))

    def deploy_pod(self, pod: Pod) -> None:
        violations = self.validate_pod(pod)
        if violations:
            raise ValidationError("; ".join(violations))
        logger.info("Pod %s/%s passed security validation",
                    pod.namespace, pod.name)

    def audit_report(self) -> dict[str, Any]:
        total = len(self.audit_log)
        denied = sum(not event.allowed for event in self.audit_log)

        return {
            "total_requests": total,
            "allowed_requests": total - denied,
            "denied_requests": denied,
            "events": [asdict(event) for event in self.audit_log]
        }


def build_demo_engine() -> KubernetesSecurityEngine:
    engine = KubernetesSecurityEngine()

    # A namespace-scoped reader can retrieve Pods but cannot modify them.
    engine.add_role(
        Role(
            name="pod-reader",
            namespace="production",
            rules=[
                PolicyRule(
                    api_groups=frozenset({""}),
                    resources=frozenset({"pods"}),
                    verbs=frozenset({"get", "list", "watch"})
                )
            ]
        )
    )

    # A narrowly scoped deployment controller.
    engine.add_cluster_role(
        ClusterRole(
            name="deployment-observer",
            rules=[
                PolicyRule(
                    api_groups=frozenset({"apps"}),
                    resources=frozenset({"deployments"}),
                    verbs=frozenset({"get", "list", "watch"})
                )
            ]
        )
    )

    engine.add_service_account(
        ServiceAccount(
            name="api-worker",
            namespace="production",
            automount_service_account_token=False
        )
    )

    worker = Subject(
        kind="ServiceAccount",
        name="api-worker",
        namespace="production"
    )

    engine.add_role_binding(
        RoleBinding(
            name="worker-pod-reader",
            namespace="production",
            subjects=(worker,),
            role_name="pod-reader"
        )
    )

    engine.add_cluster_role_binding(
        ClusterRoleBinding(
            name="worker-deployment-observer",
            subjects=(worker,),
            cluster_role_name="deployment-observer"
        )
    )

    return engine


def demo() -> None:
    engine = build_demo_engine()

    worker = Subject(
        kind="ServiceAccount",
        name="api-worker",
        namespace="production"
    )

    print("\nKUBERNETES RBAC AUTHORIZATION")

    requests = [
        ("get", "", "pods", "production"),
        ("delete", "", "pods", "production"),
        ("get", "apps", "deployments", "production"),
        ("create", "", "secrets", "production"),
        ("get", "", "pods", "development")
    ]

    for verb, group, resource, namespace in requests:
        allowed = engine.authorize(
            worker,
            verb,
            group,
            resource,
            namespace
        )
        print(
            f"{verb:8} {resource:12} {namespace:12} "
            f"{'ALLOWED' if allowed else 'DENIED'}"
        )

    print("\nPOD SECURITY VALIDATION")

    secure_context = SecurityContext(
        run_as_user=10001,
        run_as_group=10001,
        run_as_non_root=True,
        read_only_root_filesystem=True,
        allow_privilege_escalation=False,
        privileged=False,
        capabilities_add=set(),
        capabilities_drop={"ALL"},
        seccomp_profile="RuntimeDefault"
    )

    secure_pod = Pod(
        name="api-service",
        namespace="production",
        service_account_name="api-worker",
        containers=[
            Container(
                name="api",
                image="registry.example.com/api:1.0.0",
                security_context=secure_context
            )
        ],
        pod_security_context=secure_context
    )

    engine.deploy_pod(secure_pod)

    insecure_context = SecurityContext(
        run_as_user=0,
        run_as_non_root=False,
        read_only_root_filesystem=False,
        allow_privilege_escalation=True,
        privileged=True,
        capabilities_add={"SYS_ADMIN"},
        capabilities_drop=set(),
        seccomp_profile="Unconfined"
    )

    insecure_pod = Pod(
        name="insecure-api",
        namespace="production",
        service_account_name="api-worker",
        containers=[
            Container(
                name="api",
                image="registry.example.com/api:latest",
                security_context=insecure_context
            )
        ],
        pod_security_context=insecure_context,
        host_network=True
    )

    try:
        engine.deploy_pod(insecure_pod)
    except ValidationError as exc:
        print("INSECURE POD REJECTED:")
        for violation in str(exc).split("; "):
            print(f" - {violation}")

    print("\nSERVICE ACCOUNT CONFIGURATION")
    account = engine.service_accounts[
        ("production", "api-worker")
    ]
    print(
        f"ServiceAccount: {account.name}\n"
        f"Namespace: {account.namespace}\n"
        f"Automatic token mounting: "
        f"{account.automount_service_account_token}"
    )

    print("\nAUDIT REPORT")
    report = engine.audit_report()
    print(json.dumps(report, indent=2))

    # Demonstrate missing-resource and malformed-policy failures.
    try:
        engine.add_role_binding(
            RoleBinding(
                name="invalid-binding",
                namespace="production",
                subjects=(worker,),
                role_name="missing-role"
            )
        )
    except ResourceNotFoundError as exc:
        print(f"\nEXPECTED POLICY ERROR: {exc}")

    # Verify important authorization invariants.
    assert engine.authorize(
        worker, "get", "", "pods", "production"
    )
    assert not engine.authorize(
        worker, "delete", "", "pods", "production"
    )
    assert not engine.authorize(
        worker, "get", "", "secrets", "production"
    )
    assert engine.validate_pod(secure_pod) == []
    assert engine.validate_pod(insecure_pod)

    print("\nALL SECURITY ASSERTIONS PASSED")


if __name__ == "__main__":
    demo()
