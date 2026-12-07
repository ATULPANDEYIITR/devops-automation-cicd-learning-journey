import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Enterprise Helm Chart and Release Governance
 *
 * Java 17
 *
 * Domain architecture:
 * - Chart metadata and versions
 * - Values configuration
 * - Environment profiles
 * - Template definitions
 * - Validation services
 * - Deployment policy objects
 * - Approval records
 * - Automated checks
 * - Immutable release snapshots
 * - Release state transitions
 * - Upgrade and rollback services
 * - Release audit history
 *
 * This program models release governance independently of
 * the Kubernetes API and Helm CLI.
 */

public class HelmEnterpriseGovernance {

    enum Environment {
        DEVELOPMENT,
        STAGING,
        PRODUCTION
    }

    enum ChartType {
        APPLICATION,
        LIBRARY
    }

    enum ReleaseStatus {
        PENDING,
        DEPLOYED,
        FAILED,
        SUPERSEDED,
        ROLLED_BACK
    }

    enum CheckStatus {
        PASSED,
        FAILED,
        UNKNOWN
    }

    enum ApprovalDecision {
        APPROVED,
        CHANGES_REQUESTED,
        COMMENTED,
        DISMISSED
    }

    static class HelmException extends RuntimeException {
        HelmException(String message) {
            super(message);
        }
    }

    static class ValidationException extends HelmException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class PolicyException extends HelmException {
        PolicyException(String message) {
            super(message);
        }
    }

    record ChartMetadata(
        String name,
        String version,
        String appVersion,
        String apiVersion,
        String description,
        ChartType type
    ) {
        ChartMetadata {
            Objects.requireNonNull(name);
            Objects.requireNonNull(version);
            Objects.requireNonNull(appVersion);
            Objects.requireNonNull(apiVersion);
            Objects.requireNonNull(type);

            if (!name.matches("[a-z0-9]+(?:-[a-z0-9]+)*")) {
                throw new ValidationException("Invalid chart name");
            }

            if (!version.matches(
                "(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)" +
                "(?:-[0-9A-Za-z.-]+)?(?:\\+[0-9A-Za-z.-]+)?"
            )) {
                throw new ValidationException("Invalid chart version");
            }

            if (!apiVersion.equals("v2")) {
                throw new ValidationException(
                    "Only Helm chart API v2 is supported"
                );
            }

            if (appVersion.isBlank()) {
                throw new ValidationException(
                    "Application version is required"
                );
            }
        }
    }

    record ResourceRequirements(
        String cpuRequest,
        String memoryRequest,
        String cpuLimit,
        String memoryLimit
    ) {
        ResourceRequirements {
            Objects.requireNonNull(cpuRequest);
            Objects.requireNonNull(memoryRequest);
            Objects.requireNonNull(cpuLimit);
            Objects.requireNonNull(memoryLimit);

            if (cpuRequest.isBlank() ||
                memoryRequest.isBlank() ||
                cpuLimit.isBlank() ||
                memoryLimit.isBlank()) {
                throw new ValidationException(
                    "Resource requirements cannot be empty"
                );
            }
        }
    }

    record ImageConfiguration(
        String repository,
        String tag,
        String pullPolicy
    ) {
        ImageConfiguration {
            Objects.requireNonNull(repository);
            Objects.requireNonNull(tag);
            Objects.requireNonNull(pullPolicy);

            if (!repository.matches(
                "[a-zA-Z0-9][a-zA-Z0-9._/-]*"
            )) {
                throw new ValidationException(
                    "Invalid image repository"
                );
            }

            if (!tag.matches("[a-zA-Z0-9_][a-zA-Z0-9_.-]*")) {
                throw new ValidationException("Invalid image tag");
            }

            if (!Set.of(
                "Always",
                "IfNotPresent",
                "Never"
            ).contains(pullPolicy)) {
                throw new ValidationException(
                    "Invalid image pull policy"
                );
            }
        }
    }

    record ServiceConfiguration(
        String type,
        int port,
        int targetPort
    ) {
        ServiceConfiguration {
            if (!Set.of(
                "ClusterIP",
                "NodePort",
                "LoadBalancer"
            ).contains(type)) {
                throw new ValidationException(
                    "Unsupported service type"
                );
            }

            if (port < 1 || port > 65535 ||
                targetPort < 1 || targetPort > 65535) {
                throw new ValidationException(
                    "Service ports must be valid TCP ports"
                );
            }
        }
    }

    record ChartValues(
        int replicaCount,
        ImageConfiguration image,
        ServiceConfiguration service,
        ResourceRequirements resources,
        String environment
    ) {
        ChartValues {
            Objects.requireNonNull(image);
            Objects.requireNonNull(service);
            Objects.requireNonNull(resources);
            Objects.requireNonNull(environment);

            if (replicaCount < 1 || replicaCount > 100) {
                throw new ValidationException(
                    "Replica count must be between 1 and 100"
                );
            }

            if (!Set.of(
                "development",
                "staging",
                "production"
            ).contains(environment)) {
                throw new ValidationException(
                    "Invalid deployment environment"
                );
            }
        }

        ChartValues withReplicas(int replicas) {
            return new ChartValues(
                replicas,
                image,
                service,
                resources,
                environment
            );
        }

        ChartValues withImageTag(String tag) {
            return new ChartValues(
                replicaCount,
                new ImageConfiguration(
                    image.repository(),
                    tag,
                    image.pullPolicy()
                ),
                service,
                resources,
                environment
            );
        }
    }

    record ChartTemplate(
        String filename,
        String resourceKind,
        String description
    ) {
        ChartTemplate {
            if (filename == null ||
                !filename.endsWith(".yaml")) {
                throw new ValidationException(
                    "Template filename must end in .yaml"
                );
            }

            if (resourceKind == null || resourceKind.isBlank()) {
                throw new ValidationException(
                    "Template resource kind is required"
                );
            }
        }
    }

    record Approval(
        String reviewer,
        ApprovalDecision decision,
        boolean authorized,
        boolean stale
    ) {
        Approval {
            Objects.requireNonNull(reviewer);
            Objects.requireNonNull(decision);

            if (reviewer.isBlank()) {
                throw new ValidationException(
                    "Reviewer identity is required"
                );
            }
        }

        boolean isEffectiveApproval() {
            return authorized &&
                !stale &&
                decision == ApprovalDecision.APPROVED;
        }
    }

    record ReleaseCheck(
        String name,
        CheckStatus status,
        String details
    ) {
        ReleaseCheck {
            Objects.requireNonNull(name);
            Objects.requireNonNull(status);

            if (name.isBlank()) {
                throw new ValidationException(
                    "Check name is required"
                );
            }
        }
    }

    record ReleasePolicy(
        int minimumReplicas,
        int requiredApprovals,
        boolean requirePinnedImage,
        boolean requireResourceLimits,
        boolean requireSuccessfulChecks,
        boolean requireProductionApproval
    ) {
        ReleasePolicy {
            if (minimumReplicas < 1 ||
                requiredApprovals < 0) {
                throw new ValidationException(
                    "Invalid release policy"
                );
            }
        }
    }

    record ReleaseRequest(
        String releaseName,
        String namespace,
        Environment environment,
        ChartValues values,
        List<Approval> approvals,
        List<ReleaseCheck> checks,
        boolean chartValidated,
        boolean manifestValidated
    ) {
        ReleaseRequest {
            Objects.requireNonNull(releaseName);
            Objects.requireNonNull(namespace);
            Objects.requireNonNull(environment);
            Objects.requireNonNull(values);

            approvals = List.copyOf(approvals);
            checks = List.copyOf(checks);

            validateIdentifier(releaseName, "release name");
            validateIdentifier(namespace, "namespace");
        }
    }

    record EligibilityResult(
        boolean eligible,
        List<String> reasons
    ) {
        EligibilityResult {
            reasons = List.copyOf(reasons);
        }
    }

    record ReleaseSnapshot(
        long id,
        String releaseName,
        String namespace,
        int revision,
        ChartMetadata chart,
        ChartValues values,
        Environment environment,
        ReleaseStatus status,
        Instant createdAt,
        String description,
        Integer rollbackTarget
    ) {}

    interface ChartValidator {
        void validate(
            ChartMetadata metadata,
            List<ChartTemplate> templates,
            ChartValues values
        );
    }

    interface ReleaseRepository {
        void save(ReleaseSnapshot snapshot);

        List<ReleaseSnapshot> findHistory(String releaseName);
    }

    static void validateIdentifier(
        String value,
        String field
    ) {
        if (!value.matches(
            "[a-z0-9](?:[-a-z0-9]*[a-z0-9])?"
        )) {
            throw new ValidationException(
                "Invalid " + field
            );
        }
    }

    static class DefaultChartValidator
        implements ChartValidator {

        @Override
        public void validate(
            ChartMetadata metadata,
            List<ChartTemplate> templates,
            ChartValues values
        ) {
            Objects.requireNonNull(metadata);
            Objects.requireNonNull(values);

            if (templates.isEmpty()) {
                throw new ValidationException(
                    "Chart must contain templates"
                );
            }

            Set<String> names = new HashSet<>();

            for (ChartTemplate template : templates) {
                if (!names.add(template.filename())) {
                    throw new ValidationException(
                        "Duplicate chart template"
                    );
                }
            }

            if (metadata.type() == ChartType.APPLICATION &&
                templates.stream().noneMatch(
                    t -> t.resourceKind().equals("Deployment")
                )) {
                throw new ValidationException(
                    "Application chart requires a Deployment template"
                );
            }
        }
    }

    static class InMemoryReleaseRepository
        implements ReleaseRepository {

        private final Map<String, List<ReleaseSnapshot>> data =
            new LinkedHashMap<>();

        @Override
        public synchronized void save(ReleaseSnapshot snapshot) {
            List<ReleaseSnapshot> history =
                data.computeIfAbsent(
                    snapshot.releaseName(),
                    ignored -> new ArrayList<>()
                );

            history.add(snapshot);
        }

        @Override
        public synchronized List<ReleaseSnapshot> findHistory(
            String releaseName
        ) {
            return List.copyOf(
                data.getOrDefault(
                    releaseName,
                    Collections.emptyList()
                )
            );
        }
    }

    static class ReleasePolicyService {

        private final Map<Environment, ReleasePolicy> policies =
            new HashMap<>();

        ReleasePolicyService() {
            policies.put(
                Environment.DEVELOPMENT,
                new ReleasePolicy(
                    1, 0, true, true, true, false
                )
            );

            policies.put(
                Environment.STAGING,
                new ReleasePolicy(
                    2, 1, true, true, true, false
                )
            );

            policies.put(
                Environment.PRODUCTION,
                new ReleasePolicy(
                    3, 2, true, true, true, true
                )
            );
        }

        EligibilityResult evaluate(ReleaseRequest request) {
            ReleasePolicy policy =
                policies.get(request.environment());

            if (policy == null) {
                throw new PolicyException(
                    "No policy configured for environment"
                );
            }

            List<String> reasons = new ArrayList<>();

            ChartValues values = request.values();

            if (values.replicaCount() < policy.minimumReplicas()) {
                reasons.add("Insufficient replica count");
            }

            if (policy.requirePinnedImage() &&
                Set.of("latest", "stable").contains(
                    values.image().tag()
                )) {
                reasons.add("Mutable image tags are prohibited");
            }

            if (policy.requireResourceLimits()) {
                ResourceRequirements resources = values.resources();

                if (resources.cpuLimit().isBlank() ||
                    resources.memoryLimit().isBlank()) {
                    reasons.add("Resource limits are required");
                }
            }

            if (!request.chartValidated()) {
                reasons.add("Chart validation failed or is missing");
            }

            if (!request.manifestValidated()) {
                reasons.add("Manifest validation is missing");
            }

            if (policy.requireSuccessfulChecks()) {
                if (request.checks().isEmpty()) {
                    reasons.add("No automated checks were supplied");
                }

                request.checks().stream()
                    .filter(check ->
                        check.status() != CheckStatus.PASSED
                    )
                    .forEach(check ->
                        reasons.add(
                            "Check not passed: " + check.name()
                        )
                    );
            }

            /*
             * One reviewer contributes at most one approval.
             * Stale, dismissed and unauthorized approvals do not count.
             */
            Set<String> approvedReviewers =
                request.approvals().stream()
                    .filter(Approval::isEffectiveApproval)
                    .map(Approval::reviewer)
                    .collect(Collectors.toSet());

            if (approvedReviewers.size() <
                policy.requiredApprovals()) {
                reasons.add("Required approvals are missing");
            }

            if (request.environment() == Environment.PRODUCTION &&
                policy.requireProductionApproval() &&
                approvedReviewers.isEmpty()) {
                reasons.add("Production approval is mandatory");
            }

            return new EligibilityResult(
                reasons.isEmpty(),
                reasons
            );
        }
    }

    static class ReleaseLifecycleService {

        private final ChartMetadata chart;
        private final List<ChartTemplate> templates;
        private final ChartValidator chartValidator;
        private final ReleasePolicyService policyService;
        private final ReleaseRepository repository;

        private final AtomicLong sequence = new AtomicLong();

        ReleaseLifecycleService(
            ChartMetadata chart,
            List<ChartTemplate> templates,
            ChartValidator chartValidator,
            ReleasePolicyService policyService,
            ReleaseRepository repository
        ) {
            this.chart = chart;
            this.templates = List.copyOf(templates);
            this.chartValidator = chartValidator;
            this.policyService = policyService;
            this.repository = repository;
        }

        EligibilityResult evaluate(ReleaseRequest request) {
            chartValidator.validate(
                chart,
                templates,
                request.values()
            );

            return policyService.evaluate(request);
        }

        synchronized ReleaseSnapshot deploy(
            ReleaseRequest request
        ) {
            EligibilityResult result = evaluate(request);

            if (!result.eligible()) {
                throw new PolicyException(
                    String.join("; ", result.reasons())
                );
            }

            List<ReleaseSnapshot> history =
                repository.findHistory(request.releaseName());

            int revision = history.size() + 1;

            ReleaseSnapshot snapshot = new ReleaseSnapshot(
                sequence.incrementAndGet(),
                request.releaseName(),
                request.namespace(),
                revision,
                chart,
                request.values(),
                request.environment(),
                ReleaseStatus.DEPLOYED,
                Instant.now(),
                "Successful deployment",
                null
            );

            repository.save(snapshot);

            return snapshot;
        }

        synchronized ReleaseSnapshot rollback(
            String releaseName,
            int targetRevision
        ) {
            List<ReleaseSnapshot> history =
                repository.findHistory(releaseName);

            if (history.isEmpty()) {
                throw new ValidationException(
                    "Release history does not exist"
                );
            }

            if (targetRevision < 1 ||
                targetRevision > history.size()) {
                throw new ValidationException(
                    "Invalid rollback revision"
                );
            }

            ReleaseSnapshot target =
                history.get(targetRevision - 1);

            if (target.status() == ReleaseStatus.FAILED) {
                throw new PolicyException(
                    "Failed revisions cannot be restored"
                );
            }

            ReleaseSnapshot restored = new ReleaseSnapshot(
                sequence.incrementAndGet(),
                target.releaseName(),
                target.namespace(),
                history.size() + 1,
                target.chart(),
                target.values(),
                target.environment(),
                ReleaseStatus.ROLLED_BACK,
                Instant.now(),
                "Rollback to revision " + targetRevision,
                targetRevision
            );

            repository.save(restored);

            return restored;
        }

        List<ReleaseSnapshot> history(String releaseName) {
            return repository.findHistory(releaseName);
        }
    }

    static ChartValues defaultValues() {
        return new ChartValues(
            2,
            new ImageConfiguration(
                "nginx",
                "1.27",
                "IfNotPresent"
            ),
            new ServiceConfiguration(
                "ClusterIP",
                80,
                8080
            ),
            new ResourceRequirements(
                "100m",
                "128Mi",
                "500m",
                "256Mi"
            ),
            "development"
        );
    }

    static ReleaseRequest developmentRequest(
        String releaseName,
        ChartValues values
    ) {
        List<ReleaseCheck> checks = List.of(
            new ReleaseCheck(
                "chart-lint",
                CheckStatus.PASSED,
                "Chart metadata is valid"
            ),
            new ReleaseCheck(
                "manifest-validation",
                CheckStatus.PASSED,
                "Kubernetes manifests validated"
            ),
            new ReleaseCheck(
                "security-scan",
                CheckStatus.PASSED,
                "Image scan passed"
            ),
            new ReleaseCheck(
                "deployment-test",
                CheckStatus.PASSED,
                "Deployment test passed"
            )
        );

        return new ReleaseRequest(
            releaseName,
            "development",
            Environment.DEVELOPMENT,
            values,
            List.of(),
            checks,
            true,
            true
        );
    }

    static void runTests() {
        ChartValues values = defaultValues();

        if (values.replicaCount() != 2) {
            throw new AssertionError("Default values test failed");
        }

        boolean rejected = false;

        try {
            new ChartValues(
                0,
                values.image(),
                values.service(),
                values.resources(),
                "development"
            );
        } catch (ValidationException exception) {
            rejected = true;
        }

        if (!rejected) {
            throw new AssertionError(
                "Invalid replica count was accepted"
            );
        }

        System.out.println("All Java validation tests passed.");
    }

    static void demonstrate() {
        ChartMetadata metadata = new ChartMetadata(
            "enterprise-web",
            "1.0.0",
            "2.4.0",
            "v2",
            "Enterprise web application",
            ChartType.APPLICATION
        );

        List<ChartTemplate> templates = List.of(
            new ChartTemplate(
                "deployment.yaml",
                "Deployment",
                "Application deployment"
            ),
            new ChartTemplate(
                "service.yaml",
                "Service",
                "Internal application service"
            ),
            new ChartTemplate(
                "configmap.yaml",
                "ConfigMap",
                "Application configuration"
            )
        );

        ReleaseLifecycleService service =
            new ReleaseLifecycleService(
                metadata,
                templates,
                new DefaultChartValidator(),
                new ReleasePolicyService(),
                new InMemoryReleaseRepository()
            );

        ChartValues initial = defaultValues();

        ReleaseSnapshot first = service.deploy(
            developmentRequest(
                "enterprise-web",
                initial
            )
        );

        System.out.println(
            "Installed revision: " + first.revision()
        );

        ChartValues upgradedValues =
            initial.withReplicas(4).withImageTag("1.28");

        ReleaseSnapshot second = service.deploy(
            developmentRequest(
                "enterprise-web",
                upgradedValues
            )
        );

        System.out.println(
            "Upgrade revision: " + second.revision()
        );

        ReleaseSnapshot rollback = service.rollback(
            "enterprise-web",
            1
        );

        System.out.println(
            "Rollback revision: " + rollback.revision()
        );

        System.out.println("\nRELEASE HISTORY");

        for (ReleaseSnapshot snapshot :
            service.history("enterprise-web")) {

            System.out.printf(
                "Revision=%d | Environment=%s | Image=%s | State=%s%n",
                snapshot.revision(),
                snapshot.environment(),
                snapshot.values().image().repository() +
                    ":" + snapshot.values().image().tag(),
                snapshot.status()
            );
        }

        // A production request without the required approvals is rejected.
        ReleaseRequest production = new ReleaseRequest(
            "production-web",
            "production",
            Environment.PRODUCTION,
            new ChartValues(
                3,
                initial.image(),
                initial.service(),
                initial.resources(),
                "production"
            ),
            List.of(
                new Approval(
                    "platform-reviewer",
                    ApprovalDecision.APPROVED,
                    true,
                    false
                )
            ),
            developmentRequest(
                "production-web",
                initial
            ).checks(),
            true,
            true
        );

        try {
            service.deploy(production);
        } catch (PolicyException exception) {
            System.out.println(
                "\nEXPECTED PRODUCTION REJECTION: " +
                exception.getMessage()
            );
        }
    }

    public static void main(String[] args) {
        try {
            if (args.length > 0 &&
                args[0].equals("--test")) {
                runTests();
            } else {
                demonstrate();
            }
        } catch (HelmException exception) {
            System.err.println(
                "GOVERNANCE ERROR: " + exception.getMessage()
            );
            System.exit(1);
        }
    }
}
