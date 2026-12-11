import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;

/*
 * Enterprise Argo CD application governance and deployment engine.
 *
 * Java 17.
 *
 * Implements:
 * - Application and ApplicationProject domain types
 * - Git repository revision management
 * - Resource specification and identity
 * - Sync policies and automated reconciliation
 * - Drift detection
 * - Health evaluation
 * - Sync waves
 * - Pruning
 * - Transactional in-memory deployment staging
 * - Deployment history and audit events
 *
 * No external dependencies.
 */

public class ArgoCDGovernance {

    enum SyncStatus {
        SYNCED,
        OUT_OF_SYNC,
        UNKNOWN
    }

    enum HealthStatus {
        HEALTHY,
        PROGRESSING,
        DEGRADED,
        SUSPENDED,
        MISSING,
        UNKNOWN
    }

    enum OperationStatus {
        SUCCEEDED,
        RUNNING,
        FAILED
    }

    enum ResourceKind {
        DEPLOYMENT,
        SERVICE,
        CONFIG_MAP,
        SECRET,
        INGRESS,
        PERSISTENT_VOLUME_CLAIM
    }

    static class ArgoException extends RuntimeException {
        ArgoException(String message) {
            super(message);
        }
    }

    static class AuthorizationException extends ArgoException {
        AuthorizationException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ArgoException {
        ValidationException(String message) {
            super(message);
        }
    }

    record ResourceKey(
        String group,
        String version,
        ResourceKind kind,
        String namespace,
        String name
    ) {
        ResourceKey {
            Objects.requireNonNull(group);
            Objects.requireNonNull(version);
            Objects.requireNonNull(kind);

            requireText(namespace, "namespace");
            requireText(name, "resource name");
        }
    }

    record Resource(
        ResourceKey key,
        Map<String, String> specification,
        int wave
    ) {
        Resource {
            Objects.requireNonNull(key);

            specification = Map.copyOf(specification);

            if (wave < -100 || wave > 100) {
                throw new ValidationException("Invalid sync wave");
            }

            if (specification.isEmpty()) {
                throw new ValidationException(
                    "Resource specification cannot be empty"
                );
            }
        }
    }

    record SyncPolicy(
        boolean automated,
        boolean prune,
        boolean selfHeal,
        boolean allowEmpty,
        int retryLimit
    ) {
        SyncPolicy {
            if (prune && !automated) {
                throw new ValidationException(
                    "Automated pruning requires automated sync"
                );
            }

            if (retryLimit < 0 || retryLimit > 10) {
                throw new ValidationException("Invalid retry limit");
            }
        }
    }

    record DeploymentRecord(
        String revision,
        String status,
        Instant timestamp,
        int resourcesApplied,
        int changes,
        String message
    ) {}

    record DriftReport(
        Set<ResourceKey> missing,
        Set<ResourceKey> modified,
        Set<ResourceKey> extra
    ) {
        boolean hasDrift() {
            return !missing.isEmpty()
                || !modified.isEmpty()
                || !extra.isEmpty();
        }

        int count(boolean includeExtra) {
            return missing.size()
                + modified.size()
                + (includeExtra ? extra.size() : 0);
        }
    }

    interface ResourceHealthEvaluator {
        HealthStatus evaluate(Resource resource);
    }

    static class GitRepository {
        private final String url;

        private final Map<String, List<Resource>> revisions =
            new HashMap<>();

        GitRepository(String url) {
            this.url = requireText(url, "repository URL");
        }

        String getUrl() {
            return url;
        }

        synchronized void addRevision(
            String revision,
            List<Resource> resources
        ) {
            requireText(revision, "revision");

            List<Resource> snapshot = List.copyOf(resources);

            Set<ResourceKey> identities = new HashSet<>();

            for (Resource resource : snapshot) {
                if (!identities.add(resource.key())) {
                    throw new ValidationException(
                        "Duplicate resource identity"
                    );
                }
            }

            revisions.put(revision, snapshot);
        }

        synchronized List<Resource> checkout(String revision) {
            List<Resource> resources = revisions.get(revision);

            if (resources == null) {
                throw new ValidationException(
                    "Unknown Git revision: " + revision
                );
            }

            return List.copyOf(resources);
        }
    }

    static class ApplicationProject {
        private final String name;
        private final Set<String> repositories;
        private final Set<String> namespaces;
        private final Set<ResourceKind> kinds;

        ApplicationProject(
            String name,
            Set<String> repositories,
            Set<String> namespaces,
            Set<ResourceKind> kinds
        ) {
            this.name = requireText(name, "project name");
            this.repositories = Set.copyOf(repositories);
            this.namespaces = Set.copyOf(namespaces);
            this.kinds = Set.copyOf(kinds);
        }

        String getName() {
            return name;
        }

        void authorize(
            GitRepository repository,
            List<Resource> resources
        ) {
            if (!repositories.contains(repository.getUrl())) {
                throw new AuthorizationException(
                    "Repository is not permitted"
                );
            }

            for (Resource resource : resources) {
                if (!namespaces.contains(resource.key().namespace())) {
                    throw new AuthorizationException(
                        "Namespace access denied"
                    );
                }

                if (!kinds.contains(resource.key().kind())) {
                    throw new AuthorizationException(
                        "Resource kind is not permitted"
                    );
                }
            }
        }
    }

    static class DefaultHealthEvaluator
        implements ResourceHealthEvaluator {

        @Override
        public HealthStatus evaluate(Resource resource) {
            String readiness = resource.specification()
                .getOrDefault("readiness", "Progressing");

            try {
                return HealthStatus.valueOf(
                    readiness.toUpperCase()
                );
            } catch (IllegalArgumentException exception) {
                return HealthStatus.UNKNOWN;
            }
        }
    }

    static class Application {
        private final String name;
        private final String destinationNamespace;
        private final GitRepository repository;
        private final ApplicationProject project;
        private final SyncPolicy policy;
        private final ResourceHealthEvaluator healthEvaluator;

        private String targetRevision;

        private Map<ResourceKey, Resource> desired =
            new LinkedHashMap<>();

        private Map<ResourceKey, Resource> live =
            new LinkedHashMap<>();

        private Map<ResourceKey, HealthStatus> health =
            new HashMap<>();

        private final List<DeploymentRecord> history =
            new ArrayList<>();

        private SyncStatus syncStatus = SyncStatus.UNKNOWN;
        private HealthStatus healthStatus = HealthStatus.UNKNOWN;

        private OperationStatus operationStatus =
            OperationStatus.SUCCEEDED;

        private String lastError;

        private boolean operationActive;

        Application(
            String name,
            String destinationNamespace,
            GitRepository repository,
            ApplicationProject project,
            String targetRevision,
            SyncPolicy policy,
            ResourceHealthEvaluator healthEvaluator
        ) {
            this.name = requireText(name, "application name");

            this.destinationNamespace =
                requireText(destinationNamespace, "destination");

            this.repository = Objects.requireNonNull(repository);
            this.project = Objects.requireNonNull(project);
            this.policy = Objects.requireNonNull(policy);

            this.healthEvaluator =
                Objects.requireNonNull(healthEvaluator);

            this.targetRevision =
                requireText(targetRevision, "target revision");

            loadDesiredState(targetRevision);
        }

        private Map<ResourceKey, Resource> validateResources(
            List<Resource> resources
        ) {
            project.authorize(repository, resources);

            if (resources.isEmpty() && !policy.allowEmpty()) {
                throw new ValidationException(
                    "Empty application is not allowed"
                );
            }

            Map<ResourceKey, Resource> validated =
                new LinkedHashMap<>();

            for (Resource resource : resources) {
                if (!resource.key().namespace()
                    .equals(destinationNamespace)) {
                    throw new ValidationException(
                        "Resource namespace mismatch"
                    );
                }

                if (validated.putIfAbsent(
                    resource.key(), resource
                ) != null) {
                    throw new ValidationException(
                        "Duplicate resource identity"
                    );
                }
            }

            return validated;
        }

        private void loadDesiredState(String revision) {
            desired = validateResources(
                repository.checkout(revision)
            );
        }

        synchronized DriftReport detectDrift() {
            Set<ResourceKey> missing = new HashSet<>();
            Set<ResourceKey> modified = new HashSet<>();
            Set<ResourceKey> extra = new HashSet<>();

            for (var entry : desired.entrySet()) {
                Resource current = live.get(entry.getKey());

                if (current == null) {
                    missing.add(entry.getKey());
                } else if (!entry.getValue().equals(current)) {
                    modified.add(entry.getKey());
                }
            }

            for (ResourceKey key : live.keySet()) {
                if (!desired.containsKey(key)) {
                    extra.add(key);
                }
            }

            return new DriftReport(
                Set.copyOf(missing),
                Set.copyOf(modified),
                Set.copyOf(extra)
            );
        }

        synchronized SyncStatus calculateSyncStatus() {
            syncStatus = detectDrift().hasDrift()
                ? SyncStatus.OUT_OF_SYNC
                : SyncStatus.SYNCED;

            return syncStatus;
        }

        synchronized HealthStatus assessHealth() {
            if (live.isEmpty()) {
                healthStatus = HealthStatus.MISSING;
                return healthStatus;
            }

            boolean degraded = false;
            boolean missing = false;
            boolean progressing = false;
            boolean suspended = false;
            boolean allHealthy = true;

            for (var entry : live.entrySet()) {
                HealthStatus state = health.getOrDefault(
                    entry.getKey(),
                    HealthStatus.UNKNOWN
                );

                degraded |= state == HealthStatus.DEGRADED;
                missing |= state == HealthStatus.MISSING;
                progressing |= state == HealthStatus.PROGRESSING;
                suspended |= state == HealthStatus.SUSPENDED;

                allHealthy &= state == HealthStatus.HEALTHY;
            }

            if (degraded) healthStatus = HealthStatus.DEGRADED;
            else if (missing) healthStatus = HealthStatus.MISSING;
            else if (progressing) healthStatus = HealthStatus.PROGRESSING;
            else if (suspended) healthStatus = HealthStatus.SUSPENDED;
            else if (allHealthy) healthStatus = HealthStatus.HEALTHY;
            else healthStatus = HealthStatus.UNKNOWN;

            return healthStatus;
        }

        synchronized void setResourceHealth(
            ResourceKey key,
            HealthStatus status
        ) {
            if (!live.containsKey(key)) {
                throw new ValidationException(
                    "Resource does not exist in live state"
                );
            }

            health.put(key, Objects.requireNonNull(status));
            assessHealth();
        }

        synchronized DeploymentRecord synchronize(
            boolean prune,
            boolean dryRun
        ) {
            if (operationActive) {
                throw new ArgoException(
                    "Synchronization already in progress"
                );
            }

            if (prune && !policy.prune()) {
                throw new AuthorizationException(
                    "Pruning is not authorized"
                );
            }

            validateResources(
                new ArrayList<>(desired.values())
            );

            if (desired.isEmpty() && !policy.allowEmpty()) {
                throw new ValidationException(
                    "Empty application is prohibited"
                );
            }

            operationActive = true;
            operationStatus = OperationStatus.RUNNING;

            try {
                DriftReport drift = detectDrift();

                int changes = drift.count(prune);

                if (dryRun) {
                    operationActive = false;
                    operationStatus = OperationStatus.SUCCEEDED;

                    return new DeploymentRecord(
                        targetRevision,
                        "DryRun",
                        Instant.now(),
                        0,
                        changes,
                        "No live resources were changed"
                    );
                }

                // Stage resource operations before replacing live state.
                Map<ResourceKey, Resource> nextLive =
                    new LinkedHashMap<>(live);

                Map<ResourceKey, HealthStatus> nextHealth =
                    new HashMap<>(health);

                List<Resource> ordered = desired.values()
                    .stream()
                    .sorted(
                        Comparator
                            .comparingInt(Resource::wave)
                            .thenComparing(
                                resource -> resource.key().kind()
                            )
                            .thenComparing(
                                resource -> resource.key().name()
                            )
                    )
                    .toList();

                for (Resource resource : ordered) {
                    nextLive.put(resource.key(), resource);

                    nextHealth.putIfAbsent(
                        resource.key(),
                        healthEvaluator.evaluate(resource)
                    );
                }

                if (prune) {
                    nextLive.keySet().removeIf(
                        key -> !desired.containsKey(key)
                    );

                    nextHealth.keySet().removeIf(
                        key -> !desired.containsKey(key)
                    );
                }

                live = nextLive;
                health = nextHealth;

                calculateSyncStatus();
                assessHealth();

                DeploymentRecord record =
                    new DeploymentRecord(
                        targetRevision,
                        "Succeeded",
                        Instant.now(),
                        ordered.size(),
                        changes,
                        "Desired state successfully applied"
                    );

                history.add(record);

                operationStatus = OperationStatus.SUCCEEDED;
                operationActive = false;
                lastError = null;

                return record;

            } catch (RuntimeException exception) {
                operationStatus = OperationStatus.FAILED;
                operationActive = false;
                lastError = exception.getMessage();

                throw exception;
            }
        }

        synchronized DeploymentRecord synchronize() {
            return synchronize(policy.prune(), false);
        }

        synchronized DeploymentRecord reconcile() {
            calculateSyncStatus();

            if (!policy.automated()
                || syncStatus != SyncStatus.OUT_OF_SYNC) {
                return null;
            }

            return synchronize();
        }

        synchronized void updateRevision(String revision) {
            requireText(revision, "revision");

            Map<ResourceKey, Resource> candidate =
                validateResources(repository.checkout(revision));

            String previousRevision = targetRevision;
            Map<ResourceKey, Resource> previousDesired = desired;

            try {
                targetRevision = revision;
                desired = candidate;

                calculateSyncStatus();

                if (policy.automated()) {
                    reconcile();
                }
            } catch (RuntimeException exception) {
                targetRevision = previousRevision;
                desired = previousDesired;
                throw exception;
            }
        }

        synchronized void simulateExternalModification(
            ResourceKey key,
            Map<String, String> specification
        ) {
            Resource current = live.get(key);

            if (current == null) {
                throw new ValidationException(
                    "Resource is not deployed"
                );
            }

            live.put(
                key,
                new Resource(
                    key,
                    specification,
                    current.wave()
                )
            );

            calculateSyncStatus();
        }

        synchronized Map<String, Object> report() {
            DriftReport drift = detectDrift();

            Map<String, Object> result = new LinkedHashMap<>();

            result.put("application", name);
            result.put("project", project.getName());
            result.put("repository", repository.getUrl());
            result.put("revision", targetRevision);
            result.put("destination", destinationNamespace);
            result.put("syncStatus", calculateSyncStatus());
            result.put("healthStatus", assessHealth());
            result.put("desiredResources", desired.size());
            result.put("liveResources", live.size());
            result.put("missingResources", drift.missing().size());
            result.put("modifiedResources", drift.modified().size());
            result.put("extraResources", drift.extra().size());
            result.put("operationStatus", operationStatus);
            result.put("lastError", lastError);
            result.put("history", List.copyOf(history));

            return result;
        }
    }

    private static String requireText(
        String value,
        String field
    ) {
        if (value == null || value.isBlank()) {
            throw new ValidationException(
                field + " is required"
            );
        }

        return value.trim();
    }

    public static void main(String[] args) {
        try {
            String repositoryUrl =
                "https://github.com/example/platform-manifests.git";

            GitRepository repository =
                new GitRepository(repositoryUrl);

            Resource deployment = new Resource(
                new ResourceKey(
                    "apps",
                    "v1",
                    ResourceKind.DEPLOYMENT,
                    "production",
                    "orders-api"
                ),
                Map.of(
                    "replicas", "3",
                    "image", "registry.example.com/orders:3.0",
                    "readiness", "Progressing"
                ),
                0
            );

            Resource config = new Resource(
                new ResourceKey(
                    "",
                    "v1",
                    ResourceKind.CONFIG_MAP,
                    "production",
                    "orders-config"
                ),
                Map.of(
                    "environment", "production",
                    "log_level", "INFO",
                    "readiness", "Healthy"
                ),
                -1
            );

            Resource service = new Resource(
                new ResourceKey(
                    "",
                    "v1",
                    ResourceKind.SERVICE,
                    "production",
                    "orders-api"
                ),
                Map.of(
                    "port", "8080",
                    "readiness", "Healthy"
                ),
                1
            );

            repository.addRevision(
                "release-3",
                List.of(deployment, config, service)
            );

            ApplicationProject project =
                new ApplicationProject(
                    "production-platform",
                    Set.of(repositoryUrl),
                    Set.of("production"),
                    Set.of(
                        ResourceKind.DEPLOYMENT,
                        ResourceKind.CONFIG_MAP,
                        ResourceKind.SERVICE
                    )
                );

            SyncPolicy policy = new SyncPolicy(
                true,
                true,
                true,
                false,
                3
            );

            Application application = new Application(
                "orders-production",
                "production",
                repository,
                project,
                "release-3",
                policy,
                new DefaultHealthEvaluator()
            );

            System.out.println("Initial state: "
                + application.calculateSyncStatus());

            DeploymentRecord deploymentRecord =
                application.synchronize();

            System.out.println("Sync result: "
                + deploymentRecord.status());

            application.setResourceHealth(
                deployment.key(),
                HealthStatus.HEALTHY
            );

            application.setResourceHealth(
                config.key(),
                HealthStatus.HEALTHY
            );

            application.setResourceHealth(
                service.key(),
                HealthStatus.HEALTHY
            );

            System.out.println("Health: "
                + application.assessHealth());

            // Simulate manual drift in the Kubernetes cluster.
            application.simulateExternalModification(
                deployment.key(),
                Map.of(
                    "replicas", "1",
                    "image", "registry.example.com/orders:3.0"
                )
            );

            System.out.println("Drift detected: "
                + application.calculateSyncStatus());

            // Automated reconciliation restores Git desired state.
            DeploymentRecord repair = application.reconcile();

            if (repair != null) {
                System.out.println(
                    "Self-healing: " + repair.status()
                );
            }

            System.out.println("\nEnterprise deployment report:");

            application.report().forEach(
                (key, value) ->
                    System.out.println(key + ": " + value)
            );

        } catch (ArgoException exception) {
            System.err.println(
                "Deployment governance error: "
                + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
