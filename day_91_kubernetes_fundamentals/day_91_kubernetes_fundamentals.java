import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Collectors;

/**
 * Kubernetes Fundamentals
 *
 * Enterprise-oriented Kubernetes cluster management model.
 *
 * Covers:
 * - Control-plane architecture
 * - Nodes and scheduling
 * - Pod lifecycle
 * - Deployments and ReplicaSets
 * - Services
 * - Resource allocation
 * - Reconciliation
 * - Rolling updates
 * - Node failure
 * - Pod recovery
 * - Cluster validation
 *
 * Compile:
 * javac KubernetesFundamentals.java
 *
 * Run:
 * java KubernetesFundamentals
 */

public class KubernetesFundamentals {

    // -----------------------------------------------------
    // EXCEPTIONS
    // -----------------------------------------------------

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

    static class SchedulingException extends KubernetesException {
        SchedulingException(String message) {
            super(message);
        }
    }

    static class ResourceException extends KubernetesException {
        ResourceException(String message) {
            super(message);
        }
    }

    static class NotFoundException extends KubernetesException {
        NotFoundException(String message) {
            super(message);
        }
    }


    // -----------------------------------------------------
    // ENUMERATIONS
    // -----------------------------------------------------

    enum NodeStatus {
        READY,
        NOT_READY,
        CORDONED
    }

    enum PodStatus {
        PENDING,
        RUNNING,
        FAILED,
        SUCCEEDED,
        TERMINATING
    }

    enum ComponentStatus {
        HEALTHY,
        UNHEALTHY
    }

    enum DeploymentStatus {
        ACTIVE,
        UPDATING,
        DEGRADED
    }


    // -----------------------------------------------------
    // VALIDATION
    // -----------------------------------------------------

    static void requireText(String value, String field) {
        if (value == null || value.isBlank()) {
            throw new ValidationException(
                field + " cannot be empty"
            );
        }
    }

    static void requirePositive(int value, String field) {
        if (value <= 0) {
            throw new ValidationException(
                field + " must be positive"
            );
        }
    }


    // -----------------------------------------------------
    // RESOURCE MODEL
    // -----------------------------------------------------

    record ResourceRequirements(
        int cpuMillicores,
        int memoryMB
    ) {
        ResourceRequirements {
            requirePositive(cpuMillicores, "CPU request");
            requirePositive(memoryMB, "Memory request");
        }
    }

    record ResourceUsage(
        int cpuMillicores,
        int memoryMB
    ) {}


    // -----------------------------------------------------
    // CONTAINER
    // -----------------------------------------------------

    static class Container {

        private final String name;
        private String image;
        private final ResourceRequirements resources;

        private boolean ready = true;
        private int restartCount = 0;

        Container(
            String name,
            String image,
            ResourceRequirements resources
        ) {
            requireText(name, "Container name");
            requireText(image, "Container image");

            this.name = name;
            this.image = image;
            this.resources = Objects.requireNonNull(resources);
        }

        String getName() {
            return name;
        }

        String getImage() {
            return image;
        }

        ResourceRequirements getResources() {
            return resources;
        }

        boolean isReady() {
            return ready;
        }

        int getRestartCount() {
            return restartCount;
        }

        void restart() {
            restartCount++;
            ready = true;
        }

        void setReady(boolean ready) {
            this.ready = ready;
        }

        void updateImage(String newImage) {
            requireText(newImage, "New image");
            image = newImage;
        }
    }


    // -----------------------------------------------------
    // POD
    // -----------------------------------------------------

    static class Pod {

        private final String uid;
        private final String name;
        private final String namespace;

        private final Container container;
        private final ResourceRequirements resources;
        private final Map<String, String> labels;

        private PodStatus status = PodStatus.PENDING;
        private String nodeName;

        private int restartCount = 0;
        private final Instant createdAt = Instant.now();

        Pod(
            String name,
            String namespace,
            Container container,
            Map<String, String> labels
        ) {
            requireText(name, "Pod name");
            requireText(namespace, "Namespace");

            this.uid = UUID.randomUUID().toString();
            this.name = name;
            this.namespace = namespace;
            this.container = Objects.requireNonNull(container);
            this.resources = container.getResources();

            this.labels = Collections.unmodifiableMap(
                new HashMap<>(labels)
            );
        }

        String getUid() {
            return uid;
        }

        String getName() {
            return name;
        }

        String getNamespace() {
            return namespace;
        }

        String getNodeName() {
            return nodeName;
        }

        PodStatus getStatus() {
            return status;
        }

        Container getContainer() {
            return container;
        }

        ResourceRequirements getResources() {
            return resources;
        }

        Map<String, String> getLabels() {
            return labels;
        }

        Instant getCreatedAt() {
            return createdAt;
        }

        boolean isReady() {
            return status == PodStatus.RUNNING &&
                   container.isReady();
        }

        void assignNode(String nodeName) {
            this.nodeName = nodeName;
        }

        void start() {
            if (status != PodStatus.PENDING) {
                throw new KubernetesException(
                    "Only pending pods can start"
                );
            }

            status = PodStatus.RUNNING;
        }

        void fail() {
            status = PodStatus.FAILED;
            container.setReady(false);
        }

        void restart() {
            if (status != PodStatus.FAILED) {
                throw new KubernetesException(
                    "Pod must be failed before restarting"
                );
            }

            container.restart();
            restartCount++;
            status = PodStatus.PENDING;
        }

        void terminate() {
            status = PodStatus.TERMINATING;
            container.setReady(false);
        }
    }


    // -----------------------------------------------------
    // CONTROL PLANE
    // -----------------------------------------------------

    static class ControlPlane {

        private final Map<String, ComponentStatus> components =
            new LinkedHashMap<>();

        ControlPlane() {
            components.put(
                "kube-apiserver",
                ComponentStatus.HEALTHY
            );

            components.put(
                "etcd",
                ComponentStatus.HEALTHY
            );

            components.put(
                "kube-scheduler",
                ComponentStatus.HEALTHY
            );

            components.put(
                "kube-controller-manager",
                ComponentStatus.HEALTHY
            );
        }

        boolean isHealthy() {
            return components.values()
                .stream()
                .allMatch(
                    status -> status == ComponentStatus.HEALTHY
                );
        }

        void updateComponent(
            String name,
            ComponentStatus status
        ) {
            if (!components.containsKey(name)) {
                throw new NotFoundException(
                    "Unknown control-plane component: " + name
                );
            }

            components.put(name, status);
        }

        void requireHealthy() {
            if (!isHealthy()) {
                throw new KubernetesException(
                    "Control plane is unhealthy"
                );
            }
        }

        Map<String, ComponentStatus> getComponents() {
            return Collections.unmodifiableMap(components);
        }
    }


    // -----------------------------------------------------
    // WORKER NODE
    // -----------------------------------------------------

    static class WorkerNode {

        private final String name;
        private final ResourceRequirements capacity;

        private NodeStatus status = NodeStatus.READY;

        private final Map<String, Pod> assignedPods =
            new LinkedHashMap<>();

        WorkerNode(
            String name,
            ResourceRequirements capacity
        ) {
            requireText(name, "Node name");

            this.name = name;
            this.capacity = Objects.requireNonNull(capacity);
        }

        String getName() {
            return name;
        }

        NodeStatus getStatus() {
            return status;
        }

        ResourceRequirements getCapacity() {
            return capacity;
        }

        void setStatus(NodeStatus status) {
            this.status = status;
        }

        Map<String, Pod> getAssignedPods() {
            return Collections.unmodifiableMap(assignedPods);
        }

        ResourceUsage getAllocatedResources() {
            int cpu = 0;
            int memory = 0;

            for (Pod pod : assignedPods.values()) {
                if (
                    pod.getStatus() == PodStatus.RUNNING ||
                    pod.getStatus() == PodStatus.PENDING
                ) {
                    cpu += pod.getResources().cpuMillicores();
                    memory += pod.getResources().memoryMB();
                }
            }

            return new ResourceUsage(cpu, memory);
        }

        boolean canFit(ResourceRequirements request) {
            if (status != NodeStatus.READY) {
                return false;
            }

            ResourceUsage usage = getAllocatedResources();

            return (
                usage.cpuMillicores()
                    + request.cpuMillicores()
                    <= capacity.cpuMillicores() &&
                usage.memoryMB()
                    + request.memoryMB()
                    <= capacity.memoryMB()
            );
        }

        void attach(Pod pod) {
            if (!canFit(pod.getResources())) {
                throw new ResourceException(
                    "Insufficient resources on " + name
                );
            }

            if (assignedPods.containsKey(pod.getUid())) {
                throw new ValidationException(
                    "Pod already assigned"
                );
            }

            assignedPods.put(pod.getUid(), pod);
            pod.assignNode(name);
        }

        void detach(String podId) {
            assignedPods.remove(podId);
        }
    }


    // -----------------------------------------------------
    // DEPLOYMENT
    // -----------------------------------------------------

    static class Deployment {

        private final String name;
        private final String namespace;

        private String image;
        private int desiredReplicas;

        private final ResourceRequirements resources;
        private final Map<String, String> labels;

        private final Set<String> podIds =
            new LinkedHashSet<>();

        private int generation = 1;

        private DeploymentStatus status =
            DeploymentStatus.ACTIVE;

        Deployment(
            String name,
            String namespace,
            String image,
            int replicas,
            ResourceRequirements resources,
            Map<String, String> labels
        ) {
            requireText(name, "Deployment name");
            requireText(namespace, "Namespace");
            requireText(image, "Image");

            if (replicas < 0) {
                throw new ValidationException(
                    "Replica count cannot be negative"
                );
            }

            this.name = name;
            this.namespace = namespace;
            this.image = image;
            this.desiredReplicas = replicas;
            this.resources = Objects.requireNonNull(resources);

            this.labels = Collections.unmodifiableMap(
                new HashMap<>(labels)
            );
        }

        String getName() {
            return name;
        }

        String getNamespace() {
            return namespace;
        }

        String getImage() {
            return image;
        }

        int getDesiredReplicas() {
            return desiredReplicas;
        }

        String getKey() {
            return namespace + "/" + name;
        }
    }


    // -----------------------------------------------------
    // SERVICE
    // -----------------------------------------------------

    static class ClusterService {

        private final String name;
        private final String namespace;

        private final Map<String, String> selector;

        private final int port;
        private final int targetPort;

        ClusterService(
            String name,
            String namespace,
            Map<String, String> selector,
            int port,
            int targetPort
        ) {
            requireText(name, "Service name");
            requireText(namespace, "Service namespace");

            if (
                port < 1 || port > 65535 ||
                targetPort < 1 || targetPort > 65535
            ) {
                throw new ValidationException(
                    "Invalid service port"
                );
            }

            if (selector.isEmpty()) {
                throw new ValidationException(
                    "Service selector cannot be empty"
                );
            }

            this.name = name;
            this.namespace = namespace;

            this.selector = Collections.unmodifiableMap(
                new HashMap<>(selector)
            );

            this.port = port;
            this.targetPort = targetPort;
        }

        String getKey() {
            return namespace + "/" + name;
        }

        String getNamespace() {
            return namespace;
        }

        Map<String, String> getSelector() {
            return selector;
        }

        int getTargetPort() {
            return targetPort;
        }
    }


    // -----------------------------------------------------
    // SCHEDULER
    // -----------------------------------------------------

    static class Scheduler {

        WorkerNode schedule(
            Pod pod,
            Map<String, WorkerNode> nodes
        ) {
            Optional<WorkerNode> selected = nodes.values()
                .stream()
                .filter(node -> node.canFit(pod.getResources()))
                .min(
                    Comparator.comparingInt(
                        node -> node.getCapacity().cpuMillicores()
                            - node.getAllocatedResources()
                                .cpuMillicores()
                            - pod.getResources().cpuMillicores()
                    )
                );

            if (selected.isEmpty()) {
                throw new SchedulingException(
                    "No eligible node for pod " + pod.getName()
                );
            }

            WorkerNode node = selected.get();

            node.attach(pod);
            pod.start();

            return node;
        }
    }


    // -----------------------------------------------------
    // CLUSTER MANAGEMENT SERVICE
    // -----------------------------------------------------

    static class KubernetesCluster {

        private final String name;

        private final ControlPlane controlPlane =
            new ControlPlane();

        private final Scheduler scheduler =
            new Scheduler();

        private final Map<String, WorkerNode> nodes =
            new LinkedHashMap<>();

        private final Map<String, Pod> pods =
            new LinkedHashMap<>();

        private final Map<String, Deployment> deployments =
            new LinkedHashMap<>();

        private final Map<String, ClusterService> services =
            new LinkedHashMap<>();

        private final List<String> events =
            new ArrayList<>();

        private final AtomicInteger sequence =
            new AtomicInteger();

        KubernetesCluster(String name) {
            requireText(name, "Cluster name");
            this.name = name;
        }

        private void record(String event) {
            String entry = Instant.now() + " " + event;
            events.add(entry);
            System.out.println("[EVENT] " + entry);
        }

        private void requireApi() {
            controlPlane.requireHealthy();
        }

        ControlPlane getControlPlane() {
            return controlPlane;
        }

        void addNode(WorkerNode node) {
            requireApi();

            if (nodes.containsKey(node.getName())) {
                throw new ValidationException(
                    "Duplicate node"
                );
            }

            nodes.put(node.getName(), node);
            record("NodeAdded: " + node.getName());
        }

        private Pod buildPod(
            Deployment deployment,
            String suffix,
            String image
        ) {
            String podName =
                deployment.name + "-" + suffix;

            Container container = new Container(
                podName + "-container",
                image,
                deployment.resources
            );

            return new Pod(
                podName,
                deployment.namespace,
                container,
                deployment.labels
            );
        }

        void createPod(Pod pod) {
            requireApi();

            if (pods.containsKey(pod.getUid())) {
                throw new ValidationException(
                    "Duplicate pod UID"
                );
            }

            WorkerNode node = scheduler.schedule(pod, nodes);

            pods.put(pod.getUid(), pod);

            record(
                "PodScheduled: " + pod.getName()
                + " on " + node.getName()
            );
        }

        void deletePod(String uid) {
            Pod pod = pods.remove(uid);

            if (pod == null) {
                return;
            }

            if (pod.getNodeName() != null) {
                WorkerNode node = nodes.get(pod.getNodeName());

                if (node != null) {
                    node.detach(uid);
                }
            }

            pod.terminate();
            record("PodDeleted: " + pod.getName());
        }

        void createDeployment(Deployment deployment) {
            requireApi();

            if (deployments.containsKey(deployment.getKey())) {
                throw new ValidationException(
                    "Deployment already exists"
                );
            }

            deployments.put(deployment.getKey(), deployment);

            List<String> created = new ArrayList<>();

            try {
                for (
                    int i = 0;
                    i < deployment.desiredReplicas;
                    i++
                ) {
                    Pod pod = buildPod(
                        deployment,
                        "replica-" + i,
                        deployment.image
                    );

                    createPod(pod);

                    deployment.podIds.add(pod.getUid());
                    created.add(pod.getUid());
                }

            } catch (KubernetesException exception) {
                created.forEach(this::deletePod);
                deployments.remove(deployment.getKey());
                throw exception;
            }

            record("DeploymentCreated: " + deployment.getKey());
        }

        void scaleDeployment(String key, int desired) {
            requireApi();

            if (desired < 0) {
                throw new ValidationException(
                    "Invalid replica count"
                );
            }

            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new NotFoundException(key);
            }

            List<Pod> active = deployment.podIds.stream()
                .map(pods::get)
                .filter(Objects::nonNull)
                .filter(
                    pod -> pod.getStatus() == PodStatus.RUNNING
                )
                .collect(Collectors.toCollection(ArrayList::new));

            int current = active.size();

            if (desired > current) {
                List<String> created = new ArrayList<>();

                try {
                    for (int i = current; i < desired; i++) {
                        Pod pod = buildPod(
                            deployment,
                            "scale-" + deployment.podIds.size(),
                            deployment.image
                        );

                        createPod(pod);

                        created.add(pod.getUid());
                    }

                } catch (KubernetesException exception) {
                    created.forEach(this::deletePod);
                    throw exception;
                }

                deployment.podIds.addAll(created);

            } else if (desired < current) {
                for (int i = desired; i < current; i++) {
                    String uid = active.get(i).getUid();

                    deletePod(uid);
                    deployment.podIds.remove(uid);
                }
            }

            deployment.desiredReplicas = desired;

            record(
                "DeploymentScaled: " + key
                + " desired=" + desired
            );
        }

        void rollingUpdate(String key, String newImage) {
            requireApi();
            requireText(newImage, "New image");

            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new NotFoundException(key);
            }

            List<String> oldIds =
                new ArrayList<>(deployment.podIds);

            List<String> replacements = new ArrayList<>();

            deployment.status = DeploymentStatus.UPDATING;

            try {
                for (
                    int i = 0;
                    i < deployment.desiredReplicas;
                    i++
                ) {
                    Pod pod = buildPod(
                        deployment,
                        "update-" + deployment.generation + "-" + i,
                        newImage
                    );

                    createPod(pod);
                    replacements.add(pod.getUid());
                }

            } catch (KubernetesException exception) {
                replacements.forEach(this::deletePod);

                deployment.status = DeploymentStatus.DEGRADED;
                throw exception;
            }

            deployment.image = newImage;
            deployment.generation++;

            deployment.podIds.clear();
            deployment.podIds.addAll(replacements);

            deployment.status = DeploymentStatus.ACTIVE;

            oldIds.forEach(this::deletePod);

            record(
                "RollingUpdateCompleted: " + key
                + " image=" + newImage
            );
        }

        void addService(ClusterService service) {
            requireApi();

            if (services.containsKey(service.getKey())) {
                throw new ValidationException(
                    "Service already exists"
                );
            }

            services.put(service.getKey(), service);

            record("ServiceCreated: " + service.getKey());
        }

        List<String> getEndpoints(String key) {
            ClusterService service = services.get(key);

            if (service == null) {
                throw new NotFoundException(key);
            }

            return pods.values()
                .stream()
                .filter(
                    pod -> pod.getNamespace().equals(
                        service.getNamespace()
                    )
                )
                .filter(Pod::isReady)
                .filter(
                    pod -> service.getSelector().entrySet()
                        .stream()
                        .allMatch(
                            selector -> selector.getValue().equals(
                                pod.getLabels().get(selector.getKey())
                            )
                        )
                )
                .map(
                    pod -> pod.getName() + "@"
                        + pod.getNodeName() + ":"
                        + service.getTargetPort()
                )
                .collect(Collectors.toList());
        }

        List<Pod> failNode(String nodeName) {
            requireApi();

            WorkerNode node = nodes.get(nodeName);

            if (node == null) {
                throw new NotFoundException(nodeName);
            }

            node.setStatus(NodeStatus.NOT_READY);

            List<Pod> affected = new ArrayList<>(
                node.getAssignedPods().values()
            );

            for (Pod pod : affected) {
                pod.fail();
                node.detach(pod.getUid());
            }

            record(
                "NodeNotReady: " + nodeName
                + " affected=" + affected.size()
            );

            return affected;
        }

        void recoverNode(String nodeName) {
            WorkerNode node = nodes.get(nodeName);

            if (node == null) {
                throw new NotFoundException(nodeName);
            }

            node.setStatus(NodeStatus.READY);
            record("NodeReady: " + nodeName);
        }

        void recoverPod(String uid) {
            requireApi();

            Pod pod = pods.get(uid);

            if (pod == null) {
                throw new NotFoundException(uid);
            }

            pod.restart();

            try {
                scheduler.schedule(pod, nodes);
            } catch (KubernetesException exception) {
                pod.fail();
                throw exception;
            }

            record("PodRecovered: " + pod.getName());
        }

        List<String> validate() {
            List<String> errors = new ArrayList<>();

            for (WorkerNode node : nodes.values()) {
                ResourceUsage usage =
                    node.getAllocatedResources();

                if (
                    usage.cpuMillicores() >
                    node.getCapacity().cpuMillicores()
                ) {
                    errors.add(
                        "CPU over-allocation: " + node.getName()
                    );
                }

                if (
                    usage.memoryMB() >
                    node.getCapacity().memoryMB()
                ) {
                    errors.add(
                        "Memory over-allocation: " + node.getName()
                    );
                }

                for (Pod pod : node.getAssignedPods().values()) {
                    if (!pods.containsKey(pod.getUid())) {
                        errors.add(
                            "Unregistered node pod: " + pod.getName()
                        );
                    }

                    if (!node.getName().equals(pod.getNodeName())) {
                        errors.add(
                            "Pod-node mismatch: " + pod.getName()
                        );
                    }
                }
            }

            for (Pod pod : pods.values()) {
                if (pod.getStatus() == PodStatus.RUNNING) {
                    WorkerNode node = nodes.get(pod.getNodeName());

                    if (
                        node == null ||
                        !node.getAssignedPods().containsKey(pod.getUid())
                    ) {
                        errors.add(
                            "Running pod without valid allocation: "
                            + pod.getName()
                        );
                    }
                }
            }

            return errors;
        }

        void report() {
            System.out.println("\n==================================");
            System.out.println("CLUSTER: " + name);
            System.out.println("==================================");

            System.out.println("\nCONTROL PLANE");

            controlPlane.getComponents().forEach(
                (component, status) ->
                    System.out.println(component + ": " + status)
            );

            System.out.println("\nNODES");

            for (WorkerNode node : nodes.values()) {
                ResourceUsage usage = node.getAllocatedResources();

                System.out.printf(
                    "%s | %s | CPU %d/%d | Memory %d/%d | Pods %d%n",
                    node.getName(),
                    node.getStatus(),
                    usage.cpuMillicores(),
                    node.getCapacity().cpuMillicores(),
                    usage.memoryMB(),
                    node.getCapacity().memoryMB(),
                    node.getAssignedPods().size()
                );
            }

            System.out.println("\nPOD STATES");

            Map<PodStatus, Long> counts =
                pods.values()
                    .stream()
                    .collect(
                        Collectors.groupingBy(
                            Pod::getStatus,
                            () -> new EnumMap<>(PodStatus.class),
                            Collectors.counting()
                        )
                    );

            for (PodStatus status : PodStatus.values()) {
                System.out.println(
                    status + ": " + counts.getOrDefault(status, 0L)
                );
            }

            System.out.println(
                "\nDeployments: " + deployments.size()
            );

            System.out.println(
                "Services: " + services.size()
            );

            List<String> errors = validate();

            System.out.println(
                "Validation: "
                + (errors.isEmpty() ? "PASSED" : "FAILED")
            );

            errors.forEach(
                error -> System.out.println("ERROR: " + error)
            );
        }
    }


    // -----------------------------------------------------
    // APPLICATION ENTRY POINT
    // -----------------------------------------------------

    public static void main(String[] args) {

        try {
            KubernetesCluster cluster =
                new KubernetesCluster("enterprise-cluster");

            cluster.addNode(
                new WorkerNode(
                    "worker-01",
                    new ResourceRequirements(4000, 8192)
                )
            );

            cluster.addNode(
                new WorkerNode(
                    "worker-02",
                    new ResourceRequirements(4000, 8192)
                )
            );

            ResourceRequirements resources =
                new ResourceRequirements(500, 512);

            Deployment deployment = new Deployment(
                "customer-api",
                "production",
                "customer-api:1.0",
                3,
                resources,
                Map.of(
                    "app", "customer-api",
                    "tier", "backend"
                )
            );

            cluster.createDeployment(deployment);

            cluster.addService(
                new ClusterService(
                    "customer-service",
                    "production",
                    Map.of("app", "customer-api"),
                    80,
                    8080
                )
            );

            System.out.println("\nSERVICE ENDPOINTS");

            cluster.getEndpoints(
                "production/customer-service"
            ).forEach(System.out::println);

            cluster.scaleDeployment(
                "production/customer-api",
                5
            );

            cluster.rollingUpdate(
                "production/customer-api",
                "customer-api:2.0"
            );

            cluster.report();

            List<Pod> affected =
                cluster.failNode("worker-01");

            cluster.recoverNode("worker-01");

            for (Pod pod : affected) {
                try {
                    cluster.recoverPod(pod.getUid());
                } catch (KubernetesException exception) {
                    System.err.println(
                        "Recovery failure: " + exception.getMessage()
                    );
                }
            }

            System.out.println("\nFINAL CLUSTER REPORT");
            cluster.report();

            // Demonstrate an invalid oversized workload.
            try {
                ResourceRequirements excessive =
                    new ResourceRequirements(12000, 16000);

                Container container = new Container(
                    "large-container",
                    "busybox:1.36",
                    excessive
                );

                Pod oversized = new Pod(
                    "oversized-pod",
                    "production",
                    container,
                    Map.of("app", "oversized")
                );

                cluster.createPod(oversized);

            } catch (KubernetesException exception) {
                System.out.println(
                    "\nEXPECTED SCHEDULING FAILURE: "
                    + exception.getMessage()
                );
            }

            List<String> errors = cluster.validate();

            if (!errors.isEmpty()) {
                throw new KubernetesException(
                    String.join("; ", errors)
                );
            }

            System.out.println(
                "\nAll cluster integrity checks passed."
            );

        } catch (KubernetesException exception) {
            System.err.println(
                "Cluster execution failed: "
                + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
