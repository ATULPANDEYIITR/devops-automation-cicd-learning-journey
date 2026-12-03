#!/usr/bin/env python3
"""
Kubernetes Networking Simulator

Demonstrates:
- ClusterIP, NodePort, and LoadBalancer Services
- Service selectors and endpoint discovery
- Kubernetes DNS resolution
- Ingress host and path routing
- NetworkPolicy ingress and egress enforcement
- Pod-to-pod communication
- Namespace isolation
- Validation and failure handling

Requires Python 3.10+.
Uses only the Python standard library.
"""

from __future__ import annotations

import ipaddress
import json
import logging
import re
from dataclasses import dataclass, field
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-networking")


# ============================================================
# ENUMERATIONS
# ============================================================

class ServiceType(Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


class Protocol(Enum):
    TCP = "TCP"
    UDP = "UDP"
    SCTP = "SCTP"


class PolicyDirection(Enum):
    INGRESS = "Ingress"
    EGRESS = "Egress"


class TrafficAction(Enum):
    ALLOW = "ALLOW"
    DENY = "DENY"


# ============================================================
# CUSTOM EXCEPTIONS
# ============================================================

class KubernetesNetworkingError(Exception):
    """Base exception for networking errors."""


class ValidationError(KubernetesNetworkingError):
    """Invalid networking configuration."""


class ResourceNotFoundError(KubernetesNetworkingError):
    """Requested resource does not exist."""


class DNSResolutionError(KubernetesNetworkingError):
    """DNS name cannot be resolved."""


class RoutingError(KubernetesNetworkingError):
    """Traffic cannot be routed."""


# ============================================================
# VALIDATION
# ============================================================

DNS_LABEL_PATTERN = re.compile(
    r"^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$"
)


def validate_dns_label(value: str) -> None:
    if not value or len(value) > 63:
        raise ValidationError(f"Invalid DNS label: {value!r}")

    if not DNS_LABEL_PATTERN.fullmatch(value):
        raise ValidationError(f"Invalid DNS label: {value!r}")


def validate_port(port: int) -> None:
    if isinstance(port, bool) or not isinstance(port, int):
        raise ValidationError("Port must be an integer")

    if not 1 <= port <= 65535:
        raise ValidationError(f"Invalid port: {port}")


def validate_labels(labels: dict[str, str]) -> None:
    if not isinstance(labels, dict):
        raise ValidationError("Labels must be a dictionary")

    for key, value in labels.items():
        if not isinstance(key, str) or not key:
            raise ValidationError("Label keys must be nonempty strings")

        if not isinstance(value, str) or not value:
            raise ValidationError("Label values must be nonempty strings")


# ============================================================
# DOMAIN MODELS
# ============================================================

@dataclass
class Namespace:
    name: str
    labels: dict[str, str] = field(default_factory=dict)

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_labels(self.labels)


@dataclass
class Pod:
    name: str
    namespace: str
    ip: str
    labels: dict[str, str]
    ports: set[int]
    ready: bool = True

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_dns_label(self.namespace)
        self.ip = str(ipaddress.ip_address(self.ip))
        validate_labels(self.labels)

        for port in self.ports:
            validate_port(port)

    def matches(self, selector: dict[str, str]) -> bool:
        return all(
            self.labels.get(key) == value
            for key, value in selector.items()
        )


@dataclass
class ServicePort:
    name: str
    port: int
    target_port: int
    protocol: Protocol = Protocol.TCP
    node_port: Optional[int] = None

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_port(self.port)
        validate_port(self.target_port)

        if self.node_port is not None:
            validate_port(self.node_port)


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    service_type: ServiceType
    ports: list[ServicePort]
    cluster_ip: str
    external_ip: Optional[str] = None

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_dns_label(self.namespace)
        self.cluster_ip = str(ipaddress.ip_address(self.cluster_ip))
        validate_labels(self.selector)

        if not self.ports:
            raise ValidationError("A Service needs at least one port")

        if self.service_type == ServiceType.LOAD_BALANCER:
            if self.external_ip:
                self.external_ip = str(
                    ipaddress.ip_address(self.external_ip)
                )

        if self.service_type == ServiceType.NODE_PORT:
            for port in self.ports:
                if port.node_port is None:
                    raise ValidationError(
                        "NodePort Services require node_port"
                    )

        names = [port.name for port in self.ports]
        if len(names) != len(set(names)):
            raise ValidationError("Service port names must be unique")


@dataclass
class Endpoint:
    pod_name: str
    ip: str
    port: int
    ready: bool


@dataclass
class IngressPath:
    path: str
    service_name: str
    service_port: int

    def __post_init__(self):
        if not self.path.startswith("/"):
            raise ValidationError("Ingress path must begin with /")

        validate_dns_label(self.service_name)
        validate_port(self.service_port)


@dataclass
class IngressRule:
    host: str
    paths: list[IngressPath]

    def __post_init__(self):
        if not self.host or "/" in self.host:
            raise ValidationError("Invalid Ingress hostname")

        if not self.paths:
            raise ValidationError("Ingress rule requires paths")


@dataclass
class Ingress:
    name: str
    namespace: str
    rules: list[IngressRule]
    tls_hosts: set[str] = field(default_factory=set)

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_dns_label(self.namespace)

        if not self.rules:
            raise ValidationError("Ingress requires at least one rule")


@dataclass
class PeerRule:
    namespace_selector: dict[str, str] = field(default_factory=dict)
    pod_selector: dict[str, str] = field(default_factory=dict)
    ip_block: Optional[str] = None

    def __post_init__(self):
        validate_labels(self.namespace_selector)
        validate_labels(self.pod_selector)

        if self.ip_block:
            try:
                ipaddress.ip_network(self.ip_block, strict=False)
            except ValueError as exc:
                raise ValidationError(
                    f"Invalid CIDR: {self.ip_block}"
                ) from exc


@dataclass
class PortRule:
    port: int
    protocol: Protocol = Protocol.TCP

    def __post_init__(self):
        validate_port(self.port)


@dataclass
class NetworkPolicy:
    name: str
    namespace: str
    pod_selector: dict[str, str]
    policy_types: set[PolicyDirection]
    ingress_from: list[PeerRule] = field(default_factory=list)
    egress_to: list[PeerRule] = field(default_factory=list)
    ingress_ports: list[PortRule] = field(default_factory=list)
    egress_ports: list[PortRule] = field(default_factory=list)

    def __post_init__(self):
        validate_dns_label(self.name)
        validate_dns_label(self.namespace)
        validate_labels(self.pod_selector)

        if not self.policy_types:
            raise ValidationError("Policy types cannot be empty")


# ============================================================
# CLUSTER
# ============================================================

class KubernetesCluster:

    def __init__(self, domain: str = "cluster.local"):
        self.domain = domain
        self.namespaces: dict[str, Namespace] = {}
        self.pods: dict[tuple[str, str], Pod] = {}
        self.services: dict[tuple[str, str], Service] = {}
        self.ingresses: dict[tuple[str, str], Ingress] = {}
        self.policies: dict[tuple[str, str], NetworkPolicy] = {}

        self._service_ips: set[str] = set()
        self._pod_ips: set[str] = set()

    def add_namespace(self, namespace: Namespace) -> None:
        if namespace.name in self.namespaces:
            raise ValidationError("Namespace already exists")

        self.namespaces[namespace.name] = namespace

    def add_pod(self, pod: Pod) -> None:
        if pod.namespace not in self.namespaces:
            raise ResourceNotFoundError("Pod namespace does not exist")

        key = (pod.namespace, pod.name)

        if key in self.pods:
            raise ValidationError("Pod already exists")

        if pod.ip in self._pod_ips or pod.ip in self._service_ips:
            raise ValidationError("Duplicate cluster IP")

        self.pods[key] = pod
        self._pod_ips.add(pod.ip)

    def add_service(self, service: Service) -> None:
        if service.namespace not in self.namespaces:
            raise ResourceNotFoundError("Service namespace does not exist")

        key = (service.namespace, service.name)

        if key in self.services:
            raise ValidationError("Service already exists")

        if service.cluster_ip in self._service_ips:
            raise ValidationError("Duplicate Service IP")

        if service.cluster_ip in self._pod_ips:
            raise ValidationError("Service IP conflicts with Pod IP")

        for port in service.ports:
            if port.target_port <= 0:
                raise ValidationError("Invalid target port")

        self.services[key] = service
        self._service_ips.add(service.cluster_ip)

    def add_ingress(self, ingress: Ingress) -> None:
        if ingress.namespace not in self.namespaces:
            raise ResourceNotFoundError("Ingress namespace does not exist")

        key = (ingress.namespace, ingress.name)

        if key in self.ingresses:
            raise ValidationError("Ingress already exists")

        for rule in ingress.rules:
            for path in rule.paths:
                service = self.get_service(
                    ingress.namespace,
                    path.service_name
                )

                if not any(
                    p.port == path.service_port
                    for p in service.ports
                ):
                    raise ValidationError(
                        f"Unknown Service port: {path.service_port}"
                    )

        self.ingresses[key] = ingress

    def add_network_policy(self, policy: NetworkPolicy) -> None:
        if policy.namespace not in self.namespaces:
            raise ResourceNotFoundError("Policy namespace does not exist")

        key = (policy.namespace, policy.name)

        if key in self.policies:
            raise ValidationError("NetworkPolicy already exists")

        self.policies[key] = policy

    def get_service(self, namespace: str, name: str) -> Service:
        try:
            return self.services[(namespace, name)]
        except KeyError as exc:
            raise ResourceNotFoundError(
                f"Service {namespace}/{name} not found"
            ) from exc

    def get_pod(self, namespace: str, name: str) -> Pod:
        try:
            return self.pods[(namespace, name)]
        except KeyError as exc:
            raise ResourceNotFoundError(
                f"Pod {namespace}/{name} not found"
            ) from exc

    # --------------------------------------------------------
    # SERVICE ENDPOINT DISCOVERY
    # --------------------------------------------------------

    def endpoints(self, service: Service) -> list[Endpoint]:
        result = []

        for pod in self.pods.values():
            if pod.namespace != service.namespace:
                continue

            if not pod.matches(service.selector):
                continue

            for service_port in service.ports:
                result.append(
                    Endpoint(
                        pod_name=pod.name,
                        ip=pod.ip,
                        port=service_port.target_port,
                        ready=pod.ready
                    )
                )

        return result

    def ready_endpoints(self, service: Service) -> list[Endpoint]:
        return [
            endpoint
            for endpoint in self.endpoints(service)
            if endpoint.ready
        ]

    # --------------------------------------------------------
    # KUBERNETES DNS
    # --------------------------------------------------------

    def service_dns(
        self,
        service_name: str,
        namespace: str,
        short: bool = False
    ) -> str:

        self.get_service(namespace, service_name)

        if short:
            return f"{service_name}.{namespace}"

        return (
            f"{service_name}.{namespace}.svc.{self.domain}"
        )

    def resolve_dns(self, hostname: str) -> str:
        parts = hostname.rstrip(".").split(".")

        if len(parts) < 2:
            raise DNSResolutionError("Incomplete Service DNS name")

        service_name = parts[0]
        namespace = parts[1]

        if len(parts) > 2:
            if parts[2] != "svc":
                raise DNSResolutionError("Invalid Service DNS suffix")

            if len(parts) >= 4 and ".".join(parts[3:]) != self.domain:
                raise DNSResolutionError("Unknown cluster DNS domain")

        service = self.get_service(namespace, service_name)
        return service.cluster_ip

    # --------------------------------------------------------
    # NETWORK POLICY EVALUATION
    # --------------------------------------------------------

    def _peer_matches(
        self,
        peer: PeerRule,
        source: Pod
    ) -> bool:

        if peer.ip_block:
            return ipaddress.ip_address(source.ip) in (
                ipaddress.ip_network(peer.ip_block, strict=False)
            )

        namespace = self.namespaces[source.namespace]

        namespace_match = all(
            namespace.labels.get(key) == value
            for key, value in peer.namespace_selector.items()
        )

        pod_match = all(
            source.labels.get(key) == value
            for key, value in peer.pod_selector.items()
        )

        return namespace_match and pod_match

    @staticmethod
    def _port_matches(
        rules: list[PortRule],
        port: int,
        protocol: Protocol
    ) -> bool:

        return any(
            rule.port == port and rule.protocol == protocol
            for rule in rules
        )

    def _direction_allowed(
        self,
        source: Pod,
        destination: Pod,
        port: int,
        protocol: Protocol,
        direction: PolicyDirection
    ) -> bool:

        if direction == PolicyDirection.INGRESS:
            target = destination
            peer_pod = source
        else:
            target = source
            peer_pod = destination

        selecting = [
            policy
            for policy in self.policies.values()
            if policy.namespace == target.namespace
            and target.matches(policy.pod_selector)
            and direction in policy.policy_types
        ]

        # No selecting policy means this direction is unrestricted.
        if not selecting:
            return True

        # Policies are additive: any matching rule permits traffic.
        for policy in selecting:
            peers = (
                policy.ingress_from
                if direction == PolicyDirection.INGRESS
                else policy.egress_to
            )

            ports = (
                policy.ingress_ports
                if direction == PolicyDirection.INGRESS
                else policy.egress_ports
            )

            # An empty peer list matches no peers.
            peer_allowed = any(
                self._peer_matches(peer, peer_pod)
                for peer in peers
            )

            # An empty port list means all ports.
            port_allowed = (
                not ports
                or self._port_matches(ports, port, protocol)
            )

            if peer_allowed and port_allowed:
                return True

        return False

    def can_connect(
        self,
        source: Pod,
        destination: Pod,
        port: int,
        protocol: Protocol = Protocol.TCP
    ) -> bool:

        validate_port(port)

        if not destination.ready:
            return False

        if port not in destination.ports:
            return False

        ingress_allowed = self._direction_allowed(
            source,
            destination,
            port,
            protocol,
            PolicyDirection.INGRESS
        )

        egress_allowed = self._direction_allowed(
            source,
            destination,
            port,
            protocol,
            PolicyDirection.EGRESS
        )

        return ingress_allowed and egress_allowed

    # --------------------------------------------------------
    # SERVICE ROUTING
    # --------------------------------------------------------

    def route_service(
        self,
        namespace: str,
        service_name: str,
        service_port: int,
        source: Optional[Pod] = None
    ) -> Endpoint:

        service = self.get_service(namespace, service_name)

        selected_port = next(
            (
                p for p in service.ports
                if p.port == service_port
            ),
            None
        )

        if selected_port is None:
            raise RoutingError("Service port not found")

        endpoints = self.ready_endpoints(service)

        if not endpoints:
            raise RoutingError("Service has no ready endpoints")

        candidates = [
            endpoint
            for endpoint in endpoints
            if endpoint.port == selected_port.target_port
        ]

        if not candidates:
            raise RoutingError("No matching ready endpoint")

        # Deterministic selection for reproducible simulation.
        endpoint = candidates[0]

        if source is not None:
            destination = self.get_pod(
                namespace,
                endpoint.pod_name
            )

            if not self.can_connect(
                source,
                destination,
                endpoint.port,
                selected_port.protocol
            ):
                raise RoutingError("NetworkPolicy blocked traffic")

        return endpoint

    # --------------------------------------------------------
    # INGRESS ROUTING
    # --------------------------------------------------------

    def route_ingress(
        self,
        namespace: str,
        host: str,
        path: str,
        source: Optional[Pod] = None
    ) -> Endpoint:

        matching_rules = [
            rule
            for ingress in self.ingresses.values()
            if ingress.namespace == namespace
            for rule in ingress.rules
            if rule.host == host
        ]

        if not matching_rules:
            raise RoutingError("No matching Ingress hostname")

        matching_paths = [
            ingress_path
            for rule in matching_rules
            for ingress_path in rule.paths
            if path == ingress_path.path
            or path.startswith(
                ingress_path.path.rstrip("/") + "/"
            )
        ]

        if not matching_paths:
            raise RoutingError("No matching Ingress path")

        # Longest path wins.
        selected = max(
            matching_paths,
            key=lambda item: len(item.path)
        )

        return self.route_service(
            namespace,
            selected.service_name,
            selected.service_port,
            source
        )

    # --------------------------------------------------------
    # DIAGNOSTICS
    # --------------------------------------------------------

    def diagnostics(self) -> dict:
        report = {
            "namespaces": len(self.namespaces),
            "pods": len(self.pods),
            "ready_pods": sum(
                pod.ready for pod in self.pods.values()
            ),
            "services": len(self.services),
            "ingresses": len(self.ingresses),
            "network_policies": len(self.policies),
            "services_without_endpoints": []
        }

        for service in self.services.values():
            if not self.ready_endpoints(service):
                report["services_without_endpoints"].append(
                    f"{service.namespace}/{service.name}"
                )

        return report


# ============================================================
# DEMONSTRATION
# ============================================================

def build_cluster() -> KubernetesCluster:

    cluster = KubernetesCluster()

    cluster.add_namespace(
        Namespace("frontend", {"environment": "production"})
    )

    cluster.add_namespace(
        Namespace("backend", {"environment": "production"})
    )

    cluster.add_namespace(
        Namespace("database", {"environment": "production"})
    )

    cluster.add_pod(
        Pod(
            "web-1",
            "frontend",
            "10.244.1.10",
            {"app": "web"},
            {8080}
        )
    )

    cluster.add_pod(
        Pod(
            "api-1",
            "backend",
            "10.244.2.10",
            {"app": "api"},
            {8080}
        )
    )

    cluster.add_pod(
        Pod(
            "api-2",
            "backend",
            "10.244.2.11",
            {"app": "api"},
            {8080}
        )
    )

    cluster.add_pod(
        Pod(
            "postgres-1",
            "database",
            "10.244.3.10",
            {"app": "postgres"},
            {5432}
        )
    )

    cluster.add_service(
        Service(
            "web-service",
            "frontend",
            {"app": "web"},
            ServiceType.CLUSTER_IP,
            [ServicePort("http", 80, 8080)],
            "10.96.0.10"
        )
    )

    cluster.add_service(
        Service(
            "api-service",
            "backend",
            {"app": "api"},
            ServiceType.CLUSTER_IP,
            [ServicePort("http", 80, 8080)],
            "10.96.0.20"
        )
    )

    cluster.add_service(
        Service(
            "database-service",
            "database",
            {"app": "postgres"},
            ServiceType.CLUSTER_IP,
            [ServicePort("postgres", 5432, 5432)],
            "10.96.0.30"
        )
    )

    cluster.add_ingress(
        Ingress(
            "application-ingress",
            "frontend",
            [
                IngressRule(
                    "app.example.com",
                    [
                        IngressPath(
                            "/",
                            "web-service",
                            80
                        )
                    ]
                )
            ],
            {"app.example.com"}
        )
    )

    # Database accepts traffic only from API Pods.
    cluster.add_network_policy(
        NetworkPolicy(
            name="database-ingress",
            namespace="database",
            pod_selector={"app": "postgres"},
            policy_types={PolicyDirection.INGRESS},
            ingress_from=[
                PeerRule(
                    namespace_selector={
                        "environment": "production"
                    },
                    pod_selector={"app": "api"}
                )
            ],
            ingress_ports=[
                PortRule(5432, Protocol.TCP)
            ]
        )
    )

    return cluster


def main() -> None:

    cluster = build_cluster()

    print("\n=== KUBERNETES NETWORKING SIMULATOR ===")

    api_service = cluster.get_service(
        "backend",
        "api-service"
    )

    print("\n1. Service Discovery")

    for endpoint in cluster.endpoints(api_service):
        print(
            f"Endpoint: {endpoint.ip}:{endpoint.port} "
            f"Ready={endpoint.ready}"
        )

    print("\n2. Kubernetes DNS")

    dns = cluster.service_dns(
        "api-service",
        "backend"
    )

    print("FQDN:", dns)
    print("Resolved IP:", cluster.resolve_dns(dns))

    print("\n3. Service Routing")

    endpoint = cluster.route_service(
        "backend",
        "api-service",
        80
    )

    print(
        f"Service routed to {endpoint.ip}:{endpoint.port}"
    )

    print("\n4. Ingress Routing")

    ingress_endpoint = cluster.route_ingress(
        "frontend",
        "app.example.com",
        "/"
    )

    print(
        f"Ingress routed to "
        f"{ingress_endpoint.ip}:{ingress_endpoint.port}"
    )

    print("\n5. NetworkPolicy Evaluation")

    api_pod = cluster.get_pod("backend", "api-1")
    web_pod = cluster.get_pod("frontend", "web-1")
    database_pod = cluster.get_pod("database", "postgres-1")

    print(
        "API -> Database:",
        cluster.can_connect(
            api_pod,
            database_pod,
            5432
        )
    )

    print(
        "Web -> Database:",
        cluster.can_connect(
            web_pod,
            database_pod,
            5432
        )
    )

    print("\n6. Failure Handling")

    try:
        cluster.route_service(
            "backend",
            "api-service",
            9999
        )
    except KubernetesNetworkingError as exc:
        print("Expected failure:", exc)

    try:
        cluster.resolve_dns(
            "unknown.backend.svc.cluster.local"
        )
    except KubernetesNetworkingError as exc:
        print("Expected DNS failure:", exc)

    print("\n7. Cluster Diagnostics")

    print(
        json.dumps(
            cluster.diagnostics(),
            indent=2
        )
    )

    print("\n8. Assertions")

    assert cluster.resolve_dns(dns) == "10.96.0.20"

    assert cluster.can_connect(
        api_pod,
        database_pod,
        5432
    )

    assert not cluster.can_connect(
        web_pod,
        database_pod,
        5432
    )

    assert len(cluster.ready_endpoints(api_service)) == 2

    print("All networking assertions passed.")


if __name__ == "__main__":
    main()
