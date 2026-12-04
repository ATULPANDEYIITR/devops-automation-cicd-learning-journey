#include <algorithm>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Kubernetes Storage Governance Engine
 *
 * Implements:
 * - StorageClass configuration
 * - PersistentVolume inventory
 * - PVC scheduling and binding
 * - Access-mode compatibility
 * - Static and dynamic provisioning
 * - Reclaim policies
 * - Capacity validation
 * - Volume expansion
 * - Pod attachment
 * - Deterministic volume selection
 */

enum class AccessMode {
    RWO,
    ROX,
    RWX,
    RWOP
};

enum class VolumeMode {
    Filesystem,
    Block
};

enum class PVStatus {
    Available,
    Bound,
    Released,
    Deleting
};

enum class PVCStatus {
    Pending,
    Bound,
    Lost
};

enum class ReclaimPolicy {
    Retain,
    Delete
};

enum class BindingMode {
    Immediate,
    WaitForFirstConsumer
};

string toString(AccessMode mode) {
    switch (mode) {
        case AccessMode::RWO: return "ReadWriteOnce";
        case AccessMode::ROX: return "ReadOnlyMany";
        case AccessMode::RWX: return "ReadWriteMany";
        case AccessMode::RWOP: return "ReadWriteOncePod";
    }
    throw invalid_argument("Unknown access mode");
}

string toString(PVStatus status) {
    switch (status) {
        case PVStatus::Available: return "Available";
        case PVStatus::Bound: return "Bound";
        case PVStatus::Released: return "Released";
        case PVStatus::Deleting: return "Deleting";
    }
    throw invalid_argument("Unknown PV status");
}

string toString(PVCStatus status) {
    switch (status) {
        case PVCStatus::Pending: return "Pending";
        case PVCStatus::Bound: return "Bound";
        case PVCStatus::Lost: return "Lost";
    }
    throw invalid_argument("Unknown PVC status");
}

struct StorageClass {
    string name;
    string provisioner;
    ReclaimPolicy reclaimPolicy;
    bool allowExpansion;
    BindingMode bindingMode;
};

struct PersistentVolume {
    string name;
    int capacityGi;
    set<AccessMode> accessModes;
    string storageClass;
    ReclaimPolicy reclaimPolicy;
    VolumeMode volumeMode;
    PVStatus status = PVStatus::Available;
    optional<string> claim;
    set<string> attachedPods;
};

struct PersistentVolumeClaim {
    string name;
    string namespaceName;
    int requestedGi;
    set<AccessMode> accessModes;
    string storageClass;
    VolumeMode volumeMode = VolumeMode::Filesystem;
    PVCStatus status = PVCStatus::Pending;
    optional<string> volumeName;

    string key() const {
        return namespaceName + "/" + name;
    }
};

struct Pod {
    string name;
    string namespaceName;
    set<string> mountedClaims;

    string key() const {
        return namespaceName + "/" + name;
    }
};

class StorageEngine {
private:
    map<string, StorageClass> storageClasses;
    map<string, PersistentVolume> volumes;
    map<string, PersistentVolumeClaim> claims;
    map<string, Pod> pods;

    int provisionSequence = 0;

    static void validateCapacity(int capacity) {
        if (capacity <= 0) {
            throw invalid_argument("Storage capacity must be positive.");
        }
    }

    bool compatible(
        const PersistentVolume& volume,
        const PersistentVolumeClaim& claim
    ) const {
        if (volume.status != PVStatus::Available ||
            volume.capacityGi < claim.requestedGi ||
            volume.storageClass != claim.storageClass ||
            volume.volumeMode != claim.volumeMode) {
            return false;
        }

        // Every requested mode must be supported by the PV.
        for (AccessMode requested : claim.accessModes) {
            if (!volume.accessModes.count(requested)) {
                return false;
            }
        }

        return true;
    }

    PersistentVolume& provision(
        const PersistentVolumeClaim& claim
    ) {
        auto it = storageClasses.find(claim.storageClass);

        if (it == storageClasses.end()) {
            throw runtime_error("StorageClass does not exist.");
        }

        if (it->second.provisioner == "kubernetes.io/no-provisioner") {
            throw runtime_error("Static provisioner cannot create volumes.");
        }

        string name = "dynamic-" + to_string(++provisionSequence);

        PersistentVolume volume{
            name,
            claim.requestedGi,
            claim.accessModes,
            claim.storageClass,
            it->second.reclaimPolicy,
            claim.volumeMode
        };

        auto result = volumes.emplace(name, move(volume));

        if (!result.second) {
            throw runtime_error("Dynamic provisioning name collision.");
        }

        cout << "Provisioned volume: " << name << '\n';

        return result.first->second;
    }

public:
    void addStorageClass(const StorageClass& sc) {
        if (sc.name.empty() || sc.provisioner.empty()) {
            throw invalid_argument("Invalid StorageClass.");
        }

        if (storageClasses.count(sc.name)) {
            throw invalid_argument("Duplicate StorageClass.");
        }

        storageClasses.emplace(sc.name, sc);

        cout << "StorageClass created: " << sc.name << '\n';
    }

    void addVolume(const PersistentVolume& volume) {
        validateCapacity(volume.capacityGi);

        if (volume.name.empty() || volume.storageClass.empty()) {
            throw invalid_argument("Invalid PersistentVolume.");
        }

        if (!storageClasses.count(volume.storageClass)) {
            throw invalid_argument("Unknown StorageClass.");
        }

        if (volume.accessModes.empty()) {
            throw invalid_argument("PV must define access modes.");
        }

        if (volumes.count(volume.name)) {
            throw invalid_argument("Duplicate PersistentVolume.");
        }

        volumes.emplace(volume.name, volume);
    }

    void addClaim(const PersistentVolumeClaim& claim) {
        validateCapacity(claim.requestedGi);

        if (claim.name.empty() ||
            claim.namespaceName.empty() ||
            claim.accessModes.empty()) {
            throw invalid_argument("Invalid PVC.");
        }

        if (!claim.storageClass.empty() &&
            !storageClasses.count(claim.storageClass)) {
            throw invalid_argument("Unknown StorageClass.");
        }

        if (claims.count(claim.key())) {
            throw invalid_argument("Duplicate PVC.");
        }

        claims.emplace(claim.key(), claim);

        cout << "PVC created: " << claim.key() << '\n';
    }

    bool bind(const string& claimKey) {
        auto claimIt = claims.find(claimKey);

        if (claimIt == claims.end()) {
            throw runtime_error("PVC not found.");
        }

        PersistentVolumeClaim& claim = claimIt->second;

        if (claim.status == PVCStatus::Bound) {
            throw runtime_error("PVC is already bound.");
        }

        vector<PersistentVolume*> candidates;

        for (auto& entry : volumes) {
            if (compatible(entry.second, claim)) {
                candidates.push_back(&entry.second);
            }
        }

        sort(
            candidates.begin(),
            candidates.end(),
            [](const PersistentVolume* a, const PersistentVolume* b) {
                if (a->capacityGi != b->capacityGi) {
                    return a->capacityGi < b->capacityGi;
                }
                return a->name < b->name;
            }
        );

        PersistentVolume* selected = nullptr;

        if (!candidates.empty()) {
            selected = candidates.front();
        } else if (!claim.storageClass.empty()) {
            const StorageClass& sc = storageClasses.at(claim.storageClass);

            if (sc.bindingMode == BindingMode::WaitForFirstConsumer) {
                cout << "Waiting for first consumer: " << claimKey << '\n';
                return false;
            }

            selected = &provision(claim);
        } else {
            cout << "No matching PV. PVC remains Pending.\n";
            return false;
        }

        selected->status = PVStatus::Bound;
        selected->claim = claimKey;

        claim.status = PVCStatus::Bound;
        claim.volumeName = selected->name;

        cout << "Bound " << claimKey
             << " to " << selected->name << '\n';

        return true;
    }

    void createPod(const Pod& pod) {
        if (pod.name.empty() || pod.namespaceName.empty()) {
            throw invalid_argument("Invalid Pod.");
        }

        if (pods.count(pod.key())) {
            throw runtime_error("Pod already exists.");
        }

        pods.emplace(pod.key(), pod);
    }

    void mount(
        const string& podKey,
        const string& claimKey
    ) {
        auto podIt = pods.find(podKey);
        auto claimIt = claims.find(claimKey);

        if (podIt == pods.end() || claimIt == claims.end()) {
            throw runtime_error("Pod or PVC not found.");
        }

        Pod& pod = podIt->second;
        PersistentVolumeClaim& claim = claimIt->second;

        if (claim.status != PVCStatus::Bound ||
            !claim.volumeName.has_value()) {
            throw runtime_error("Cannot mount an unbound PVC.");
        }

        if (claim.volumeMode != VolumeMode::Filesystem) {
            throw runtime_error("Block volume requires device mapping.");
        }

        if (pod.mountedClaims.count(claimKey)) {
            throw runtime_error("PVC already mounted.");
        }

        PersistentVolume& volume = volumes.at(*claim.volumeName);

        if (claim.accessModes.count(AccessMode::RWOP)) {
            for (const auto& entry : pods) {
                if (entry.second.mountedClaims.count(claimKey)) {
                    throw runtime_error("ReadWriteOncePod conflict.");
                }
            }
        }

        pod.mountedClaims.insert(claimKey);
        volume.attachedPods.insert(podKey);

        cout << "Mounted " << claimKey
             << " on " << podKey << '\n';
    }

    void unmount(
        const string& podKey,
        const string& claimKey
    ) {
        auto podIt = pods.find(podKey);

        if (podIt == pods.end()) {
            throw runtime_error("Pod not found.");
        }

        if (!podIt->second.mountedClaims.erase(claimKey)) {
            throw runtime_error("PVC is not mounted.");
        }

        auto claimIt = claims.find(claimKey);

        if (claimIt != claims.end() &&
            claimIt->second.volumeName.has_value()) {
            auto volumeIt = volumes.find(*claimIt->second.volumeName);

            if (volumeIt != volumes.end()) {
                volumeIt->second.attachedPods.erase(podKey);
            }
        }

        cout << "Unmounted " << claimKey << '\n';
    }

    void expand(const string& claimKey, int newCapacity) {
        validateCapacity(newCapacity);

        auto it = claims.find(claimKey);

        if (it == claims.end() ||
            it->second.status != PVCStatus::Bound) {
            throw runtime_error("A bound PVC is required.");
        }

        PersistentVolumeClaim& claim = it->second;

        if (newCapacity <= claim.requestedGi) {
            throw invalid_argument("Expansion must increase capacity.");
        }

        const StorageClass& sc = storageClasses.at(claim.storageClass);

        if (!sc.allowExpansion) {
            throw runtime_error("StorageClass does not allow expansion.");
        }

        PersistentVolume& volume = volumes.at(*claim.volumeName);

        // A production implementation must verify backend expansion.
        volume.capacityGi = newCapacity;
        claim.requestedGi = newCapacity;

        cout << "Expanded " << volume.name
             << " to " << newCapacity << " Gi\n";
    }

    void deleteClaim(const string& claimKey) {
        auto it = claims.find(claimKey);

        if (it == claims.end()) {
            throw runtime_error("PVC does not exist.");
        }

        PersistentVolumeClaim& claim = it->second;

        if (claim.status == PVCStatus::Bound) {
            PersistentVolume& volume = volumes.at(*claim.volumeName);

            for (const auto& entry : pods) {
                if (entry.second.mountedClaims.count(claimKey)) {
                    throw runtime_error("Cannot delete mounted PVC.");
                }
            }

            volume.claim.reset();

            if (volume.reclaimPolicy == ReclaimPolicy::Delete) {
                volume.status = PVStatus::Deleting;
                volumes.erase(*claim.volumeName);
                cout << "Underlying volume deleted.\n";
            } else {
                volume.status = PVStatus::Released;
                cout << "Volume retained for recovery.\n";
            }
        }

        claims.erase(it);
    }

    void printReport() const {
        cout << "\n========== STORAGE REPORT ==========\n";

        cout << "\nPersistentVolumes:\n";

        for (const auto& entry : volumes) {
            const auto& volume = entry.second;

            cout << volume.name
                 << " | " << volume.capacityGi << " Gi"
                 << " | " << toString(volume.status)
                 << " | class=" << volume.storageClass
                 << '\n';
        }

        cout << "\nPersistentVolumeClaims:\n";

        for (const auto& entry : claims) {
            const auto& claim = entry.second;

            cout << claim.key()
                 << " | " << toString(claim.status)
                 << " | " << claim.requestedGi << " Gi";

            if (claim.volumeName) {
                cout << " | volume=" << *claim.volumeName;
            }

            cout << '\n';
        }
    }
};

int main() {
    try {
        StorageEngine engine;

        engine.addStorageClass({
            "fast-ssd",
            "example.com/ssd",
            ReclaimPolicy::Delete,
            true,
            BindingMode::Immediate
        });

        engine.addStorageClass({
            "archive",
            "example.com/archive",
            ReclaimPolicy::Retain,
            false,
            BindingMode::Immediate
        });

        engine.addVolume({
            "pv-static-01",
            200,
            {AccessMode::RWO},
            "archive",
            ReclaimPolicy::Retain,
            VolumeMode::Filesystem
        });

        PersistentVolumeClaim databaseClaim{
            "database-data",
            "production",
            100,
            {AccessMode::RWO},
            "archive"
        };

        engine.addClaim(databaseClaim);

        assert(engine.bind("production/database-data"));

        engine.createPod({
            "postgres-primary",
            "production",
            {}
        });

        engine.mount(
            "production/postgres-primary",
            "production/database-data"
        );

        try {
            engine.deleteClaim("production/database-data");
        } catch (const exception& error) {
            cout << "Expected protection: " << error.what() << '\n';
        }

        engine.unmount(
            "production/postgres-primary",
            "production/database-data"
        );

        engine.deleteClaim("production/database-data");

        PersistentVolumeClaim applicationClaim{
            "application-data",
            "production",
            50,
            {AccessMode::RWO},
            "fast-ssd"
        };

        engine.addClaim(applicationClaim);

        assert(engine.bind("production/application-data"));

        engine.createPod({
            "application-server",
            "production",
            {}
        });

        engine.mount(
            "production/application-server",
            "production/application-data"
        );

        engine.expand("production/application-data", 100);

        // No matching static PV and no dynamic provisioner.
        PersistentVolumeClaim pendingClaim{
            "unavailable-archive",
            "production",
            500,
            {AccessMode::RWO},
            "archive"
        };

        engine.addClaim(pendingClaim);

        assert(!engine.bind("production/unavailable-archive"));

        engine.printReport();

    } catch (const exception& error) {
        cerr << "Storage engine failure: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
