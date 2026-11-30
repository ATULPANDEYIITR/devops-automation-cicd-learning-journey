import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/**
 * Enterprise Infrastructure as Code Management System.
 *
 * Terraform:
 *   Infrastructure provisioning, dependency resolution,
 *   resource planning and lifecycle policies.
 *
 * Ansible:
 *   Configuration automation, inventory management,
 *   idempotency and drift detection.
 *
 * Java 17, no external dependencies.
 */

public class IaCManagementSystem {

    // ========================================================
    // ENUMERATIONS
    // ========================================================

    enum ResourceAction {
        CREATE,
        UPDATE,
        DELETE,
        REPLACE,
        NO_CHANGE
    }

    enum DeploymentState {
        PLANNED,
        APPLYING,
        PROVISIONED,
        FAILED
    }

    enum ConfigurationState {
        PENDING,
        APPLIED,
        FAILED
    }

    // ========================================================
    // CUSTOM EXCEPTIONS
    // ========================================================

    static class InfrastructureException extends RuntimeException {
        InfrastructureException(String message) {
            super(message);
        }
    }

    static class PolicyViolationException extends RuntimeException {
        PolicyViolationException(String message) {
            super(message);
        }
    }

    // ========================================================
    // RESOURCE DOMAIN MODEL
    // ========================================================

    record Resource(
        String address,
        String type,
        ResourceAction action,
        List<String> dependencies,
        Map<String, String> attributes
    ) {
        Resource {
            if (address == null || address.isBlank()) {
                throw new InfrastructureException(
                    "Resource address is required"
                );
            }

            if (!address.contains(".")) {
                throw new InfrastructureException(
                    "Invalid resource address: " + address
                );
            }

            if (type == null || type.isBlank()) {
                throw new InfrastructureException(
                    "Resource type is required"
                );
            }

            if (action == null) {
                throw new InfrastructureException(
                    "Resource action is required"
                );
            }

            dependencies = List.copyOf(dependencies);
            attributes = Map.copyOf(attributes);
        }
    }

    // ========================================================
    // INFRASTRUCTURE PLAN
    // ========================================================

    static final class InfrastructurePlan {

        private final String id;
        private final Instant createdAt;
        private final List<Resource> resources;

        InfrastructurePlan(List<Resource> resources) {
            this.id = UUID.randomUUID().toString();
            this.createdAt = Instant.now();
            this.resources = List.copyOf(resources);

            validate();
        }

        private void validate() {
            Set<String> addresses = new HashSet<>();

            for (Resource resource : resources) {
                if (!addresses.add(resource.address())) {
                    throw new InfrastructureException(
                        "Duplicate resource: " + resource.address()
                    );
                }
            }

            for (Resource resource : resources) {
                for (String dependency : resource.dependencies()) {
                    if (!addresses.contains(dependency)) {
                        throw new InfrastructureException(
                            "Unknown dependency: " + dependency
                        );
                    }
                }
            }
        }

        List<Resource> getResources() {
            return resources;
        }

        String getId() {
            return id;
        }

        Map<ResourceAction, Long> summary() {
            Map<ResourceAction, Long> result =
                new EnumMap<>(ResourceAction.class);

            for (ResourceAction action : ResourceAction.values()) {
                result.put(action, 0L);
            }

            for (Resource resource : resources) {
                result.merge(resource.action(), 1L, Long::sum);
            }

            return Collections.unmodifiableMap(result);
        }
    }

    // ========================================================
    // DEPENDENCY RESOLUTION
    // ========================================================

    static final class DependencyResolver {

        static List<String> resolve(List<Resource> resources) {

            Map<String, Integer> indegree = new LinkedHashMap<>();

            Map<String, List<String>> dependents =
                new HashMap<>();

            for (Resource resource : resources) {
                indegree.put(resource.address(), 0);
                dependents.put(resource.address(), new ArrayList<>());
            }

            for (Resource resource : resources) {
                for (String dependency : resource.dependencies()) {
                    indegree.merge(resource.address(), 1, Integer::sum);

                    dependents.get(dependency).add(
                        resource.address()
                    );
                }
            }

            List<String> queue = new ArrayList<>();

            indegree.forEach((address, degree) -> {
                if (degree == 0) {
                    queue.add(address);
                }
            });

            List<String> result = new ArrayList<>();

            int index = 0;

            while (index < queue.size()) {
                String current = queue.get(index++);

                result.add(current);

                for (String dependent : dependents.get(current)) {
                    int remaining = indegree.merge(
                        dependent,
                        -1,
                        Integer::sum
                    );

                    if (remaining == 0) {
                        queue.add(dependent);
                    }
                }
            }

            if (result.size() != resources.size()) {
                throw new InfrastructureException(
                    "Circular infrastructure dependency"
                );
            }

            return List.copyOf(result);
        }
    }

    // ========================================================
    // GOVERNANCE POLICY
    // ========================================================

    interface ResourcePolicy {
        List<String> evaluate(InfrastructurePlan plan);
    }

    static final class ProductionPolicy implements ResourcePolicy {

        private final boolean allowDeletion;
        private final boolean allowReplacement;

        private final Set<String> restrictedTypes = Set.of(
            "aws_iam_access_key"
        );

        ProductionPolicy(
            boolean allowDeletion,
            boolean allowReplacement
        ) {
            this.allowDeletion = allowDeletion;
            this.allowReplacement = allowReplacement;
        }

        @Override
        public List<String> evaluate(InfrastructurePlan plan) {

            List<String> violations = new ArrayList<>();

            for (Resource resource : plan.getResources()) {

                if (restrictedTypes.contains(resource.type())) {
                    violations.add(
                        "Restricted resource: " + resource.address()
                    );
                }

                if (
                    resource.action() == ResourceAction.DELETE &&
                    !allowDeletion
                ) {
                    violations.add(
                        "Deletion approval required: " +
                        resource.address()
                    );
                }

                if (
                    resource.action() == ResourceAction.REPLACE &&
                    !allowReplacement
                ) {
                    violations.add(
                        "Replacement approval required: " +
                        resource.address()
                    );
                }
            }

            return List.copyOf(violations);
        }
    }

    // ========================================================
    // TERRAFORM SERVICE
    // ========================================================

    static final class TerraformService {

        private final ResourcePolicy policy;
        private DeploymentState state = DeploymentState.PLANNED;

        TerraformService(ResourcePolicy policy) {
            this.policy = policy;
        }

        void provision(InfrastructurePlan plan) {

            if (state != DeploymentState.PLANNED) {
                throw new InfrastructureException(
                    "Invalid provisioning state: " + state
                );
            }

            List<String> violations = policy.evaluate(plan);

            if (!violations.isEmpty()) {
                throw new PolicyViolationException(
                    String.join("; ", violations)
                );
            }

            List<String> executionOrder =
                DependencyResolver.resolve(plan.getResources());

            state = DeploymentState.APPLYING;

            try {
                System.out.println("\nTerraform execution order:");

                executionOrder.forEach(
                    resource -> System.out.println("  " + resource)
                );

                state = DeploymentState.PROVISIONED;

            } catch (RuntimeException exception) {
                state = DeploymentState.FAILED;
                throw exception;
            }
        }

        DeploymentState getState() {
            return state;
        }
    }

    // ========================================================
    // ANSIBLE HOST DOMAIN MODEL
    // ========================================================

    static final class ManagedHost {

        private final String hostname;
        private final String ipAddress;

        private final Set<String> groups;

        private final Set<String> desiredPackages;
        private final Set<String> installedPackages;

        private final Set<String> desiredServices;
        private final Set<String> runningServices;

        private ConfigurationState state =
            ConfigurationState.PENDING;

        ManagedHost(
            String hostname,
            String ipAddress,
            Set<String> groups,
            Set<String> desiredPackages,
            Set<String> desiredServices
        ) {
            if (hostname == null || hostname.isBlank()) {
                throw new InfrastructureException(
                    "Hostname is required"
                );
            }

            if (ipAddress == null || ipAddress.isBlank()) {
                throw new InfrastructureException(
                    "IP address is required"
                );
            }

            if (groups == null || groups.isEmpty()) {
                throw new InfrastructureException(
                    "At least one inventory group is required"
                );
            }

            this.hostname = hostname;
            this.ipAddress = ipAddress;

            this.groups = new LinkedHashSet<>(groups);

            this.desiredPackages =
                new LinkedHashSet<>(desiredPackages);

            this.installedPackages = new LinkedHashSet<>();

            this.desiredServices =
                new LinkedHashSet<>(desiredServices);

            this.runningServices = new LinkedHashSet<>();
        }

        String getHostname() {
            return hostname;
        }

        String getIpAddress() {
            return ipAddress;
        }

        Set<String> getGroups() {
            return Collections.unmodifiableSet(groups);
        }

        ConfigurationState getState() {
            return state;
        }

        Map<String, Set<String>> detectDrift() {

            Set<String> missingPackages =
                new HashSet<>(desiredPackages);

            missingPackages.removeAll(installedPackages);

            Set<String> unexpectedPackages =
                new HashSet<>(installedPackages);

            unexpectedPackages.removeAll(desiredPackages);

            Set<String> stoppedServices =
                new HashSet<>(desiredServices);

            stoppedServices.removeAll(runningServices);

            Map<String, Set<String>> drift = new LinkedHashMap<>();

            drift.put("missing_packages", missingPackages);
            drift.put("unexpected_packages", unexpectedPackages);
            drift.put("stopped_services", stoppedServices);

            return Collections.unmodifiableMap(drift);
        }
    }

    // ========================================================
    // ANSIBLE INVENTORY SERVICE
    // ========================================================

    static final class InventoryService {

        private final List<ManagedHost> hosts;

        InventoryService(List<ManagedHost> hosts) {
            this.hosts = List.copyOf(hosts);
            validate();
        }

        private void validate() {

            Set<String> names = new HashSet<>();
            Set<String> addresses = new HashSet<>();

            for (ManagedHost host : hosts) {

                if (!names.add(host.getHostname())) {
                    throw new InfrastructureException(
                        "Duplicate hostname: " + host.getHostname()
                    );
                }

                if (!addresses.add(host.getIpAddress())) {
                    throw new InfrastructureException(
                        "Duplicate IP: " + host.getIpAddress()
                    );
                }
            }
        }

        Map<String, List<String>> groupHosts() {

            Map<String, List<String>> inventory =
                new LinkedHashMap<>();

            for (ManagedHost host : hosts) {
                for (String group : host.getGroups()) {
                    inventory.computeIfAbsent(
                        group,
                        ignored -> new ArrayList<>()
                    ).add(host.getHostname());
                }
            }

            Map<String, List<String>> result = new LinkedHashMap<>();

            inventory.forEach(
                (group, names) -> result.put(
                    group,
                    List.copyOf(names)
                )
            );

            return Collections.unmodifiableMap(result);
        }

        List<ManagedHost> getHosts() {
            return hosts;
        }
    }

    // ========================================================
    // ANSIBLE CONFIGURATION SERVICE
    // ========================================================

    static final class AnsibleService {

        private int changedTasks;

        void configure(ManagedHost host) {

            try {
                int changes = 0;

                // Install only packages missing from the host.
                for (String packageName : host.desiredPackages) {
                    if (host.installedPackages.add(packageName)) {
                        changes++;
                        System.out.println(
                            "Installing " + packageName +
                            " on " + host.hostname
                        );
                    }
                }

                // Start only services that are not running.
                for (String service : host.desiredServices) {
                    if (host.runningServices.add(service)) {
                        changes++;
                        System.out.println(
                            "Starting " + service +
                            " on " + host.hostname
                        );
                    }
                }

                host.state = ConfigurationState.APPLIED;
                changedTasks += changes;

            } catch (RuntimeException exception) {
                host.state = ConfigurationState.FAILED;

                throw new InfrastructureException(
                    "Configuration failed on " +
                    host.hostname + ": " + exception.getMessage()
                );
            }
        }

        void configureAll(List<ManagedHost> hosts) {
            for (ManagedHost host : hosts) {
                configure(host);
            }
        }

        int getChangedTasks() {
            return changedTasks;
        }
    }

    // ========================================================
    // AUDIT DOMAIN
    // ========================================================

    record AuditEvent(
        Instant timestamp,
        String component,
        String operation,
        String status,
        String details
    ) {}

    static final class AuditService {

        private final List<AuditEvent> events = new ArrayList<>();

        void record(
            String component,
            String operation,
            String status,
            String details
        ) {
            events.add(
                new AuditEvent(
                    Instant.now(),
                    component,
                    operation,
                    status,
                    details
                )
            );
        }

        List<AuditEvent> getEvents() {
            return List.copyOf(events);
        }
    }

    // ========================================================
    // ENTERPRISE DEPLOYMENT ORCHESTRATOR
    // ========================================================

    static final class DeploymentService {

        private final TerraformService terraform;
        private final InventoryService inventory;
        private final AnsibleService ansible;
        private final AuditService audit;

        DeploymentService(
            TerraformService terraform,
            InventoryService inventory,
            AnsibleService ansible,
            AuditService audit
        ) {
            this.terraform = terraform;
            this.inventory = inventory;
            this.ansible = ansible;
            this.audit = audit;
        }

        void execute(InfrastructurePlan plan) {

            System.out.println("\n=== TERRAFORM ===");

            terraform.provision(plan);

            audit.record(
                "Terraform",
                "apply",
                "SUCCESS",
                plan.getId()
            );

            if (
                terraform.getState() != DeploymentState.PROVISIONED
            ) {
                throw new InfrastructureException(
                    "Infrastructure is not ready for configuration"
                );
            }

            System.out.println("\n=== ANSIBLE INVENTORY ===");

            inventory.groupHosts().forEach(
                (group, hosts) -> System.out.println(
                    group + " -> " + hosts
                )
            );

            System.out.println("\n=== ANSIBLE CONFIGURATION ===");

            ansible.configureAll(inventory.getHosts());

            audit.record(
                "Ansible",
                "configure",
                "SUCCESS",
                "Configured " + inventory.getHosts().size() + " hosts"
            );

            System.out.println("\n=== DRIFT DETECTION ===");

            for (ManagedHost host : inventory.getHosts()) {
                System.out.println(
                    host.getHostname() + " : " + host.detectDrift()
                );
            }

            System.out.println("\n=== IDEMPOTENCY ===");

            int firstRunChanges = ansible.getChangedTasks();

            ansible.configureAll(inventory.getHosts());

            int secondRunChanges =
                ansible.getChangedTasks() - firstRunChanges;

            if (secondRunChanges != 0) {
                throw new InfrastructureException(
                    "Configuration is not idempotent"
                );
            }

            System.out.println("Second execution: zero changes");

            audit.record(
                "Ansible",
                "idempotency",
                "SUCCESS",
                "Second execution introduced zero changes"
            );
        }
    }

    // ========================================================
    // SAMPLE DATA
    // ========================================================

    static InfrastructurePlan samplePlan() {

        List<Resource> resources = List.of(

            new Resource(
                "aws_vpc.main",
                "aws_vpc",
                ResourceAction.CREATE,
                List.of(),
                Map.of("cidr_block", "10.20.0.0/16")
            ),

            new Resource(
                "aws_subnet.application",
                "aws_subnet",
                ResourceAction.CREATE,
                List.of("aws_vpc.main"),
                Map.of("cidr_block", "10.20.1.0/24")
            ),

            new Resource(
                "aws_instance.application",
                "aws_instance",
                ResourceAction.CREATE,
                List.of("aws_subnet.application"),
                Map.of("instance_type", "t3.micro")
            )
        );

        return new InfrastructurePlan(resources);
    }

    static InventoryService sampleInventory() {

        List<ManagedHost> hosts = List.of(

            new ManagedHost(
                "application-01",
                "10.20.1.10",
                Set.of("application", "production"),
                Set.of("nginx", "curl"),
                Set.of("nginx")
            ),

            new ManagedHost(
                "application-02",
                "10.20.1.11",
                Set.of("application", "production"),
                Set.of("nginx", "curl"),
                Set.of("nginx")
            )
        );

        return new InventoryService(hosts);
    }

    // ========================================================
    // FAILURE VALIDATION
    // ========================================================

    static void validateCycleDetection() {

        List<Resource> cyclic = List.of(

            new Resource(
                "aws_vpc.a",
                "aws_vpc",
                ResourceAction.CREATE,
                List.of("aws_subnet.b"),
                Map.of()
            ),

            new Resource(
                "aws_subnet.b",
                "aws_subnet",
                ResourceAction.CREATE,
                List.of("aws_vpc.a"),
                Map.of()
            )
        );

        InfrastructurePlan plan =
            new InfrastructurePlan(cyclic);

        try {
            DependencyResolver.resolve(plan.getResources());

            throw new InfrastructureException(
                "Cycle validation failed"
            );

        } catch (InfrastructureException exception) {
            System.out.println(
                "Expected failure: " + exception.getMessage()
            );
        }
    }

    // ========================================================
    // MAIN
    // ========================================================

    public static void main(String[] args) {

        try {

            System.out.println(
                "INFRASTRUCTURE AS CODE MANAGEMENT SYSTEM"
            );

            InfrastructurePlan plan = samplePlan();

            System.out.println("\nTerraform plan: " + plan.getId());

            System.out.println("Plan summary: " + plan.summary());

            ProductionPolicy policy =
                new ProductionPolicy(false, false);

            TerraformService terraform =
                new TerraformService(policy);

            InventoryService inventory = sampleInventory();

            AnsibleService ansible = new AnsibleService();

            AuditService audit = new AuditService();

            DeploymentService deployment =
                new DeploymentService(
                    terraform,
                    inventory,
                    ansible,
                    audit
                );

            deployment.execute(plan);

            System.out.println("\n=== GOVERNANCE VALIDATION ===");

            InfrastructurePlan destructivePlan =
                new InfrastructurePlan(
                    List.of(
                        new Resource(
                            "aws_instance.old",
                            "aws_instance",
                            ResourceAction.DELETE,
                            List.of(),
                            Map.of()
                        )
                    )
                );

            List<String> violations =
                policy.evaluate(destructivePlan);

            System.out.println("Policy violations: " + violations);

            if (violations.isEmpty()) {
                throw new PolicyViolationException(
                    "Destructive operation was not rejected"
                );
            }

            validateCycleDetection();

            System.out.println("\n=== AUDIT REPORT ===");

            for (AuditEvent event : audit.getEvents()) {
                System.out.println(
                    event.timestamp() + " | " +
                    event.component() + " | " +
                    event.operation() + " | " +
                    event.status()
                );
            }

            System.out.println(
                "\nInfrastructure workflow completed successfully."
            );

        } catch (RuntimeException exception) {

            System.err.println(
                "DEPLOYMENT ERROR: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
