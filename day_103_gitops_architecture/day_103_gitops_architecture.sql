/*
 * GitOps Architecture Validator
 * PostgreSQL implementation.
 *
 * Supports:
 *   1. App-of-Apps repositories
 *   2. Environment and cluster mappings
 *   3. Application repositories
 *   4. Application deployment paths
 *   5. Argo CD synchronization waves
 *
 * Execute using:
 *   psql -U postgres -d gitops_db -f gitops_architecture.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS gitops;

SET search_path TO gitops, public;

CREATE TABLE IF NOT EXISTS repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    repository_url TEXT NOT NULL,

    branch VARCHAR(128) NOT NULL,

    repository_type VARCHAR(20) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_repository_name
        CHECK (name ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$'),

    CONSTRAINT valid_repository_url
        CHECK (
            repository_url ~ '^https://[^[:space:]]+$'
            OR repository_url ~ '^ssh://[^[:space:]]+$'
            OR repository_url ~ '^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+:.+$'
        ),

    CONSTRAINT valid_repository_branch
        CHECK (branch ~ '^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$'),

    CONSTRAINT valid_repository_type
        CHECK (repository_type IN ('app-of-apps', 'application'))
);

CREATE TABLE IF NOT EXISTS environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    cluster_name VARCHAR(63) NOT NULL,

    root_repository_id BIGINT NOT NULL,

    root_path TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_environment_name
        CHECK (name ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$'),

    CONSTRAINT valid_cluster_name
        CHECK (cluster_name ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$'),

    CONSTRAINT valid_environment_path
        CHECK (
            root_path ~ '^[a-zA-Z0-9._-]+(/[a-zA-Z0-9._-]+)*$'
            AND root_path !~ '(^|/)\.\.?(/|$)'
        ),

    CONSTRAINT fk_environment_root_repository
        FOREIGN KEY (root_repository_id)
        REFERENCES repositories(repository_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL,

    environment_id BIGINT NOT NULL,

    repository_id BIGINT NOT NULL,

    deployment_path TEXT NOT NULL,

    sync_wave SMALLINT NOT NULL DEFAULT 0,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT unique_application_environment
        UNIQUE (name, environment_id),

    CONSTRAINT valid_application_name
        CHECK (name ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$'),

    CONSTRAINT valid_deployment_path
        CHECK (
            deployment_path ~ '^[a-zA-Z0-9._-]+(/[a-zA-Z0-9._-]+)*$'
            AND deployment_path !~ '(^|/)\.\.?(/|$)'
        ),

    CONSTRAINT valid_sync_wave
        CHECK (sync_wave BETWEEN -100 AND 100),

    CONSTRAINT fk_application_environment
        FOREIGN KEY (environment_id)
        REFERENCES environments(environment_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT,

    CONSTRAINT fk_application_repository
        FOREIGN KEY (repository_id)
        REFERENCES repositories(repository_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_applications_environment_wave
    ON applications(environment_id, sync_wave, name);

CREATE INDEX IF NOT EXISTS idx_applications_repository
    ON applications(repository_id);

CREATE INDEX IF NOT EXISTS idx_environments_root_repository
    ON environments(root_repository_id);


-- Validate repository types used by environments and applications.

CREATE OR REPLACE FUNCTION validate_gitops_architecture()
RETURNS TABLE (
    severity TEXT,
    validation_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    invalid_count BIGINT;
BEGIN
    -- Every environment must reference an App-of-Apps repository.

    SELECT COUNT(*)
    INTO invalid_count
    FROM environments e
    JOIN repositories r
      ON r.repository_id = e.root_repository_id
    WHERE r.repository_type <> 'app-of-apps';

    IF invalid_count > 0 THEN
        RETURN QUERY
        SELECT
            'ERROR'::TEXT,
            format(
                '%s environment(s) use a repository that is not app-of-apps.',
                invalid_count
            );
    END IF;

    -- Every application must use an application repository.

    SELECT COUNT(*)
    INTO invalid_count
    FROM applications a
    JOIN repositories r
      ON r.repository_id = a.repository_id
    WHERE r.repository_type <> 'application';

    IF invalid_count > 0 THEN
        RETURN QUERY
        SELECT
            'ERROR'::TEXT,
            format(
                '%s application(s) use an invalid repository type.',
                invalid_count
            );
    END IF;

    -- Check environments without enabled applications.

    SELECT COUNT(*)
    INTO invalid_count
    FROM environments e
    WHERE NOT EXISTS (
        SELECT 1
        FROM applications a
        WHERE a.environment_id = e.environment_id
          AND a.enabled = TRUE
    );

    IF invalid_count > 0 THEN
        RETURN QUERY
        SELECT
            'WARNING'::TEXT,
            format(
                '%s environment(s) have no enabled applications.',
                invalid_count
            );
    END IF;

    -- Check for empty architecture.

    IF NOT EXISTS (SELECT 1 FROM environments) THEN
        RETURN QUERY
        SELECT
            'ERROR'::TEXT,
            'At least one environment is required.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM repositories) THEN
        RETURN QUERY
        SELECT
            'ERROR'::TEXT,
            'At least one repository is required.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM applications) THEN
        RETURN QUERY
        SELECT
            'WARNING'::TEXT,
            'No applications are configured.';
    END IF;

    -- Return successful validation when no errors or warnings exist.

    IF NOT EXISTS (
        SELECT 1 FROM environments e
        JOIN repositories r
          ON r.repository_id = e.root_repository_id
        WHERE r.repository_type <> 'app-of-apps'
    )
    AND NOT EXISTS (
        SELECT 1 FROM applications a
        JOIN repositories r
          ON r.repository_id = a.repository_id
        WHERE r.repository_type <> 'application'
    )
    AND EXISTS (SELECT 1 FROM environments)
    AND EXISTS (SELECT 1 FROM repositories)
    THEN
        RETURN QUERY
        SELECT
            'SUCCESS'::TEXT,
            'GitOps architecture structural validation completed.';
    END IF;

    RETURN;
END;
$$;


-- Sample repository configuration.

INSERT INTO repositories (
    name,
    repository_url,
    branch,
    repository_type
)
VALUES
(
    'platform-config',
    'https://github.com/example/platform-config.git',
    'main',
    'app-of-apps'
),
(
    'payments-service',
    'https://github.com/example/payments.git',
    'main',
    'application'
),
(
    'identity-service',
    'https://github.com/example/identity.git',
    'main',
    'application'
),
(
    'monitoring-service',
    'https://github.com/example/monitoring.git',
    'main',
    'application'
)
ON CONFLICT (name) DO NOTHING;


-- Sample environment configuration.

INSERT INTO environments (
    name,
    cluster_name,
    root_repository_id,
    root_path
)
SELECT
    env.name,
    env.cluster_name,
    repo.repository_id,
    env.root_path
FROM (
    VALUES
        (
            'development',
            'cluster-dev',
            'platform-config',
            'clusters/development'
        ),
        (
            'staging',
            'cluster-staging',
            'platform-config',
            'clusters/staging'
        ),
        (
            'production',
            'cluster-production',
            'platform-config',
            'clusters/production'
        )
) AS env(name, cluster_name, repository_name, root_path)
JOIN repositories repo
  ON repo.name = env.repository_name
ON CONFLICT (name) DO NOTHING;


-- Sample application deployment configuration.

INSERT INTO applications (
    name,
    environment_id,
    repository_id,
    deployment_path,
    sync_wave
)
SELECT
    app.name,
    env.environment_id,
    repo.repository_id,
    app.deployment_path,
    app.sync_wave
FROM (
    VALUES
        ('payments-api', 'development', 'payments-service',
         'deploy/development', -1),
        ('identity-api', 'development', 'identity-service',
         'deploy/development', 0),
        ('monitoring', 'development', 'monitoring-service',
         'deploy/development', 1),

        ('payments-api', 'staging', 'payments-service',
         'deploy/staging', -1),
        ('identity-api', 'staging', 'identity-service',
         'deploy/staging', 0),
        ('monitoring', 'staging', 'monitoring-service',
         'deploy/staging', 1),

        ('payments-api', 'production', 'payments-service',
         'deploy/production', -1),
        ('identity-api', 'production', 'identity-service',
         'deploy/production', 0),
        ('monitoring', 'production', 'monitoring-service',
         'deploy/production', 1)
) AS app(name, environment_name, repository_name, deployment_path, sync_wave)
JOIN environments env
  ON env.name = app.environment_name
JOIN repositories repo
  ON repo.name = app.repository_name
ON CONFLICT (name, environment_id) DO NOTHING;


-- Architecture overview.

SELECT
    e.name AS environment,
    e.cluster_name,
    root_repo.name AS app_of_apps_repository,
    e.root_path,
    COUNT(a.application_id) FILTER (
        WHERE a.enabled = TRUE
    ) AS enabled_applications
FROM environments e
JOIN repositories root_repo
  ON root_repo.repository_id = e.root_repository_id
LEFT JOIN applications a
  ON a.environment_id = e.environment_id
GROUP BY
    e.environment_id,
    e.name,
    e.cluster_name,
    root_repo.name,
    e.root_path
ORDER BY e.name;


-- Application deployment inventory.

SELECT
    e.name AS environment,
    a.name AS application,
    r.name AS application_repository,
    r.branch,
    a.deployment_path,
    a.sync_wave,
    a.enabled
FROM applications a
JOIN environments e
  ON e.environment_id = a.environment_id
JOIN repositories r
  ON r.repository_id = a.repository_id
ORDER BY
    e.name,
    a.sync_wave,
    a.name;


-- Run structural validation.

SELECT *
FROM validate_gitops_architecture();

COMMIT;
