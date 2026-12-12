# GitOps Architecture: App-of-Apps, Environments and Repositories

## 1. Project Overview

This project implements a GitOps architecture validator across five technologies:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL

The objective is to model, validate, and report a multi-environment GitOps architecture using the App-of-Apps deployment pattern.

The architecture separates infrastructure configuration, environment definitions, and application deployment repositories.

The implementation validates:

- App-of-Apps repository configuration.
- Environment-to-cluster relationships.
- Application-to-environment relationships.
- Repository ownership and types.
- Deployment directory paths.
- Repository URLs and branches.
- Application uniqueness.
- Argo CD synchronization waves.
- Missing repositories and invalid references.

## 2. Architecture Design

### 2.1 App-of-Apps Pattern

The App-of-Apps pattern uses a parent Argo CD application to manage multiple child applications.

The parent application references a Git repository containing application definitions.

Each child application references its own repository or deployment directory.

Architecture:

    GitOps Platform
          |
          v
    Platform Configuration Repository
          |
          +----------------------+
          |                      |
          v                      v
    Development Root       Staging Root
          |                      |
          v                      v
    Development Apps        Staging Apps
          |                      |
          v                      v
    Development Cluster     Staging Cluster

          |
          v
    Production Root
          |
          v
    Production Applications
          |
          v
    Production Cluster

Each environment has a root repository reference and a deployment configuration path.

The implementation validates repository relationships. It does not connect to Kubernetes or deploy Argo CD applications.

### 2.2 Repository Architecture

The project uses two repository types.

| Repository type | Responsibility |
|---|---|
| app-of-apps | Contains parent application and environment configuration |
| application | Contains an individual application's deployment configuration |

Example repository structure:

    gitops-platform/
    |
    +-- platform-config/
    |   |
    |   +-- clusters/
    |       |
    |       +-- development/
    |       +-- staging/
    |       +-- production/
    |
    +-- payments-service/
    |   |
    |   +-- deploy/
    |       |
    |       +-- development/
    |       +-- staging/
    |       +-- production/
    |
    +-- identity-service/
    |
    +-- monitoring-service/

A repository may be reused across multiple environments.

### 2.3 Environment Architecture

The example contains three environments.

| Environment | Cluster | Configuration path |
|---|---|---|
| Development | cluster-dev | clusters/development |
| Staging | cluster-staging | clusters/staging |
| Production | cluster-production | clusters/production |

Each environment references an App-of-Apps repository.

This makes it possible to manage application deployment configurations independently for each cluster.

## 3. Configuration Format

All four programming-language implementations use the same configuration format.

The file extension is `.gitops`.

Each configuration record is pipe-delimited.

### 3.1 Environment Record

Format:

    ENV|name|cluster|root_repository|root_path

Example:

    ENV|development|cluster-dev|platform-config|clusters/development

Fields:

- name: Unique environment identifier.
- cluster: Kubernetes cluster identifier.
- root_repository: App-of-Apps repository name.
- root_path: Directory containing environment configuration.

### 3.2 Repository Record

Format:

    REPO|name|url|branch|kind

Example:

    REPO|platform-config|https://github.com/example/platform-config.git|main|app-of-apps

Supported repository types:

- app-of-apps
- application

Repository URLs support HTTPS, SSH URLs, and SSH Git shorthand.

### 3.3 Application Record

Format:

    APP|name|environment|repository|path|sync_wave

Example:

    APP|payments-api|development|payments-service|deploy/development|-1

Fields:

- name: Application identifier.
- environment: Target environment.
- repository: Application repository identifier.
- path: Deployment configuration directory.
- sync_wave: Argo CD synchronization wave.

Synchronization waves must be between -100 and 100.

Negative waves execute before zero and positive waves.

Example:

| Application | Sync wave |
|---|---:|
| payments-api | -1 |
| identity-api | 0 |
| monitoring | 1 |

Argo CD uses synchronization waves to control resource application order within its synchronization process.

## 4. Python Implementation

File:

    gitops_validator.py

Requirements:

- Python 3.10 or later.
- Standard library only.

Execution:

    python gitops_validator.py

The first execution automatically creates:

    architecture.gitops

Run against an existing configuration:

    python gitops_validator.py architecture.gitops

Implementation details:

- Dataclasses represent environments, repositories, and applications.
- Dictionaries provide efficient repository and environment lookups.
- Sets detect duplicate application/environment combinations.
- Regular expressions validate identifiers, URLs, branches, and paths.
- Exceptions handle file and configuration errors.
- Applications are sorted by synchronization wave.

Exit codes:

| Code | Meaning |
|---|---|
| 0 | Valid architecture |
| 1 | Validation errors |
| 2 | Fatal execution error |

## 5. JavaScript Implementation

File:

    gitops_validator.js

Requirements:

- Node.js 18 or later.
- No external dependencies.

Execution:

    node gitops_validator.js

Execute with an existing configuration:

    node gitops_validator.js architecture.gitops

Implementation details:

- ES6 classes organize validation logic.
- Maps provide efficient indexed lookups.
- Sets identify duplicate applications.
- Native filesystem APIs read configuration files.
- Regular expressions validate configuration values.
- Process exit codes communicate validation results.

The implementation uses built-in Node.js modules only.

## 6. C++17 Implementation

File:

    gitops_validator.cpp

Requirements:

- C++17-compatible compiler.
- GCC, Clang, or an equivalent compiler.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops_validator.cpp -o gitops_validator

Execute:

    ./gitops_validator

Windows PowerShell:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops_validator.cpp -o gitops_validator.exe
    .\gitops_validator.exe

Execute with an existing configuration:

    .\gitops_validator.exe architecture.gitops

Implementation details:

- Structures represent configuration records.
- Maps provide efficient indexed access.
- Sets detect duplicate application/environment combinations.
- Regular expressions validate identifiers and paths.
- RAII-based file handling manages resources.
- Exceptions handle execution failures.
- Standard sorting orders applications by synchronization wave.

## 7. Java 17 Implementation

File:

    GitOpsValidator.java

Requirements:

- Java 17 or later.
- No external dependencies.

Compile:

    javac --release 17 GitOpsValidator.java

Execute:

    java GitOpsValidator

Execute with an existing configuration:

    java GitOpsValidator architecture.gitops

Implementation details:

- Java records represent configuration entities.
- HashMap and TreeMap support indexed access.
- HashSet identifies duplicate application/environment combinations.
- Stream operations organize application reporting.
- NIO handles file operations.
- Exception handling manages invalid configuration and file failures.

The implementation uses Java 17 language features.

## 8. PostgreSQL Implementation

File:

    gitops_architecture.sql

Requirements:

- PostgreSQL 14 or later.
- Database user with schema and table creation permissions.

Create the database:

    CREATE DATABASE gitops_db;

Execute:

    psql -U postgres -d gitops_db -f gitops_architecture.sql

The SQL implementation creates the following schema:

    gitops
    |
    +-- repositories
    |
    +-- environments
    |
    +-- applications

### 8.1 repositories

Stores repository metadata.

Important fields:

- repository_id
- name
- repository_url
- branch
- repository_type

### 8.2 environments

Stores deployment environment information.

Important fields:

- environment_id
- name
- cluster_name
- root_repository_id
- root_path

The foreign key links each environment to its App-of-Apps repository.

### 8.3 applications

Stores application deployment information.

Important fields:

- application_id
- name
- environment_id
- repository_id
- deployment_path
- sync_wave
- enabled

The database enforces uniqueness of application names within each environment.

### 8.4 Validation Function

The SQL script creates:

    gitops.validate_gitops_architecture()

The function checks:

- App-of-Apps repository types.
- Application repository types.
- Environments without enabled applications.
- Empty architecture configurations.

Execute:

    SELECT *
    FROM gitops.validate_gitops_architecture();

The function returns SUCCESS, WARNING, or ERROR records.

Database constraints provide additional validation during insertion and updates.

## 9. Validation Rules

All four programming-language implementations follow the same principal validation rules.

| Validation | Expected behavior |
|---|---|
| Environment name | Must be valid and unique |
| Repository name | Must be valid and unique |
| Application name | Must be valid |
| Cluster name | Must be valid |
| Repository URL | Must use a supported Git URL format |
| Repository branch | Must contain valid branch characters |
| Repository type | Must be app-of-apps or application |
| Environment root repository | Must exist and be app-of-apps |
| Application environment | Must exist |
| Application repository | Must exist and be application |
| Deployment path | Must be relative and traversal-free |
| Sync wave | Integer between -100 and 100 |
| Application uniqueness | Unique within an environment |

Additional conditions:

1. At least one environment is required.
2. At least one repository is required.
3. Applications without an environment are rejected.
4. Duplicate application/environment combinations are rejected.
5. Environments without applications generate warnings.
6. Empty application configurations generate warnings.

The path validation rejects absolute paths, backslashes, and directory traversal segments.

Repository URL validation checks supported URL formats but does not verify remote repository existence.

## 10. Expected Output

The default configuration contains:

- 3 environments.
- 4 repositories.
- 9 application deployments.

Expected report structure:

    ========== GITOPS ARCHITECTURE REPORT ==========

    Environments: 3
    Repositories: 4
    Applications: 9

    Environment: development
      Cluster: cluster-dev
      App-of-Apps repository: platform-config
      Root path: clusters/development

      Application: payments-api
      Application: identity-api
      Application: monitoring

    Environment: production
      Cluster: cluster-production
      App-of-Apps repository: platform-config
      Root path: clusters/production

    RESULT: VALID

Actual output also displays repository names, deployment paths, and synchronization waves.

## 11. Complexity Analysis

Let:

- E = number of environments.
- R = number of repositories.
- A = number of applications.
- N = total configuration file size.

### Configuration Loading

Reading and parsing the configuration:

    O(N)

### Architecture Validation

Repository and environment lookups use indexed collections.

    O(E + R + A)

Expected lookup complexity is O(1) for hash-based collections and O(log E) or O(log R) for ordered maps.

### Reporting

Applications are sorted separately for each environment.

Overall upper-bound sorting complexity:

    O(A log A)

### Space Complexity

    O(E + R + A)

The validator stores configuration records and validation metadata in memory.

The SQL implementation uses indexes to improve lookup and reporting performance.

## 12. Security Considerations

The implementation includes the following safeguards:

1. Configuration file size limits.
2. Strict record field counts.
3. Identifier validation.
4. Repository URL format validation.
5. Relative path validation.
6. Directory traversal prevention.
7. Synchronization wave range validation.
8. Duplicate detection.
9. Referential integrity in PostgreSQL.
10. Explicit error handling.

Important production considerations:

- Use authenticated Git repository access.
- Store credentials in an approved secrets manager.
- Avoid embedding access tokens in repository URLs.
- Protect production branches.
- Require pull request reviews.
- Enable repository audit logging.
- Restrict production deployment permissions.
- Use signed commits or verified artifact provenance where appropriate.
- Apply Kubernetes RBAC and least-privilege service accounts.
- Enable Argo CD RBAC and appropriate synchronization policies.

The validator does not retrieve credentials, access Kubernetes clusters, or execute deployments.

## 13. Testing Scenarios

Test the implementations with the following cases.

| Test | Expected result |
|---|---|
| Correct three-environment architecture | Valid |
| Missing App-of-Apps repository | Invalid |
| Incorrect root repository type | Invalid |
| Missing application repository | Invalid |
| Unknown environment | Invalid |
| Duplicate application in same environment | Invalid |
| Same application in different environments | Valid |
| Invalid deployment path | Invalid |
| Directory traversal path | Invalid |
| Invalid repository URL | Invalid |
| Sync wave outside permitted range | Invalid |
| Environment without applications | Warning |
| Missing configuration file | Fatal error |
| Oversized configuration file | Fatal error |

For a negative test, change an application's repository name to a repository that does not exist.

Example:

    APP|payments-api|development|missing-service|deploy/development|0

The validator should report an unknown repository.

## 14. GitOps Operational Considerations

This project provides an architecture validation foundation. A production GitOps implementation should extend the design with the following operational capabilities.

### Continuous Integration

Run architecture validation whenever a pull request changes GitOps configuration.

Suggested pipeline:

    Developer Commit
          |
          v
    Pull Request
          |
          v
    Configuration Validation
          |
          v
    Security and Policy Checks
          |
          v
    Pull Request Approval
          |
          v
    Merge
          |
          v
    Argo CD Reconciliation

### Continuous Deployment

Argo CD monitors Git repositories and reconciles Kubernetes cluster state against the declared configuration.

Recommended operational controls:

- Automated synchronization for development.
- Controlled promotion to staging.
- Approval-based production changes.
- Drift detection.
- Health assessments.
- Deployment history.
- Rollback procedures.

### Repository Strategy

A practical repository separation is:

| Repository | Responsibility |
|---|---|
| platform-config | App-of-Apps and environment definitions |
| payments-service | Payments application |
| identity-service | Identity application |
| monitoring-service | Monitoring application |

The platform repository owns deployment orchestration, while application repositories own their deployment manifests or Helm charts.

## 15. Technical Limitations

This project is a structural architecture validator, not a complete GitOps deployment engine.

It does not:

- Create Kubernetes clusters.
- Install or configure Argo CD.
- Deploy Kubernetes resources.
- Execute Helm charts.
- Validate Kubernetes YAML schemas.
- Verify remote Git repository accessibility.
- Verify branch protection settings.
- Perform production approval workflows.
- Detect live Kubernetes configuration drift.
- Authenticate against Git providers.

The PostgreSQL implementation provides persistent storage and relational validation, while the four application implementations validate the same configuration format independently.

## 16. Final Project Outcome

The project demonstrates how GitOps architecture can be represented and validated through multiple programming languages and a relational database.

The main engineering concepts are:

- App-of-Apps orchestration.
- Multi-environment configuration.
- Repository separation.
- Environment isolation.
- Referential integrity.
- Deployment directory validation.
- Argo CD synchronization waves.
- Configuration validation.
- Database-backed architecture management.
- CI/CD integration readiness.

All five implementations share the same core architecture model while using native language features and appropriate data structures.
