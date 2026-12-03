/*
===============================================================
KUBERNETES NETWORKING RELATIONAL MODEL
===============================================================

PostgreSQL 15+

Models:
1. Clusters and namespaces
2. Pods and Pod readiness
3. Services and Service ports
4. Endpoint reconciliation
5. Kubernetes DNS records
6. Ingress controllers and routing rules
7. NetworkPolicies
8. Ingress and egress policy peers
9. NetworkPolicy port restrictions
10. Traffic evaluation
11. Network connectivity decisions
12. Networking diagnostics and reporting

The schema is a relational simulation of Kubernetes networking.
It does not replace the Kubernetes API server, kube-proxy,
CoreDNS, an Ingress controller, or a CNI implementation.
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_network;

SET search_path TO k8s_network, public;

-- ============================================================
-- ENUMERATIONS
-- ============================================================

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE network_protocol AS ENUM (
    'TCP',
    'UDP',
    'SCTP'
);

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'NotReady',
    'Terminated'
);

CREATE TYPE policy_direction AS ENUM (
    'Ingress',
    'Egress'
);

CREATE TYPE traffic_decision AS ENUM (
    'ALLOW',
    'DENY'
);

CREATE TYPE ingress_path_type AS ENUM (
    'Exact',
    'Prefix'
);

-- ============================================================
-- CLUSTERS
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_name VARCHAR(63) NOT NULL UNIQUE,

    dns_domain VARCHAR(253) NOT NULL
        DEFAULT 'cluster.local',

    service_cidr CIDR NOT NULL
        DEFAULT '10.96.0.0/12',

    pod_cidr CIDR NOT NULL
        DEFAULT '10.244.0.0/16',

    created_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    CHECK (cluster_name ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'),

    CHECK (dns_domain <> '')
);

-- ============================================================
-- NAMESPACES
-- ============================================================

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    namespace_name VARCHAR(63) NOT NULL,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, namespace_name),

    UNIQUE (namespace_id, cluster_id),

    CHECK (
        namespace_name ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'
    ),

    CHECK (jsonb_typeof(labels) = 'object')
);

CREATE INDEX idx_namespaces_labels
ON namespaces USING GIN(labels);

-- ============================================================
-- PODS
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL,

    namespace_id BIGINT NOT NULL,

    pod_name VARCHAR(63) NOT NULL,

    pod_ip INET NOT NULL,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    status pod_status NOT NULL DEFAULT 'Pending',

    created_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, pod_name),

    UNIQUE (cluster_id, pod_ip),

    UNIQUE (pod_id, namespace_id),

    FOREIGN KEY (namespace_id, cluster_id)
        REFERENCES namespaces(namespace_id, cluster_id)
        ON DELETE CASCADE,

    CHECK (
        pod_name ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'
    ),

    CHECK (family(pod_ip) = 4),

    CHECK (jsonb_typeof(labels) = 'object')
);

CREATE INDEX idx_pods_namespace_status
ON pods(namespace_id, status);

CREATE INDEX idx_pods_labels
ON pods USING GIN(labels);

CREATE INDEX idx_pods_ip
ON pods(pod_ip);

-- ============================================================
-- POD CONTAINER PORTS
-- ============================================================

CREATE TABLE pod_ports (
    pod_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    port_name VARCHAR(63) NOT NULL,

    container_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    UNIQUE (pod_id, port_name, protocol),

    CHECK (container_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_pod_ports_lookup
ON pod_ports(pod_id, container_port, protocol);

-- ============================================================
-- SERVICES
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL,

    namespace_id BIGINT NOT NULL,

    service_name VARCHAR(63) NOT NULL,

    service_type service_type NOT NULL DEFAULT 'ClusterIP',

    cluster_ip INET NOT NULL,

    external_ip INET,

    selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, service_name),

    UNIQUE (cluster_id, cluster_ip),

    UNIQUE (service_id, namespace_id),

    FOREIGN KEY (namespace_id, cluster_id)
        REFERENCES namespaces(namespace_id, cluster_id)
        ON DELETE CASCADE,

    CHECK (
        service_name ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'
    ),

    CHECK (family(cluster_ip) = 4),

    CHECK (
        external_ip IS NULL OR family(external_ip) = 4
    ),

    CHECK (jsonb_typeof(selector) = 'object'),

    CHECK (
        service_type <> 'LoadBalancer'
        OR external_ip IS NOT NULL
    )
);

CREATE INDEX idx_services_selector
ON services USING GIN(selector);

CREATE INDEX idx_services_namespace
ON services(namespace_id);

-- ============================================================
-- SERVICE PORTS
-- ============================================================

CREATE TABLE service_ports (
    service_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id)
        ON DELETE CASCADE,

    port_name VARCHAR(63) NOT NULL,

    service_port INTEGER NOT NULL,

    target_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    node_port INTEGER,

    UNIQUE (service_id, port_name),

    UNIQUE (service_id, service_port, protocol),

    CHECK (service_port BETWEEN 1 AND 65535),

    CHECK (target_port BETWEEN 1 AND 65535),

    CHECK (
        node_port IS NULL
        OR node_port BETWEEN 30000 AND 32767
    )
);

CREATE INDEX idx_service_ports_lookup
ON service_ports(service_id, service_port, protocol);

-- ============================================================
-- NODE PORT VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_service_port_type()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    selected_type service_type;
BEGIN
    SELECT service_type
    INTO selected_type
    FROM services
    WHERE service_id = NEW.service_id;

    IF selected_type IS NULL THEN
        RAISE EXCEPTION 'Parent Service does not exist';
    END IF;

    IF selected_type = 'NodePort' AND NEW.node_port IS NULL THEN
        RAISE EXCEPTION
            'NodePort Service requires a node_port value';
    END IF;

    IF selected_type <> 'NodePort' AND NEW.node_port IS NOT NULL THEN
        RAISE EXCEPTION
            'node_port is only valid for NodePort Services';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_service_port_type
BEFORE INSERT OR UPDATE ON service_ports
FOR EACH ROW
EXECUTE FUNCTION validate_service_port_type();

CREATE UNIQUE INDEX idx_unique_node_port
ON service_ports(node_port)
WHERE node_port IS NOT NULL;

-- ============================================================
-- ENDPOINTS
-- ============================================================

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL,

    namespace_id BIGINT NOT NULL,

    pod_id BIGINT NOT NULL,

    service_port_id BIGINT NOT NULL
        REFERENCES service_ports(service_port_id)
        ON DELETE CASCADE,

    endpoint_ip INET NOT NULL,

    endpoint_port INTEGER NOT NULL,

    ready BOOLEAN NOT NULL DEFAULT FALSE,

    last_reconciled_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (service_port_id, pod_id),

    FOREIGN KEY (service_id, namespace_id)
        REFERENCES services(service_id, namespace_id)
        ON DELETE CASCADE,

    FOREIGN KEY (pod_id, namespace_id)
        REFERENCES pods(pod_id, namespace_id)
        ON DELETE CASCADE,

    CHECK (family(endpoint_ip) = 4),

    CHECK (endpoint_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_endpoints_service_ready
ON service_endpoints(service_id, ready);

CREATE INDEX idx_endpoints_pod
ON service_endpoints(pod_id);

-- ============================================================
-- DNS RECORDS
-- ============================================================

CREATE TABLE dns_records (
    dns_record_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id)
        ON DELETE CASCADE,

    hostname VARCHAR(253) NOT NULL,

    record_type VARCHAR(4) NOT NULL DEFAULT 'A',

    record_value INET NOT NULL,

    ttl_seconds INTEGER NOT NULL DEFAULT 30,

    UNIQUE (cluster_id, hostname),

    CHECK (record_type IN ('A')),

    CHECK (family(record_value) = 4),

    CHECK (ttl_seconds BETWEEN 1 AND 86400)
);

CREATE INDEX idx_dns_hostname
ON dns_records(hostname);

-- ============================================================
-- INGRESS CONTROLLERS
-- ============================================================

CREATE TABLE ingress_controllers (
    controller_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    controller_name VARCHAR(63) NOT NULL,

    controller_class VARCHAR(100) NOT NULL,

    external_ip INET,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE (cluster_id, controller_name)
);

-- ============================================================
-- INGRESS RESOURCES
-- ============================================================

CREATE TABLE ingresses (
    ingress_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id)
        ON DELETE CASCADE,

    controller_id BIGINT
        REFERENCES ingress_controllers(controller_id)
        ON DELETE SET NULL,

    ingress_name VARCHAR(63) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    tls_enabled BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE (namespace_id, ingress_name)
);

-- ============================================================
-- INGRESS ROUTES
-- ============================================================

CREATE TABLE ingress_routes (
    ingress_route_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    ingress_id BIGINT NOT NULL
        REFERENCES ingresses(ingress_id)
        ON DELETE CASCADE,

    service_id BIGINT NOT NULL,

    namespace_id BIGINT NOT NULL,

    host VARCHAR(253) NOT NULL,

    path VARCHAR(1024) NOT NULL DEFAULT '/',

    path_type ingress_path_type NOT NULL DEFAULT 'Prefix',

    service_port_id BIGINT NOT NULL
        REFERENCES service_ports(service_port_id),

    FOREIGN KEY (service_id, namespace_id)
        REFERENCES services(service_id, namespace_id),

    CHECK (host <> ''),

    CHECK (path LIKE '/%'),

    CHECK (length(path) <= 1024)
);

CREATE INDEX idx_ingress_host_path
ON ingress_routes(ingress_id, host, path);

-- ============================================================
-- NETWORK POLICIES
-- ============================================================

CREATE TABLE network_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id)
        ON DELETE CASCADE,

    policy_name VARCHAR(63) NOT NULL,

    pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, policy_name),

    CHECK (jsonb_typeof(pod_selector) = 'object')
);

CREATE INDEX idx_network_policies_selector
ON network_policies USING GIN(pod_selector);

-- ============================================================
-- NETWORK POLICY DIRECTIONS
-- ============================================================

CREATE TABLE policy_directions (
    policy_direction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_id BIGINT NOT NULL
        REFERENCES network_policies(policy_id)
        ON DELETE CASCADE,

    direction policy_direction NOT NULL,

    UNIQUE (policy_id, direction)
);

-- ============================================================
-- POLICY PEERS
-- ============================================================

CREATE TABLE policy_peers (
    peer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_direction_id BIGINT NOT NULL
        REFERENCES policy_directions(policy_direction_id)
        ON DELETE CASCADE,

    namespace_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    ip_block CIDR,

    CHECK (jsonb_typeof(namespace_selector) = 'object'),

    CHECK (jsonb_typeof(pod_selector) = 'object'),

    CHECK (
        ip_block IS NULL
        OR family(ip_block) = 4
    ),

    CHECK (
        ip_block IS NOT NULL
        OR (
            namespace_selector <> '{}'::jsonb
            OR pod_selector <> '{}'::jsonb
        )
    )
);

CREATE INDEX idx_policy_peers_namespace_selector
ON policy_peers USING GIN(namespace_selector);

CREATE INDEX idx_policy_peers_pod_selector
ON policy_peers USING GIN(pod_selector);

-- ============================================================
-- POLICY PORTS
-- ============================================================

CREATE TABLE policy_ports (
    policy_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_direction_id BIGINT NOT NULL
        REFERENCES policy_directions(policy_direction_id)
        ON DELETE CASCADE,

    port_number INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    CHECK (port_number BETWEEN 1 AND 65535),

    UNIQUE (policy_direction_id, port_number, protocol)
);

CREATE INDEX idx_policy_ports_direction
ON policy_ports(policy_direction_id, port_number);

-- ============================================================
-- TRAFFIC EVALUATION LOG
-- ============================================================

CREATE TABLE traffic_evaluations (
    evaluation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    source_pod_id BIGINT
        REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    destination_pod_id BIGINT
        REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    destination_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    decision traffic_decision NOT NULL,

    reason TEXT NOT NULL,

    evaluated_at TIMESTAMPTZ NOT NULL
        DEFAULT CURRENT_TIMESTAMP,

    CHECK (destination_port BETWEEN 1 AND 65535),

    CHECK (reason <> '')
);

CREATE INDEX idx_traffic_decisions
ON traffic_evaluations(cluster_id, decision, evaluated_at DESC);

-- ============================================================
-- SERVICE ENDPOINT RECONCILIATION
-- ============================================================

CREATE OR REPLACE FUNCTION reconcile_service_endpoints(
    p_service_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    selected_service services%ROWTYPE;
    selected_port service_ports%ROWTYPE;
    matched_pod pods%ROWTYPE;
    total_endpoints INTEGER := 0;
BEGIN
    SELECT *
    INTO selected_service
    FROM services
    WHERE service_id = p_service_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service % not found', p_service_id;
    END IF;

    -- Replace the previous endpoint snapshot atomically.
    DELETE FROM service_endpoints
    WHERE service_id = p_service_id;

    FOR selected_port IN
        SELECT *
        FROM service_ports
        WHERE service_id = p_service_id
    LOOP

        FOR matched_pod IN
            SELECT p.*
            FROM pods p
            WHERE p.namespace_id = selected_service.namespace_id
              AND p.status = 'Running'
              AND NOT EXISTS (
                  SELECT 1
                  FROM (
                      SELECT key, value
                      FROM jsonb_each_text(selected_service.selector)
                  ) required
                  WHERE p.labels ->> required.key
                        IS DISTINCT FROM required.value
              )
              AND EXISTS (
                  SELECT 1
                  FROM pod_ports pp
                  WHERE pp.pod_id = p.pod_id
                    AND pp.container_port = selected_port.target_port
                    AND pp.protocol = selected_port.protocol
              )
        LOOP

            INSERT INTO service_endpoints (
                service_id,
                namespace_id,
                pod_id,
                service_port_id,
                endpoint_ip,
                endpoint_port,
                ready
            )
            VALUES (
                p_service_id,
                selected_service.namespace_id,
                matched_pod.pod_id,
                selected_port.service_port_id,
                matched_pod.pod_ip,
                selected_port.target_port,
                TRUE
            );

            total_endpoints := total_endpoints + 1;
        END LOOP;
    END LOOP;

    RETURN total_endpoints;
END;
$$;

-- ============================================================
-- DNS REGISTRATION
-- ============================================================

CREATE OR REPLACE FUNCTION register_service_dns(
    p_service_id BIGINT
)
RETURNS VARCHAR
LANGUAGE plpgsql
AS $$
DECLARE
    selected_service services%ROWTYPE;
    selected_cluster clusters%ROWTYPE;
    hostname_value VARCHAR(253);
BEGIN
    SELECT s.*
    INTO selected_service
    FROM services s
    WHERE s.service_id = p_service_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service not found';
    END IF;

    SELECT c.*
    INTO selected_cluster
    FROM clusters c
    WHERE c.cluster_id = selected_service.cluster_id;

    SELECT
        selected_service.service_name || '.' ||
        n.namespace_name || '.svc.' ||
        selected_cluster.dns_domain
    INTO hostname_value
    FROM namespaces n
    WHERE n.namespace_id = selected_service.namespace_id;

    INSERT INTO dns_records (
        cluster_id,
        service_id,
        hostname,
        record_type,
        record_value
    )
    VALUES (
        selected_service.cluster_id,
        selected_service.service_id,
        hostname_value,
        'A',
        selected_service.cluster_ip
    )
    ON CONFLICT (cluster_id, hostname)
    DO UPDATE SET
        record_value = EXCLUDED.record_value,
        service_id = EXCLUDED.service_id;

    RETURN hostname_value;
END;
$$;

-- ============================================================
-- DNS RESOLUTION
-- ============================================================

CREATE OR REPLACE FUNCTION resolve_service_dns(
    p_cluster_id BIGINT,
    p_hostname VARCHAR
)
RETURNS INET
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    result_ip INET;
BEGIN
    SELECT record_value
    INTO result_ip
    FROM dns_records
    WHERE cluster_id = p_cluster_id
      AND hostname = p_hostname;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DNS name not found: %', p_hostname;
    END IF;

    RETURN result_ip;
END;
$$;

-- ============================================================
-- NETWORK POLICY EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_network_traffic(
    p_source_pod_id BIGINT,
    p_destination_pod_id BIGINT,
    p_destination_port INTEGER,
    p_protocol network_protocol DEFAULT 'TCP'
)
RETURNS TABLE (
    decision traffic_decision,
    reason TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    source_pod pods%ROWTYPE;
    destination_pod pods%ROWTYPE;

    ingress_selected BOOLEAN;
    egress_selected BOOLEAN;

    ingress_allowed BOOLEAN := FALSE;
    egress_allowed BOOLEAN := FALSE;

    policy_record RECORD;
    direction_record RECORD;

    peer_allowed BOOLEAN;
    port_allowed BOOLEAN;
BEGIN

    IF p_destination_port NOT BETWEEN 1 AND 65535 THEN
        RAISE EXCEPTION 'Invalid destination port';
    END IF;

    SELECT *
    INTO source_pod
    FROM pods
    WHERE pod_id = p_source_pod_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Source Pod does not exist';
    END IF;

    SELECT *
    INTO destination_pod
    FROM pods
    WHERE pod_id = p_destination_pod_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Destination Pod does not exist';
    END IF;

    IF destination_pod.status <> 'Running' THEN
        RETURN QUERY SELECT
            'DENY'::traffic_decision,
            'Destination Pod is not Running'::TEXT;
        RETURN;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pod_ports pp
        WHERE pp.pod_id = destination_pod.pod_id
          AND pp.container_port = p_destination_port
          AND pp.protocol = p_protocol
    ) THEN
        RETURN QUERY SELECT
            'DENY'::traffic_decision,
            'Destination port is not exposed'::TEXT;
        RETURN;
    END IF;

    -- Determine whether the destination is ingress-isolated.
    SELECT EXISTS (
        SELECT 1
        FROM network_policies np
        JOIN policy_directions pd
            ON pd.policy_id = np.policy_id
        WHERE np.namespace_id = destination_pod.namespace_id
          AND pd.direction = 'Ingress'
          AND NOT EXISTS (
              SELECT 1
              FROM jsonb_each_text(np.pod_selector) required
              WHERE destination_pod.labels ->> required.key
                    IS DISTINCT FROM required.value
          )
    )
    INTO ingress_selected;

    -- Determine whether the source is egress-isolated.
    SELECT EXISTS (
        SELECT 1
        FROM network_policies np
        JOIN policy_directions pd
            ON pd.policy_id = np.policy_id
        WHERE np.namespace_id = source_pod.namespace_id
          AND pd.direction = 'Egress'
          AND NOT EXISTS (
              SELECT 1
              FROM jsonb_each_text(np.pod_selector) required
              WHERE source_pod.labels ->> required.key
                    IS DISTINCT FROM required.value
          )
    )
    INTO egress_selected;

    -- No selecting ingress policy means ingress is unrestricted.
    IF NOT ingress_selected THEN
        ingress_allowed := TRUE;
    ELSE

        FOR policy_record IN
            SELECT np.policy_id
            FROM network_policies np
            JOIN policy_directions pd
                ON pd.policy_id = np.policy_id
            WHERE np.namespace_id = destination_pod.namespace_id
              AND pd.direction = 'Ingress'
              AND NOT EXISTS (
                  SELECT 1
                  FROM jsonb_each_text(np.pod_selector) required
                  WHERE destination_pod.labels ->> required.key
                        IS DISTINCT FROM required.value
              )
        LOOP

            SELECT pd.policy_direction_id
            INTO direction_record
            FROM policy_directions pd
            WHERE pd.policy_id = policy_record.policy_id
              AND pd.direction = 'Ingress';

            SELECT EXISTS (
                SELECT 1
                FROM policy_peers peer
                WHERE peer.policy_direction_id =
                      direction_record.policy_direction_id

                  AND (
                      peer.ip_block IS NULL
                      OR source_pod.pod_ip <<= peer.ip_block
                  )

                  AND NOT EXISTS (
                      SELECT 1
                      FROM jsonb_each_text(
                          peer.namespace_selector
                      ) required
                      WHERE (
                          SELECT n.labels ->> required.key
                          FROM namespaces n
                          WHERE n.namespace_id =
                                source_pod.namespace_id
                      ) IS DISTINCT FROM required.value
                  )

                  AND NOT EXISTS (
                      SELECT 1
                      FROM jsonb_each_text(
                          peer.pod_selector
                      ) required
                      WHERE source_pod.labels ->> required.key
                            IS DISTINCT FROM required.value
                  )
            )
            INTO peer_allowed;

            SELECT
                NOT EXISTS (
                    SELECT 1
                    FROM policy_ports pp
                    WHERE pp.policy_direction_id =
                          direction_record.policy_direction_id
                )
                OR EXISTS (
                    SELECT 1
                    FROM policy_ports pp
                    WHERE pp.policy_direction_id =
                          direction_record.policy_direction_id
                      AND pp.port_number = p_destination_port
                      AND pp.protocol = p_protocol
                )
            INTO port_allowed;

            IF peer_allowed AND port_allowed THEN
                ingress_allowed := TRUE;
                EXIT;
            END IF;
        END LOOP;
    END IF;

    -- Egress policy evaluation.
    IF NOT egress_selected THEN
        egress_allowed := TRUE;
    ELSE

        FOR policy_record IN
            SELECT np.policy_id
            FROM network_policies np
            JOIN policy_directions pd
                ON pd.policy_id = np.policy_id
            WHERE np.namespace_id = source_pod.namespace_id
              AND pd.direction = 'Egress'
              AND NOT EXISTS (
                  SELECT 1
                  FROM jsonb_each_text(np.pod_selector) required
                  WHERE source_pod.labels ->> required.key
                        IS DISTINCT FROM required.value
              )
        LOOP

            SELECT pd.policy_direction_id
            INTO direction_record
            FROM policy_directions pd
            WHERE pd.policy_id = policy_record.policy_id
              AND pd.direction = 'Egress';

            SELECT EXISTS (
                SELECT 1
                FROM policy_peers peer
                WHERE peer.policy_direction_id =
                      direction_record.policy_direction_id

                  AND (
                      peer.ip_block IS NULL
                      OR destination_pod.pod_ip <<= peer.ip_block
                  )

                  AND NOT EXISTS (
                      SELECT 1
                      FROM jsonb_each_text(
                          peer.namespace_selector
                      ) required
                      WHERE (
                          SELECT n.labels ->> required.key
                          FROM namespaces n
                          WHERE n.namespace_id =
                                destination_pod.namespace_id
                      ) IS DISTINCT FROM required.value
                  )

                  AND NOT EXISTS (
                      SELECT 1
                      FROM jsonb_each_text(
                          peer.pod_selector
                      ) required
                      WHERE destination_pod.labels ->> required.key
                            IS DISTINCT FROM required.value
                  )
            )
            INTO peer_allowed;

            SELECT
                NOT EXISTS (
                    SELECT 1
                    FROM policy_ports pp
                    WHERE pp.policy_direction_id =
                          direction_record.policy_direction_id
                )
                OR EXISTS (
                    SELECT 1
                    FROM policy_ports pp
                    WHERE pp.policy_direction_id =
                          direction_record.policy_direction_id
                      AND pp.port_number = p_destination_port
                      AND pp.protocol = p_protocol
                )
            INTO port_allowed;

            IF peer_allowed AND port_allowed THEN
                egress_allowed := TRUE;
                EXIT;
            END IF;
        END LOOP;
    END IF;

    IF ingress_allowed AND egress_allowed THEN
        RETURN QUERY SELECT
            'ALLOW'::traffic_decision,
            'Ingress and egress rules permit traffic'::TEXT;
    ELSE
        RETURN QUERY SELECT
            'DENY'::traffic_decision,
            'NetworkPolicy denied traffic'::TEXT;
    END IF;

END;
$$;

-- ============================================================
-- TRAFFIC AUDIT FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION audit_network_traffic(
    p_cluster_id BIGINT,
    p_source_pod_id BIGINT,
    p_destination_pod_id BIGINT,
    p_port INTEGER
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    evaluation traffic_evaluations%ROWTYPE;
    result_decision traffic_decision;
    result_reason TEXT;
BEGIN

    SELECT decision, reason
    INTO result_decision, result_reason
    FROM evaluate_network_traffic(
        p_source_pod_id,
        p_destination_pod_id,
        p_port,
        'TCP'
    );

    INSERT INTO traffic_evaluations (
        cluster_id,
        source_pod_id,
        destination_pod_id,
        destination_port,
        protocol,
        decision,
        reason
    )
    VALUES (
        p_cluster_id,
        p_source_pod_id,
        p_destination_pod_id,
        p_port,
        'TCP',
        result_decision,
        result_reason
    )
    RETURNING *
    INTO evaluation;

    RETURN evaluation.evaluation_id;
END;
$$;

-- ============================================================
-- SERVICE HEALTH VIEW
-- ============================================================

CREATE OR REPLACE VIEW service_health AS
SELECT
    s.service_id,
    n.namespace_name,
    s.service_name,
    s.service_type,
    s.cluster_ip,

    COUNT(e.endpoint_id) AS endpoint_count,

    COUNT(e.endpoint_id) FILTER (
        WHERE e.ready
    ) AS ready_endpoint_count,

    CASE
        WHEN COUNT(e.endpoint_id) FILTER (
            WHERE e.ready
        ) = 0 THEN 'NO_READY_ENDPOINTS'

        ELSE 'AVAILABLE'
    END AS health_status

FROM services s

JOIN namespaces n
    ON n.namespace_id = s.namespace_id

LEFT JOIN service_endpoints e
    ON e.service_id = s.service_id

GROUP BY
    s.service_id,
    n.namespace_name,
    s.service_name,
    s.service_type,
    s.cluster_ip;

-- ============================================================
-- TRAFFIC REPORT VIEW
-- ============================================================

CREATE OR REPLACE VIEW traffic_report AS
SELECT
    te.evaluation_id,
    te.decision,
    te.protocol,
    te.destination_port,
    te.reason,
    te.evaluated_at,

    source_pod.pod_name AS source_pod,

    source_ns.namespace_name AS source_namespace,

    destination_pod.pod_name AS destination_pod,

    destination_ns.namespace_name AS destination_namespace

FROM traffic_evaluations te

LEFT JOIN pods source_pod
    ON source_pod.pod_id = te.source_pod_id

LEFT JOIN namespaces source_ns
    ON source_ns.namespace_id = source_pod.namespace_id

LEFT JOIN pods destination_pod
    ON destination_pod.pod_id = te.destination_pod_id

LEFT JOIN namespaces destination_ns
    ON destination_ns.namespace_id = destination_pod.namespace_id;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    dns_domain
)
VALUES (
    'production-cluster',
    'cluster.local'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    labels
)
SELECT
    cluster_id,
    data.namespace_name,
    data.labels
FROM clusters
CROSS JOIN (
    VALUES
        (
            'frontend',
            '{"environment":"production"}'::jsonb
        ),
        (
            'backend',
            '{"environment":"production"}'::jsonb
        ),
        (
            'database',
            '{"environment":"production"}'::jsonb
        ),
        (
            'monitoring',
            '{"environment":"operations"}'::jsonb
        )
) AS data(namespace_name, labels)
WHERE cluster_name = 'production-cluster';

-- Pods.
INSERT INTO pods (
    cluster_id,
    namespace_id,
    pod_name,
    pod_ip,
    labels,
    status
)
SELECT
    n.cluster_id,
    n.namespace_id,
    data.pod_name,
    data.pod_ip::inet,
    data.labels,
    data.status::pod_status
FROM namespaces n
JOIN (
    VALUES
        (
            'frontend',
            'web-1',
            '10.244.1.10',
            '{"app":"web"}'::jsonb,
            'Running'
        ),
        (
            'backend',
            'api-1',
            '10.244.2.10',
            '{"app":"api"}'::jsonb,
            'Running'
        ),
        (
            'backend',
            'api-2',
            '10.244.2.11',
            '{"app":"api"}'::jsonb,
            'Running'
        ),
        (
            'database',
            'postgres-1',
            '10.244.3.10',
            '{"app":"postgres"}'::jsonb,
            'Running'
        ),
        (
            'frontend',
            'web-2',
            '10.244.1.11',
            '{"app":"web"}'::jsonb,
            'NotReady'
        ),
        (
            'monitoring',
            'prometheus-1',
            '10.244.4.10',
            '{"app":"prometheus"}'::jsonb,
            'Running'
        )
) AS data(
    namespace_name,
    pod_name,
    pod_ip,
    labels,
    status
)
    ON n.namespace_name = data.namespace_name;

-- Container ports.
INSERT INTO pod_ports (
    pod_id,
    port_name,
    container_port,
    protocol
)
SELECT
    p.pod_id,
    data.port_name,
    data.container_port,
    data.protocol::network_protocol
FROM pods p
JOIN (
    VALUES
        ('web-1', 'frontend', 'http', 8080, 'TCP'),
        ('web-2', 'frontend', 'http', 8080, 'TCP'),
        ('api-1', 'backend', 'http', 8080, 'TCP'),
        ('api-2', 'backend', 'http', 8080, 'TCP'),
        ('postgres-1', 'database', 'postgres', 5432, 'TCP'),
        ('prometheus-1', 'monitoring', 'metrics', 9090, 'TCP')
) AS data(
    pod_name,
    namespace_name,
    port_name,
    container_port,
    protocol
)
    ON p.pod_name = data.pod_name
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
   AND n.namespace_name = data.namespace_name;

-- ============================================================
-- SERVICE INSERTION
-- ============================================================

INSERT INTO services (
    cluster_id,
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    selector
)
SELECT
    n.cluster_id,
    n.namespace_id,
    data.service_name,
    data.service_type::service_type,
    data.cluster_ip::inet,
    data.selector
FROM namespaces n
JOIN (
    VALUES
        (
            'frontend',
            'web-service',
            'ClusterIP',
            '10.96.0.10',
            '{"app":"web"}'::jsonb
        ),
        (
            'backend',
            'api-service',
            'ClusterIP',
            '10.96.0.20',
            '{"app":"api"}'::jsonb
        ),
        (
            'database',
            'database-service',
            'ClusterIP',
            '10.96.0.30',
            '{"app":"postgres"}'::jsonb
        )
) AS data(
    namespace_name,
    service_name,
    service_type,
    cluster_ip,
    selector
)
    ON n.namespace_name = data.namespace_name;

INSERT INTO service_ports (
    service_id,
    port_name,
    service_port,
    target_port,
    protocol
)
SELECT
    s.service_id,
    data.port_name,
    data.service_port,
    data.target_port,
    data.protocol::network_protocol
FROM services s
JOIN (
    VALUES
        ('web-service', 'frontend', 'http', 80, 8080, 'TCP'),
        ('api-service', 'backend', 'http', 80, 8080, 'TCP'),
        ('database-service', 'database', 'postgres', 5432, 5432, 'TCP')
) AS data(
    service_name,
    namespace_name,
    port_name,
    service_port,
    target_port,
    protocol
)
    ON s.service_name = data.service_name
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
   AND n.namespace_name = data.namespace_name;

-- ============================================================
-- ENDPOINT RECONCILIATION
-- ============================================================

SELECT reconcile_service_endpoints(service_id)
FROM services;

-- ============================================================
-- DNS REGISTRATION
-- ============================================================

SELECT register_service_dns(service_id)
FROM services;

-- ============================================================
-- INGRESS CONTROLLER AND ROUTING
-- ============================================================

INSERT INTO ingress_controllers (
    cluster_id,
    controller_name,
    controller_class,
    external_ip
)
SELECT
    cluster_id,
    'nginx-controller',
    'nginx',
    '203.0.113.10'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO ingresses (
    namespace_id,
    controller_id,
    ingress_name,
    enabled,
    tls_enabled
)
SELECT
    n.namespace_id,
    c.controller_id,
    'application-ingress',
    TRUE,
    TRUE
FROM namespaces n
CROSS JOIN ingress_controllers c
WHERE n.namespace_name = 'frontend';

INSERT INTO ingress_routes (
    ingress_id,
    service_id,
    namespace_id,
    host,
    path,
    path_type,
    service_port_id
)
SELECT
    i.ingress_id,
    s.service_id,
    s.namespace_id,
    'app.example.com',
    '/',
    'Prefix',
    sp.service_port_id
FROM ingresses i
JOIN namespaces n
    ON n.namespace_id = i.namespace_id
JOIN services s
    ON s.namespace_id = n.namespace_id
   AND s.service_name = 'web-service'
JOIN service_ports sp
    ON sp.service_id = s.service_id
   AND sp.service_port = 80
WHERE i.ingress_name = 'application-ingress';

-- ============================================================
-- NETWORK POLICY CONFIGURATION
-- ============================================================

INSERT INTO network_policies (
    namespace_id,
    policy_name,
    pod_selector
)
SELECT
    namespace_id,
    'database-ingress',
    '{"app":"postgres"}'::jsonb
FROM namespaces
WHERE namespace_name = 'database';

-- Ingress direction.
INSERT INTO policy_directions (
    policy_id,
    direction
)
SELECT
    policy_id,
    'Ingress'
FROM network_policies
WHERE policy_name = 'database-ingress';

-- API namespace and Pod selectors.
INSERT INTO policy_peers (
    policy_direction_id,
    namespace_selector,
    pod_selector
)
SELECT
    pd.policy_direction_id,
    '{"environment":"production"}'::jsonb,
    '{"app":"api"}'::jsonb
FROM policy_directions pd
JOIN network_policies np
    ON np.policy_id = pd.policy_id
WHERE np.policy_name = 'database-ingress'
  AND pd.direction = 'Ingress';

-- PostgreSQL destination port.
INSERT INTO policy_ports (
    policy_direction_id,
    port_number,
    protocol
)
SELECT
    pd.policy_direction_id,
    5432,
    'TCP'
FROM policy_directions pd
JOIN network_policies np
    ON np.policy_id = pd.policy_id
WHERE np.policy_name = 'database-ingress'
  AND pd.direction = 'Ingress';

-- ============================================================
-- RETRIEVAL QUERIES
-- ============================================================

-- 1. Service inventory.
SELECT
    n.namespace_name,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    sp.service_port,
    sp.target_port,
    sp.protocol
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
JOIN service_ports sp
    ON sp.service_id = s.service_id
ORDER BY n.namespace_name, s.service_name;

-- 2. Ready Pod inventory.
SELECT
    n.namespace_name,
    p.pod_name,
    p.pod_ip,
    p.status,
    p.labels
FROM pods p
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
WHERE p.status = 'Running'
ORDER BY n.namespace_name, p.pod_name;

-- 3. Service endpoint inventory.
SELECT
    n.namespace_name,
    s.service_name,
    e.endpoint_ip,
    e.endpoint_port,
    e.ready
FROM service_endpoints e
JOIN services s
    ON s.service_id = e.service_id
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
ORDER BY s.service_name, e.endpoint_ip;

-- 4. DNS records.
SELECT
    hostname,
    record_type,
    record_value,
    ttl_seconds
FROM dns_records
ORDER BY hostname;

-- 5. Resolve an application Service.
SELECT resolve_service_dns(
    (
        SELECT cluster_id
        FROM clusters
        WHERE cluster_name = 'production-cluster'
    ),
    'api-service.backend.svc.cluster.local'
);

-- ============================================================
-- INGRESS ROUTE EVALUATION
-- ============================================================

WITH request AS (
    SELECT
        'app.example.com'::varchar AS requested_host,
        '/orders/123'::varchar AS requested_path,
        (
            SELECT namespace_id
            FROM namespaces
            WHERE namespace_name = 'frontend'
        ) AS requested_namespace
)
SELECT
    r.requested_host,
    r.requested_path,
    ir.path,
    ir.path_type,
    s.service_name,
    sp.service_port
FROM request r
JOIN ingresses i
    ON i.namespace_id = r.requested_namespace
   AND i.enabled = TRUE
JOIN ingress_routes ir
    ON ir.ingress_id = i.ingress_id
   AND ir.host = r.requested_host
JOIN services s
    ON s.service_id = ir.service_id
JOIN service_ports sp
    ON sp.service_port_id = ir.service_port_id
WHERE
    (
        ir.path_type = 'Exact'
        AND r.requested_path = ir.path
    )
    OR
    (
        ir.path_type = 'Prefix'
        AND (
            ir.path = '/'
            OR r.requested_path = ir.path
            OR r.requested_path LIKE
                rtrim(ir.path, '/') || '/%'
        )
    )
ORDER BY length(ir.path) DESC
LIMIT 1;

-- ============================================================
-- NETWORK TRAFFIC EVALUATION
-- ============================================================

-- API -> PostgreSQL should be allowed.
SELECT *
FROM evaluate_network_traffic(
    (SELECT pod_id FROM pods WHERE pod_name = 'api-1'),
    (SELECT pod_id FROM pods WHERE pod_name = 'postgres-1'),
    5432,
    'TCP'
);

-- Web -> PostgreSQL should be denied.
SELECT *
FROM evaluate_network_traffic(
    (SELECT pod_id FROM pods WHERE pod_name = 'web-1'),
    (SELECT pod_id FROM pods WHERE pod_name = 'postgres-1'),
    5432,
    'TCP'
);

-- ============================================================
-- TRAFFIC AUDITING
-- ============================================================

SELECT audit_network_traffic(
    (SELECT cluster_id FROM clusters
     WHERE cluster_name = 'production-cluster'),

    (SELECT pod_id FROM pods WHERE pod_name = 'api-1'),

    (SELECT pod_id FROM pods WHERE pod_name = 'postgres-1'),

    5432
);

SELECT audit_network_traffic(
    (SELECT cluster_id FROM clusters
     WHERE cluster_name = 'production-cluster'),

    (SELECT pod_id FROM pods WHERE pod_name = 'web-1'),

    (SELECT pod_id FROM pods WHERE pod_name = 'postgres-1'),

    5432
);

-- ============================================================
-- AGGREGATION AND HEALTH REPORTING
-- ============================================================

SELECT *
FROM service_health
ORDER BY namespace_name, service_name;

SELECT
    namespace_name,
    COUNT(*) AS total_services,
    SUM(ready_endpoint_count) AS ready_endpoints,
    COUNT(*) FILTER (
        WHERE health_status = 'AVAILABLE'
    ) AS available_services,
    COUNT(*) FILTER (
        WHERE health_status = 'NO_READY_ENDPOINTS'
    ) AS unavailable_services
FROM service_health
GROUP BY namespace_name
ORDER BY namespace_name;

-- ============================================================
-- TRAFFIC REPORTING
-- ============================================================

SELECT *
FROM traffic_report
ORDER BY evaluated_at DESC;

SELECT
    decision,
    COUNT(*) AS total_requests
FROM traffic_evaluations
GROUP BY decision
ORDER BY decision;

-- ============================================================
-- NETWORK POLICY INVENTORY
-- ============================================================

SELECT
    n.namespace_name,
    np.policy_name,
    np.pod_selector,
    pd.direction,
    COUNT(DISTINCT peer.peer_id) AS peer_count,
    COUNT(DISTINCT pp.policy_port_id) AS port_rule_count
FROM network_policies np
JOIN namespaces n
    ON n.namespace_id = np.namespace_id
JOIN policy_directions pd
    ON pd.policy_id = np.policy_id
LEFT JOIN policy_peers peer
    ON peer.policy_direction_id = pd.policy_direction_id
LEFT JOIN policy_ports pp
    ON pp.policy_direction_id = pd.policy_direction_id
GROUP BY
    n.namespace_name,
    np.policy_name,
    np.pod_selector,
    pd.direction
ORDER BY n.namespace_name, np.policy_name;

-- ============================================================
-- WORKFLOW: POD READINESS CHANGE AND RECONCILIATION
-- ============================================================

BEGIN;

UPDATE pods
SET status = 'NotReady'
WHERE pod_name = 'api-2';

SELECT reconcile_service_endpoints(
    (SELECT service_id
     FROM services
     WHERE service_name = 'api-service')
);

SELECT *
FROM service_health
WHERE service_name = 'api-service';

COMMIT;

-- Restore the Pod.
BEGIN;

UPDATE pods
SET status = 'Running'
WHERE pod_name = 'api-2';

SELECT reconcile_service_endpoints(
    (SELECT service_id
     FROM services
     WHERE service_name = 'api-service')
);

COMMIT;

-- ============================================================
-- FAILURE CASE QUERIES
-- ============================================================

-- Services without ready endpoints.
SELECT *
FROM service_health
WHERE ready_endpoint_count = 0;

-- Pods not ready.
SELECT
    namespace_name,
    pod_name,
    pod_ip,
    status
FROM pods p
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
WHERE status <> 'Running';

-- Ingress routes without an enabled controller.
SELECT
    i.ingress_name,
    n.namespace_name,
    ir.host,
    ir.path
FROM ingresses i
JOIN namespaces n
    ON n.namespace_id = i.namespace_id
JOIN ingress_routes ir
    ON ir.ingress_id = i.ingress_id
LEFT JOIN ingress_controllers ic
    ON ic.controller_id = i.controller_id
WHERE
    i.enabled = TRUE
    AND (
        ic.controller_id IS NULL
        OR ic.enabled = FALSE
    );

-- Failed traffic decisions.
SELECT *
FROM traffic_report
WHERE decision = 'DENY'
ORDER BY evaluated_at DESC;

-- ============================================================
-- DATABASE INTEGRITY CHECKS
-- ============================================================

-- Services with no selector-matching Pods.
SELECT
    s.service_name,
    n.namespace_name
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
WHERE NOT EXISTS (
    SELECT 1
    FROM pods p
    WHERE p.namespace_id = s.namespace_id
      AND NOT EXISTS (
          SELECT 1
          FROM jsonb_each_text(s.selector) required
          WHERE p.labels ->> required.key
                IS DISTINCT FROM required.value
      )
);

-- Service ports without a matching container port.
SELECT
    s.service_name,
    sp.port_name,
    sp.target_port
FROM services s
JOIN service_ports sp
    ON sp.service_id = s.service_id
WHERE NOT EXISTS (
    SELECT 1
    FROM pods p
    JOIN pod_ports pp
        ON pp.pod_id = p.pod_id
    WHERE p.namespace_id = s.namespace_id
      AND pp.container_port = sp.target_port
      AND pp.protocol = sp.protocol
      AND NOT EXISTS (
          SELECT 1
          FROM jsonb_each_text(s.selector) required
          WHERE p.labels ->> required.key
                IS DISTINCT FROM required.value
      )
);

-- ============================================================
-- FINAL DATABASE REPORT
-- ============================================================

SELECT
    (SELECT COUNT(*) FROM namespaces) AS namespaces,
    (SELECT COUNT(*) FROM pods) AS pods,
    (SELECT COUNT(*) FROM services) AS services,
    (SELECT COUNT(*) FROM service_endpoints) AS endpoints,
    (SELECT COUNT(*) FROM ingresses) AS ingresses,
    (SELECT COUNT(*) FROM network_policies) AS network_policies,
    (SELECT COUNT(*) FROM traffic_evaluations) AS traffic_evaluations;

COMMIT;

-- ============================================================
-- OPERATIONAL NOTES
-- ============================================================

/*
1. Endpoint reconciliation replaces a Service's endpoint snapshot
   inside the current transaction.

2. Service selectors use JSONB key-value matching.

3. NetworkPolicy rules are additive. A selected direction is
   isolated unless at least one policy rule permits traffic.

4. An empty peer or port list represents unrestricted matching
   for that particular rule dimension only when the other
   dimension matches. A policy with no peer rules denies traffic
   in its selected direction.

5. Both source egress and destination ingress must permit traffic.

6. NetworkPolicy evaluation uses Pod IPs and selectors as a
   simplified model. It does not implement every Kubernetes
   CNI-specific behavior, named ports, host-network exceptions,
   service translation, or IPBlock except-list semantics.

7. DNS records are explicit relational records. Actual CoreDNS
   automatically derives Service records from cluster state.

8. Ingress routes represent host/path routing configuration.
   Actual TLS termination, controller health, and external
   load-balancer provisioning are outside this simulation.

9. Production implementations should use database roles,
   least-privilege grants, audit retention, and controlled
   schema migrations.
*/
