import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;

/**
 * Enterprise GitOps deployment and governance system.
 *
 * Java 17 implementation.
 *
 * Domain components:
 * - GitRepository
 * - GitRevision
 * - Application
 * - Manifest
 * - Resource
 * - DeploymentPolicy
 * - Cluster
 * - ReconciliationService
 * - HealthService
 * - DeploymentAudit
 *
 * No third-party dependencies.
 */

public class GitOpsEnterprise {

    enum ResourceKind {
        DEPLOYMENT,
        SERVICE,
        CONFIG_MAP
    }

    enum SyncMode {
        AUTOMATIC,
        MANUAL
    }

    enum DeploymentState {
        PENDING,
        RECONCILING,
        HEALTHY,
        DEGRADED,
        FAILED
    }

    enum ChangeType {
        CREATED,
        UPDATED,
        UNCHANGED,
        DELETED
    }

    static class GitOpsException extends RuntimeException {
        GitOpsException(String message) {
            super(message);
        }
    }

    static class ManifestException extends GitOpsException {
        ManifestException(String message) {
            super(message);
        }
    }

    static class DeploymentException extends GitOpsException {
        DeploymentException(String message) {
            super(message);
        }
    }

    record GitRevision(
        String commitId,
        String branch,
        String message,
        Instant timestamp,
        String manifestHash,
        long sequence
    ) {}

    record ResourceIdentity(
        String namespace,
        ResourceKind kind,
        String name
    ) {
        ResourceIdentity {
            Objects.requireNonNull(namespace);
            Objects.requireNonNull(kind);
            Objects.requireNonNull(name);

            if (namespace.isBlank() || name.isBlank()) {
                throw new ManifestException(
                    "Resource identity cannot be empty."
                );
            }
        }

        @Override
        public String toString() {
            return namespace + "/" + kind + "/" + name;
        }
    }

    record Resource(
        ResourceIdentity identity,
        String image,
        int replicas,
        int availableReplicas,
        Map<String, String> configuration
    ) {
        Resource {
            Objects.requireNonNull(identity);

            if (replicas < 0 || replicas > 1000) {
                throw new ManifestException(
                    "Replica count outside permitted range."
                );
            }

            if (availableReplicas < 0) {
                throw new ManifestException(
                    "Available replicas cannot be negative."
                );
            }

            configuration = Collections.unmodifiableMap(
                new LinkedHashMap<>(configuration)
            );

            if (identity.kind() == ResourceKind.DEPLOYMENT) {
                if (image == null || image.isBlank()) {
                    throw new ManifestException(
                        "Deployment image is mandatory."
                    );
                }

                if (image.endsWith(":latest")) {
                    throw new ManifestException(
                        "Mutable image tags are prohibited."
                    );
                }
            }
        }

        String fingerprint() {
            String content = identity + "|" +
                image + "|" +
                replicas + "|" +
                availableReplicas + "|" +
                configuration;

            return hash(content);
        }
    }

    record Application(
        String name,
        String repository,
        String branch,
        String namespace,
        String manifestPath
    ) {
        Application {
            if (
                name == null || name.isBlank() ||
                repository == null || !repository.startsWith("https://") ||
                branch == null || branch.isBlank() ||
                namespace == null || namespace.isBlank() ||
                manifestPath == null || manifestPath.isBlank()
            ) {
                throw new IllegalArgumentException(
                    "Invalid application configuration."
                );
            }
        }
    }

    record DeploymentPolicy(
        SyncMode syncMode,
        boolean prune,
        boolean selfHeal,
        boolean requireHealthy,
        int minimumApprovals,
        boolean requirePinnedImages
    ) {
        DeploymentPolicy {
            Objects.requireNonNull(syncMode);

            if (minimumApprovals < 0) {
                throw new IllegalArgumentException(
                    "Approval count cannot be negative."
                );
            }
        }
    }

    record Change(
        ResourceIdentity identity,
        ChangeType type
    ) {}

    record HealthResult(
        boolean healthy,
        List<String> failures
    ) {
        HealthResult {
            failures = List.copyOf(failures);
        }
    }

    record DeploymentAudit(
        GitRevision revision,
        DeploymentState state,
        List<Change> changes,
        Instant timestamp,
        String error
    ) {
        DeploymentAudit {
            changes = List.copyOf(changes);
        }
    }

    static String hash(String value) {
        try {
            MessageDigest digest =
                MessageDigest.getInstance("SHA-256");

            byte[] bytes = digest.digest(
                value.getBytes(StandardCharsets.UTF_8)
            );

            StringBuilder result = new StringBuilder();

            for (byte item : bytes) {
                result.append(
                    String.format("%02x", item)
                );
            }

            return result.toString();

        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException(
                "SHA-256 is unavailable.",
                exception
            );
        }
    }

    static final class Manifest {

        private final List<Resource> resources;

        Manifest(List<Resource> resources) {
            if (resources == null || resources.isEmpty()) {
                throw new ManifestException(
                    "Manifest cannot be empty."
                );
            }

            Set<ResourceIdentity> identities = new HashSet<>();

            for (Resource resource : resources) {
                if (!identities.add(resource.identity())) {
                    throw new ManifestException(
                        "Duplicate resource: " + resource.identity()
                    );
                }
            }

            this.resources = List.copyOf(resources);
        }

        List<Resource> resources() {
            return resources;
        }

        String hash() {
            StringBuilder content = new StringBuilder();

            resources.stream()
                .sorted((a, b) ->
                    a.identity().toString().compareTo(
                        b.identity().toString()
                    )
                )
                .forEach(resource ->
                    content.append(resource.fingerprint())
                );

            return GitOpsEnterprise.hash(
                content.toString()
            );
        }
    }

    static final class GitRepository {

        private record Commit(
            GitRevision revision,
            Manifest manifest
        ) {}

        private final String url;

        private final Map<String, List<Commit>> branches =
            new HashMap<>();

        GitRepository(String url) {
            if (url == null || !url.startsWith("https://")) {
                throw new IllegalArgumentException(
                    "Repository must use HTTPS."
                );
            }

            this.url = url;
        }

        synchronized GitRevision commit(
            String branch,
            String message,
            Manifest manifest
        ) {
            if (
                branch == null || branch.isBlank() ||
                message == null || message.isBlank()
            ) {
                throw new IllegalArgumentException(
                    "Branch and message are mandatory."
                );
            }

            List<Commit> commits = branches.computeIfAbsent(
                branch,
                key -> new ArrayList<>()
            );

            long sequence = commits.size() + 1L;

            Instant timestamp = Instant.now();

            String manifestHash = manifest.hash();

            String commitId = hash(
                branch + message + timestamp +
                manifestHash + sequence
            ).substring(0, 12);

            GitRevision revision = new GitRevision(
                commitId,
                branch,
                message,
                timestamp,
                manifestHash,
                sequence
            );

            commits.add(new Commit(revision, manifest));

            return revision;
        }

        synchronized Commit getLatest(String branch) {
            List<Commit> commits = branches.get(branch);

            if (commits == null || commits.isEmpty()) {
                throw new GitOpsException(
                    "No Git revisions exist for branch " + branch
                );
            }

            return commits.get(commits.size() - 1);
        }

        synchronized Commit getRevision(
            String branch,
            String commitId
        ) {
            List<Commit> commits = branches.get(branch);

            if (commits != null) {
                for (Commit commit : commits) {
                    if (commit.revision().commitId().equals(commitId)) {
                        return commit;
                    }
                }
            }

            throw new GitOpsException(
                "Git revision not found: " + commitId
            );
        }

        String url() {
            return url;
        }
    }

    static final class Cluster {

        private Map<ResourceIdentity, Resource> resources =
            new LinkedHashMap<>();

        private Map<ResourceIdentity, String> owners =
            new HashMap<>();

        synchronized Map<ResourceIdentity, Resource> snapshot() {
            return new LinkedHashMap<>(resources);
        }

        synchronized Map<ResourceIdentity, String> ownerSnapshot() {
            return new HashMap<>(owners);
        }

        synchronized void restore(
            Map<ResourceIdentity, Resource> resourceSnapshot,
            Map<ResourceIdentity, String> ownerSnapshot
        ) {
            resources = new LinkedHashMap<>(resourceSnapshot);
            owners = new HashMap<>(ownerSnapshot);
        }

        synchronized Change apply(
            String application,
            Resource desired
        ) {
            ResourceIdentity identity = desired.identity();

            Resource current = resources.get(identity);

            ChangeType type;

            if (current == null) {
                type = ChangeType.CREATED;
            } else if (
                !current.fingerprint().equals(
                    desired.fingerprint()
                )
            ) {
                type = ChangeType.UPDATED;
            } else {
                type = ChangeType.UNCHANGED;
            }

            resources.put(identity, desired);
            owners.put(identity, application);

            return new Change(identity, type);
        }

        synchronized List<Change> prune(
            String application,
            Set<ResourceIdentity> desired
        ) {
            List<Change> changes = new ArrayList<>();

            List<ResourceIdentity> deletions = owners.entrySet()
                .stream()
                .filter(entry ->
                    entry.getValue().equals(application) &&
                    !desired.contains(entry.getKey())
                )
                .map(Map.Entry::getKey)
                .toList();

            for (ResourceIdentity identity : deletions) {
                resources.remove(identity);
                owners.remove(identity);

                changes.add(
                    new Change(identity, ChangeType.DELETED)
                );
            }

            return changes;
        }

        synchronized Optional<Resource> get(
            ResourceIdentity identity
        ) {
            return Optional.ofNullable(resources.get(identity));
        }

        synchronized void simulateDrift(
            ResourceIdentity identity,
            int replicas
        ) {
            Resource current = resources.get(identity);

            if (current == null) {
                throw new GitOpsException(
                    "Resource not found: " + identity
                );
            }

            resources.put(
                identity,
                new Resource(
                    identity,
                    current.image(),
                    replicas,
                    current.availableReplicas(),
                    current.configuration()
                )
            );
        }

        synchronized Map<ResourceIdentity, Resource> getResources() {
            return Collections.unmodifiableMap(
                new LinkedHashMap<>(resources)
            );
        }
    }

    static final class HealthService {

        HealthResult evaluate(Manifest manifest) {
            List<String> failures = new ArrayList<>();

            for (Resource resource : manifest.resources()) {
                if (
                    resource.identity().kind() ==
                    ResourceKind.DEPLOYMENT
                ) {
                    if (
                        resource.availableReplicas() <
                        resource.replicas()
                    ) {
                        failures.add(
                            resource.identity().name() +
                            ": insufficient available replicas."
                        );
                    }
                }
            }

            return new HealthResult(
                failures.isEmpty(),
                failures
            );
        }
    }

    static final class ReconciliationService {

        private final GitRepository repository;
        private final Cluster cluster;
        private final HealthService healthService;

        private final List<DeploymentAudit> auditHistory =
            new ArrayList<>();

        ReconciliationService(
            GitRepository repository,
            Cluster cluster,
            HealthService healthService
        ) {
            this.repository = repository;
            this.cluster = cluster;
            this.healthService = healthService;
        }

        synchronized DeploymentAudit reconcile(
            Application application,
            DeploymentPolicy policy,
            String requestedCommit
        ) {
            GitRepository.Commit commit;

            if (requestedCommit != null) {
                commit = repository.getRevision(
                    application.branch(),
                    requestedCommit
                );
            } else {
                if (policy.syncMode() == SyncMode.MANUAL) {
                    throw new DeploymentException(
                        "Manual sync requires a selected revision."
                    );
                }

                commit = repository.getLatest(
                    application.branch()
                );
            }

            GitRevision revision = commit.revision();
            Manifest manifest = commit.manifest();

            for (Resource resource : manifest.resources()) {
                if (!resource.identity().namespace().equals(
                    application.namespace()
                )) {
                    throw new ManifestException(
                        "Unauthorized namespace: " +
                        resource.identity()
                    );
                }

                if (
                    policy.requirePinnedImages() &&
                    resource.identity().kind() ==
                    ResourceKind.DEPLOYMENT &&
                    resource.image().contains("@") == false &&
                    resource.image().endsWith(":latest")
                ) {
                    throw new ManifestException(
                        "Image must use a pinned version or digest."
                    );
                }
            }

            Map<ResourceIdentity, Resource> previous =
                cluster.snapshot();

            Map<ResourceIdentity, String> previousOwners =
                cluster.ownerSnapshot();

            List<Change> changes = new ArrayList<>();

            try {
                Set<ResourceIdentity> desiredIdentities =
                    new HashSet<>();

                for (Resource resource : manifest.resources()) {
                    desiredIdentities.add(resource.identity());

                    changes.add(
                        cluster.apply(
                            application.name(),
                            resource
                        )
                    );
                }

                if (policy.prune()) {
                    changes.addAll(
                        cluster.prune(
                            application.name(),
                            desiredIdentities
                        )
                    );
                }

                HealthResult health =
                    healthService.evaluate(manifest);

                if (policy.requireHealthy() && !health.healthy()) {
                    throw new DeploymentException(
                        String.join("; ", health.failures())
                    );
                }

                DeploymentState state = health.healthy()
                    ? DeploymentState.HEALTHY
                    : DeploymentState.DEGRADED;

                DeploymentAudit audit = new DeploymentAudit(
                    revision,
                    state,
                    changes,
                    Instant.now(),
                    null
                );

                auditHistory.add(audit);

                return audit;

            } catch (RuntimeException exception) {
                cluster.restore(previous, previousOwners);

                DeploymentAudit failed = new DeploymentAudit(
                    revision,
                    DeploymentState.FAILED,
                    changes,
                    Instant.now(),
                    exception.getMessage()
                );

                auditHistory.add(failed);

                throw new DeploymentException(
                    "Deployment transaction failed: " +
                    exception.getMessage()
                );
            }
        }

        List<String> detectDrift(Application application) {
            Manifest desired = repository.getLatest(
                application.branch()
            ).manifest();

            List<String> drift = new ArrayList<>();

            for (Resource resource : desired.resources()) {
                Optional<Resource> actual =
                    cluster.get(resource.identity());

                if (actual.isEmpty()) {
                    drift.add("MISSING: " + resource.identity());
                } else if (
                    !actual.get().fingerprint().equals(
                        resource.fingerprint()
                    )
                ) {
                    drift.add("MODIFIED: " + resource.identity());
                }
            }

            return drift;
        }

        Optional<DeploymentAudit> selfHeal(
            Application application,
            DeploymentPolicy policy
        ) {
            if (!policy.selfHeal()) {
                return Optional.empty();
            }

            if (detectDrift(application).isEmpty()) {
                return Optional.empty();
            }

            return Optional.of(
                reconcile(application, policy, null)
            );
        }

        DeploymentAudit rollback(
            Application application,
            DeploymentPolicy policy,
            String previousCommit
        ) {
            return reconcile(
                application,
                policy,
                previousCommit
            );
        }

        List<DeploymentAudit> history() {
            return List.copyOf(auditHistory);
        }
    }

    static Manifest createManifest(int replicas) {
        Resource deployment = new Resource(
            new ResourceIdentity(
                "production",
                ResourceKind.DEPLOYMENT,
                "customer-api"
            ),
            "registry.example.com/customer:v3.2.0",
            replicas,
            replicas,
            Map.of("port", "8080")
        );

        Resource service = new Resource(
            new ResourceIdentity(
                "production",
                ResourceKind.SERVICE,
                "customer-service"
            ),
            null,
            1,
            1,
            Map.of(
                "port", "80",
                "targetPort", "8080"
            )
        );

        Resource config = new Resource(
            new ResourceIdentity(
                "production",
                ResourceKind.CONFIG_MAP,
                "customer-config"
            ),
            null,
            1,
            1,
            Map.of("environment", "production")
        );

        return new Manifest(
            List.of(deployment, service, config)
        );
    }

    static void printAudit(DeploymentAudit audit) {
        System.out.println(
            "Revision: " + audit.revision().commitId()
        );

        System.out.println(
            "State: " + audit.state()
        );

        for (Change change : audit.changes()) {
            System.out.println(
                change.identity() + " -> " + change.type()
            );
        }

        if (audit.error() != null) {
            System.out.println("Error: " + audit.error());
        }
    }

    public static void main(String[] args) {
        try {
            GitRepository repository = new GitRepository(
                "https://git.example.com/platform/customer-gitops.git"
            );

            Cluster cluster = new Cluster();

            HealthService healthService = new HealthService();

            ReconciliationService service =
                new ReconciliationService(
                    repository,
                    cluster,
                    healthService
                );

            Application application = new Application(
                "customer-api",
                repository.url(),
                "main",
                "production",
                "applications/customer-api"
            );

            DeploymentPolicy policy = new DeploymentPolicy(
                SyncMode.AUTOMATIC,
                true,
                true,
                true,
                2,
                true
            );

            System.out.println("\n1. Create Git revision");

            GitRevision first = repository.commit(
                "main",
                "Deploy customer API v3.2.0",
                createManifest(3)
            );

            System.out.println(first);

            System.out.println("\n2. Initial reconciliation");

            printAudit(
                service.reconcile(
                    application,
                    policy,
                    null
                )
            );

            System.out.println("\n3. Idempotency verification");

            printAudit(
                service.reconcile(
                    application,
                    policy,
                    null
                )
            );

            ResourceIdentity deploymentIdentity =
                new ResourceIdentity(
                    "production",
                    ResourceKind.DEPLOYMENT,
                    "customer-api"
                );

            System.out.println("\n4. Simulate configuration drift");

            cluster.simulateDrift(
                deploymentIdentity,
                1
            );

            System.out.println(
                service.detectDrift(application)
            );

            System.out.println("\n5. Self-healing");

            service.selfHeal(
                application,
                policy
            ).ifPresent(
                GitOpsEnterprise::printAudit
            );

            System.out.println("\n6. Updated deployment");

            GitRevision second = repository.commit(
                "main",
                "Scale customer API",
                createManifest(5)
            );

            System.out.println(second);

            printAudit(
                service.reconcile(
                    application,
                    policy,
                    null
                )
            );

            System.out.println("\n7. Rollback");

            printAudit(
                service.rollback(
                    application,
                    policy,
                    first.commitId()
                )
            );

            System.out.println("\n8. Actual cluster resources");

            cluster.getResources().forEach(
                (identity, resource) ->
                    System.out.println(
                        identity +
                        " replicas=" + resource.replicas() +
                        " image=" + resource.image()
                    )
            );

            System.out.println("\n9. Deployment audit history");

            for (DeploymentAudit audit : service.history()) {
                System.out.println(
                    audit.revision().commitId() +
                    " " + audit.state() +
                    " " + audit.timestamp()
                );
            }

        } catch (GitOpsException | IllegalArgumentException exception) {
            System.err.println(
                "GitOps operation failed: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
