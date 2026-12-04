/*
 * Kubernetes Storage Management Database
 *
 * PostgreSQL 14+
 *
 * Models:
 * - Kubernetes clusters and namespaces
 * - StorageClasses
 * - PersistentVolumes
 * - PersistentVolumeClaims
 * - Volume access modes
 * - Volume provisioning
 * - Volume binding
 * - Pod volume attachments
 * - Reclaim policies
 * - Volume expansion
 * - Storage events and audit history
 * - Storage capacity reporting
 *
 * This database represents a storage control-plane model.
 * It does not directly provision physical or cloud storage.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS kubernetes_storage;

SET search_path TO kubernetes_storage, public;


-- ============================================================
-- 1. ENUMERATED DOMAIN TYPES
-- ============================================================

CREATE TYPE pv_status AS ENUM (
    'Available',
    'Bound',
    'Released',
    'Deleting'
);

CREATE TYPE pvc_status AS ENUM (
    'Pending',
    'Bound',
    'Lost'
);

CREATE TYPE reclaim_policy AS ENUM (
    'Retain',
    'Delete'
);

CREATE TYPE volume_mode AS ENUM (
    'Filesystem',
    'Block'
);

CREATE TYPE binding_mode AS ENUM (
    'Immediate',
    'WaitForFirstConsumer'
);

CREATE TYPE provisioning_type AS ENUM (
    'Static',
    'Dynamic'
);

CREATE TYPE access_mode AS ENUM (
    'ReadWriteOnce',
    'ReadOnlyMany',
    'ReadWriteMany',
    'ReadWriteOncePod'
);

CREATE TYPE storage_event_type AS ENUM (
    'StorageClassCreated',
    'PVCreated',
    'PVProvisioned',
    'PVBound',
    'PVCreated',
    'PVCBound',
    'VolumeMounted',
    'VolumeUnmounted',
    'VolumeExpanded',
    'PVCDeleted',
    'PVReleased',
    'PVDeleted',
    'ProvisioningFailed'
);


-- ============================================================
-- 2. CLUSTERS AND NAMESPACES
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL UNIQUE,
    environment VARCHAR(30) NOT NULL,
    region VARCHAR(100) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_environment
        CHECK (environment IN ('development', 'testing', 'staging', 'production'))
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(63) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, namespace_name)
);


-- ============================================================
-- 3. STORAGE CLASSES
-- ============================================================

CREATE TABLE storage_classes (
    storage_class_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    class_name VARCHAR(100) NOT NULL,
    provisioner VARCHAR(255) NOT NULL,
    reclaim_policy reclaim_policy NOT NULL DEFAULT 'Delete',
    allow_volume_expansion BOOLEAN NOT NULL DEFAULT FALSE,
    binding_mode binding_mode NOT NULL DEFAULT 'Immediate',
    parameters JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, class_name),

    CHECK (jsonb_typeof(parameters) = 'object')
);

CREATE UNIQUE INDEX one_default_storage_class_per_cluster
ON storage_classes(cluster_id)
WHERE is_default = TRUE;


-- ============================================================
-- 4. PERSISTENT VOLUMES
-- ============================================================

CREATE TABLE persistent_volumes (
    pv_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    storage_class_id BIGINT REFERENCES storage_classes(storage_class_id),
    pv_name VARCHAR(253) NOT NULL,
    capacity_gi INTEGER NOT NULL,
    volume_mode volume_mode NOT NULL DEFAULT 'Filesystem',
    status pv_status NOT NULL DEFAULT 'Available',
    reclaim_policy reclaim_policy NOT NULL DEFAULT 'Retain',
    provisioning_type provisioning_type NOT NULL DEFAULT 'Static',
    backend_volume_id VARCHAR(255),
    claim_id BIGINT,
    zone VARCHAR(100),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, pv_name),

    CHECK (capacity_gi > 0),

    CHECK (
        provisioning_type <> 'Dynamic'
        OR backend_volume_id IS NOT NULL
    ),

    CHECK (
        status <> 'Available'
        OR claim_id IS NULL
    )
);


-- ============================================================
-- 5. PV ACCESS MODES
-- ============================================================

CREATE TABLE pv_access_modes (
    pv_id BIGINT NOT NULL REFERENCES persistent_volumes(pv_id)
        ON DELETE CASCADE,
    mode access_mode NOT NULL,

    PRIMARY KEY (pv_id, mode)
);


-- ============================================================
-- 6. PERSISTENT VOLUME CLAIMS
-- ============================================================

CREATE TABLE persistent_volume_claims (
    pvc_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    storage_class_id BIGINT REFERENCES storage_classes(storage_class_id),
    claim_name VARCHAR(253) NOT NULL,
    requested_capacity_gi INTEGER NOT NULL,
    volume_mode volume_mode NOT NULL DEFAULT 'Filesystem',
    status pvc_status NOT NULL DEFAULT 'Pending',
    bound_pv_id BIGINT REFERENCES persistent_volumes(pv_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, claim_name),

    CHECK (requested_capacity_gi > 0),

    CHECK (
        (status = 'Bound' AND bound_pv_id IS NOT NULL)
        OR
        (status <> 'Bound' AND bound_pv_id IS NULL)
    )
);


-- Complete the bidirectional PV/PVC relationship.
ALTER TABLE persistent_volumes
ADD CONSTRAINT pv_claim_fk
FOREIGN KEY (claim_id)
REFERENCES persistent_volume_claims(pvc_id)
DEFERRABLE INITIALLY DEFERRED;

CREATE UNIQUE INDEX unique_claimed_pv
ON persistent_volume_claims(bound_pv_id)
WHERE bound_pv_id IS NOT NULL;


-- ============================================================
-- 7. PVC ACCESS MODES
-- ============================================================

CREATE TABLE pvc_access_modes (
    pvc_id BIGINT NOT NULL REFERENCES persistent_volume_claims(pvc_id)
        ON DELETE CASCADE,
    mode access_mode NOT NULL,

    PRIMARY KEY (pvc_id, mode)
);


-- ============================================================
-- 8. PODS AND VOLUME ATTACHMENTS
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    pod_name VARCHAR(253) NOT NULL,
    node_name VARCHAR(253),
    phase VARCHAR(30) NOT NULL DEFAULT 'Pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, pod_name),

    CHECK (
        phase IN (
            'Pending',
            'Running',
            'Succeeded',
            'Failed',
            'Unknown'
        )
    )
);

CREATE TABLE volume_attachments (
    attachment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pvc_id BIGINT NOT NULL REFERENCES persistent_volume_claims(pvc_id),
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id),
    mounted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    unmounted_at TIMESTAMPTZ,

    CHECK (
        unmounted_at IS NULL OR unmounted_at >= mounted_at
    )
);

CREATE UNIQUE INDEX one_active_pod_attachment
ON volume_attachments(pvc_id)
WHERE unmounted_at IS NULL;

CREATE INDEX active_attachments_by_pod
ON volume_attachments(pod_id)
WHERE unmounted_at IS NULL;


-- ============================================================
-- 9. STORAGE EVENTS AND AUDIT
-- ============================================================

CREATE TABLE storage_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_type storage_event_type NOT NULL,
    resource_type VARCHAR(50) NOT NULL,
    resource_id BIGINT,
    description TEXT NOT NULL,
    event_data JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (jsonb_typeof(event_data) = 'object')
);

CREATE INDEX storage_events_time_idx
ON storage_events(created_at DESC);

CREATE INDEX storage_events_resource_idx
ON storage_events(resource_type, resource_id);


-- ============================================================
-- 10. COMMON AUDIT FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION record_storage_event(
    p_type storage_event_type,
    p_resource_type VARCHAR,
    p_resource_id BIGINT,
    p_description TEXT,
    p_data JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    result_id BIGINT;
BEGIN
    INSERT INTO storage_events (
        event_type,
        resource_type,
        resource_id,
        description,
        event_data
    )
    VALUES (
        p_type,
        p_resource_type,
        p_resource_id,
        p_description,
        COALESCE(p_data, '{}'::jsonb)
    )
    RETURNING event_id INTO result_id;

    RETURN result_id;
END;
$$;


-- ============================================================
-- 11. STORAGE CLASS AUDIT TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION audit_storage_class()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM record_storage_event(
        'StorageClassCreated',
        'StorageClass',
        NEW.storage_class_id,
        'StorageClass registered: ' || NEW.class_name,
        jsonb_build_object(
            'provisioner', NEW.provisioner,
            'reclaim_policy', NEW.reclaim_policy,
            'binding_mode', NEW.binding_mode
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER storage_class_audit_trigger
AFTER INSERT ON storage_classes
FOR EACH ROW
EXECUTE FUNCTION audit_storage_class();


-- ============================================================
-- 12. PV CREATION AUDIT TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION audit_persistent_volume()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM record_storage_event(
        CASE
            WHEN NEW.provisioning_type = 'Dynamic'
            THEN 'PVProvisioned'::storage_event_type
            ELSE 'PVCreated'::storage_event_type
        END,
        'PersistentVolume',
        NEW.pv_id,
        'PersistentVolume created: ' || NEW.pv_name,
        jsonb_build_object(
            'capacity_gi', NEW.capacity_gi,
            'storage_class_id', NEW.storage_class_id,
            'provisioning_type', NEW.provisioning_type
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER pv_creation_audit_trigger
AFTER INSERT ON persistent_volumes
FOR EACH ROW
EXECUTE FUNCTION audit_persistent_volume();


-- ============================================================
-- 13. CLAIM CREATION AUDIT TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION audit_persistent_claim()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM record_storage_event(
        'PVCreated',
        'PersistentVolumeClaim',
        NEW.pvc_id,
        'PVC created: ' || NEW.claim_name,
        jsonb_build_object(
            'requested_capacity_gi', NEW.requested_capacity_gi,
            'status', NEW.status
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER pvc_creation_audit_trigger
AFTER INSERT ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION audit_persistent_claim();


-- ============================================================
-- 14. BINDING VALIDATION TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pv_pvc_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    pv_record persistent_volumes%ROWTYPE;
    pvc_mode_count INTEGER;
    pv_mode_count INTEGER;
    unsupported_count INTEGER;
BEGIN
    IF NEW.status <> 'Bound' THEN
        RETURN NEW;
    END IF;

    IF NEW.bound_pv_id IS NULL THEN
        RAISE EXCEPTION 'Bound PVC must reference a PV';
    END IF;

    SELECT *
    INTO pv_record
    FROM persistent_volumes
    WHERE pv_id = NEW.bound_pv_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Referenced PV does not exist';
    END IF;

    IF pv_record.cluster_id <> (
        SELECT cluster_id
        FROM namespaces
        WHERE namespace_id = NEW.namespace_id
    ) THEN
        RAISE EXCEPTION 'PV and PVC must belong to the same cluster';
    END IF;

    IF pv_record.status <> 'Available' THEN
        RAISE EXCEPTION 'PV is not Available';
    END IF;

    IF pv_record.capacity_gi < NEW.requested_capacity_gi THEN
        RAISE EXCEPTION 'PV capacity is insufficient';
    END IF;

    IF pv_record.storage_class_id IS DISTINCT FROM NEW.storage_class_id THEN
        RAISE EXCEPTION 'StorageClass mismatch';
    END IF;

    IF pv_record.volume_mode <> NEW.volume_mode THEN
        RAISE EXCEPTION 'Volume mode mismatch';
    END IF;

    SELECT COUNT(*)
    INTO pvc_mode_count
    FROM pvc_access_modes
    WHERE pvc_id = NEW.pvc_id;

    SELECT COUNT(*)
    INTO pv_mode_count
    FROM pv_access_modes
    WHERE pv_id = NEW.bound_pv_id;

    IF pvc_mode_count = 0 OR pv_mode_count = 0 THEN
        RAISE EXCEPTION 'PV and PVC must define access modes';
    END IF;

    SELECT COUNT(*)
    INTO unsupported_count
    FROM pvc_access_modes requested
    WHERE requested.pvc_id = NEW.pvc_id
      AND NOT EXISTS (
          SELECT 1
          FROM pv_access_modes supported
          WHERE supported.pv_id = NEW.bound_pv_id
            AND supported.mode = requested.mode
      );

    IF unsupported_count > 0 THEN
        RAISE EXCEPTION 'PV does not support all requested access modes';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER pvc_binding_validation_trigger
BEFORE UPDATE OF status, bound_pv_id
ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION validate_pv_pvc_binding();


-- ============================================================
-- 15. BINDING STATE SYNCHRONIZATION
-- ============================================================

CREATE OR REPLACE FUNCTION synchronize_binding_state()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'Bound' AND NEW.bound_pv_id IS NOT NULL THEN

        UPDATE persistent_volumes
        SET
            status = 'Bound',
            claim_id = NEW.pvc_id,
            updated_at = CURRENT_TIMESTAMP
        WHERE pv_id = NEW.bound_pv_id
          AND status = 'Available'
          AND claim_id IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'PV is no longer available';
        END IF;

        PERFORM record_storage_event(
            'PVCBound',
            'PersistentVolumeClaim',
            NEW.pvc_id,
            'PVC bound to PV',
            jsonb_build_object(
                'pv_id', NEW.bound_pv_id
            )
        );

    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER binding_synchronization_trigger
AFTER UPDATE OF status, bound_pv_id
ON persistent_volume_claims
FOR EACH ROW
WHEN (NEW.status = 'Bound')
EXECUTE FUNCTION synchronize_binding_state();


-- ============================================================
-- 16. STORAGE EXPANSION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION expand_persistent_volume_claim(
    p_pvc_id BIGINT,
    p_new_capacity_gi INTEGER
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    claim_record persistent_volume_claims%ROWTYPE;
    class_record storage_classes%ROWTYPE;
BEGIN
    IF p_new_capacity_gi <= 0 THEN
        RAISE EXCEPTION 'New capacity must be positive';
    END IF;

    SELECT *
    INTO claim_record
    FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC not found';
    END IF;

    IF claim_record.status <> 'Bound' THEN
        RAISE EXCEPTION 'Only bound PVCs can be expanded';
    END IF;

    IF p_new_capacity_gi <= claim_record.requested_capacity_gi THEN
        RAISE EXCEPTION 'Expansion must increase requested capacity';
    END IF;

    SELECT *
    INTO class_record
    FROM storage_classes
    WHERE storage_class_id = claim_record.storage_class_id;

    IF NOT FOUND OR NOT class_record.allow_volume_expansion THEN
        RAISE EXCEPTION 'StorageClass does not allow expansion';
    END IF;

    UPDATE persistent_volumes
    SET
        capacity_gi = p_new_capacity_gi,
        updated_at = CURRENT_TIMESTAMP
    WHERE pv_id = claim_record.bound_pv_id;

    UPDATE persistent_volume_claims
    SET
        requested_capacity_gi = p_new_capacity_gi,
        updated_at = CURRENT_TIMESTAMP
    WHERE pvc_id = p_pvc_id;

    PERFORM record_storage_event(
        'VolumeExpanded',
        'PersistentVolumeClaim',
        p_pvc_id,
        'Storage capacity expanded',
        jsonb_build_object(
            'new_capacity_gi', p_new_capacity_gi
        )
    );
END;
$$;


-- ============================================================
-- 17. RECLAIM FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION reclaim_persistent_volume(
    p_pvc_id BIGINT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    claim_record persistent_volume_claims%ROWTYPE;
    pv_record persistent_volumes%ROWTYPE;
    active_mounts INTEGER;
BEGIN
    SELECT *
    INTO claim_record
    FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC not found';
    END IF;

    IF claim_record.status = 'Bound' THEN

        SELECT COUNT(*)
        INTO active_mounts
        FROM volume_attachments
        WHERE pvc_id = p_pvc_id
          AND unmounted_at IS NULL;

        IF active_mounts > 0 THEN
            RAISE EXCEPTION 'Cannot reclaim a mounted volume';
        END IF;

        SELECT *
        INTO pv_record
        FROM persistent_volumes
        WHERE pv_id = claim_record.bound_pv_id
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Underlying PV not found';
        END IF;

        IF pv_record.reclaim_policy = 'Delete' THEN

            UPDATE persistent_volumes
            SET
                status = 'Deleting',
                claim_id = NULL,
                updated_at = CURRENT_TIMESTAMP
            WHERE pv_id = pv_record.pv_id;

            PERFORM record_storage_event(
                'PVDeleted',
                'PersistentVolume',
                pv_record.pv_id,
                'PV marked for deletion',
                '{}'::jsonb
            );

            DELETE FROM persistent_volumes
            WHERE pv_id = pv_record.pv_id;

        ELSE

            UPDATE persistent_volumes
            SET
                status = 'Released',
                claim_id = NULL,
                updated_at = CURRENT_TIMESTAMP
            WHERE pv_id = pv_record.pv_id;

            PERFORM record_storage_event(
                'PVReleased',
                'PersistentVolume',
                pv_record.pv_id,
                'PV retained for administrative recovery',
                '{}'::jsonb
            );

        END IF;
    END IF;

    DELETE FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id;

    PERFORM record_storage_event(
        'PVCDeleted',
        'PersistentVolumeClaim',
        p_pvc_id,
        'PVC deleted',
        '{}'::jsonb
    );
END;
$$;


-- ============================================================
-- 18. POD ATTACHMENT VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_volume_attachment()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    claim_record persistent_volume_claims%ROWTYPE;
    rwop_requested BOOLEAN;
BEGIN
    SELECT *
    INTO claim_record
    FROM persistent_volume_claims
    WHERE pvc_id = NEW.pvc_id
    FOR UPDATE;

    IF NOT FOUND OR claim_record.status <> 'Bound' THEN
        RAISE EXCEPTION 'Only bound PVCs can be mounted';
    END IF;

    IF claim_record.volume_mode <> 'Filesystem' THEN
        RAISE EXCEPTION 'Block volumes require device attachment';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM volume_attachments
        WHERE pvc_id = NEW.pvc_id
          AND pod_id = NEW.pod_id
          AND unmounted_at IS NULL
    ) THEN
        RAISE EXCEPTION 'PVC is already mounted by this Pod';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM pvc_access_modes
        WHERE pvc_id = NEW.pvc_id
          AND mode = 'ReadWriteOncePod'
    )
    INTO rwop_requested;

    IF rwop_requested AND EXISTS (
        SELECT 1
        FROM volume_attachments
        WHERE pvc_id = NEW.pvc_id
          AND unmounted_at IS NULL
    ) THEN
        RAISE EXCEPTION 'ReadWriteOncePod permits one Pod only';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER volume_attachment_validation_trigger
BEFORE INSERT ON volume_attachments
FOR EACH ROW
EXECUTE FUNCTION validate_volume_attachment();


-- ============================================================
-- 19. STORAGE REPORTING VIEWS
-- ============================================================

CREATE VIEW pv_inventory AS
SELECT
    pv.pv_id,
    c.cluster_name,
    pv.pv_name,
    pv.capacity_gi,
    pv.status,
    pv.reclaim_policy,
    pv.provisioning_type,
    sc.class_name AS storage_class,
    pv.volume_mode,
    pv.backend_volume_id
FROM persistent_volumes pv
JOIN clusters c
    ON c.cluster_id = pv.cluster_id
LEFT JOIN storage_classes sc
    ON sc.storage_class_id = pv.storage_class_id;


CREATE VIEW pvc_inventory AS
SELECT
    pvc.pvc_id,
    n.namespace_name,
    c.cluster_name,
    pvc.claim_name,
    pvc.requested_capacity_gi,
    pvc.status,
    pvc.volume_mode,
    pv.pv_name,
    pv.capacity_gi AS provisioned_capacity_gi,
    sc.class_name AS storage_class
FROM persistent_volume_claims pvc
JOIN namespaces n
    ON n.namespace_id = pvc.namespace_id
JOIN clusters c
    ON c.cluster_id = n.cluster_id
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.bound_pv_id
LEFT JOIN storage_classes sc
    ON sc.storage_class_id = pvc.storage_class_id;


CREATE VIEW storage_capacity_summary AS
SELECT
    c.cluster_name,
    COALESCE(SUM(pv.capacity_gi), 0) AS total_capacity_gi,
    COUNT(pv.pv_id) AS volume_count,
    COUNT(*) FILTER (
        WHERE pv.status = 'Available'
    ) AS available_volumes,
    COUNT(*) FILTER (
        WHERE pv.status = 'Bound'
    ) AS bound_volumes,
    COUNT(*) FILTER (
        WHERE pv.status = 'Released'
    ) AS released_volumes
FROM clusters c
LEFT JOIN persistent_volumes pv
    ON pv.cluster_id = c.cluster_id
GROUP BY c.cluster_id, c.cluster_name;


-- ============================================================
-- 20. SAMPLE DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    environment,
    region
)
VALUES
    ('production-cluster', 'production', 'ap-south-1'),
    ('development-cluster', 'development', 'ap-south-1');

INSERT INTO namespaces (
    cluster_id,
    namespace_name
)
SELECT cluster_id, 'production'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO namespaces (
    cluster_id,
    namespace_name
)
SELECT cluster_id, 'development'
FROM clusters
WHERE cluster_name = 'development-cluster';

INSERT INTO storage_classes (
    cluster_id,
    class_name,
    provisioner,
    reclaim_policy,
    allow_volume_expansion,
    binding_mode,
    parameters,
    is_default
)
SELECT
    cluster_id,
    'fast-ssd',
    'example.com/ssd',
    'Delete',
    TRUE,
    'Immediate',
    '{"type":"ssd","iops":"6000"}'::jsonb,
    TRUE
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO storage_classes (
    cluster_id,
    class_name,
    provisioner,
    reclaim_policy,
    allow_volume_expansion,
    binding_mode,
    parameters
)
SELECT
    cluster_id,
    'archive',
    'example.com/archive',
    'Retain',
    FALSE,
    'Immediate',
    '{"type":"archive"}'::jsonb
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO storage_classes (
    cluster_id,
    class_name,
    provisioner,
    reclaim_policy,
    allow_volume_expansion,
    binding_mode
)
SELECT
    cluster_id,
    'local-static',
    'kubernetes.io/no-provisioner',
    'Retain',
    FALSE,
    'WaitForFirstConsumer'
FROM clusters
WHERE cluster_name = 'development-cluster';


-- Static PV.
INSERT INTO persistent_volumes (
    cluster_id,
    storage_class_id,
    pv_name,
    capacity_gi,
    volume_mode,
    status,
    reclaim_policy,
    provisioning_type,
    zone
)
SELECT
    c.cluster_id,
    sc.storage_class_id,
    'pv-archive-01',
    200,
    'Filesystem',
    'Available',
    'Retain',
    'Static',
    'ap-south-1a'
FROM clusters c
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
WHERE c.cluster_name = 'production-cluster'
  AND sc.class_name = 'archive';

INSERT INTO pv_access_modes (pv_id, mode)
SELECT pv_id, 'ReadWriteOnce'
FROM persistent_volumes
WHERE pv_name = 'pv-archive-01';


-- Static local PV.
INSERT INTO persistent_volumes (
    cluster_id,
    storage_class_id,
    pv_name,
    capacity_gi,
    volume_mode,
    reclaim_policy,
    provisioning_type,
    zone
)
SELECT
    c.cluster_id,
    sc.storage_class_id,
    'pv-local-01',
    50,
    'Filesystem',
    'Retain',
    'Static',
    'ap-south-1a'
FROM clusters c
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
WHERE c.cluster_name = 'development-cluster'
  AND sc.class_name = 'local-static';

INSERT INTO pv_access_modes (pv_id, mode)
SELECT pv_id, 'ReadWriteOnce'
FROM persistent_volumes
WHERE pv_name = 'pv-local-01';


-- Production claims.
INSERT INTO persistent_volume_claims (
    namespace_id,
    storage_class_id,
    claim_name,
    requested_capacity_gi,
    volume_mode
)
SELECT
    n.namespace_id,
    sc.storage_class_id,
    'database-data',
    100,
    'Filesystem'
FROM namespaces n
JOIN clusters c
    ON c.cluster_id = n.cluster_id
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
WHERE n.namespace_name = 'production'
  AND c.cluster_name = 'production-cluster'
  AND sc.class_name = 'archive';

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteOnce'
FROM persistent_volume_claims
WHERE claim_name = 'database-data';


INSERT INTO persistent_volume_claims (
    namespace_id,
    storage_class_id,
    claim_name,
    requested_capacity_gi,
    volume_mode
)
SELECT
    n.namespace_id,
    sc.storage_class_id,
    'application-data',
    50,
    'Filesystem'
FROM namespaces n
JOIN clusters c
    ON c.cluster_id = n.cluster_id
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
WHERE n.namespace_name = 'production'
  AND c.cluster_name = 'production-cluster'
  AND sc.class_name = 'fast-ssd';

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteOnce'
FROM persistent_volume_claims
WHERE claim_name = 'application-data';


-- Claim that remains Pending because it has no StorageClass.
INSERT INTO persistent_volume_claims (
    namespace_id,
    storage_class_id,
    claim_name,
    requested_capacity_gi,
    volume_mode
)
SELECT
    namespace_id,
    NULL,
    'unmatched-static-claim',
    500,
    'Filesystem'
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteOnce'
FROM persistent_volume_claims
WHERE claim_name = 'unmatched-static-claim';


-- Development claim using a static provisioner.
INSERT INTO persistent_volume_claims (
    namespace_id,
    storage_class_id,
    claim_name,
    requested_capacity_gi
)
SELECT
    n.namespace_id,
    sc.storage_class_id,
    'local-database',
    30
FROM namespaces n
JOIN clusters c
    ON c.cluster_id = n.cluster_id
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
WHERE c.cluster_name = 'development-cluster'
  AND n.namespace_name = 'development'
  AND sc.class_name = 'local-static';

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteOnce'
FROM persistent_volume_claims
WHERE claim_name = 'local-database';


-- ============================================================
-- 21. STATIC PV/PVC BINDING
-- ============================================================

BEGIN;

UPDATE persistent_volume_claims
SET
    status = 'Bound',
    bound_pv_id = (
        SELECT pv.pv_id
        FROM persistent_volumes pv
        JOIN storage_classes sc
            ON sc.storage_class_id = pv.storage_class_id
        WHERE pv.pv_name = 'pv-archive-01'
          AND sc.class_name = 'archive'
    ),
    updated_at = CURRENT_TIMESTAMP
WHERE claim_name = 'database-data'
  AND status = 'Pending';

COMMIT;


-- ============================================================
-- 22. DYNAMIC PROVISIONING FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION provision_and_bind_claim(
    p_pvc_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    claim_record persistent_volume_claims%ROWTYPE;
    class_record storage_classes%ROWTYPE;
    generated_pv_id BIGINT;
    generated_name VARCHAR(253);
    generated_backend VARCHAR(255);
    selected_pv_id BIGINT;
BEGIN
    SELECT *
    INTO claim_record
    FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC not found';
    END IF;

    IF claim_record.status = 'Bound' THEN
        RAISE EXCEPTION 'PVC already bound';
    END IF;

    IF claim_record.storage_class_id IS NULL THEN
        RAISE EXCEPTION 'StorageClass required for dynamic provisioning';
    END IF;

    SELECT *
    INTO class_record
    FROM storage_classes
    WHERE storage_class_id = claim_record.storage_class_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'StorageClass not found';
    END IF;

    IF class_record.provisioner = 'kubernetes.io/no-provisioner' THEN
        RAISE EXCEPTION 'Static provisioner cannot dynamically provision';
    END IF;

    IF class_record.binding_mode = 'WaitForFirstConsumer' THEN
        RAISE EXCEPTION 'Waiting for first consumer scheduling';
    END IF;

    -- Prefer an existing matching static PV.
    SELECT pv.pv_id
    INTO selected_pv_id
    FROM persistent_volumes pv
    WHERE pv.cluster_id = (
        SELECT cluster_id
        FROM namespaces
        WHERE namespace_id = claim_record.namespace_id
    )
      AND pv.storage_class_id = claim_record.storage_class_id
      AND pv.status = 'Available'
      AND pv.capacity_gi >= claim_record.requested_capacity_gi
      AND pv.volume_mode = claim_record.volume_mode
      AND NOT EXISTS (
          SELECT 1
          FROM pvc_access_modes requested
          WHERE requested.pvc_id = p_pvc_id
            AND NOT EXISTS (
                SELECT 1
                FROM pv_access_modes supported
                WHERE supported.pv_id = pv.pv_id
                  AND supported.mode = requested.mode
            )
      )
    ORDER BY pv.capacity_gi, pv.pv_id
    LIMIT 1
    FOR UPDATE;

    IF selected_pv_id IS NOT NULL THEN
        UPDATE persistent_volume_claims
        SET
            status = 'Bound',
            bound_pv_id = selected_pv_id,
            updated_at = CURRENT_TIMESTAMP
        WHERE pvc_id = p_pvc_id;

        RETURN selected_pv_id;
    END IF;

    generated_name := 'dynamic-pv-' || p_pvc_id;
    generated_backend := 'backend-volume-' || p_pvc_id;

    INSERT INTO persistent_volumes (
        cluster_id,
        storage_class_id,
        pv_name,
        capacity_gi,
        volume_mode,
        status,
        reclaim_policy,
        provisioning_type,
        backend_volume_id
    )
    VALUES (
        (
            SELECT cluster_id
            FROM namespaces
            WHERE namespace_id = claim_record.namespace_id
        ),
        class_record.storage_class_id,
        generated_name,
        claim_record.requested_capacity_gi,
        claim_record.volume_mode,
        'Available',
        class_record.reclaim_policy,
        'Dynamic',
        generated_backend
    )
    RETURNING pv_id INTO generated_pv_id;

    INSERT INTO pv_access_modes (pv_id, mode)
    SELECT generated_pv_id, mode
    FROM pvc_access_modes
    WHERE pvc_id = p_pvc_id;

    UPDATE persistent_volume_claims
    SET
        status = 'Bound',
        bound_pv_id = generated_pv_id,
        updated_at = CURRENT_TIMESTAMP
    WHERE pvc_id = p_pvc_id;

    RETURN generated_pv_id;
END;
$$;


-- ============================================================
-- 23. SAMPLE DYNAMIC PROVISIONING TRANSACTION
-- ============================================================

BEGIN;

SELECT provision_and_bind_claim(
    pvc_id
)
FROM persistent_volume_claims
WHERE claim_name = 'application-data';

COMMIT;


-- ============================================================
-- 24. SAMPLE PODS
-- ============================================================

INSERT INTO pods (
    namespace_id,
    pod_name,
    node_name,
    phase
)
SELECT
    namespace_id,
    'postgres-primary',
    'worker-node-01',
    'Running'
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO pods (
    namespace_id,
    pod_name,
    node_name,
    phase
)
SELECT
    namespace_id,
    'application-server',
    'worker-node-02',
    'Running'
FROM namespaces
WHERE namespace_name = 'production';


-- ============================================================
-- 25. VOLUME MOUNT TRANSACTION
-- ============================================================

BEGIN;

INSERT INTO volume_attachments (
    pvc_id,
    pod_id
)
SELECT
    pvc.pvc_id,
    pod.pod_id
FROM persistent_volume_claims pvc
JOIN namespaces n
    ON n.namespace_id = pvc.namespace_id
JOIN pods pod
    ON pod.namespace_id = n.namespace_id
WHERE pvc.claim_name = 'database-data'
  AND pod.pod_name = 'postgres-primary';

COMMIT;


-- ============================================================
-- 26. STORAGE RETRIEVAL QUERIES
-- ============================================================

-- All PersistentVolumes.
SELECT *
FROM pv_inventory
ORDER BY pv_name;

-- All PersistentVolumeClaims.
SELECT *
FROM pvc_inventory
ORDER BY namespace_name, claim_name;

-- Pending claims.
SELECT
    namespace_name,
    claim_name,
    requested_capacity_gi,
    storage_class
FROM pvc_inventory
WHERE status = 'Pending';

-- Active attachments.
SELECT
    n.namespace_name,
    pod.pod_name,
    pvc.claim_name,
    pv.pv_name,
    attachment.mounted_at
FROM volume_attachments attachment
JOIN persistent_volume_claims pvc
    ON pvc.pvc_id = attachment.pvc_id
JOIN pods pod
    ON pod.pod_id = attachment.pod_id
JOIN namespaces n
    ON n.namespace_id = pod.namespace_id
JOIN persistent_volumes pv
    ON pv.pv_id = pvc.bound_pv_id
WHERE attachment.unmounted_at IS NULL;


-- ============================================================
-- 27. ACCESS MODE VALIDATION QUERY
-- ============================================================

SELECT
    pvc.claim_name,
    requested.mode,
    pv.pv_name,
    CASE
        WHEN supported.mode IS NOT NULL THEN 'SUPPORTED'
        ELSE 'UNSUPPORTED'
    END AS compatibility
FROM persistent_volume_claims pvc
JOIN pvc_access_modes requested
    ON requested.pvc_id = pvc.pvc_id
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.bound_pv_id
LEFT JOIN pv_access_modes supported
    ON supported.pv_id = pv.pv_id
   AND supported.mode = requested.mode
ORDER BY pvc.claim_name, requested.mode;


-- ============================================================
-- 28. CAPACITY AGGREGATION
-- ============================================================

SELECT *
FROM storage_capacity_summary
ORDER BY cluster_name;


-- ============================================================
-- 29. STORAGE CLASS UTILIZATION
-- ============================================================

SELECT
    sc.class_name,
    sc.provisioner,
    sc.reclaim_policy,
    COUNT(pv.pv_id) AS total_volumes,
    COALESCE(SUM(pv.capacity_gi), 0) AS total_capacity_gi,
    COUNT(pvc.pvc_id) FILTER (
        WHERE pvc.status = 'Bound'
    ) AS bound_claims
FROM storage_classes sc
LEFT JOIN persistent_volumes pv
    ON pv.storage_class_id = sc.storage_class_id
LEFT JOIN persistent_volume_claims pvc
    ON pvc.bound_pv_id = pv.pv_id
GROUP BY
    sc.storage_class_id,
    sc.class_name,
    sc.provisioner,
    sc.reclaim_policy
ORDER BY sc.class_name;


-- ============================================================
-- 30. CTE: UNALLOCATED STORAGE
-- ============================================================

WITH available_storage AS (
    SELECT
        pv.cluster_id,
        pv.pv_name,
        pv.capacity_gi,
        sc.class_name
    FROM persistent_volumes pv
    LEFT JOIN storage_classes sc
        ON sc.storage_class_id = pv.storage_class_id
    WHERE pv.status = 'Available'
),
storage_totals AS (
    SELECT
        cluster_id,
        COUNT(*) AS available_count,
        SUM(capacity_gi) AS available_capacity_gi
    FROM available_storage
    GROUP BY cluster_id
)
SELECT
    c.cluster_name,
    COALESCE(st.available_count, 0) AS available_count,
    COALESCE(st.available_capacity_gi, 0) AS available_capacity_gi
FROM clusters c
LEFT JOIN storage_totals st
    ON st.cluster_id = c.cluster_id;


-- ============================================================
-- 31. MERGE ELIGIBILITY-STYLE STORAGE BINDING EVALUATION
-- ============================================================

SELECT
    pvc.claim_name,
    pvc.requested_capacity_gi,
    pv.pv_name,
    CASE
        WHEN pvc.status = 'Bound'
            THEN 'ALREADY_BOUND'
        WHEN pv.pv_id IS NULL
            THEN 'NO_MATCHING_AVAILABLE_VOLUME'
        WHEN pv.capacity_gi < pvc.requested_capacity_gi
            THEN 'INSUFFICIENT_CAPACITY'
        WHEN pv.volume_mode <> pvc.volume_mode
            THEN 'VOLUME_MODE_MISMATCH'
        ELSE 'COMPATIBLE'
    END AS binding_evaluation
FROM persistent_volume_claims pvc
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.bound_pv_id;


-- ============================================================
-- 32. DEMONSTRATE VOLUME EXPANSION
-- ============================================================

BEGIN;

SELECT expand_persistent_volume_claim(
    pvc_id,
    100
)
FROM persistent_volume_claims
WHERE claim_name = 'application-data';

COMMIT;


-- ============================================================
-- 33. DEMONSTRATE UNMOUNT
-- ============================================================

BEGIN;

UPDATE volume_attachments
SET unmounted_at = CURRENT_TIMESTAMP
WHERE attachment_id = (
    SELECT attachment_id
    FROM volume_attachments
    WHERE unmounted_at IS NULL
    ORDER BY attachment_id
    LIMIT 1
);

COMMIT;


-- ============================================================
-- 34. FAILURE CASE DEMONSTRATION
-- ============================================================

-- This query identifies claims with no currently available
-- compatible static volume. It does not modify the database.

SELECT
    pvc.claim_name,
    pvc.requested_capacity_gi,
    sc.class_name,
    CASE
        WHEN sc.storage_class_id IS NULL
            THEN 'NO_STORAGE_CLASS'
        WHEN sc.provisioner = 'kubernetes.io/no-provisioner'
            THEN 'STATIC_PROVISIONING_ONLY'
        ELSE 'DYNAMIC_PROVISIONING_POSSIBLE'
    END AS resolution
FROM persistent_volume_claims pvc
LEFT JOIN storage_classes sc
    ON sc.storage_class_id = pvc.storage_class_id
WHERE pvc.status = 'Pending';


-- ============================================================
-- 35. EVENT AUDIT REPORT
-- ============================================================

SELECT
    event_id,
    event_type,
    resource_type,
    resource_id,
    description,
    created_at
FROM storage_events
ORDER BY event_id;


-- ============================================================
-- 36. RECLAIM POLICY REPORT
-- ============================================================

SELECT
    pv_name,
    reclaim_policy,
    status,
    provisioning_type,
    backend_volume_id
FROM persistent_volumes
ORDER BY reclaim_policy, pv_name;


-- ============================================================
-- 37. STORAGE GOVERNANCE REPORT
-- ============================================================

SELECT
    c.cluster_name,
    sc.class_name,
    sc.provisioner,
    sc.reclaim_policy,
    sc.binding_mode,
    sc.allow_volume_expansion,
    COUNT(DISTINCT pv.pv_id) AS provisioned_volumes,
    COUNT(DISTINCT pvc.pvc_id) AS claims
FROM clusters c
JOIN storage_classes sc
    ON sc.cluster_id = c.cluster_id
LEFT JOIN persistent_volumes pv
    ON pv.storage_class_id = sc.storage_class_id
LEFT JOIN persistent_volume_claims pvc
    ON pvc.storage_class_id = sc.storage_class_id
GROUP BY
    c.cluster_name,
    sc.storage_class_id,
    sc.class_name,
    sc.provisioner,
    sc.reclaim_policy,
    sc.binding_mode,
    sc.allow_volume_expansion
ORDER BY c.cluster_name, sc.class_name;


-- ============================================================
-- 38. FINAL DATABASE VALIDATION
-- ============================================================

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM persistent_volume_claims pvc
        LEFT JOIN persistent_volumes pv
            ON pv.pv_id = pvc.bound_pv_id
        WHERE pvc.status = 'Bound'
          AND (
              pv.pv_id IS NULL
              OR pv.claim_id IS DISTINCT FROM pvc.pvc_id
          )
    ) THEN
        RAISE EXCEPTION 'PV/PVC binding integrity failure';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM persistent_volumes pv
        WHERE pv.status = 'Bound'
          AND pv.claim_id IS NULL
    ) THEN
        RAISE EXCEPTION 'Bound PV has no claim';
    END IF;

    RAISE NOTICE 'Storage database integrity validation passed';
END;
$$;

COMMIT;
