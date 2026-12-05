import java.util.*;
import java.util.stream.Collectors;

/**
 * Kubernetes Enterprise Scheduling Governance
 *
 * Java 17 implementation covering:
 * - Resource requests and limits
 * - Node capacity and allocation
 * - Required and preferred node affinity
 * - Node selectors
 * - Taints and tolerations
 * - Priority queues
 * - Scheduling policy evaluation
 * - Resource reservation and release
 * - Scheduling audit records
 *
 * Compile:
 * javac KubernetesScheduler.java
 *
 * Run:
 * java KubernetesScheduler
 */
public class KubernetesScheduler {

    public static void main(String[] args) {
        try {
            SchedulingService service = new SchedulingService(
                ClusterConfiguration.create()
            );

            service.addPod(new Pod(
                "web-api",
                new Resources(1000, 1024),
                new Resources(2000, 2048),
                Map.of("workload", "general"),
                List.of(),
                List.of(),
                List.of(),
                10
            ));

            service.addPod(new Pod(
                "analytics",
                new Resources(2000, 4096),
                new Resources(4000, 8192),
                Map.of(),
                List.of(new AffinityTerm(List.of(
                    new MatchExpression(
                        "zone",
                        Operator.IN,
                        Set.of("north")
                    )
                ))),
                List.of(),
                List.of(),
                20
            ));

            service.addPod(new Pod(
                "gpu-training",
                new Resources(6000, 12288),
                new Resources(8000, 16384),
                Map.of("workload", "gpu"),
                List.of(),
                List.of(),
                List.of(new Toleration(
                    "dedicated",
                    TolerationOperator.EQUAL,
                    "gpu",
                    TaintEffect.NO_SCHEDULE
                )),
                50
            ));

            service.addPod(new Pod(
                "unauthorized-gpu",
                new Resources(1000, 1024),
                new Resources(2000, 2048),
                Map.of("workload", "gpu"),
                List.of(),
                List.of(),
                List.of(),
                5
            ));

            service.addPod(new Pod(
                "oversized",
                new Resources(32000, 64000),
                new Resources(32000, 64000),
                Map.of(),
                List.of(),
                List.of(),
                List.of(),
                1
            ));

            service.scheduleAll();
            service.printReport();

            service.verifyExpectedResults();

            service.evict("gpu-training");
            service.printReport();

            System.out.println("\nAll enterprise scheduling checks passed.");

        } catch (SchedulingException exception) {
            System.err.println(
                "Scheduling failure: " + exception.getMessage()
            );
            System.exit(1);
        }
    }

    enum Operator {
        IN,
        NOT_IN,
        EXISTS,
        DOES_NOT_EXIST
    }

    enum TaintEffect {
        NO_SCHEDULE,
        PREFER_NO_SCHEDULE,
        NO_EXECUTE
    }

    enum TolerationOperator {
        EQUAL,
        EXISTS
    }

    enum PodStatus {
        PENDING,
        RUNNING,
        FAILED
    }

    record Resources(long cpuMillicores, long memoryMiB) {

        Resources {
            if (cpuMillicores < 0 || memoryMiB < 0) {
                throw new SchedulingException(
                    "Resource quantities cannot be negative."
                );
            }
        }

        boolean fits(Resources requested) {
            return cpuMillicores >= requested.cpuMillicores
                && memoryMiB >= requested.memoryMiB;
        }

        Resources plus(Resources other) {
            try {
                return new Resources(
                    Math.addExact(cpuMillicores, other.cpuMillicores),
                    Math.addExact(memoryMiB, other.memoryMiB)
                );
            } catch (ArithmeticException exception) {
                throw new SchedulingException(
                    "Resource arithmetic overflow."
                );
            }
        }

        Resources minus(Resources other) {
            if (!fits(other)) {
                throw new SchedulingException(
                    "Resource allocation underflow."
                );
            }

            return new Resources(
                cpuMillicores - other.cpuMillicores,
                memoryMiB - other.memoryMiB
            );
        }
    }

    record MatchExpression(
        String key,
        Operator operator,
        Set<String> values
    ) {
        MatchExpression {
            Objects.requireNonNull(key);
            Objects.requireNonNull(operator);

            values = Set.copyOf(values);

            if (key.isBlank()) {
                throw new SchedulingException(
                    "Affinity key cannot be empty."
                );
            }

            if (
                (operator == Operator.IN || operator == Operator.NOT_IN)
                && values.isEmpty()
            ) {
                throw new SchedulingException(
                    "In and NotIn require values."
                );
            }

            if (
                (operator == Operator.EXISTS ||
                 operator == Operator.DOES_NOT_EXIST)
                && !values.isEmpty()
            ) {
                throw new SchedulingException(
                    "Exists operators cannot have values."
                );
            }
        }

        boolean matches(Map<String, String> labels) {
            boolean exists = labels.containsKey(key);
            String value = labels.get(key);

            return switch (operator) {
                case IN -> exists && values.contains(value);
                case NOT_IN -> !exists || !values.contains(value);
                case EXISTS -> exists;
                case DOES_NOT_EXIST -> !exists;
            };
        }
    }

    record AffinityTerm(List<MatchExpression> expressions) {
        AffinityTerm {
            expressions = List.copyOf(expressions);

            if (expressions.isEmpty()) {
                throw new SchedulingException(
                    "Affinity term cannot be empty."
                );
            }
        }

        boolean matches(Map<String, String> labels) {
            return expressions.stream()
                .allMatch(expression -> expression.matches(labels));
        }
    }

    record Taint(
        String key,
        String value,
        TaintEffect effect
    ) {
        Taint {
            Objects.requireNonNull(key);
            Objects.requireNonNull(value);
            Objects.requireNonNull(effect);

            if (key.isBlank()) {
                throw new SchedulingException(
                    "Taint key cannot be empty."
                );
            }
        }
    }

    record Toleration(
        String key,
        TolerationOperator operator,
        String value,
        TaintEffect effect
    ) {
        Toleration {
            Objects.requireNonNull(key);
            Objects.requireNonNull(operator);
            Objects.requireNonNull(value);

            if (
                operator == TolerationOperator.EXISTS &&
                !value.isEmpty()
            ) {
                throw new SchedulingException(
                    "Exists toleration cannot specify a value."
                );
            }
        }

        boolean tolerates(Taint taint) {
            if (effect != null && effect != taint.effect()) {
                return false;
            }

            if (key.isEmpty()) {
                if (operator != TolerationOperator.EXISTS) {
                    return false;
                }
            } else if (!key.equals(taint.key())) {
                return false;
            }

            return operator == TolerationOperator.EXISTS
                || value.equals(taint.value());
        }
    }

    static final class Pod {

        private final String name;
        private final Resources requests;
        private final Resources limits;
        private final Map<String, String> selector;
        private final List<AffinityTerm> requiredAffinity;
        private final List<AffinityTerm> preferredAffinity;
        private final List<Toleration> tolerations;
        private final int priority;

        private PodStatus status = PodStatus.PENDING;
        private String assignedNode;

        Pod(
            String name,
            Resources requests,
            Resources limits,
            Map<String, String> selector,
            List<AffinityTerm> requiredAffinity,
            List<AffinityTerm> preferredAffinity,
            List<Toleration> tolerations,
            int priority
        ) {
            if (name == null || name.isBlank()) {
                throw new SchedulingException("Pod name is required.");
            }

            Objects.requireNonNull(requests);
            Objects.requireNonNull(limits);

            if (!limits.fits(requests)) {
                throw new SchedulingException(
                    "Pod limits must be at least its requests."
                );
            }

            if (priority < 0) {
                throw new SchedulingException(
                    "Priority cannot be negative."
                );
            }

            this.name = name;
            this.requests = requests;
            this.limits = limits;
            this.selector = Map.copyOf(selector);
            this.requiredAffinity = List.copyOf(requiredAffinity);
            this.preferredAffinity = List.copyOf(preferredAffinity);
            this.tolerations = List.copyOf(tolerations);
            this.priority = priority;
        }

        String name() {
            return name;
        }

        Resources requests() {
            return requests;
        }

        PodStatus status() {
            return status;
        }

        String assignedNode() {
            return assignedNode;
        }
    }

    static final class Node {

        private final String name;
        private final Resources capacity;
        private final Map<String, String> labels;
        private final List<Taint> taints;
        private final Set<String> assignedPods = new HashSet<>();

        private Resources allocated = new Resources(0, 0);
        private boolean unschedulable;

        Node(
            String name,
            Resources capacity,
            Map<String, String> labels,
            List<Taint> taints,
            boolean unschedulable
        ) {
            if (name == null || name.isBlank()) {
                throw new SchedulingException("Node name is required.");
            }

            this.name = name;
            this.capacity = capacity;
            this.labels = Map.copyOf(labels);
            this.taints = List.copyOf(taints);
            this.unschedulable = unschedulable;
        }

        String name() {
            return name;
        }

        Resources remaining() {
            return capacity.minus(allocated);
        }

        void reserve(Pod pod) {
            if (!remaining().fits(pod.requests())) {
                throw new SchedulingException(
                    "Insufficient resources on " + name
                );
            }

            if (!assignedPods.add(pod.name())) {
                throw new SchedulingException(
                    "Pod already exists on node."
                );
            }

            allocated = allocated.plus(pod.requests());
        }

        void release(Pod pod) {
            if (!assignedPods.contains(pod.name())) {
                throw new SchedulingException(
                    "Pod is not assigned to node."
                );
            }

            allocated = allocated.minus(pod.requests());
            assignedPods.remove(pod.name());
        }

        void printReport() {
            System.out.println("\nNode: " + name);
            System.out.println("Capacity: " + capacity);
            System.out.println("Allocated: " + allocated);
            System.out.println("Remaining: " + remaining());
            System.out.println("Pods: " + assignedPods);
        }
    }

    static class SchedulingException extends RuntimeException {
        SchedulingException(String message) {
            super(message);
        }
    }

    record Evaluation(
        boolean eligible,
        List<String> failures
    ) {
        Evaluation {
            failures = List.copyOf(failures);
        }
    }

    record Decision(
        String pod,
        String node,
        int score,
        List<String> failures
    ) {}

    interface SchedulingRule {
        Evaluation evaluate(Pod pod, Node node);
    }

    static final class ResourceRule implements SchedulingRule {
        @Override
        public Evaluation evaluate(Pod pod, Node node) {
            if (!node.remaining().fits(pod.requests())) {
                return new Evaluation(
                    false,
                    List.of("Insufficient allocatable resources")
                );
            }

            return new Evaluation(true, List.of());
        }
    }

    static final class PlacementRule implements SchedulingRule {
        @Override
        public Evaluation evaluate(Pod pod, Node node) {
            List<String> failures = new ArrayList<>();

            if (node.unschedulable) {
                failures.add("Node is unschedulable");
            }

            for (var entry : pod.selector.entrySet()) {
                if (!Objects.equals(
                    node.labels.get(entry.getKey()),
                    entry.getValue()
                )) {
                    failures.add(
                        "Node selector mismatch: " + entry.getKey()
                    );
                }
            }

            if (
                !pod.requiredAffinity.isEmpty() &&
                pod.requiredAffinity.stream().noneMatch(
                    term -> term.matches(node.labels)
                )
            ) {
                failures.add("Required affinity mismatch");
            }

            return new Evaluation(failures.isEmpty(), failures);
        }
    }

    static final class TaintRule implements SchedulingRule {
        @Override
        public Evaluation evaluate(Pod pod, Node node) {
            List<String> failures = new ArrayList<>();

            for (Taint taint : node.taints) {
                if (
                    taint.effect() == TaintEffect.NO_SCHEDULE ||
                    taint.effect() == TaintEffect.NO_EXECUTE
                ) {
                    boolean tolerated = pod.tolerations.stream()
                        .anyMatch(t -> t.tolerates(taint));

                    if (!tolerated) {
                        failures.add(
                            "Untolerated taint: " + taint.key()
                        );
                    }
                }
            }

            return new Evaluation(failures.isEmpty(), failures);
        }
    }

    static final class PolicyEngine {

        private final List<SchedulingRule> rules = List.of(
            new ResourceRule(),
            new PlacementRule(),
            new TaintRule()
        );

        Evaluation evaluate(Pod pod, Node node) {
            List<String> failures = rules.stream()
                .map(rule -> rule.evaluate(pod, node))
                .filter(result -> !result.eligible())
                .flatMap(result -> result.failures().stream())
                .toList();

            return new Evaluation(failures.isEmpty(), failures);
        }

        int score(Pod pod, Node node) {
            int score = 0;

            for (AffinityTerm term : pod.preferredAffinity) {
                if (term.matches(node.labels)) {
                    score += 10;
                }
            }

            Resources remaining = node.remaining();

            double cpuRatio = node.capacity.cpuMillicores() == 0
                ? 0
                : (double) remaining.cpuMillicores()
                    / node.capacity.cpuMillicores();

            double memoryRatio = node.capacity.memoryMiB() == 0
                ? 0
                : (double) remaining.memoryMiB()
                    / node.capacity.memoryMiB();

            score += (int) (
                Math.min(cpuRatio, memoryRatio) * 100
            );

            for (Taint taint : node.taints) {
                if (
                    taint.effect() == TaintEffect.PREFER_NO_SCHEDULE &&
                    pod.tolerations.stream().noneMatch(
                        t -> t.tolerates(taint)
                    )
                ) {
                    score -= 20;
                }
            }

            return score;
        }
    }

    static final class SchedulingService {

        private final Map<String, Node> nodes;
        private final Map<String, Pod> pods = new HashMap<>();
        private final PolicyEngine policy = new PolicyEngine();
        private final List<Decision> auditLog = new ArrayList<>();

        SchedulingService(List<Node> clusterNodes) {
            nodes = new LinkedHashMap<>();

            for (Node node : clusterNodes) {
                if (nodes.putIfAbsent(node.name(), node) != null) {
                    throw new SchedulingException(
                        "Duplicate node: " + node.name()
                    );
                }
            }

            if (nodes.isEmpty()) {
                throw new SchedulingException(
                    "Cluster must contain at least one node."
                );
            }
        }

        void addPod(Pod pod) {
            if (pods.putIfAbsent(pod.name(), pod) != null) {
                throw new SchedulingException(
                    "Duplicate pod: " + pod.name()
                );
            }
        }

        Decision schedule(Pod pod) {
            if (pod.status != PodStatus.PENDING) {
                throw new SchedulingException(
                    "Only pending pods can be scheduled."
                );
            }

            record Candidate(Node node, int score) {}

            List<Candidate> candidates = new ArrayList<>();
            List<String> failures = new ArrayList<>();

            for (Node node : nodes.values()) {
                Evaluation result = policy.evaluate(pod, node);

                if (!result.eligible()) {
                    failures.add(
                        node.name() + ": " +
                        String.join(", ", result.failures())
                    );
                } else {
                    candidates.add(
                        new Candidate(node, policy.score(pod, node))
                    );
                }
            }

            if (candidates.isEmpty()) {
                Decision decision = new Decision(
                    pod.name(),
                    null,
                    0,
                    failures
                );

                auditLog.add(decision);
                return decision;
            }

            candidates.sort(
                Comparator.comparingInt(Candidate::score)
                    .reversed()
                    .thenComparing(c -> c.node().name())
            );

            Candidate selected = candidates.get(0);

            // Reservation is performed before publishing the running state.
            selected.node().reserve(pod);

            pod.assignedNode = selected.node().name();
            pod.status = PodStatus.RUNNING;

            Decision decision = new Decision(
                pod.name(),
                selected.node().name(),
                selected.score(),
                failures
            );

            auditLog.add(decision);

            return decision;
        }

        void scheduleAll() {
            List<Pod> ordered = pods.values().stream()
                .sorted(
                    Comparator.comparingInt(
                        (Pod p) -> p.priority
                    ).reversed().thenComparing(Pod::name)
                )
                .toList();

            for (Pod pod : ordered) {
                Decision decision = schedule(pod);

                System.out.println("\nPod: " + decision.pod());

                if (decision.node() != null) {
                    System.out.println(
                        "Scheduled on: " + decision.node()
                    );
                } else {
                    System.out.println("Status: Pending");
                    decision.failures().forEach(
                        reason -> System.out.println("  " + reason)
                    );
                }
            }
        }

        void evict(String podName) {
            Pod pod = pods.get(podName);

            if (pod == null) {
                throw new SchedulingException("Unknown pod.");
            }

            if (
                pod.status != PodStatus.RUNNING ||
                pod.assignedNode == null
            ) {
                throw new SchedulingException("Pod is not running.");
            }

            Node node = nodes.get(pod.assignedNode);

            node.release(pod);

            pod.status = PodStatus.PENDING;
            pod.assignedNode = null;
        }

        void verifyExpectedResults() {
            if (pods.get("web-api").status != PodStatus.RUNNING) {
                throw new SchedulingException("Web API scheduling failed.");
            }

            if (pods.get("gpu-training").status != PodStatus.RUNNING) {
                throw new SchedulingException("GPU scheduling failed.");
            }

            if (
                pods.get("unauthorized-gpu").status != PodStatus.PENDING
            ) {
                throw new SchedulingException(
                    "Untolerated GPU workload was scheduled."
                );
            }

            if (pods.get("oversized").status != PodStatus.PENDING) {
                throw new SchedulingException(
                    "Oversized workload was scheduled."
                );
            }

            System.out.println("\nScheduling policy validation passed.");
        }

        void printReport() {
            System.out.println("\nCLUSTER ALLOCATION REPORT");

            nodes.values().forEach(Node::printReport);

            System.out.println("\nAUDIT RECORDS");

            auditLog.forEach(System.out::println);

            System.out.println(
                "\nRunning pods: " +
                pods.values().stream()
                    .filter(p -> p.status == PodStatus.RUNNING)
                    .count()
            );

            System.out.println(
                "Pending pods: " +
                pods.values().stream()
                    .filter(p -> p.status == PodStatus.PENDING)
                    .count()
            );
        }
    }

    static final class ClusterConfiguration {

        private ClusterConfiguration() {}

        static List<Node> create() {
            return List.of(
                new Node(
                    "general-01",
                    new Resources(8000, 16384),
                    Map.of(
                        "zone", "north",
                        "workload", "general",
                        "disk", "ssd"
                    ),
                    List.of(),
                    false
                ),
                new Node(
                    "general-02",
                    new Resources(4000, 8192),
                    Map.of(
                        "zone", "south",
                        "workload", "general",
                        "disk", "ssd"
                    ),
                    List.of(),
                    false
                ),
                new Node(
                    "gpu-01",
                    new Resources(16000, 32768),
                    Map.of(
                        "zone", "north",
                        "workload", "gpu",
                        "disk", "nvme"
                    ),
                    List.of(new Taint(
                        "dedicated",
                        "gpu",
                        TaintEffect.NO_SCHEDULE
                    )),
                    false
                ),
                new Node(
                    "maintenance-01",
                    new Resources(4000, 8192),
                    Map.of("workload", "general"),
                    List.of(),
                    true
                )
            );
        }
    }
}
