"use strict";

/*
 * Kubernetes Storage Control Plane Simulator
 *
 * Focus:
 * - Event-driven storage provisioning
 * - PersistentVolume and PVC lifecycle
 * - StorageClass policies
 * - Asynchronous provisioning
 * - Binding decisions
 * - Pod volume attachment
 * - Reclaim policies
 * - Storage expansion
 * - Operational event processing
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const { EventEmitter } = require("node:events");
const assert = require("node:assert/strict");

const AccessMode = Object.freeze({
    RWO: "ReadWriteOnce",
    ROX: "ReadOnlyMany",
    RWX: "ReadWriteMany",
    RWOP: "ReadWriteOncePod"
});

const PVStatus = Object.freeze({
    AVAILABLE: "Available",
    BOUND: "Bound",
    RELEASED: "Released",
    DELETING: "Deleting"
});

const PVCStatus = Object.freeze({
    PENDING: "Pending",
    BOUND: "Bound",
    LOST: "Lost"
});

const ReclaimPolicy = Object.freeze({
    RETAIN: "Retain",
    DELETE: "Delete"
});

const VolumeMode = Object.freeze({
    FILESYSTEM: "Filesystem",
    BLOCK: "Block"
});

class StorageError extends Error {}
class ValidationError extends StorageError {}
class ProvisioningError extends StorageError {}
class BindingError extends StorageError {}
class PolicyError extends StorageError {}

function validatePositiveInteger(value, field) {
    if (!Number.isSafeInteger(value) || value <= 0) {
        throw new ValidationError(`${field} must be a positive integer.`);
    }
}

function validateModes(modes) {
    if (!(modes instanceof Set) || modes.size === 0) {
        throw new ValidationError("At least one access mode is required.");
    }

    for (const mode of modes) {
        if (!Object.values(AccessMode).includes(mode)) {
            throw new ValidationError(`Unsupported access mode: ${mode}`);
        }
    }
}

function normalizeModes(modes) {
    return new Set(modes);
}

class StorageClass {
    constructor({
        name,
        provisioner,
        reclaimPolicy = ReclaimPolicy.DELETE,
        allowExpansion = false,
        bindingMode = "Immediate"
    }) {
        if (!name || !provisioner) {
            throw new ValidationError("StorageClass name and provisioner are required.");
        }

        if (!Object.values(ReclaimPolicy).includes(reclaimPolicy)) {
            throw new ValidationError("Invalid reclaim policy.");
        }

        if (!["Immediate", "WaitForFirstConsumer"].includes(bindingMode)) {
            throw new ValidationError("Invalid binding mode.");
        }

        this.name = name;
        this.provisioner = provisioner;
        this.reclaimPolicy = reclaimPolicy;
        this.allowExpansion = allowExpansion;
        this.bindingMode = bindingMode;
    }
}

class PersistentVolume {
    constructor({
        name,
        capacityGi,
        accessModes,
        storageClass,
        reclaimPolicy,
        volumeMode = VolumeMode.FILESYSTEM,
        backendId = null
    }) {
        validatePositiveInteger(capacityGi, "PV capacity");
        validateModes(accessModes);

        if (!name || !storageClass) {
            throw new ValidationError("PV name and StorageClass are required.");
        }

        if (!Object.values(VolumeMode).includes(volumeMode)) {
            throw new ValidationError("Invalid volume mode.");
        }

        this.name = name;
        this.capacityGi = capacityGi;
        this.accessModes = normalizeModes(accessModes);
        this.storageClass = storageClass;
        this.reclaimPolicy = reclaimPolicy;
        this.volumeMode = volumeMode;
        this.backendId = backendId;
        this.status = PVStatus.AVAILABLE;
        this.claim = null;
        this.attachments = new Set();
    }
}

class PersistentVolumeClaim {
    constructor({
        name,
        namespace,
        requestedGi,
        accessModes,
        storageClass,
        volumeMode = VolumeMode.FILESYSTEM
    }) {
        validatePositiveInteger(requestedGi, "PVC capacity");
        validateModes(accessModes);

        if (!name || !namespace) {
            throw new ValidationError("PVC name and namespace are required.");
        }

        this.name = name;
        this.namespace = namespace;
        this.requestedGi = requestedGi;
        this.accessModes = normalizeModes(accessModes);
        this.storageClass = storageClass;
        this.volumeMode = volumeMode;
        this.status = PVCStatus.PENDING;
        this.volumeName = null;
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class StorageController extends EventEmitter {
    constructor() {
        super();

        this.storageClasses = new Map();
        this.volumes = new Map();
        this.claims = new Map();
        this.pods = new Map();
        this.sequence = 0;
        this.eventHistory = [];
    }

    emitStorageEvent(type, details) {
        const event = Object.freeze({
            id: ++this.sequence,
            type,
            details,
            timestamp: new Date().toISOString()
        });

        this.eventHistory.push(event);
        this.emit("storage", event);
    }

    addStorageClass(storageClass) {
        if (this.storageClasses.has(storageClass.name)) {
            throw new ValidationError("StorageClass already exists.");
        }

        this.storageClasses.set(storageClass.name, storageClass);
        this.emitStorageEvent("StorageClassCreated", storageClass.name);
    }

    addVolume(volume) {
        if (this.volumes.has(volume.name)) {
            throw new ValidationError("PersistentVolume already exists.");
        }

        if (!this.storageClasses.has(volume.storageClass)) {
            throw new ValidationError("Unknown StorageClass.");
        }

        this.volumes.set(volume.name, volume);
        this.emitStorageEvent("PersistentVolumeCreated", volume.name);
    }

    addClaim(claim) {
        if (this.claims.has(claim.key)) {
            throw new ValidationError("PersistentVolumeClaim already exists.");
        }

        if (claim.storageClass &&
            !this.storageClasses.has(claim.storageClass)) {
            throw new ValidationError("Unknown StorageClass.");
        }

        this.claims.set(claim.key, claim);
        this.emitStorageEvent("PersistentVolumeClaimCreated", claim.key);
    }

    isCompatible(volume, claim) {
        return (
            volume.status === PVStatus.AVAILABLE &&
            volume.capacityGi >= claim.requestedGi &&
            [...claim.accessModes].every(mode => volume.accessModes.has(mode)) &&
            volume.storageClass === (claim.storageClass || "") &&
            volume.volumeMode === claim.volumeMode
        );
    }

    async provision(claim) {
        if (!claim.storageClass) {
            throw new ProvisioningError("A StorageClass is required for dynamic provisioning.");
        }

        const storageClass = this.storageClasses.get(claim.storageClass);

        if (!storageClass || storageClass.provisioner === "kubernetes.io/no-provisioner") {
            throw new ProvisioningError("Dynamic provisioning is unavailable.");
        }

        // Simulate an asynchronous storage-provider operation.
        await Promise.resolve();

        const name = `dynamic-${claim.namespace}-${claim.name}`;

        if (this.volumes.has(name)) {
            throw new ProvisioningError("Provisioned volume name already exists.");
        }

        const volume = new PersistentVolume({
            name,
            capacityGi: claim.requestedGi,
            accessModes: claim.accessModes,
            storageClass: storageClass.name,
            reclaimPolicy: storageClass.reclaimPolicy,
            volumeMode: claim.volumeMode,
            backendId: `backend-${name}`
        });

        this.volumes.set(name, volume);

        this.emitStorageEvent("VolumeProvisioned", name);

        return volume;
    }

    async bind(claimKey) {
        const claim = this.claims.get(claimKey);

        if (!claim) {
            throw new BindingError("PVC does not exist.");
        }

        if (claim.status === PVCStatus.BOUND) {
            throw new BindingError("PVC is already bound.");
        }

        const storageClass = claim.storageClass
            ? this.storageClasses.get(claim.storageClass)
            : null;

        let candidates = [...this.volumes.values()]
            .filter(volume => this.isCompatible(volume, claim))
            .sort((a, b) =>
                a.capacityGi - b.capacityGi ||
                a.name.localeCompare(b.name)
            );

        if (candidates.length === 0) {
            if (!storageClass) {
                this.emitStorageEvent("ClaimPending", claimKey);
                return null;
            }

            if (storageClass.bindingMode === "WaitForFirstConsumer") {
                this.emitStorageEvent("WaitingForConsumer", claimKey);
                return null;
            }

            const provisioned = await this.provision(claim);
            candidates = [provisioned];
        }

        const volume = candidates[0];

        // Commit the binding only after all compatibility checks pass.
        volume.status = PVStatus.BOUND;
        volume.claim = claim.key;

        claim.status = PVCStatus.BOUND;
        claim.volumeName = volume.name;

        this.emitStorageEvent("ClaimBound", {
            claim: claim.key,
            volume: volume.name
        });

        return volume;
    }

    createPod(namespace, name) {
        const key = `${namespace}/${name}`;

        if (!namespace || !name || this.pods.has(key)) {
            throw new ValidationError("Invalid or duplicate Pod.");
        }

        this.pods.set(key, {
            namespace,
            name,
            mounts: new Set()
        });

        this.emitStorageEvent("PodCreated", key);
    }

    mount(namespace, podName, claimName) {
        const podKey = `${namespace}/${podName}`;
        const claimKey = `${namespace}/${claimName}`;

        const pod = this.pods.get(podKey);
        const claim = this.claims.get(claimKey);

        if (!pod || !claim) {
            throw new StorageError("Pod or PVC does not exist.");
        }

        if (claim.status !== PVCStatus.BOUND) {
            throw new BindingError("PVC must be bound before mounting.");
        }

        if (claim.volumeMode !== VolumeMode.FILESYSTEM) {
            throw new PolicyError("Block volumes require device mapping.");
        }

        if (pod.mounts.has(claimKey)) {
            throw new PolicyError("PVC is already mounted by this Pod.");
        }

        const volume = this.volumes.get(claim.volumeName);

        if (!volume) {
            throw new StorageError("Bound PersistentVolume is missing.");
        }

        if (claim.accessModes.has(AccessMode.RWOP)) {
            for (const existingPod of this.pods.values()) {
                if (existingPod.mounts.has(claimKey)) {
                    throw new PolicyError("ReadWriteOncePod conflict.");
                }
            }
        }

        pod.mounts.add(claimKey);
        volume.attachments.add(podKey);

        this.emitStorageEvent("VolumeMounted", {
            pod: podKey,
            claim: claimKey
        });
    }

    unmount(namespace, podName, claimName) {
        const podKey = `${namespace}/${podName}`;
        const claimKey = `${namespace}/${claimName}`;

        const pod = this.pods.get(podKey);
        const claim = this.claims.get(claimKey);

        if (!pod || !claim || !pod.mounts.has(claimKey)) {
            throw new StorageError("Mount relationship does not exist.");
        }

        pod.mounts.delete(claimKey);

        const volume = this.volumes.get(claim.volumeName);

        if (volume) {
            volume.attachments.delete(podKey);
        }

        this.emitStorageEvent("VolumeUnmounted", claimKey);
    }

    expand(claimKey, newCapacityGi) {
        validatePositiveInteger(newCapacityGi, "New capacity");

        const claim = this.claims.get(claimKey);

        if (!claim || claim.status !== PVCStatus.BOUND) {
            throw new StorageError("A bound PVC is required.");
        }

        if (newCapacityGi <= claim.requestedGi) {
            throw new ValidationError("Expansion must increase capacity.");
        }

        const storageClass = this.storageClasses.get(claim.storageClass);

        if (!storageClass || !storageClass.allowExpansion) {
            throw new PolicyError("StorageClass does not allow expansion.");
        }

        const volume = this.volumes.get(claim.volumeName);

        if (!volume) {
            throw new StorageError("Underlying volume does not exist.");
        }

        // A real controller must expand the storage backend first.
        volume.capacityGi = newCapacityGi;
        claim.requestedGi = newCapacityGi;

        this.emitStorageEvent("VolumeExpanded", {
            volume: volume.name,
            capacityGi: newCapacityGi
        });
    }

    deleteClaim(claimKey) {
        const claim = this.claims.get(claimKey);

        if (!claim) {
            throw new StorageError("PVC does not exist.");
        }

        if (claim.status === PVCStatus.BOUND) {
            const volume = this.volumes.get(claim.volumeName);

            for (const pod of this.pods.values()) {
                if (pod.mounts.has(claimKey)) {
                    throw new PolicyError("Unmount the PVC before deletion.");
                }
            }

            volume.claim = null;

            if (volume.reclaimPolicy === ReclaimPolicy.DELETE) {
                volume.status = PVStatus.DELETING;
                this.volumes.delete(volume.name);
                this.emitStorageEvent("VolumeDeleted", volume.name);
            } else {
                volume.status = PVStatus.RELEASED;
                this.emitStorageEvent("VolumeRetained", volume.name);
            }
        }

        this.claims.delete(claimKey);
        this.emitStorageEvent("ClaimDeleted", claimKey);
    }

    report() {
        return {
            storageClasses: [...this.storageClasses.keys()],
            volumes: [...this.volumes.values()].map(volume => ({
                name: volume.name,
                capacityGi: volume.capacityGi,
                status: volume.status,
                reclaimPolicy: volume.reclaimPolicy,
                claim: volume.claim
            })),
            claims: [...this.claims.values()].map(claim => ({
                key: claim.key,
                status: claim.status,
                volume: claim.volumeName,
                requestedGi: claim.requestedGi
            })),
            eventCount: this.eventHistory.length
        };
    }
}

async function main() {
    const controller = new StorageController();

    // Event subscribers can feed monitoring and audit systems.
    controller.on("storage", event => {
        console.log(`[EVENT ${event.id}] ${event.type}`);
    });

    controller.addStorageClass(new StorageClass({
        name: "fast-ssd",
        provisioner: "example.com/ssd",
        reclaimPolicy: ReclaimPolicy.DELETE,
        allowExpansion: true
    }));

    controller.addStorageClass(new StorageClass({
        name: "archive",
        provisioner: "example.com/archive",
        reclaimPolicy: ReclaimPolicy.RETAIN
    }));

    controller.addVolume(new PersistentVolume({
        name: "pv-archive-01",
        capacityGi: 200,
        accessModes: new Set([AccessMode.RWO]),
        storageClass: "archive",
        reclaimPolicy: ReclaimPolicy.RETAIN
    }));

    const archiveClaim = new PersistentVolumeClaim({
        name: "backup-data",
        namespace: "production",
        requestedGi: 100,
        accessModes: new Set([AccessMode.RWO]),
        storageClass: "archive"
    });

    controller.addClaim(archiveClaim);

    await controller.bind(archiveClaim.key);

    controller.createPod("production", "backup-worker");
    controller.mount("production", "backup-worker", "backup-data");

    try {
        controller.deleteClaim(archiveClaim.key);
    } catch (error) {
        console.log("Expected protection:", error.message);
    }

    controller.unmount("production", "backup-worker", "backup-data");

    controller.deleteClaim(archiveClaim.key);

    const applicationClaim = new PersistentVolumeClaim({
        name: "application-data",
        namespace: "production",
        requestedGi: 50,
        accessModes: new Set([AccessMode.RWO]),
        storageClass: "fast-ssd"
    });

    controller.addClaim(applicationClaim);

    const provisioned = await controller.bind(applicationClaim.key);

    assert.equal(provisioned.status, PVStatus.BOUND);

    controller.createPod("production", "application-server");
    controller.mount("production", "application-server", "application-data");

    controller.expand(applicationClaim.key, 100);

    assert.equal(provisioned.capacityGi, 100);

    console.log("\nFinal Storage State:");
    console.log(JSON.stringify(controller.report(), null, 2));

    console.log("\nEvent history:", controller.eventHistory.length);
}

main().catch(error => {
    console.error("Storage controller failure:", error.message);
    process.exitCode = 1;
});
