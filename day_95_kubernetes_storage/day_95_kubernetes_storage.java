import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Collectors;

/*
 * Enterprise Kubernetes Storage Governance System
 *
 * Java 17
 *
 * Domain:
 * - StorageClass
 * - PersistentVolume
 * - PersistentVolumeClaim
 * - Pod
 * - Dynamic provisioning
 * - Static binding
 * - Storage policies
 * - Volume lifecycle
 * - Expansion authorization
 * - Reclaim management
 * - Audit events
 *
 * No external dependencies.
 */

public class KubernetesStorageEnterprise {

    enum AccessMode {
        READ_WRITE_ONCE,
        READ_ONLY_MANY,
        READ_WRITE_MANY,
        READ_WRITE_ONCE_POD
    }

    enum VolumeMode {
        FILESYSTEM,
        BLOCK
    }

    enum PVStatus {
        AVAILABLE,
        BOUND,
        RELEASED,
        DELETING
    }

    enum PVCStatus {
        PENDING,
        BOUND,
        LOST
    }

    enum ReclaimPolicy {
        RETAIN,
        DELETE
    }

    enum BindingMode {
        IMMEDIATE,
        WAIT_FOR_FIRST_CONSUMER
    }

    enum ProvisioningType {
        DYNAMIC,
        STATIC
    }

    static class StorageException extends RuntimeException {
        StorageException(String message) {
            super(message);
        }
    }

    static class ValidationException extends StorageException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class PolicyViolationException extends StorageException {
        PolicyViolationException(String message) {
            super(message);
        }
    }

    record AuditEvent(
        long id,
        String eventType,
        String resource,
        String description,
        long timestamp
    ) {}

    record StoragePolicy(
        int minimumCapacityGi,
        int maximumCapacityGi,
        boolean expansionAllowed,
        Set<AccessMode> allowedModes
    ) {
        StoragePolicy {
            if (minimumCapacityGi <= 0 ||
                maximumCapacityGi < minimumCapacityGi) {
                throw new ValidationException("Invalid storage policy capacity.");
            }

            allowedModes = Set.copyOf(allowedModes);

            if (allowedModes.isEmpty()) {
                throw new ValidationException("Policy must permit an access mode.");
            }
        }

        void validate(int capacity, Set<AccessMode> modes) {
            if (capacity < minimumCapacityGi ||
                capacity > maximumCapacityGi) {
                throw new PolicyViolationException(
                    "Requested capacity violates storage policy."
                );
            }

            if (!allowedModes.containsAll(modes)) {
                throw new PolicyViolationException(
                    "Requested access mode is not authorized."
                );
            }
        }
    }

    static final class StorageClass {
        private final String name;
        private final String provisioner;
        private final ReclaimPolicy reclaimPolicy;
        private final BindingMode bindingMode;
        private final boolean expansionAllowed;
        private final StoragePolicy policy;

        StorageClass(
            String name,
            String provisioner,
            ReclaimPolicy reclaimPolicy,
            BindingMode bindingMode,
            boolean expansionAllowed,
            StoragePolicy policy
        ) {
            if (name == null || name.isBlank() ||
                provisioner == null || provisioner.isBlank()) {
                throw new ValidationException("Invalid StorageClass.");
            }

            this.name = name;
            this.provisioner = provisioner;
            this.reclaimPolicy = Objects.requireNonNull(reclaimPolicy);
            this.bindingMode = Objects.requireNonNull(bindingMode);
            this.expansionAllowed = expansionAllowed;
            this.policy = Objects.requireNonNull(policy);
        }

        String name() {
            return name;
        }

        String provisioner() {
            return provisioner;
        }

        ReclaimPolicy reclaimPolicy() {
            return reclaimPolicy;
        }

        BindingMode bindingMode() {
            return bindingMode;
        }

        boolean expansionAllowed() {
            return expansionAllowed;
        }

        StoragePolicy policy() {
            return policy;
        }

        boolean supportsDynamicProvisioning() {
            return !provisioner.equals("kubernetes.io/no-provisioner");
        }
    }

    static final class PersistentVolume {
        private final String name;
        private int capacityGi;
        private final Set<AccessMode> accessModes;
        private final String storageClass;
        private final VolumeMode volumeMode;
        private final ReclaimPolicy reclaimPolicy;
        private final ProvisioningType provisioningType;

        private PVStatus status = PVStatus.AVAILABLE;
        private String claimKey;
        private final Set<String> attachedPods = new HashSet<>();

        PersistentVolume(
            String name,
            int capacityGi,
            Set<AccessMode> accessModes,
            String storageClass,
            VolumeMode volumeMode,
            ReclaimPolicy reclaimPolicy,
            ProvisioningType provisioningType
        ) {
            if (name == null || name.isBlank() ||
                storageClass == null || storageClass.isBlank() ||
                capacityGi <= 0 || accessModes.isEmpty()) {
                throw new ValidationException("Invalid PersistentVolume.");
            }

            this.name = name;
            this.capacityGi = capacityGi;
            this.accessModes = Set.copyOf(accessModes);
            this.storageClass = storageClass;
            this.volumeMode = Objects.requireNonNull(volumeMode);
            this.reclaimPolicy = Objects.requireNonNull(reclaimPolicy);
            this.provisioningType = Objects.requireNonNull(provisioningType);
        }

        String name() {
            return name;
        }

        int capacityGi() {
            return capacityGi;
        }

        PVStatus status() {
            return status;
        }

        String storageClass() {
            return storageClass;
        }

        boolean supports(Set<AccessMode> requested) {
            return accessModes.containsAll(requested);
        }
    }

    static final class PersistentVolumeClaim {
        private final String name;
        private final String namespace;
        private int requestedGi;
        private final Set<AccessMode> accessModes;
        private final String storageClass;
        private final VolumeMode volumeMode;

        private PVCStatus status = PVCStatus.PENDING;
        private String volumeName;

        PersistentVolumeClaim(
            String name,
            String namespace,
            int requestedGi,
            Set<AccessMode> accessModes,
            String storageClass,
            VolumeMode volumeMode
        ) {
            if (name == null || name.isBlank() ||
                namespace == null || namespace.isBlank() ||
                requestedGi <= 0 ||
                accessModes.isEmpty()) {
                throw new ValidationException("Invalid PersistentVolumeClaim.");
            }

            this.name = name;
            this.namespace = namespace;
            this.requestedGi = requestedGi;
            this.accessModes = Set.copyOf(accessModes);
            this.storageClass = storageClass;
            this.volumeMode = Objects.requireNonNull(volumeMode);
        }

        String key() {
            return namespace + "/" + name;
        }

        PVCStatus status() {
            return status;
        }

        String volumeName() {
            return volumeName;
        }

        int requestedGi() {
            return requestedGi;
        }
    }

    static final class Pod {
        private final String name;
        private final String namespace;
        private final Set<String> mountedClaims = new HashSet<>();

        Pod(String name, String namespace) {
            if (name == null || name.isBlank() ||
                namespace == null || namespace.isBlank()) {
                throw new ValidationException("Invalid Pod.");
            }

            this.name = name;
            this.namespace = namespace;
        }

        String key() {
            return namespace + "/" + name;
        }
    }

    interface VolumeProvisioner {
        PersistentVolume provision(
            PersistentVolumeClaim claim,
            StorageClass storageClass
        );
    }

    static final class DefaultVolumeProvisioner implements VolumeProvisioner {
        private final AtomicLong sequence = new AtomicLong();

        @Override
        public PersistentVolume provision(
            PersistentVolumeClaim claim,
            StorageClass storageClass
        ) {
            if (!storageClass.supportsDynamicProvisioning()) {
                throw new StorageException(
                    "Dynamic provisioning is not supported."
                );
            }

            String name = "dynamic-" + sequence.incrementAndGet();

            return new PersistentVolume(
                name,
                claim.requestedGi,
                claim.accessModes,
                storageClass.name(),
                claim.volumeMode,
                storageClass.reclaimPolicy(),
                ProvisioningType.DYNAMIC
            );
        }
    }

    static final class StorageRepository {
        private final Map<String, StorageClass> storageClasses =
            new ConcurrentHashMap<>();

        private final Map<String, PersistentVolume> volumes =
            new ConcurrentHashMap<>();

        private final Map<String, PersistentVolumeClaim> claims =
            new ConcurrentHashMap<>();

        private final Map<String, Pod> pods =
            new ConcurrentHashMap<>();

        private final List<AuditEvent> auditEvents =
            Collections.synchronizedList(new ArrayList<>());

        private final AtomicLong eventSequence = new AtomicLong();

        void audit(String type, String resource, String description) {
            auditEvents.add(new AuditEvent(
                eventSequence.incrementAndGet(),
                type,
                resource,
                description,
                System.currentTimeMillis()
            ));
        }

        void addStorageClass(StorageClass sc) {
            if (storageClasses.putIfAbsent(sc.name(), sc) != null) {
                throw new StorageException("Duplicate StorageClass.");
            }

            audit("STORAGE_CLASS_CREATED", sc.name(), "StorageClass registered.");
        }

        void addVolume(PersistentVolume volume) {
            if (!storageClasses.containsKey(volume.storageClass)) {
                throw new StorageException("Unknown StorageClass.");
            }

            if (volumes.putIfAbsent(volume.name, volume) != null) {
                throw new StorageException("Duplicate PV.");
            }

            audit("PV_CREATED", volume.name, "PersistentVolume registered.");
        }

        void addClaim(PersistentVolumeClaim claim) {
            if (claim.storageClass != null &&
                !claim.storageClass.isBlank() &&
                !storageClasses.containsKey(claim.storageClass)) {
                throw new StorageException("Unknown StorageClass.");
            }

            if (claims.putIfAbsent(claim.key(), claim) != null) {
                throw new StorageException("Duplicate PVC.");
            }

            audit("PVC_CREATED", claim.key(), "PersistentVolumeClaim registered.");
        }

        void addPod(Pod pod) {
            if (pods.putIfAbsent(pod.key(), pod) != null) {
                throw new StorageException("Duplicate Pod.");
            }

            audit("POD_CREATED", pod.key(), "Pod registered.");
        }

        Optional<PersistentVolume> findCompatible(
            PersistentVolumeClaim claim
        ) {
            return volumes.values().stream()
                .filter(pv -> pv.status == PVStatus.AVAILABLE)
                .filter(pv -> pv.capacityGi >= claim.requestedGi)
                .filter(pv -> pv.supports(claim.accessModes))
                .filter(pv -> pv.storageClass.equals(
                    claim.storageClass == null ? "" : claim.storageClass
                ))
                .filter(pv -> pv.volumeMode == claim.volumeMode)
                .min(
                    Comparator.comparingInt((PersistentVolume pv) -> pv.capacityGi)
                        .thenComparing(pv -> pv.name)
                );
        }

        PersistentVolume bind(
            String claimKey,
            VolumeProvisioner provisioner
        ) {
            PersistentVolumeClaim claim = claims.get(claimKey);

            if (claim == null) {
                throw new StorageException("PVC does not exist.");
            }

            if (claim.status == PVCStatus.BOUND) {
                throw new StorageException("PVC is already bound.");
            }

            PersistentVolume selected = findCompatible(claim).orElse(null);

            if (selected == null) {
                if (claim.storageClass == null) {
                    throw new StorageException(
                        "No matching PV. Claim remains Pending."
                    );
                }

                StorageClass sc = storageClasses.get(claim.storageClass);

                if (sc == null) {
                    throw new StorageException("StorageClass not found.");
                }

                if (sc.bindingMode() == BindingMode.WAIT_FOR_FIRST_CONSUMER) {
                    throw new StorageException(
                        "Claim awaits first consumer scheduling."
                    );
                }

                sc.policy().validate(claim.requestedGi, claim.accessModes);

                selected = provisioner.provision(claim, sc);

                if (volumes.putIfAbsent(selected.name, selected) != null) {
                    throw new StorageException("Provisioned PV name collision.");
                }

                audit("DYNAMIC_PROVISIONING", selected.name, "Volume provisioned.");
            }

            // Update both sides of the binding as one service operation.
            selected.status = PVStatus.BOUND;
            selected.claimKey = claimKey;

            claim.status = PVCStatus.BOUND;
            claim.volumeName = selected.name;

            audit("PVC_BOUND", claimKey, selected.name);

            return selected;
        }

        void mount(String podKey, String claimKey) {
            Pod pod = pods.get(podKey);
            PersistentVolumeClaim claim = claims.get(claimKey);

            if (pod == null || claim == null) {
                throw new StorageException("Pod or PVC does not exist.");
            }

            if (claim.status != PVCStatus.BOUND) {
                throw new StorageException("PVC is not bound.");
            }

            if (claim.volumeMode == VolumeMode.BLOCK) {
                throw new PolicyViolationException(
                    "Block devices require device mapping."
                );
            }

            if (pod.mountedClaims.contains(claimKey)) {
                throw new StorageException("PVC already mounted.");
            }

            PersistentVolume volume = volumes.get(claim.volumeName);

            if (volume == null) {
                throw new StorageException("Bound PV is missing.");
            }

            if (claim.accessModes.contains(AccessMode.READ_WRITE_ONCE_POD)) {
                boolean alreadyMounted = pods.values().stream()
                    .anyMatch(existing ->
                        existing.mountedClaims.contains(claimKey)
                    );

                if (alreadyMounted) {
                    throw new PolicyViolationException(
                        "ReadWriteOncePod permits one Pod."
                    );
                }
            }

            pod.mountedClaims.add(claimKey);
            volume.attachedPods.add(podKey);

            audit("VOLUME_MOUNTED", podKey, claimKey);
        }

        void unmount(String podKey, String claimKey) {
            Pod pod = pods.get(podKey);

            if (pod == null || !pod.mountedClaims.remove(claimKey)) {
                throw new StorageException("Mount relationship not found.");
            }

            PersistentVolumeClaim claim = claims.get(claimKey);

            if (claim != null) {
                PersistentVolume volume = volumes.get(claim.volumeName);

                if (volume != null) {
                    volume.attachedPods.remove(podKey);
                }
            }

            audit("VOLUME_UNMOUNTED", podKey, claimKey);
        }

        void expand(String claimKey, int newCapacity) {
            PersistentVolumeClaim claim = claims.get(claimKey);

            if (claim == null || claim.status != PVCStatus.BOUND) {
                throw new StorageException("Bound PVC required.");
            }

            if (newCapacity <= claim.requestedGi) {
                throw new ValidationException(
                    "Expansion must increase capacity."
                );
            }

            StorageClass sc = storageClasses.get(claim.storageClass);

            if (sc == null || !sc.expansionAllowed()) {
                throw new PolicyViolationException(
                    "StorageClass prohibits expansion."
                );
            }

            sc.policy().validate(newCapacity, claim.accessModes);

            PersistentVolume volume = volumes.get(claim.volumeName);

            if (volume == null) {
                throw new StorageException("Underlying PV not found.");
            }

            // Backend expansion is a separate production operation.
            volume.capacityGi = newCapacity;
            claim.requestedGi = newCapacity;

            audit("VOLUME_EXPANDED", volume.name, newCapacity + " Gi");
        }

        void deleteClaim(String claimKey) {
            PersistentVolumeClaim claim = claims.get(claimKey);

            if (claim == null) {
                throw new StorageException("PVC not found.");
            }

            if (claim.status == PVCStatus.BOUND) {
                boolean mounted = pods.values().stream()
                    .anyMatch(pod -> pod.mountedClaims.contains(claimKey));

                if (mounted) {
                    throw new PolicyViolationException(
                        "PVC cannot be deleted while mounted."
                    );
                }

                PersistentVolume volume = volumes.get(claim.volumeName);

                if (volume == null) {
                    throw new StorageException("Underlying PV is missing.");
                }

                volume.claimKey = null;

                if (volume.reclaimPolicy == ReclaimPolicy.DELETE) {
                    volume.status = PVStatus.DELETING;
                    volumes.remove(volume.name);
                    audit("PV_DELETED", volume.name, "Delete reclaim policy.");
                } else {
                    volume.status = PVStatus.RELEASED;
                    audit("PV_RELEASED", volume.name, "Retained for recovery.");
                }
            }

            claims.remove(claimKey);
            audit("PVC_DELETED", claimKey, "Claim deleted.");
        }

        void report() {
            System.out.println("\nPERSISTENT VOLUMES");

            volumes.values().stream()
                .sorted(Comparator.comparing(pv -> pv.name))
                .forEach(pv -> System.out.printf(
                    "%s | %d Gi | %s | %s%n",
                    pv.name,
                    pv.capacityGi,
                    pv.status,
                    pv.storageClass
                ));

            System.out.println("\nPERSISTENT VOLUME CLAIMS");

            claims.values().stream()
                .sorted(Comparator.comparing(PersistentVolumeClaim::key))
                .forEach(claim -> System.out.printf(
                    "%s | %s | %d Gi | PV=%s%n",
                    claim.key(),
                    claim.status,
                    claim.requestedGi,
                    claim.volumeName
                ));

            System.out.println("\nAUDIT EVENTS");

            auditEvents.forEach(event -> System.out.printf(
                "%d | %s | %s%n",
                event.id(),
                event.eventType(),
                event.resource()
            ));
        }
    }

    static final class StorageService {
        private final StorageRepository repository;
        private final VolumeProvisioner provisioner;

        StorageService(
            StorageRepository repository,
            VolumeProvisioner provisioner
        ) {
            this.repository = Objects.requireNonNull(repository);
            this.provisioner = Objects.requireNonNull(provisioner);
        }

        PersistentVolume provisionAndBind(String claimKey) {
            return repository.bind(claimKey, provisioner);
        }

        void attach(String pod, String claim) {
            repository.mount(pod, claim);
        }

        void detach(String pod, String claim) {
            repository.unmount(pod, claim);
        }

        void resize(String claim, int capacity) {
            repository.expand(claim, capacity);
        }

        void removeClaim(String claim) {
            repository.deleteClaim(claim);
        }
    }

    public static void main(String[] args) {
        StorageRepository repository = new StorageRepository();

        StoragePolicy standardPolicy = new StoragePolicy(
            1,
            1000,
            true,
            Set.of(
                AccessMode.READ_WRITE_ONCE,
                AccessMode.READ_ONLY_MANY,
                AccessMode.READ_WRITE_MANY,
                AccessMode.READ_WRITE_ONCE_POD
            )
        );

        StoragePolicy archivePolicy = new StoragePolicy(
            10,
            10000,
            false,
            Set.of(AccessMode.READ_WRITE_ONCE)
        );

        StorageClass fastStorage = new StorageClass(
            "fast-ssd",
            "example.com/ssd",
            ReclaimPolicy.DELETE,
            BindingMode.IMMEDIATE,
            true,
            standardPolicy
        );

        StorageClass archiveStorage = new StorageClass(
            "archive",
            "example.com/archive",
            ReclaimPolicy.RETAIN,
            BindingMode.IMMEDIATE,
            false,
            archivePolicy
        );

        repository.addStorageClass(fastStorage);
        repository.addStorageClass(archiveStorage);

        repository.addVolume(new PersistentVolume(
            "pv-archive-01",
            200,
            Set.of(AccessMode.READ_WRITE_ONCE),
            "archive",
            VolumeMode.FILESYSTEM,
            ReclaimPolicy.RETAIN,
            ProvisioningType.STATIC
        ));

        repository.addClaim(new PersistentVolumeClaim(
            "backup-data",
            "production",
            100,
            Set.of(AccessMode.READ_WRITE_ONCE),
            "archive",
            VolumeMode.FILESYSTEM
        ));

        StorageService service = new StorageService(
            repository,
            new DefaultVolumeProvisioner()
        );

        PersistentVolume staticVolume =
            service.provisionAndBind("production/backup-data");

        System.out.println("Static PV selected: " + staticVolume.name());

        repository.addPod(new Pod("backup-worker", "production"));

        service.attach(
            "production/backup-worker",
            "production/backup-data"
        );

        try {
            service.removeClaim("production/backup-data");
        } catch (PolicyViolationException error) {
            System.out.println("Expected policy rejection: " + error.getMessage());
        }

        service.detach(
            "production/backup-worker",
            "production/backup-data"
        );

        service.removeClaim("production/backup-data");

        repository.addClaim(new PersistentVolumeClaim(
            "application-data",
            "production",
            50,
            Set.of(AccessMode.READ_WRITE_ONCE),
            "fast-ssd",
            VolumeMode.FILESYSTEM
        ));

        PersistentVolume dynamicVolume =
            service.provisionAndBind("production/application-data");

        repository.addPod(new Pod("application-server", "production"));

        service.attach(
            "production/application-server",
            "production/application-data"
        );

        service.resize("production/application-data", 100);

        System.out.println(
            "Dynamic volume capacity: " + dynamicVolume.capacityGi() + " Gi"
        );

        // Pending claim caused by an unavailable static volume.
        repository.addClaim(new PersistentVolumeClaim(
            "large-backup",
            "production",
            500,
            Set.of(AccessMode.READ_WRITE_ONCE),
            "archive",
            VolumeMode.FILESYSTEM
        ));

        try {
            service.provisionAndBind("production/large-backup");
        } catch (StorageException error) {
            System.out.println("Expected pending claim: " + error.getMessage());
        }

        repository.report();
    }
}
