import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/**
 * Kubernetes enterprise object-management model.
 *
 * Java 17+
 *
 * Domain relationships:
 * Deployment -> ReplicaSet -> Pod
 * Service -> matching ready Pods
 */
public class KubernetesObjects {

    enum PodPhase {
        PENDING,
        RUNNING,
        FAILED,
        SUCCEEDED
    }

    enum ServiceType {
        CLUSTER_IP,
        NODE_PORT,
        LOAD_BALANCER
    }

    enum DeploymentCondition {
        AVAILABLE,
        PROGRESSING,
        DEGRADED
    }

    static class KubernetesException extends RuntimeException {
        KubernetesException(String message) {
            super(message);
        }
    }

    static class ValidationException extends KubernetesException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class NotFoundException extends KubernetesException {
        NotFoundException(String message) {
            super(message);
        }
    }

    static class ConflictException extends KubernetesException {
        ConflictException(String message) {
            super(message);
        }
    }

    record ContainerSpec(
        String name,
        String image,
        int port,
        int cpuRequestMillicores,
        int memoryRequestMiB
    ) {
        ContainerSpec {
            validateName(name);

            if (image == null ||
                image.isBlank() ||
                !image.contains(":")) {
                throw new ValidationException(
                    "Container image must include a tag"
                );
            }

            validatePort(port);

            if (cpuRequestMillicores < 0 ||
                memoryRequestMiB < 0) {
                throw new ValidationException(
                    "Resource requests cannot be negative"
                );
            }
        }
    }

    record PodTemplate(
        Map<String, String> labels,
        List<ContainerSpec> containers
    ) {
        PodTemplate {
            labels = Map.copyOf(labels);
            containers = List.copyOf(containers);

            validateLabels(labels);

            if (containers.isEmpty()) {
                throw new ValidationException(
                    "Pod template requires containers"
                );
            }

            Set<String> names = new LinkedHashSet<>();

            for (ContainerSpec container : containers) {
                if (!names.add(container.name())) {
                    throw new ValidationException(
                        "Duplicate container name"
                    );
                }
            }
        }
    }

    record RollingUpdatePolicy(
        int maxSurge,
        int maxUnavailable
    ) {
        RollingUpdatePolicy {
            if (maxSurge < 0 || maxUnavailable < 0) {
                throw new ValidationException(
                    "Rolling update values cannot be negative"
                );
            }
        }
    }

    record DeploymentPolicy(
        int minimumReadyReplicas,
        boolean requireAllContainers
    ) {
        DeploymentPolicy {
            if (minimumReadyReplicas < 0) {
                throw new ValidationException(
                    "Minimum ready replicas cannot be negative"
                );
            }
        }
    }

    record Endpoint(
        String podName,
        String ip,
        int targetPort
    ) {}

    record DeploymentStatus(
        String deployment,
        int desired,
        int actual,
        int ready,
        long generation,
        DeploymentCondition condition
    ) {}

    static class Pod {
        private final String name;
        private final String uid;
        private final Map<String, String> labels;
        private final List<ContainerSpec> containers;
        private final String ownerReplicaSet;
        private final Instant createdAt;

        private String ip;
        private PodPhase phase;
        private boolean ready;
        private int restartCount;

        Pod(
            String name,
            PodTemplate template,
            String ownerReplicaSet
        ) {
            validateName(name);

            this.name = name;
            this.uid = UUID.randomUUID().toString();
            this.labels = Map.copyOf(template.labels());
            this.containers = List.copyOf(template.containers());
            this.ownerReplicaSet = ownerReplicaSet;
            this.createdAt = Instant.now();
            this.phase = PodPhase.PENDING;
            this.ready = false;
        }

        void start(String ip) {
            if (phase == PodPhase.FAILED ||
                phase == PodPhase.SUCCEEDED) {
                throw new ConflictException(
                    "Terminal Pod cannot be restarted in place"
                );
            }

            this.ip = ip;
            this.phase = PodPhase.RUNNING;
            this.ready = true;
        }

        void fail() {
            phase = PodPhase.FAILED;
            ready = false;
        }

        void restart() {
            restartCount++;
            phase = PodPhase.RUNNING;
            ready = true;
        }

        boolean matches(Map<String, String> selector) {
            return selector.entrySet().stream().allMatch(
                entry -> Objects.equals(
                    labels.get(entry.getKey()),
                    entry.getValue()
                )
            );
        }

        String name() {
            return name;
        }

        String ip() {
            return ip;
        }

        boolean ready() {
            return ready;
        }

        PodPhase phase() {
            return phase;
        }

        String ownerReplicaSet() {
            return ownerReplicaSet;
        }

        int restartCount() {
            return restartCount;
        }
    }

    static class ReplicaSet {
        private final String name;
        private final Map<String, String> selector;
        private final PodTemplate template;
        private final int generation;

        private final Map<String, Pod> pods = new LinkedHashMap<>();
        private int desiredReplicas;

        ReplicaSet(
            String name,
            Map<String, String> selector,
            PodTemplate template,
            int desiredReplicas,
            int generation
        ) {
            validateName(name);
            validateSelector(selector, template);

            if (desiredReplicas < 0) {
                throw new ValidationException(
                    "Replica count cannot be negative"
                );
            }

            this.name = name;
            this.selector = Map.copyOf(selector);
            this.template = template;
            this.desiredReplicas = desiredReplicas;
            this.generation = generation;
        }

        int readyReplicas() {
            return (int) pods.values().stream()
                .filter(Pod::ready)
                .filter(pod -> pod.phase() == PodPhase.RUNNING)
                .count();
        }

        String name() {
            return name;
        }

        int desiredReplicas() {
            return desiredReplicas;
        }

        void setDesiredReplicas(int replicas) {
            if (replicas < 0) {
                throw new ValidationException(
                    "Replica count cannot be negative"
                );
            }

            desiredReplicas = replicas;
        }

        Map<String, Pod> pods() {
            return pods;
        }

        int generation() {
            return generation;
        }
    }

    static class Deployment {
        private final String name;
        private final Map<String, String> selector;
        private final RollingUpdatePolicy rollingPolicy;
        private final DeploymentPolicy deploymentPolicy;

        private PodTemplate template;
        private int replicas;
        private long generation = 1;

        private final Map<String, ReplicaSet> replicaSets =
            new LinkedHashMap<>();

        Deployment(
            String name,
            Map<String, String> selector,
            PodTemplate template,
            int replicas,
            RollingUpdatePolicy rollingPolicy,
            DeploymentPolicy deploymentPolicy
        ) {
            validateName(name);
            validateSelector(selector, template);

            if (replicas < 0) {
                throw new ValidationException(
                    "Replicas cannot be negative"
                );
            }

            this.name = name;
            this.selector = Map.copyOf(selector);
            this.template = template;
            this.replicas = replicas;
            this.rollingPolicy = rollingPolicy;
            this.deploymentPolicy = deploymentPolicy;
        }

        String name() {
            return name;
        }

        int replicas() {
            return replicas;
        }

        long generation() {
            return generation;
        }

        Map<String, ReplicaSet> replicaSets() {
            return replicaSets;
        }
    }

    static class Service {
        private final String name;
        private final Map<String, String> selector;
        private final int port;
        private final int targetPort;
        private final ServiceType type;

        private String clusterIP;

        Service(
            String name,
            Map<String, String> selector,
            int port,
            int targetPort,
            ServiceType type
        ) {
            validateName(name);
            validateLabels(selector);

            if (selector.isEmpty()) {
                throw new ValidationException(
                    "Service selector cannot be empty"
                );
            }

            validatePort(port);
            validatePort(targetPort);

            this.name = name;
            this.selector = Map.copyOf(selector);
            this.port = port;
            this.targetPort = targetPort;
            this.type = Objects.requireNonNull(type);
        }

        List<Endpoint> discoverEndpoints(
            Map<String, Pod> allPods
        ) {
            return allPods.values().stream()
                .filter(Pod::ready)
                .filter(pod -> pod.phase() == PodPhase.RUNNING)
                .filter(pod -> pod.matches(selector))
                .map(pod -> new Endpoint(
                    pod.name(),
                    pod.ip(),
                    targetPort
                ))
                .toList();
        }
    }

    interface ReconciliationListener {
        void onReconciliation(String deployment, DeploymentStatus status);
    }

    static class Cluster {
        private final String namespace;

        private final Map<String, Deployment> deployments =
            new LinkedHashMap<>();

        private final Map<String, ReplicaSet> replicaSets =
            new LinkedHashMap<>();

        private final Map<String, Pod> pods =
            new LinkedHashMap<>();

        private final Map<String, Service> services =
            new LinkedHashMap<>();

        private final List<ReconciliationListener> listeners =
            new ArrayList<>();

        private int podIpCounter = 10;
        private int serviceIpCounter = 10;

        Cluster(String namespace) {
            validateName(namespace);
            this.namespace = namespace;
        }

        void addListener(ReconciliationListener listener) {
            listeners.add(Objects.requireNonNull(listener));
        }

        private String allocatePodIP() {
            if (podIpCounter > 250) {
                throw new KubernetesException(
                    "Pod IP allocation exhausted"
                );
            }

            return "10.244.0." + podIpCounter++;
        }

        void createDeployment(Deployment deployment) {
            if (deployments.containsKey(deployment.name())) {
                throw new ConflictException(
                    "Deployment already exists"
                );
            }

            deployments.put(deployment.name(), deployment);

            ReplicaSet rs = createReplicaSet(
                deployment,
                deployment.template,
                deployment.replicas,
                (int) deployment.generation
            );

            rs.setDesiredReplicas(deployment.replicas);

            reconcile(deployment.name());
        }

        private ReplicaSet createReplicaSet(
            Deployment deployment,
            PodTemplate template,
            int replicas,
            int generation
        ) {
            String name = deployment.name() + "-rs-" + generation;

            ReplicaSet existing = deployment.replicaSets.get(name);

            if (existing != null) {
                return existing;
            }

            ReplicaSet rs = new ReplicaSet(
                name,
                deployment.selector,
                template,
                replicas,
                generation
            );

            deployment.replicaSets.put(name, rs);
            replicaSets.put(name, rs);

            return rs;
        }

        private void createPod(ReplicaSet rs) {
            String name = rs.name() + "-pod-" +
                UUID.randomUUID().toString().substring(0, 8);

            Pod pod = new Pod(
                name,
                getTemplate(rs),
                rs.name()
            );

            pod.start(allocatePodIP());

            pods.put(name, pod);
            rs.pods().put(name, pod);
        }

        private PodTemplate getTemplate(ReplicaSet rs) {
            return rs.template;
        }

        private void deletePod(ReplicaSet rs, Pod pod) {
            pod.fail();
            pods.remove(pod.name());
            rs.pods().remove(pod.name());
        }

        void reconcile(String deploymentName) {
            Deployment deployment = deployments.get(deploymentName);

            if (deployment == null) {
                throw new NotFoundException(
                    "Deployment not found"
                );
            }

            for (ReplicaSet rs : deployment.replicaSets.values()) {
                int actual = (int) rs.pods().keySet().stream()
                    .filter(pods::containsKey)
                    .count();

                while (actual < rs.desiredReplicas()) {
                    createPod(rs);
                    actual++;
                }

                while (actual > rs.desiredReplicas()) {
                    Pod victim = rs.pods().values().stream()
                        .min(Comparator.comparing(Pod::ready))
                        .orElseThrow();

                    deletePod(rs, victim);
                    actual--;
                }
            }

            DeploymentStatus status = status(deploymentName);

            for (ReconciliationListener listener : listeners) {
                listener.onReconciliation(deploymentName, status);
            }
        }

        void scale(String name, int replicas) {
            if (replicas < 0) {
                throw new ValidationException(
                    "Replicas cannot be negative"
                );
            }

            Deployment deployment = requireDeployment(name);
            deployment.replicas = replicas;
            deployment.generation++;

            ReplicaSet active = deployment.replicaSets.values()
                .stream()
                .max(Comparator.comparingInt(ReplicaSet::generation))
                .orElseThrow();

            active.setDesiredReplicas(replicas);

            reconcile(name);
        }

        void updateImage(
            String deploymentName,
            String containerName,
            String image
        ) {
            Deployment deployment = requireDeployment(deploymentName);

            List<ContainerSpec> updatedContainers =
                new ArrayList<>(deployment.template.containers());

            boolean found = false;

            for (int i = 0; i < updatedContainers.size(); i++) {
                ContainerSpec old = updatedContainers.get(i);

                if (old.name().equals(containerName)) {
                    updatedContainers.set(
                        i,
                        new ContainerSpec(
                            old.name(),
                            image,
                            old.port(),
                            old.cpuRequestMillicores(),
                            old.memoryRequestMiB()
                        )
                    );

                    found = true;
                }
            }

            if (!found) {
                throw new NotFoundException(
                    "Container not found"
                );
            }

            for (ReplicaSet rs : deployment.replicaSets.values()) {
                rs.setDesiredReplicas(0);
            }

            deployment.template = new PodTemplate(
                deployment.template.labels(),
                updatedContainers
            );

            deployment.generation++;

            ReplicaSet next = createReplicaSet(
                deployment,
                deployment.template,
                deployment.replicas,
                (int) deployment.generation
            );

            next.setDesiredReplicas(deployment.replicas);

            reconcile(deploymentName);
        }

        void createService(Service service) {
            if (services.containsKey(service.name)) {
                throw new ConflictException(
                    "Service already exists"
                );
            }

            service.clusterIP =
                "10.96.0." + serviceIpCounter++;

            services.put(service.name, service);
        }

        List<Endpoint> endpoints(String serviceName) {
            Service service = services.get(serviceName);

            if (service == null) {
                throw new NotFoundException("Service not found");
            }

            return service.discoverEndpoints(pods);
        }

        DeploymentStatus status(String name) {
            Deployment deployment = requireDeployment(name);

            int actual = 0;
            int ready = 0;

            for (ReplicaSet rs : deployment.replicaSets.values()) {
                actual += rs.pods().size();
                ready += rs.readyReplicas();
            }

            DeploymentCondition condition;

            if (ready == deployment.replicas) {
                condition = DeploymentCondition.AVAILABLE;
            } else if (ready > 0) {
                condition = DeploymentCondition.PROGRESSING;
            } else {
                condition = DeploymentCondition.DEGRADED;
            }

            return new DeploymentStatus(
                name,
                deployment.replicas,
                actual,
                ready,
                deployment.generation,
                condition
            );
        }

        void failPod(String name) {
            Pod pod = pods.get(name);

            if (pod == null) {
                throw new NotFoundException("Pod not found");
            }

            pod.fail();
        }

        Deployment requireDeployment(String name) {
            Deployment deployment = deployments.get(name);

            if (deployment == null) {
                throw new NotFoundException(
                    "Deployment not found: " + name
                );
            }

            return deployment;
        }

        void printStatus(String name) {
            System.out.println(status(name));

            Deployment deployment = requireDeployment(name);

            deployment.replicaSets.values().forEach(rs ->
                System.out.println(
                    "  " + rs.name() +
                    " desired=" + rs.desiredReplicas() +
                    " ready=" + rs.readyReplicas()
                )
            );
        }

        void printEndpoints(String name) {
            List<Endpoint> discovered = endpoints(name);

            System.out.println("Service: " + name);

            discovered.forEach(System.out::println);

            if (discovered.isEmpty()) {
                System.out.println("No ready endpoints");
            }
        }
    }

    private static final Pattern NAME_PATTERN =
        Pattern.compile("[a-z0-9]([-a-z0-9]*[a-z0-9])?");

    static void validateName(String name) {
        if (name == null ||
            name.length() > 63 ||
            !NAME_PATTERN.matcher(name).matches()) {
            throw new ValidationException(
                "Invalid Kubernetes object name"
            );
        }
    }

    static void validateLabels(Map<String, String> labels) {
        Objects.requireNonNull(labels);

        labels.forEach((key, value) -> {
            if (key == null ||
                key.isBlank() ||
                key.length() > 253 ||
                value == null ||
                value.length() > 63) {
                throw new ValidationException(
                    "Invalid Kubernetes label"
                );
            }
        });
    }

    static void validateSelector(
        Map<String, String> selector,
        PodTemplate template
    ) {
        validateLabels(selector);

        if (selector.isEmpty()) {
            throw new ValidationException(
                "Selector cannot be empty"
            );
        }

        boolean matches = selector.entrySet().stream().allMatch(
            entry -> Objects.equals(
                template.labels().get(entry.getKey()),
                entry.getValue()
            )
        );

        if (!matches) {
            throw new ValidationException(
                "Pod template does not satisfy selector"
            );
        }
    }

    static void validatePort(int port) {
        if (port < 1 || port > 65535) {
            throw new ValidationException("Invalid port");
        }
    }

    public static void main(String[] args) {
        try {
            Cluster cluster = new Cluster("production");

            cluster.addListener((name, status) ->
                System.out.println(
                    "Reconciled: " + status
                )
            );

            ContainerSpec container = new ContainerSpec(
                "web",
                "nginx:1.27",
                8080,
                100,
                128
            );

            PodTemplate template = new PodTemplate(
                Map.of(
                    "app", "web",
                    "tier", "frontend"
                ),
                List.of(container)
            );

            Deployment deployment = new Deployment(
                "web-app",
                Map.of("app", "web"),
                template,
                3,
                new RollingUpdatePolicy(1, 0),
                new DeploymentPolicy(2, true)
            );

            System.out.println("\nINITIAL DEPLOYMENT");
            cluster.createDeployment(deployment);
            cluster.printStatus("web-app");

            Service service = new Service(
                "web-service",
                Map.of("app", "web"),
                80,
                8080,
                ServiceType.CLUSTER_IP
            );

            cluster.createService(service);

            System.out.println("\nSERVICE ENDPOINTS");
            cluster.printEndpoints("web-service");

            System.out.println("\nSCALING");
            cluster.scale("web-app", 4);
            cluster.printStatus("web-app");

            System.out.println("\nIMAGE UPDATE");
            cluster.updateImage(
                "web-app",
                "web",
                "nginx:1.28"
            );
            cluster.printStatus("web-app");

            System.out.println("\nPOD FAILURE");

            String firstPod = cluster.pods.keySet()
                .iterator()
                .next();

            cluster.failPod(firstPod);
            cluster.printEndpoints("web-service");

            System.out.println("\nRECONCILIATION");
            cluster.reconcile("web-app");
            cluster.printStatus("web-app");

            System.out.println("\nFINAL SERVICE ENDPOINTS");
            cluster.printEndpoints("web-service");

        } catch (KubernetesException exception) {
            System.err.println(
                "Kubernetes operation failed: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
