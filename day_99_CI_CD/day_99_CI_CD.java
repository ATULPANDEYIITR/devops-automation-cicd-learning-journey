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
import java.util.regex.Pattern;

/*
 * Enterprise Kubernetes CI/CD Governance Engine.
 *
 * Java 17
 *
 * Models:
 * - Immutable application and deployment specifications
 * - Environment-specific deployment policies
 * - Required automated checks
 * - Container registry publishing
 * - Vulnerability acceptance rules
 * - Kubernetes rollout state transitions
 * - Deployment history and rollback
 * - Structured pipeline audit events
 */

public class KubernetesCICD {

    enum Environment {
        DEVELOPMENT,
        STAGING,
        PRODUCTION
    }

    enum Stage {
        PENDING,
        VALIDATING,
        BUILDING,
        TESTING,
        SECURITY_SCANNING,
        PUBLISHING,
        DEPLOYING,
        VERIFYING,
        SUCCEEDED,
        FAILED
    }

    enum DeploymentStatus {
        PROGRESSING,
        READY,
        FAILED,
        ROLLED_BACK
    }

    static class PipelineException extends RuntimeException {
        PipelineException(String message) {
            super(message);
        }
    }

    record Application(
        String name,
        String version,
        String revision,
        String branch,
        int containerPort,
        int replicas
    ) {
        private static final Pattern NAME_PATTERN =
            Pattern.compile("[a-z0-9]([-a-z0-9]*[a-z0-9])?");

        private static final Pattern VERSION_PATTERN =
            Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]{0,63}");

        private static final Pattern REVISION_PATTERN =
            Pattern.compile("[a-f0-9]{7,40}");

        Application {
            Objects.requireNonNull(name);
            Objects.requireNonNull(version);
            Objects.requireNonNull(revision);
            Objects.requireNonNull(branch);

            if (!NAME_PATTERN.matcher(name).matches()) {
                throw new PipelineException("Invalid application name.");
            }

            if (!VERSION_PATTERN.matcher(version).matches()) {
                throw new PipelineException("Invalid application version.");
            }

            if (!REVISION_PATTERN.matcher(revision).matches()) {
                throw new PipelineException("Invalid source revision.");
            }

            if (branch.isBlank()) {
                throw new PipelineException("Source branch is required.");
            }

            if (containerPort < 1 || containerPort > 65535) {
                throw new PipelineException("Invalid container port.");
            }

            if (replicas < 1 || replicas > 100) {
                throw new PipelineException("Invalid replica count.");
            }
        }
    }

    record Image(
        String reference,
        String digest,
        String sourceRevision
    ) {}

    record SecurityReport(
        boolean completed,
        int critical,
        int high,
        int medium
    ) {
        SecurityReport {
            if (critical < 0 || high < 0 || medium < 0) {
                throw new PipelineException(
                    "Vulnerability counts cannot be negative."
                );
            }
        }
    }

    record DeploymentPolicy(
        Environment environment,
        String namespace,
        String registry,
        Set<String> requiredChecks,
        int minimumReplicas,
        boolean allowMediumVulnerabilities
    ) {
        DeploymentPolicy {
            Objects.requireNonNull(environment);
            Objects.requireNonNull(namespace);
            Objects.requireNonNull(registry);

            requiredChecks = Set.copyOf(requiredChecks);

            if (!namespace.matches("[a-z0-9-]+")) {
                throw new PipelineException("Invalid namespace.");
            }

            if (!registry.matches("[a-z0-9.-]+(?::[0-9]+)?")) {
                throw new PipelineException("Invalid registry.");
            }

            if (requiredChecks.isEmpty()) {
                throw new PipelineException("Required checks cannot be empty.");
            }

            if (minimumReplicas < 1) {
                throw new PipelineException("Minimum replicas must be positive.");
            }
        }

        void validateSource(Application app) {
            if (
                environment == Environment.PRODUCTION &&
                !app.branch().equals("main")
            ) {
                throw new PipelineException(
                    "Production deployments require main."
                );
            }
        }

        void evaluateChecks(Map<String, Boolean> checks) {
            for (String required : requiredChecks) {
                if (!Boolean.TRUE.equals(checks.get(required))) {
                    throw new PipelineException(
                        "Required check failed: " + required
                    );
                }
            }
        }

        void evaluateSecurity(SecurityReport report) {
            if (!report.completed()) {
                throw new PipelineException("Security scan is incomplete.");
            }

            if (report.critical() > 0 || report.high() > 0) {
                throw new PipelineException(
                    "Critical or high vulnerability detected."
                );
            }

            if (!allowMediumVulnerabilities && report.medium() > 0) {
                throw new PipelineException(
                    "Medium vulnerability policy violation."
                );
            }
        }
    }

    static final class ImageRegistry {
        private final Map<String, Image> images = new HashMap<>();

        synchronized Image publish(String reference, String revision) {
            String digest = Integer.toHexString(
                Objects.hash(reference, revision, UUID.randomUUID())
            );

            // Each published image is addressed by an immutable digest.
            Image image = new Image(
                reference + "@sha256:" + digest,
                "sha256:" + digest,
                revision
            );

            images.put(image.reference(), image);

            return image;
        }

        synchronized boolean contains(Image image) {
            return images.containsKey(image.reference());
        }
    }

    static final class Deployment {
        private final UUID id;
        private final String application;
        private final String namespace;
        private final Image image;
        private final int replicas;
        private int readyReplicas;
        private int revision;
        private DeploymentStatus status;
        private final Instant createdAt;

        Deployment(
            String application,
            String namespace,
            Image image,
            int replicas,
            int revision
        ) {
            this.id = UUID.randomUUID();
            this.application = application;
            this.namespace = namespace;
            this.image = image;
            this.replicas = replicas;
            this.revision = revision;
            this.readyReplicas = 0;
            this.status = DeploymentStatus.PROGRESSING;
            this.createdAt = Instant.now();
        }

        Deployment copy() {
            Deployment copy = new Deployment(
                application,
                namespace,
                image,
                replicas,
                revision
            );

            copy.readyReplicas = readyReplicas;
            copy.status = status;

            return copy;
        }

        void markReady() {
            readyReplicas = replicas;
            status = DeploymentStatus.READY;
        }

        void markFailed() {
            status = DeploymentStatus.FAILED;
        }

        UUID id() {
            return id;
        }

        String application() {
            return application;
        }

        String namespace() {
            return namespace;
        }

        Image image() {
            return image;
        }

        int replicas() {
            return replicas;
        }

        int readyReplicas() {
            return readyReplicas;
        }

        int revision() {
            return revision;
        }

        DeploymentStatus status() {
            return status;
        }

        Instant createdAt() {
            return createdAt;
        }

        void setRevision(int revision) {
            this.revision = revision;
        }
    }

    static final class KubernetesService {
        private final Map<String, Deployment> active = new HashMap<>();

        private final Map<String, List<Deployment>> history =
            new HashMap<>();

        private int nextRevision = 1;

        private String key(String namespace, String application) {
            return namespace + "/" + application;
        }

        synchronized Deployment deploy(
            Application app,
            DeploymentPolicy policy,
            Image image,
            boolean simulateFailure
        ) {
            String key = key(policy.namespace(), app.name());

            Deployment previous = active.get(key);

            if (previous != null) {
                history.computeIfAbsent(
                    key,
                    ignored -> new ArrayList<>()
                ).add(previous.copy());
            }

            int revision = previous == null
                ? 1
                : previous.revision() + 1;

            Deployment deployment = new Deployment(
                app.name(),
                policy.namespace(),
                image,
                app.replicas(),
                revision
            );

            active.put(key, deployment);

            if (simulateFailure) {
                deployment.markFailed();
                throw new PipelineException(
                    "Kubernetes rollout did not complete."
                );
            }

            deployment.markReady();

            return deployment.copy();
        }

        synchronized Deployment rollback(
            String namespace,
            String application
        ) {
            String key = key(namespace, application);

            List<Deployment> deployments = history.get(key);

            if (deployments == null || deployments.isEmpty()) {
                throw new PipelineException(
                    "No previous deployment is available."
                );
            }

            Deployment current = active.get(key);

            Deployment restored =
                deployments.remove(deployments.size() - 1);

            restored.setRevision(current.revision() + 1);
            restored.markReady();

            active.put(key, restored);

            return restored.copy();
        }

        synchronized Deployment get(
            String namespace,
            String application
        ) {
            Deployment deployment = active.get(
                key(namespace, application)
            );

            if (deployment == null) {
                throw new PipelineException("Deployment not found.");
            }

            return deployment.copy();
        }
    }

    record AuditEvent(
        Instant timestamp,
        String runId,
        Stage stage,
        String message
    ) {}

    static final class PipelineRun {
        private final String id = UUID.randomUUID().toString();
        private final List<AuditEvent> events = new ArrayList<>();
        private Stage stage = Stage.PENDING;
        private Image image;
        private Deployment deployment;
        private String error;

        void transition(Stage next, String message) {
            stage = next;

            events.add(new AuditEvent(
                Instant.now(),
                id,
                next,
                message
            ));

            System.out.println(
                "[PIPELINE] " + id + " -> " + next + ": " + message
            );
        }

        String id() {
            return id;
        }

        Stage stage() {
            return stage;
        }

        Image image() {
            return image;
        }

        String error() {
            return error;
        }

        List<AuditEvent> events() {
            return Collections.unmodifiableList(events);
        }
    }

    static final class DeploymentService {
        private final DeploymentPolicy policy;
        private final ImageRegistry registry;
        private final KubernetesService kubernetes;
        private final Map<String, PipelineRun> runs = new HashMap<>();

        DeploymentService(
            DeploymentPolicy policy,
            ImageRegistry registry,
            KubernetesService kubernetes
        ) {
            this.policy = policy;
            this.registry = registry;
            this.kubernetes = kubernetes;
        }

        PipelineRun execute(
            Application app,
            Map<String, Boolean> checks,
            SecurityReport report,
            boolean deploymentFailure
        ) {
            PipelineRun run = new PipelineRun();
            runs.put(run.id(), run);

            try {
                run.transition(Stage.VALIDATING, "Validating application.");

                policy.validateSource(app);

                run.transition(Stage.BUILDING, "Preparing container image.");

                String tag = policy.registry() + "/" +
                    app.name() + ":" + app.version();

                run.transition(Stage.TESTING, "Evaluating automated checks.");

                policy.evaluateChecks(checks);

                run.transition(
                    Stage.SECURITY_SCANNING,
                    "Evaluating vulnerability report."
                );

                policy.evaluateSecurity(report);

                run.transition(
                    Stage.PUBLISHING,
                    "Publishing immutable image."
                );

                Image image = registry.publish(tag, app.revision());

                if (!registry.contains(image)) {
                    throw new PipelineException(
                        "Registry image verification failed."
                    );
                }

                run.image = image;

                run.transition(
                    Stage.DEPLOYING,
                    "Applying Kubernetes deployment."
                );

                Deployment deployment = kubernetes.deploy(
                    app,
                    policy,
                    image,
                    deploymentFailure
                );

                run.transition(
                    Stage.VERIFYING,
                    "Checking rollout readiness."
                );

                if (
                    deployment.status() != DeploymentStatus.READY ||
                    deployment.readyReplicas() < policy.minimumReplicas()
                ) {
                    throw new PipelineException(
                        "Deployment readiness requirements failed."
                    );
                }

                run.deployment = deployment;

                run.transition(
                    Stage.SUCCEEDED,
                    "Application successfully deployed."
                );

            } catch (RuntimeException error) {
                run.error = error.getMessage();

                run.transition(
                    Stage.FAILED,
                    error.getMessage()
                );
            }

            return run;
        }

        Deployment rollback(String application) {
            return kubernetes.rollback(
                policy.namespace(),
                application
            );
        }

        PipelineRun getRun(String id) {
            PipelineRun run = runs.get(id);

            if (run == null) {
                throw new PipelineException("Pipeline run not found.");
            }

            return run;
        }
    }

    public static void main(String[] args) {
        DeploymentPolicy policy = new DeploymentPolicy(
            Environment.PRODUCTION,
            "production",
            "registry.example.com",
            Set.of("unit", "integration", "security"),
            2,
            true
        );

        ImageRegistry registry = new ImageRegistry();
        KubernetesService kubernetes = new KubernetesService();

        DeploymentService service = new DeploymentService(
            policy,
            registry,
            kubernetes
        );

        Application first = new Application(
            "customer-api",
            "1.0.0",
            "a1b2c3d4e5f6",
            "main",
            8080,
            3
        );

        Map<String, Boolean> passingChecks = Map.of(
            "unit", true,
            "integration", true,
            "security", true
        );

        SecurityReport cleanReport = new SecurityReport(
            true, 0, 0, 2
        );

        PipelineRun firstRun = service.execute(
            first,
            passingChecks,
            cleanReport,
            false
        );

        if (firstRun.stage() != Stage.SUCCEEDED) {
            throw new PipelineException(firstRun.error());
        }

        Application second = new Application(
            "customer-api",
            "2.0.0",
            "b1c2d3e4f5a6",
            "main",
            8080,
            3
        );

        PipelineRun failedRun = service.execute(
            second,
            passingChecks,
            cleanReport,
            true
        );

        if (failedRun.stage() != Stage.FAILED) {
            throw new PipelineException("Failure test was not enforced.");
        }

        Deployment restored = service.rollback("customer-api");

        System.out.println("\nRESTORED DEPLOYMENT");
        System.out.println("Image: " + restored.image().reference());
        System.out.println("Revision: " + restored.revision());
        System.out.println("Ready replicas: " + restored.readyReplicas());

        PipelineRun rejected = service.execute(
            first,
            Map.of(
                "unit", true,
                "integration", false,
                "security", true
            ),
            cleanReport,
            false
        );

        if (
            rejected.stage() != Stage.FAILED ||
            rejected.image() != null
        ) {
            throw new PipelineException("Test gate failed.");
        }

        PipelineRun insecure = service.execute(
            first,
            passingChecks,
            new SecurityReport(true, 1, 0, 0),
            false
        );

        if (insecure.stage() != Stage.FAILED) {
            throw new PipelineException("Security gate failed.");
        }

        System.out.println("\nAll enterprise pipeline tests passed.");
    }
}
