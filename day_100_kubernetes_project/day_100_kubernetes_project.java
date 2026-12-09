import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/*
 * Enterprise Kubernetes deployment governance model.
 *
 * Java 17
 *
 * Features:
 * - Typed cluster domain model
 * - Resource admission
 * - Namespace quotas
 * - Scheduling policies
 * - Deployment lifecycle
 * - Rolling releases
 * - Health verification
 * - Revision history
 * - Service discovery
 * - Failure reconciliation
 * - Immutable deployment specifications
 *
 * No third-party dependencies.
 */

public class Main {

    enum PodPhase {
        PENDING,
        RUNNING,
        FAILED,
        TERMINATING
    }

    enum DeploymentPhase {
        PENDING,
        PROGRESSING,
        AVAILABLE,
        DEGRADED
    }

    static class KubernetesException extends RuntimeException {
        KubernetesException(String message) {
            super(message);
        }
    }

    static class AdmissionException extends KubernetesException {
        AdmissionException(String message) {
            super(message);
        }
    }

    static class SchedulingException extends KubernetesException {
        SchedulingException(String message) {
            super(message);
        }
    }

    static class DeploymentException extends KubernetesException {
        DeploymentException(String message) {
            super(message);
        }
    }

    record ResourceRequest(int cpuMillicores, int memoryMiB) {
        ResourceRequest {
            if (cpuMillicores <= 0 || memoryMiB <= 0) {
                throw new IllegalArgumentException(
                    "Resource requests must be positive"
                );
            }
        }
    }

    record NamespacePolicy(
        String name,
        int cpuQuota,
        int memoryQuota
    ) {
        NamespacePolicy {
            Objects.requireNonNull(name);

            if (
                name.isBlank() ||
                cpuQuota <= 0 ||
                memoryQuota <= 0
            ) {
                throw new IllegalArgumentException(
                    "Invalid namespace policy"
                );
            }
        }
    }

    record DeploymentSpec(
        String name,
        String namespace,
        String image,
        int replicas,
        ResourceRequest resources,
        Map<String, String> labels,
        int maxSurge,
        int maxUnavailable
    ) {
        DeploymentSpec {
            Objects.requireNonNull(name);
            Objects.requireNonNull(namespace);
            Objects.requireNonNull(image);
            Objects.requireNonNull(resources);
            Objects.requireNonNull(labels);

            if (
                name.isBlank() ||
                namespace.isBlank() ||
                image.isBlank() ||
                replicas < 1 ||
                maxSurge < 0 ||
                maxUnavailable < 0 ||
                maxSurge + maxUnavailable == 0
            ) {
                throw new IllegalArgumentException(
                    "Invalid deployment specification"
                );
            }

            labels = Collections.unmodifiableMap(
                new HashMap<>(labels)
            );
        }

        DeploymentSpec withImage(String newImage) {
            return new DeploymentSpec(
                name,
                namespace,
                newImage,
                replicas,
                resources,
                labels,
                maxSurge,
                maxUnavailable
            );
        }

        DeploymentSpec withReplicas(int newReplicas) {
            return new DeploymentSpec(
                name,
                namespace,
                image,
                newReplicas,
                resources,
                labels,
                maxSurge,
                maxUnavailable
            );
        }
    }

    static final class Pod {
        final UUID id = UUID.randomUUID();
        final String name;
        final String namespace;
        final String deployment;
        final String image;
        final ResourceRequest resources;
        final Map<String, String> labels;
        final Instant createdAt = Instant.now();

        String nodeName;
        PodPhase phase = PodPhase.PENDING;
        boolean ready;
        int restartCount;

        Pod(
            String name,
            DeploymentSpec spec,
            int revision
        ) {
            this.name = name;
            this.namespace = spec.namespace();
            this.deployment = spec.name();
            this.image = spec.image();
            this.resources = spec.resources();

            Map<String, String> podLabels =
                new HashMap<>(spec.labels());

            podLabels.put("app", spec.name());
            podLabels.put("revision", String.valueOf(revision));

            this.labels = Collections.unmodifiableMap(podLabels);
        }
    }

    static final class Node {
        final String name;
        final int cpuCapacity;
        final int memoryCapacity;

        int availableCpu;
        int availableMemory;
        boolean ready = true;

        final Set<UUID> podIds = new HashSet<>();

        Node(String name, int cpu, int memory) {
            if (
                name == null ||
                name.isBlank() ||
                cpu <= 0 ||
                memory <= 0
            ) {
                throw new IllegalArgumentException("Invalid node");
            }

            this.name = name;
            this.cpuCapacity = cpu;
            this.memoryCapacity = memory;
            this.availableCpu = cpu;
            this.availableMemory = memory;
        }

        boolean canHost(ResourceRequest request) {
            return ready
                && availableCpu >= request.cpuMillicores()
                && availableMemory >= request.memoryMiB();
        }

        void allocate(Pod pod) {
            if (!canHost(pod.resources)) {
                throw new SchedulingException(
                    "Insufficient node resources: " + name
                );
            }

            if (!podIds.add(pod.id)) {
                throw new KubernetesException(
                    "Pod already allocated"
                );
            }

            availableCpu -= pod.resources.cpuMillicores();
            availableMemory -= pod.resources.memoryMiB();
        }

        void release(Pod pod) {
            if (!podIds.remove(pod.id)) {
                return;
            }

            availableCpu = Math.min(
                cpuCapacity,
                availableCpu + pod.resources.cpuMillicores()
            );

            availableMemory = Math.min(
                memoryCapacity,
                availableMemory + pod.resources.memoryMiB()
            );
        }
    }

    static final class Deployment {
        DeploymentSpec spec;
        int revision = 1;
        long generation = 1;
        DeploymentPhase phase = DeploymentPhase.PENDING;

        final List<UUID> podIds = new ArrayList<>();
        final List<DeploymentSpec> revisions = new ArrayList<>();

        Deployment(DeploymentSpec spec) {
            this.spec = spec;
            revisions.add(spec);
        }
    }

    static final class Service {
        final String name;
        final String namespace;
        final Map<String, String> selector;
        final int port;
        final int targetPort;

        Service(
            String name,
            String namespace,
            Map<String, String> selector,
            int port,
            int targetPort
        ) {
            if (
                name == null ||
                name.isBlank() ||
                port < 1 ||
                port > 65535 ||
                targetPort < 1 ||
                targetPort > 65535
            ) {
                throw new IllegalArgumentException(
                    "Invalid service configuration"
                );
            }

            this.name = name;
            this.namespace = namespace;
            this.selector = Map.copyOf(selector);
            this.port = port;
            this.targetPort = targetPort;
        }
    }

    static final class Cluster {
        private final String name;

        private final Map<String, Node> nodes =
            new LinkedHashMap<>();

        private final Map<String, NamespacePolicy> namespaces =
            new HashMap<>();

        private final Map<UUID, Pod> pods =
            new HashMap<>();

        private final Map<String, Deployment> deployments =
            new LinkedHashMap<>();

        private final Map<String, Service> services =
            new HashMap<>();

        private int nextPodNumber = 1;

        Cluster(String name) {
            if (name == null || name.isBlank()) {
                throw new IllegalArgumentException(
                    "Cluster name is required"
                );
            }

            this.name = name;
        }

        private String key(String namespace, String name) {
            return namespace + "/" + name;
        }

        void registerNode(Node node) {
            if (nodes.putIfAbsent(node.name, node) != null) {
                throw new KubernetesException(
                    "Duplicate node: " + node.name
                );
            }
        }

        void registerNamespace(NamespacePolicy policy) {
            if (
                namespaces.putIfAbsent(
                    policy.name(),
                    policy
                ) != null
            ) {
                throw new KubernetesException(
                    "Namespace already exists"
                );
            }
        }

        private List<Pod> namespacePods(String namespace) {
            return pods.values().stream()
                .filter(p -> p.namespace.equals(namespace))
                .toList();
        }

        private void validateAdmission(
            String namespace,
            ResourceRequest request
        ) {
            NamespacePolicy policy = namespaces.get(namespace);

            if (policy == null) {
                throw new AdmissionException(
                    "Unknown namespace: " + namespace
                );
            }

            int usedCpu = 0;
            int usedMemory = 0;

            for (Pod pod : namespacePods(namespace)) {
                if (
                    pod.phase == PodPhase.RUNNING ||
                    pod.phase == PodPhase.PENDING
                ) {
                    usedCpu += pod.resources.cpuMillicores();
                    usedMemory += pod.resources.memoryMiB();
                }
            }

            if (
                usedCpu + request.cpuMillicores() >
                policy.cpuQuota()
            ) {
                throw new AdmissionException(
                    "Namespace CPU quota exceeded"
                );
            }

            if (
                usedMemory + request.memoryMiB() >
                policy.memoryQuota()
            ) {
                throw new AdmissionException(
                    "Namespace memory quota exceeded"
                );
            }
        }

        private Node schedule(Pod pod) {
            List<Node> candidates = nodes.values().stream()
                .filter(node -> node.canHost(pod.resources))
                .sorted(
                    Comparator.comparingDouble(
                        node ->
                            (double) node.availableCpu /
                                node.cpuCapacity +
                            (double) node.availableMemory /
                                node.memoryCapacity
                    ).reversed()
                )
                .toList();

            if (candidates.isEmpty()) {
                throw new SchedulingException(
                    "No eligible node for " + pod.name
                );
            }

            Node selected = candidates.getFirst();
            selected.allocate(pod);

            pod.nodeName = selected.name;
            pod.phase = PodPhase.RUNNING;
            pod.ready = true;

            return selected;
        }

        private Pod createPod(
            Deployment deployment,
            DeploymentSpec podSpec
        ) {
            validateAdmission(
                podSpec.namespace(),
                podSpec.resources()
            );

            String podName =
                podSpec.name() + "-r" +
                deployment.revision + "-" +
                nextPodNumber++;

            Pod pod = new Pod(
                podName,
                podSpec,
                deployment.revision
            );

            pods.put(pod.id, pod);

            try {
                schedule(pod);
            } catch (RuntimeException error) {
                pods.remove(pod.id);
                throw error;
            }

            deployment.podIds.add(pod.id);

            System.out.printf(
                "Scheduled %s on %s%n",
                pod.name,
                pod.nodeName
            );

            return pod;
        }

        private void deletePod(UUID id) {
            Pod pod = pods.get(id);

            if (pod == null) {
                return;
            }

            Node node = nodes.get(pod.nodeName);

            if (node != null) {
                node.release(pod);
            }

            pod.phase = PodPhase.TERMINATING;
            pod.ready = false;

            pods.remove(id);
        }

        void createDeployment(DeploymentSpec spec) {
            String key = key(spec.namespace(), spec.name());

            if (deployments.containsKey(key)) {
                throw new DeploymentException(
                    "Deployment already exists"
                );
            }

            if (!namespaces.containsKey(spec.namespace())) {
                throw new AdmissionException(
                    "Namespace not registered"
                );
            }

            Deployment deployment = new Deployment(spec);
            deployment.phase = DeploymentPhase.PROGRESSING;
            deployments.put(key, deployment);

            try {
                for (int i = 0; i < spec.replicas(); i++) {
                    createPod(deployment, spec);
                }

                deployment.phase = DeploymentPhase.AVAILABLE;
            } catch (RuntimeException error) {
                for (UUID id : new ArrayList<>(
                    deployment.podIds
                )) {
                    deletePod(id);
                }

                deployments.remove(key);
                throw error;
            }
        }

        void scale(String key, int replicas) {
            if (replicas < 1) {
                throw new IllegalArgumentException(
                    "Replicas must be positive"
                );
            }

            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new DeploymentException(
                    "Deployment not found"
                );
            }

            DeploymentSpec previousSpec = deployment.spec;
            List<UUID> previousIds =
                new ArrayList<>(deployment.podIds);

            deployment.spec =
                deployment.spec.withReplicas(replicas);

            try {
                while (deployment.podIds.size() < replicas) {
                    createPod(deployment, deployment.spec);
                }

                while (deployment.podIds.size() > replicas) {
                    UUID id = deployment.podIds.removeLast();
                    deletePod(id);
                }

                deployment.generation++;
                deployment.phase = DeploymentPhase.AVAILABLE;

            } catch (RuntimeException error) {
                for (UUID id : new ArrayList<>(
                    deployment.podIds
                )) {
                    if (!previousIds.contains(id)) {
                        deletePod(id);
                    }
                }

                deployment.podIds.clear();
                deployment.podIds.addAll(previousIds);
                deployment.spec = previousSpec;

                throw error;
            }
        }

        void rollingUpdate(String key, String newImage) {
            if (newImage == null || newImage.isBlank()) {
                throw new IllegalArgumentException(
                    "Image reference is required"
                );
            }

            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new DeploymentException(
                    "Deployment not found"
                );
            }

            DeploymentSpec oldSpec = deployment.spec;
            int oldRevision = deployment.revision;

            List<UUID> oldIds =
                new ArrayList<>(deployment.podIds);

            DeploymentSpec newSpec =
                oldSpec.withImage(newImage);

            List<UUID> replacementIds = new ArrayList<>();

            deployment.phase = DeploymentPhase.PROGRESSING;

            try {
                deployment.revision++;

                for (int i = 0; i < newSpec.replicas(); i++) {
                    Pod replacement = createPod(
                        deployment,
                        newSpec
                    );

                    if (!replacement.ready) {
                        throw new DeploymentException(
                            "Readiness verification failed"
                        );
                    }

                    replacementIds.add(replacement.id);
                }

                for (UUID id : oldIds) {
                    deletePod(id);
                }

                deployment.podIds.clear();
                deployment.podIds.addAll(replacementIds);

                deployment.spec = newSpec;
                deployment.revisions.add(newSpec);
                deployment.generation++;
                deployment.phase = DeploymentPhase.AVAILABLE;

            } catch (RuntimeException error) {
                for (UUID id : replacementIds) {
                    deletePod(id);
                }

                deployment.podIds.clear();
                deployment.podIds.addAll(oldIds);
                deployment.spec = oldSpec;
                deployment.revision = oldRevision;
                deployment.phase = DeploymentPhase.AVAILABLE;

                throw error;
            }
        }

        void rollback(String key) {
            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new DeploymentException(
                    "Deployment not found"
                );
            }

            if (deployment.revisions.size() < 2) {
                throw new DeploymentException(
                    "No previous revision"
                );
            }

            DeploymentSpec previous =
                deployment.revisions.get(
                    deployment.revisions.size() - 2
                );

            rollingUpdate(key, previous.image());
        }

        void registerService(Service service) {
            String key = key(
                service.namespace,
                service.name
            );

            if (!namespaces.containsKey(service.namespace)) {
                throw new AdmissionException(
                    "Service namespace does not exist"
                );
            }

            if (services.putIfAbsent(key, service) != null) {
                throw new KubernetesException(
                    "Service already exists"
                );
            }
        }

        List<String> discoverEndpoints(String key) {
            Service service = services.get(key);

            if (service == null) {
                throw new KubernetesException(
                    "Service not found"
                );
            }

            return pods.values().stream()
                .filter(pod ->
                    pod.namespace.equals(service.namespace) &&
                    pod.phase == PodPhase.RUNNING &&
                    pod.ready &&
                    service.selector.entrySet().stream().allMatch(
                        entry -> Objects.equals(
                            pod.labels.get(entry.getKey()),
                            entry.getValue()
                        )
                    )
                )
                .map(pod ->
                    pod.name + "@" +
                    pod.nodeName + ":" +
                    service.targetPort
                )
                .toList();
        }

        void failNode(String nodeName) {
            Node node = nodes.get(nodeName);

            if (node == null) {
                throw new KubernetesException(
                    "Unknown node"
                );
            }

            node.ready = false;

            List<UUID> affected =
                new ArrayList<>(node.podIds);

            Set<String> affectedDeployments = new HashSet<>();

            for (UUID id : affected) {
                Pod pod = pods.get(id);

                if (pod == null) continue;

                affectedDeployments.add(
                    key(pod.namespace, pod.deployment)
                );

                Deployment deployment = deployments.get(
                    key(pod.namespace, pod.deployment)
                );

                if (deployment != null) {
                    deployment.podIds.remove(id);
                }

                node.release(pod);
                pods.remove(id);
            }

            for (String deploymentKey : affectedDeployments) {
                Deployment deployment =
                    deployments.get(deploymentKey);

                if (deployment == null) continue;

                try {
                    while (
                        deployment.podIds.size() <
                        deployment.spec.replicas()
                    ) {
                        createPod(deployment, deployment.spec);
                    }

                    deployment.phase = DeploymentPhase.AVAILABLE;
                } catch (SchedulingException error) {
                    deployment.phase = DeploymentPhase.DEGRADED;
                    System.err.println(error.getMessage());
                }
            }
        }

        void recoverNode(String nodeName) {
            Node node = nodes.get(nodeName);

            if (node == null) {
                throw new KubernetesException(
                    "Unknown node"
                );
            }

            node.ready = true;
        }

        void report() {
            System.out.println("\nCLUSTER: " + name);

            System.out.println("\nNODES");

            nodes.values().forEach(node ->
                System.out.printf(
                    "%s ready=%s cpu=%d memory=%d pods=%d%n",
                    node.name,
                    node.ready,
                    node.availableCpu,
                    node.availableMemory,
                    node.podIds.size()
                )
            );

            System.out.println("\nDEPLOYMENTS");

            deployments.forEach((key, deployment) -> {
                long ready = deployment.podIds.stream()
                    .map(pods::get)
                    .filter(Objects::nonNull)
                    .filter(pod -> pod.ready)
                    .count();

                System.out.printf(
                    "%s image=%s desired=%d ready=%d revision=%d state=%s%n",
                    key,
                    deployment.spec.image(),
                    deployment.spec.replicas(),
                    ready,
                    deployment.revision,
                    deployment.phase
                );
            });
        }
    }

    public static void main(String[] args) {
        try {
            Cluster cluster =
                new Cluster("enterprise-production");

            cluster.registerNode(
                new Node("worker-01", 4000, 8192)
            );

            cluster.registerNode(
                new Node("worker-02", 4000, 8192)
            );

            cluster.registerNode(
                new Node("worker-03", 8000, 16384)
            );

            cluster.registerNamespace(
                new NamespacePolicy(
                    "production",
                    12000,
                    30000
                )
            );

            DeploymentSpec paymentSpec =
                new DeploymentSpec(
                    "payment-api",
                    "production",
                    "registry.example.com/payment-api:1.0.0",
                    3,
                    new ResourceRequest(500, 512),
                    Map.of("tier", "backend"),
                    1,
                    0
                );

            cluster.createDeployment(paymentSpec);

            cluster.registerService(
                new Service(
                    "payment-service",
                    "production",
                    Map.of("app", "payment-api"),
                    80,
                    8080
                )
            );

            cluster.report();

            System.out.println("\nSERVICE ENDPOINTS");

            cluster.discoverEndpoints(
                "production/payment-service"
            ).forEach(System.out::println);

            System.out.println("\nSCALING");

            cluster.scale(
                "production/payment-api",
                4
            );

            System.out.println("\nROLLING UPDATE");

            cluster.rollingUpdate(
                "production/payment-api",
                "registry.example.com/payment-api:2.0.0"
            );

            cluster.report();

            System.out.println("\nNODE FAILURE");

            cluster.failNode("worker-01");

            cluster.report();

            System.out.println("\nNODE RECOVERY");

            cluster.recoverNode("worker-01");

            System.out.println("\nROLLBACK");

            cluster.rollback("production/payment-api");

            cluster.report();

        } catch (KubernetesException error) {
            System.err.println(
                "Cluster operation failed: " +
                error.getMessage()
            );

            System.exit(1);
        } catch (IllegalArgumentException error) {
            System.err.println(
                "Configuration error: " +
                error.getMessage()
            );

            System.exit(2);
        }
    }
}
