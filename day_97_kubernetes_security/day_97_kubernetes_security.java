import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Collectors;

/**
 * Enterprise Kubernetes Security Governance
 *
 * Java 17
 * No third-party dependencies.
 *
 * Implements:
 * - RBAC domain model
 * - ServiceAccount identity
 * - Role and ClusterRole authorization
 * - Namespace and cluster bindings
 * - Pod security validation
 * - Enterprise policy enforcement
 * - Immutable domain objects
 * - Security auditing
 * - Explicit state transitions
 */

public class KubernetesSecurityGovernance {

    enum SubjectKind {
        USER, GROUP, SERVICE_ACCOUNT
    }

    enum RoleScope {
        NAMESPACE, CLUSTER
    }

    enum Decision {
        ALLOW, DENY
    }

    enum PodState {
        PENDING, ACCEPTED, REJECTED
    }

    static class GovernanceException extends RuntimeException {
        GovernanceException(String message) {
            super(message);
        }
    }

    static class ValidationException extends GovernanceException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class AuthorizationException extends GovernanceException {
        AuthorizationException(String message) {
            super(message);
        }
    }

    static class ResourceException extends GovernanceException {
        ResourceException(String message) {
            super(message);
        }
    }

    static void validateName(String value, String field) {
        if (value == null ||
            value.isBlank() ||
            value.length() > 253 ||
            !value.matches(
                "[a-z0-9](?:[-a-z0-9.]*[a-z0-9])?"
            )) {
            throw new ValidationException(
                "Invalid " + field + ": " + value
            );
        }
    }

    record Subject(
        SubjectKind kind,
        String name,
        String namespace
    ) {
        Subject {
            Objects.requireNonNull(kind);
            validateName(name, "subject name");

            if (kind == SubjectKind.SERVICE_ACCOUNT) {
                validateName(namespace, "ServiceAccount namespace");
            }
        }

        String identity() {
            if (kind == SubjectKind.SERVICE_ACCOUNT) {
                return "system:serviceaccount:" +
                    namespace + ":" + name;
            }

            return name;
        }
    }

    record AccessRequest(
        Subject subject,
        String verb,
        String apiGroup,
        String resource,
        String namespace,
        String resourceName,
        Set<String> groups
    ) {
        AccessRequest {
            Objects.requireNonNull(subject);
            Objects.requireNonNull(verb);
            Objects.requireNonNull(apiGroup);
            Objects.requireNonNull(resource);
            validateName(namespace, "request namespace");

            groups = groups == null
                ? Set.of()
                : Set.copyOf(groups);
        }
    }

    record Rule(
        Set<String> apiGroups,
        Set<String> resources,
        Set<String> verbs,
        Set<String> resourceNames
    ) {
        Rule {
            apiGroups = Set.copyOf(apiGroups);
            resources = Set.copyOf(resources);
            verbs = Set.copyOf(verbs);
            resourceNames = resourceNames == null
                ? Set.of()
                : Set.copyOf(resourceNames);

            if (apiGroups.isEmpty() ||
                resources.isEmpty() ||
                verbs.isEmpty()) {
                throw new ValidationException(
                    "RBAC rule fields cannot be empty"
                );
            }
        }

        boolean matches(AccessRequest request) {
            return (
                verbs.contains("*") ||
                verbs.contains(request.verb())
            ) && (
                apiGroups.contains("*") ||
                apiGroups.contains(request.apiGroup())
            ) && (
                resources.contains("*") ||
                resources.contains(request.resource())
            ) && (
                resourceNames.isEmpty() ||
                resourceNames.contains(request.resourceName())
            );
        }
    }

    interface RoleDefinition {
        String name();
        List<Rule> rules();
        RoleScope scope();
    }

    record Role(
        String name,
        String namespace,
        List<Rule> rules
    ) implements RoleDefinition {

        Role {
            validateName(name, "Role name");
            validateName(namespace, "Role namespace");
            rules = List.copyOf(rules);

            if (rules.isEmpty()) {
                throw new ValidationException(
                    "Role requires at least one rule"
                );
            }
        }

        @Override
        public RoleScope scope() {
            return RoleScope.NAMESPACE;
        }
    }

    record ClusterRole(
        String name,
        List<Rule> rules
    ) implements RoleDefinition {

        ClusterRole {
            validateName(name, "ClusterRole name");
            rules = List.copyOf(rules);

            if (rules.isEmpty()) {
                throw new ValidationException(
                    "ClusterRole requires rules"
                );
            }
        }

        @Override
        public RoleScope scope() {
            return RoleScope.CLUSTER;
        }
    }

    record ServiceAccount(
        String name,
        String namespace,
        boolean automountToken,
        List<String> imagePullSecrets
    ) {
        ServiceAccount {
            validateName(name, "ServiceAccount name");
            validateName(namespace, "namespace");
            imagePullSecrets = List.copyOf(imagePullSecrets);
        }

        String identity() {
            return "system:serviceaccount:" +
                namespace + ":" + name;
        }
    }

    record RoleBinding(
        String name,
        String namespace,
        Set<Subject> subjects,
        RoleScope roleScope,
        String roleName
    ) {
        RoleBinding {
            validateName(name, "RoleBinding name");
            validateName(namespace, "namespace");
            subjects = Set.copyOf(subjects);
            Objects.requireNonNull(roleScope);
            validateName(roleName, "role reference");

            if (subjects.isEmpty()) {
                throw new ValidationException(
                    "RoleBinding requires subjects"
                );
            }
        }
    }

    record ClusterRoleBinding(
        String name,
        Set<Subject> subjects,
        String clusterRoleName
    ) {
        ClusterRoleBinding {
            validateName(name, "ClusterRoleBinding name");
            subjects = Set.copyOf(subjects);
            validateName(clusterRoleName, "ClusterRole reference");

            if (subjects.isEmpty()) {
                throw new ValidationException(
                    "ClusterRoleBinding requires subjects"
                );
            }
        }
    }

    record SecurityContext(
        Integer runAsUser,
        Integer runAsGroup,
        boolean runAsNonRoot,
        boolean readOnlyRootFilesystem,
        boolean allowPrivilegeEscalation,
        boolean privileged,
        Set<String> capabilitiesAdd,
        Set<String> capabilitiesDrop,
        String seccompProfile
    ) {
        SecurityContext {
            capabilitiesAdd = Set.copyOf(capabilitiesAdd);
            capabilitiesDrop = Set.copyOf(capabilitiesDrop);
            Objects.requireNonNull(seccompProfile);
        }
    }

    record Container(
        String name,
        String image,
        SecurityContext securityContext
    ) {
        Container {
            validateName(name, "container name");

            if (image == null || image.isBlank()) {
                throw new ValidationException(
                    "Container image is required"
                );
            }

            Objects.requireNonNull(securityContext);
        }
    }

    record Pod(
        String name,
        String namespace,
        String serviceAccountName,
        SecurityContext securityContext,
        List<Container> containers,
        boolean hostNetwork,
        boolean hostPID,
        boolean hostIPC,
        Boolean automountServiceAccountToken
    ) {
        Pod {
            validateName(name, "Pod name");
            validateName(namespace, "namespace");
            validateName(serviceAccountName, "ServiceAccount");

            Objects.requireNonNull(securityContext);
            containers = List.copyOf(containers);

            if (containers.isEmpty()) {
                throw new ValidationException(
                    "Pod must contain containers"
                );
            }
        }
    }

    record AuthorizationResult(
        Decision decision,
        String reason,
        long policyVersion
    ) {
        boolean allowed() {
            return decision == Decision.ALLOW;
        }
    }

    record AuditEvent(
        String id,
        Instant timestamp,
        String subject,
        String operation,
        String resource,
        String namespace,
        Decision decision,
        String reason,
        long policyVersion
    ) {}

    record AdmissionResult(
        PodState state,
        List<String> violations
    ) {
        AdmissionResult {
            violations = List.copyOf(violations);
        }
    }

    static class AuditService {
        private final List<AuditEvent> events =
            new CopyOnWriteArrayList<>();

        void record(AuditEvent event) {
            events.add(event);
        }

        List<AuditEvent> all() {
            return List.copyOf(events);
        }

        long count(Decision decision) {
            return events.stream()
                .filter(e -> e.decision() == decision)
                .count();
        }
    }

    static class KubernetesRegistry {
        private final Map<String, Role> roles =
            new ConcurrentHashMap<>();

        private final Map<String, ClusterRole> clusterRoles =
            new ConcurrentHashMap<>();

        private final Map<String, ServiceAccount> accounts =
            new ConcurrentHashMap<>();

        private final List<RoleBinding> roleBindings =
            new CopyOnWriteArrayList<>();

        private final List<ClusterRoleBinding> clusterBindings =
            new CopyOnWriteArrayList<>();

        private final AtomicLong policyVersion =
            new AtomicLong(1);

        private String key(String namespace, String name) {
            return namespace + "/" + name;
        }

        void registerRole(Role role) {
            if (roles.putIfAbsent(
                key(role.namespace(), role.name()),
                role
            ) != null) {
                throw new ValidationException("Duplicate Role");
            }

            policyVersion.incrementAndGet();
        }

        void registerClusterRole(ClusterRole role) {
            if (clusterRoles.putIfAbsent(
                role.name(),
                role
            ) != null) {
                throw new ValidationException(
                    "Duplicate ClusterRole"
                );
            }

            policyVersion.incrementAndGet();
        }

        void registerServiceAccount(ServiceAccount account) {
            if (accounts.putIfAbsent(
                key(account.namespace(), account.name()),
                account
            ) != null) {
                throw new ValidationException(
                    "Duplicate ServiceAccount"
                );
            }
        }

        void registerRoleBinding(RoleBinding binding) {
            if (binding.roleScope() == RoleScope.NAMESPACE) {
                if (!roles.containsKey(
                    key(binding.namespace(), binding.roleName())
                )) {
                    throw new ResourceException(
                        "Referenced Role does not exist"
                    );
                }
            } else if (!clusterRoles.containsKey(
                binding.roleName()
            )) {
                throw new ResourceException(
                    "Referenced ClusterRole does not exist"
                );
            }

            boolean duplicate = roleBindings.stream().anyMatch(
                existing ->
                    existing.name().equals(binding.name()) &&
                    existing.namespace().equals(binding.namespace())
            );

            if (duplicate) {
                throw new ValidationException(
                    "Duplicate RoleBinding"
                );
            }

            roleBindings.add(binding);
            policyVersion.incrementAndGet();
        }

        void registerClusterRoleBinding(
            ClusterRoleBinding binding
        ) {
            if (!clusterRoles.containsKey(
                binding.clusterRoleName()
            )) {
                throw new ResourceException(
                    "Referenced ClusterRole does not exist"
                );
            }

            if (clusterBindings.stream().anyMatch(
                existing -> existing.name().equals(binding.name())
            )) {
                throw new ValidationException(
                    "Duplicate ClusterRoleBinding"
                );
            }

            clusterBindings.add(binding);
            policyVersion.incrementAndGet();
        }

        ServiceAccount findServiceAccount(
            String namespace,
            String name
        ) {
            return accounts.get(key(namespace, name));
        }

        List<RoleBinding> roleBindings() {
            return List.copyOf(roleBindings);
        }

        List<ClusterRoleBinding> clusterBindings() {
            return List.copyOf(clusterBindings);
        }

        Role findRole(String namespace, String name) {
            return roles.get(key(namespace, name));
        }

        ClusterRole findClusterRole(String name) {
            return clusterRoles.get(name);
        }

        long version() {
            return policyVersion.get();
        }
    }

    static class RBACAuthorizationService {
        private final KubernetesRegistry registry;
        private final AuditService audit;

        RBACAuthorizationService(
            KubernetesRegistry registry,
            AuditService audit
        ) {
            this.registry = registry;
            this.audit = audit;
        }

        private boolean subjectMatches(
            Subject actual,
            Subject expected,
            Set<String> groups
        ) {
            if (expected.kind() == SubjectKind.USER) {
                return actual.kind() == SubjectKind.USER &&
                    actual.name().equals(expected.name());
            }

            if (expected.kind() == SubjectKind.GROUP) {
                return groups.contains(expected.name());
            }

            return actual.kind() == SubjectKind.SERVICE_ACCOUNT &&
                expected.kind() == SubjectKind.SERVICE_ACCOUNT &&
                actual.name().equals(expected.name()) &&
                actual.namespace().equals(expected.namespace());
        }

        private boolean matchesSubjects(
            Set<Subject> subjects,
            AccessRequest request
        ) {
            return subjects.stream().anyMatch(
                expected -> subjectMatches(
                    request.subject(),
                    expected,
                    request.groups()
                )
            );
        }

        private boolean matchesRules(
            List<Rule> rules,
            AccessRequest request
        ) {
            return rules.stream().anyMatch(
                rule -> rule.matches(request)
            );
        }

        AuthorizationResult authorize(
            AccessRequest request
        ) {
            String grant = null;

            for (RoleBinding binding :
                registry.roleBindings()) {

                if (!binding.namespace().equals(
                    request.namespace()
                )) {
                    continue;
                }

                if (!matchesSubjects(
                    binding.subjects(),
                    request
                )) {
                    continue;
                }

                List<Rule> rules;

                if (binding.roleScope() == RoleScope.NAMESPACE) {
                    Role role = registry.findRole(
                        binding.namespace(),
                        binding.roleName()
                    );

                    rules = role == null
                        ? List.of()
                        : role.rules();
                } else {
                    ClusterRole role = registry.findClusterRole(
                        binding.roleName()
                    );

                    rules = role == null
                        ? List.of()
                        : role.rules();
                }

                if (matchesRules(rules, request)) {
                    grant = "RoleBinding/" + binding.name();
                    break;
                }
            }

            if (grant == null) {
                for (ClusterRoleBinding binding :
                    registry.clusterBindings()) {

                    if (!matchesSubjects(
                        binding.subjects(),
                        request
                    )) {
                        continue;
                    }

                    ClusterRole role =
                        registry.findClusterRole(
                            binding.clusterRoleName()
                        );

                    if (role != null &&
                        matchesRules(role.rules(), request)) {
                        grant = "ClusterRoleBinding/" +
                            binding.name();
                        break;
                    }
                }
            }

            Decision decision = grant == null
                ? Decision.DENY
                : Decision.ALLOW;

            String reason = grant == null
                ? "No matching RBAC rule"
                : "Granted by " + grant;

            audit.record(new AuditEvent(
                UUID.randomUUID().toString(),
                Instant.now(),
                request.subject().identity(),
                request.verb(),
                request.resource(),
                request.namespace(),
                decision,
                reason,
                registry.version()
            ));

            return new AuthorizationResult(
                decision,
                reason,
                registry.version()
            );
        }

        void requireAuthorization(AccessRequest request) {
            AuthorizationResult result = authorize(request);

            if (!result.allowed()) {
                throw new AuthorizationException(
                    "Access denied: " + result.reason()
                );
            }
        }
    }

    static class PodSecurityPolicy {
        List<String> validate(Pod pod) {
            List<String> errors = new ArrayList<>();

            if (pod.hostNetwork()) {
                errors.add("Host networking prohibited");
            }

            if (pod.hostPID()) {
                errors.add("Host PID prohibited");
            }

            if (pod.hostIPC()) {
                errors.add("Host IPC prohibited");
            }

            ServiceAccount account = CURRENT_REGISTRY
                .findServiceAccount(
                    pod.namespace(),
                    pod.serviceAccountName()
                );

            if (account == null) {
                errors.add("ServiceAccount does not exist");
            } else if (
                Boolean.TRUE.equals(
                    pod.automountServiceAccountToken()
                ) &&
                !account.automountToken()
            ) {
                errors.add(
                    "ServiceAccount token mounting override prohibited"
                );
            }

            validateContext(
                pod.securityContext(),
                "Pod",
                errors
            );

            for (Container container : pod.containers()) {
                validateContext(
                    container.securityContext(),
                    "Container/" + container.name(),
                    errors
                );
            }

            return errors.stream().distinct().toList();
        }

        private void validateContext(
            SecurityContext context,
            String location,
            List<String> errors
        ) {
            if (context.privileged()) {
                errors.add(location + ": privileged execution");
            }

            if (context.allowPrivilegeEscalation()) {
                errors.add(
                    location + ": privilege escalation enabled"
                );
            }

            if (!context.runAsNonRoot()) {
                errors.add(location + ": non-root required");
            }

            if (context.runAsUser() == null ||
                context.runAsUser() <= 0) {
                errors.add(location + ": positive UID required");
            }

            if (context.runAsGroup() == null ||
                context.runAsGroup() <= 0) {
                errors.add(location + ": positive GID required");
            }

            if (!context.readOnlyRootFilesystem()) {
                errors.add(location + ": root filesystem writable");
            }

            if (!context.capabilitiesDrop().contains("ALL")) {
                errors.add(location + ": drop ALL capabilities");
            }

            if (!context.capabilitiesAdd().isEmpty()) {
                errors.add(
                    location + ": added capabilities prohibited"
                );
            }

            if (!Set.of("RuntimeDefault", "Localhost")
                .contains(context.seccompProfile())) {
                errors.add(location + ": invalid seccomp profile");
            }
        }
    }

    static KubernetesRegistry CURRENT_REGISTRY;

    static class PodAdmissionService {
        private final PodSecurityPolicy policy;
        private final AuditService audit;
        private final KubernetesRegistry registry;

        PodAdmissionService(
            PodSecurityPolicy policy,
            AuditService audit,
            KubernetesRegistry registry
        ) {
            this.policy = policy;
            this.audit = audit;
            this.registry = registry;
        }

        AdmissionResult admit(Pod pod) {
            List<String> violations = policy.validate(pod);

            PodState state = violations.isEmpty()
                ? PodState.ACCEPTED
                : PodState.REJECTED;

            audit.record(new AuditEvent(
                UUID.randomUUID().toString(),
                Instant.now(),
                "system:serviceaccount:" +
                    pod.namespace() + ":" +
                    pod.serviceAccountName(),
                "admit",
                "pods",
                pod.namespace(),
                violations.isEmpty()
                    ? Decision.ALLOW
                    : Decision.DENY,
                violations.isEmpty()
                    ? "Pod security validation passed"
                    : String.join("; ", violations),
                registry.version()
            ));

            return new AdmissionResult(state, violations);
        }
    }

    static SecurityContext secureContext() {
        return new SecurityContext(
            10001,
            10001,
            true,
            true,
            false,
            false,
            Set.of(),
            Set.of("ALL"),
            "RuntimeDefault"
        );
    }

    static void printAdmission(
        PodAdmissionService service,
        Pod pod
    ) {
        AdmissionResult result = service.admit(pod);

        System.out.println(
            pod.name() + ": " + result.state()
        );

        for (String violation : result.violations()) {
            System.out.println("  - " + violation);
        }
    }

    public static void main(String[] args) {
        try {
            KubernetesRegistry registry =
                new KubernetesRegistry();

            CURRENT_REGISTRY = registry;

            AuditService audit = new AuditService();

            Rule podRead = new Rule(
                Set.of(""),
                Set.of("pods"),
                Set.of("get", "list", "watch"),
                Set.of()
            );

            Rule deploymentRead = new Rule(
                Set.of("apps"),
                Set.of("deployments"),
                Set.of("get", "list", "watch"),
                Set.of()
            );

            registry.registerRole(new Role(
                "pod-reader",
                "production",
                List.of(podRead)
            ));

            registry.registerClusterRole(new ClusterRole(
                "deployment-observer",
                List.of(deploymentRead)
            ));

            ServiceAccount account = new ServiceAccount(
                "api-worker",
                "production",
                false,
                List.of()
            );

            registry.registerServiceAccount(account);

            Subject worker = new Subject(
                SubjectKind.SERVICE_ACCOUNT,
                "api-worker",
                "production"
            );

            registry.registerRoleBinding(new RoleBinding(
                "api-pod-reader",
                "production",
                Set.of(worker),
                RoleScope.NAMESPACE,
                "pod-reader"
            ));

            registry.registerClusterRoleBinding(
                new ClusterRoleBinding(
                    "api-deployment-observer",
                    Set.of(worker),
                    "deployment-observer"
                )
            );

            RBACAuthorizationService authorization =
                new RBACAuthorizationService(
                    registry,
                    audit
                );

            System.out.println("RBAC AUTHORIZATION");

            List<AccessRequest> requests = List.of(
                new AccessRequest(
                    worker, "get", "", "pods",
                    "production", null, Set.of()
                ),
                new AccessRequest(
                    worker, "delete", "", "pods",
                    "production", null, Set.of()
                ),
                new AccessRequest(
                    worker, "get", "apps", "deployments",
                    "production", null, Set.of()
                ),
                new AccessRequest(
                    worker, "get", "", "secrets",
                    "production", null, Set.of()
                )
            );

            for (AccessRequest request : requests) {
                AuthorizationResult result =
                    authorization.authorize(request);

                System.out.printf(
                    "%-8s %-12s %s%n",
                    request.verb(),
                    request.resource(),
                    result.decision()
                );
            }

            PodAdmissionService admission =
                new PodAdmissionService(
                    new PodSecurityPolicy(),
                    audit,
                    registry
                );

            SecurityContext secure = secureContext();

            Pod validPod = new Pod(
                "api-service",
                "production",
                "api-worker",
                secure,
                List.of(new Container(
                    "api",
                    "registry.example.com/api:1.0.0",
                    secure
                )),
                false,
                false,
                false,
                false
            );

            System.out.println("\nPOD ADMISSION");
            printAdmission(admission, validPod);

            SecurityContext insecure = new SecurityContext(
                0,
                0,
                false,
                false,
                true,
                true,
                Set.of("SYS_ADMIN"),
                Set.of(),
                "Unconfined"
            );

            Pod invalidPod = new Pod(
                "unsafe-api",
                "production",
                "api-worker",
                insecure,
                List.of(new Container(
                    "api",
                    "registry.example.com/api:latest",
                    insecure
                )),
                true,
                false,
                false,
                true
            );

            printAdmission(admission, invalidPod);

            System.out.println("\nSERVICE ACCOUNT");
            System.out.println("Identity: " + account.identity());
            System.out.println(
                "Automatic token mounting: " +
                account.automountToken()
            );

            System.out.println("\nAUDIT REPORT");
            System.out.println(
                "Total events: " + audit.all().size()
            );
            System.out.println(
                "Allowed: " + audit.count(Decision.ALLOW)
            );
            System.out.println(
                "Denied: " + audit.count(Decision.DENY)
            );

            // Validate the essential security invariants.
            if (!authorization.authorize(
                new AccessRequest(
                    worker, "get", "", "pods",
                    "production", null, Set.of()
                )
            ).allowed()) {
                throw new GovernanceException(
                    "Expected Pod read permission"
                );
            }

            if (authorization.authorize(
                new AccessRequest(
                    worker, "create", "", "secrets",
                    "production", null, Set.of()
                )
            ).allowed()) {
                throw new GovernanceException(
                    "Unexpected Secret creation permission"
                );
            }

            if (admission.admit(validPod).state()
                != PodState.ACCEPTED) {
                throw new GovernanceException(
                    "Secure Pod was rejected"
                );
            }

            System.out.println(
                "\nALL ENTERPRISE GOVERNANCE TESTS PASSED"
            );

        } catch (GovernanceException error) {
            System.err.println(
                "GOVERNANCE FAILURE: " + error.getMessage()
            );
            System.exit(1);
        }
    }
}
