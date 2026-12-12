"use strict";

/*
 * GitOps Architecture Validator
 * App-of-Apps, repositories, environments and applications.
 *
 * Usage:
 *   node gitops_validator.js
 *   node gitops_validator.js architecture.gitops
 */

const fs = require("node:fs");
const path = require("node:path");

const MAX_FILE_SIZE = 1_000_000;

const VALID_KINDS = new Set([
    "app-of-apps",
    "application"
]);

const NAME_PATTERN = /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$/;
const BRANCH_PATTERN = /^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$/;
const PATH_PATTERN = /^[a-zA-Z0-9._-]+(?:\/[a-zA-Z0-9._-]+)*$/;

function validName(value) {
    return NAME_PATTERN.test(value);
}

function validURL(url) {
    return (
        url.startsWith("https://") ||
        url.startsWith("ssh://") ||
        /^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+:.+$/.test(url)
    );
}

function validPath(value) {
    if (!PATH_PATTERN.test(value)) {
        return false;
    }

    return value.split("/").every(
        segment => segment !== "." && segment !== ".."
    );
}

function createSample(filename) {
    const sample = `# GitOps Architecture Configuration
# ENV|name|cluster|root_repository|root_path
# REPO|name|url|branch|kind
# APP|name|environment|repository|path|sync_wave

REPO|platform-config|https://github.com/example/platform-config.git|main|app-of-apps
REPO|payments-service|https://github.com/example/payments.git|main|application
REPO|identity-service|https://github.com/example/identity.git|main|application
REPO|monitoring-service|https://github.com/example/monitoring.git|main|application

ENV|development|cluster-dev|platform-config|clusters/development
ENV|staging|cluster-staging|platform-config|clusters/staging
ENV|production|cluster-production|platform-config|clusters/production

APP|payments-api|development|payments-service|deploy/development|-1
APP|identity-api|development|identity-service|deploy/development|0
APP|monitoring|development|monitoring-service|deploy/development|1

APP|payments-api|staging|payments-service|deploy/staging|-1
APP|identity-api|staging|identity-service|deploy/staging|0
APP|monitoring|staging|monitoring-service|deploy/staging|1

APP|payments-api|production|payments-service|deploy/production|-1
APP|identity-api|production|identity-service|deploy/production|0
APP|monitoring|production|monitoring-service|deploy/production|1
`;

    fs.writeFileSync(filename, sample, {
        encoding: "utf8",
        flag: "wx"
    });
}

class GitOpsValidator {
    constructor() {
        this.environments = new Map();
        this.repositories = new Map();
        this.applications = [];
        this.errors = [];
        this.warnings = [];
    }

    load(filename) {
        const absolutePath = path.resolve(filename);

        const stats = fs.statSync(absolutePath);

        if (!stats.isFile()) {
            throw new Error("Configuration path must be a regular file.");
        }

        if (stats.size > MAX_FILE_SIZE) {
            throw new Error("Configuration file exceeds maximum size.");
        }

        const content = fs.readFileSync(absolutePath, "utf8");
        const lines = content.split(/\r?\n/);

        lines.forEach((rawLine, index) => {
            const line = rawLine.trim();

            if (!line || line.startsWith("#")) {
                return;
            }

            try {
                this.parseRecord(line.split("|"));
            } catch (error) {
                this.errors.push(
                    `Line ${index + 1}: ${error.message}`
                );
            }
        });
    }

    parseRecord(fields) {
        const type = fields[0];

        if (type === "ENV") {
            if (fields.length !== 5) {
                throw new Error("ENV requires 5 fields.");
            }

            const [, name, cluster, rootRepository, rootPath] = fields;

            this.checkName(name, "environment");
            this.checkName(cluster, "cluster");

            if (this.environments.has(name)) {
                throw new Error(`Duplicate environment: ${name}`);
            }

            if (!validPath(rootPath)) {
                throw new Error("Invalid environment root path.");
            }

            this.environments.set(name, {
                name,
                cluster,
                rootRepository,
                rootPath
            });

        } else if (type === "REPO") {
            if (fields.length !== 5) {
                throw new Error("REPO requires 5 fields.");
            }

            const [, name, url, branch, kind] = fields;

            this.checkName(name, "repository");

            if (this.repositories.has(name)) {
                throw new Error(`Duplicate repository: ${name}`);
            }

            if (!validURL(url)) {
                throw new Error(`Invalid repository URL: ${url}`);
            }

            if (!BRANCH_PATTERN.test(branch)) {
                throw new Error("Invalid repository branch.");
            }

            if (!VALID_KINDS.has(kind)) {
                throw new Error(`Invalid repository type: ${kind}`);
            }

            this.repositories.set(name, {
                name,
                url,
                branch,
                kind
            });

        } else if (type === "APP") {
            if (fields.length !== 6) {
                throw new Error("APP requires 6 fields.");
            }

            const [, name, environment, repository, appPath, wave] = fields;

            this.checkName(name, "application");

            if (!validPath(appPath)) {
                throw new Error("Invalid application path.");
            }

            if (!/^-?\d+$/.test(wave)) {
                throw new Error("Sync wave must be an integer.");
            }

            const syncWave = Number(wave);

            if (!Number.isSafeInteger(syncWave) ||
                syncWave < -100 ||
                syncWave > 100) {
                throw new Error("Sync wave must be between -100 and 100.");
            }

            this.applications.push({
                name,
                environment,
                repository,
                path: appPath,
                syncWave
            });

        } else {
            throw new Error(`Unknown record type: ${type}`);
        }
    }

    checkName(name, field) {
        if (!validName(name)) {
            throw new Error(`Invalid ${field} name: ${name}`);
        }
    }

    validate() {
        if (this.environments.size === 0) {
            this.errors.push("At least one environment is required.");
        }

        if (this.repositories.size === 0) {
            this.errors.push("At least one repository is required.");
        }

        if (this.applications.length === 0) {
            this.warnings.push("No applications are configured.");
        }

        for (const environment of this.environments.values()) {
            const repository = this.repositories.get(
                environment.rootRepository
            );

            if (!repository) {
                this.errors.push(
                    `Environment ${environment.name}: root repository does not exist.`
                );
            } else if (repository.kind !== "app-of-apps") {
                this.errors.push(
                    `Environment ${environment.name}: root repository must have app-of-apps type.`
                );
            }
        }

        const seen = new Set();
        const applicationCounts = new Map();

        for (const app of this.applications) {
            const identity = `${app.name}\u0000${app.environment}`;

            if (seen.has(identity)) {
                this.errors.push(
                    `Duplicate application ${app.name} in ${app.environment}.`
                );
            }

            seen.add(identity);

            const environment = this.environments.get(app.environment);

            if (!environment) {
                this.errors.push(
                    `Application ${app.name}: unknown environment ${app.environment}.`
                );
            } else {
                applicationCounts.set(
                    app.environment,
                    (applicationCounts.get(app.environment) || 0) + 1
                );
            }

            const repository = this.repositories.get(app.repository);

            if (!repository) {
                this.errors.push(
                    `Application ${app.name}: unknown repository ${app.repository}.`
                );
            } else if (repository.kind !== "application") {
                this.errors.push(
                    `Application ${app.name}: repository must have application type.`
                );
            }
        }

        for (const name of this.environments.keys()) {
            if (!applicationCounts.has(name)) {
                this.warnings.push(
                    `Environment ${name} has no applications.`
                );
            }
        }

        return this.errors.length === 0;
    }

    report() {
        console.log("\n========== GITOPS ARCHITECTURE REPORT ==========");
        console.log(`Environments: ${this.environments.size}`);
        console.log(`Repositories: ${this.repositories.size}`);
        console.log(`Applications: ${this.applications.length}`);

        const environments = [...this.environments.values()]
            .sort((a, b) => a.name.localeCompare(b.name));

        for (const env of environments) {
            console.log(`\nEnvironment: ${env.name}`);
            console.log(`  Cluster: ${env.cluster}`);
            console.log(`  App-of-Apps repository: ${env.rootRepository}`);
            console.log(`  Root path: ${env.rootPath}`);

            const apps = this.applications
                .filter(app => app.environment === env.name)
                .sort((a, b) =>
                    a.syncWave - b.syncWave ||
                    a.name.localeCompare(b.name)
                );

            for (const app of apps) {
                console.log(
                    `  Application: ${app.name} | ` +
                    `Repository: ${app.repository} | ` +
                    `Path: ${app.path} | ` +
                    `Sync wave: ${app.syncWave}`
                );
            }
        }

        if (this.warnings.length) {
            console.log("\nWARNINGS:");

            for (const warning of this.warnings) {
                console.log(`  WARNING: ${warning}`);
            }
        }

        if (this.errors.length) {
            console.log("\nVALIDATION ERRORS:");

            for (const error of this.errors) {
                console.log(`  ERROR: ${error}`);
            }
        }

        console.log(
            "\nRESULT:",
            this.errors.length === 0 ? "VALID" : "INVALID"
        );
    }
}

function main() {
    const filename = process.argv[2] || "architecture.gitops";

    try {
        if (!fs.existsSync(filename) && filename === "architecture.gitops") {
            createSample(filename);
            console.log(`Created sample configuration: ${filename}`);
        }

        const validator = new GitOpsValidator();

        validator.load(filename);

        const valid = validator.validate();

        validator.report();

        process.exitCode = valid ? 0 : 1;

    } catch (error) {
        console.error(`FATAL ERROR: ${error.message}`);
        process.exitCode = 2;
    }
}

main();
