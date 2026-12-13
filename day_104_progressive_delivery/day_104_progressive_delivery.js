#!/usr/bin/env node
"use strict";

/**
 * Progressive Delivery Simulator
 * Canary and blue-green deployment with automated
 * promotion, monitoring, and rollback.
 *
 * Requires Node.js 18+
 */

const readline = require("node:readline");

const STRATEGIES = Object.freeze({
    CANARY: "canary",
    BLUE_GREEN: "blue-green"
});

const STATUS = Object.freeze({
    IN_PROGRESS: "IN_PROGRESS",
    PROMOTED: "PROMOTED",
    ROLLED_BACK: "ROLLED_BACK"
});

class ValidationError extends Error {}

class Observation {
    constructor(errorRate, latency, requests) {
        this.errorRate = errorRate;
        this.latency = latency;
        this.requests = requests;
        this.validate();
    }

    validate() {
        if (!Number.isFinite(this.errorRate) ||
            this.errorRate < 0 || this.errorRate > 100) {
            throw new ValidationError("Invalid error rate.");
        }

        if (!Number.isFinite(this.latency) ||
            this.latency < 0 || this.latency > 10000000) {
            throw new ValidationError("Invalid latency.");
        }

        if (!Number.isSafeInteger(this.requests) ||
            this.requests < 0 || this.requests > 2147483647) {
            throw new ValidationError("Invalid request count.");
        }
    }
}

class ProgressiveDeployment {
    constructor(strategy, options = {}) {
        if (!Object.values(STRATEGIES).includes(strategy)) {
            throw new ValidationError("Unsupported deployment strategy.");
        }

        this.strategy = strategy;
        this.maxErrors = options.maxErrors ?? 2;
        this.maxLatency = options.maxLatency ?? 500;
        this.minRequests = options.minRequests ?? 100;

        if (!Number.isFinite(this.maxErrors) ||
            this.maxErrors < 0 || this.maxErrors > 100) {
            throw new ValidationError("Invalid error threshold.");
        }

        if (!Number.isFinite(this.maxLatency) ||
            this.maxLatency < 0 || this.maxLatency > 10000000) {
            throw new ValidationError("Invalid latency threshold.");
        }

        if (!Number.isSafeInteger(this.minRequests) ||
            this.minRequests < 1 || this.minRequests > 2147483647) {
            throw new ValidationError("Invalid minimum request threshold.");
        }

        this.stages = strategy === STRATEGIES.CANARY
            ? [5, 25, 50, 100]
            : [0, 100];

        this.status = STATUS.IN_PROGRESS;
        this.stage = 0;
        this.traffic = 0;
    }

    evaluate(observation) {
        const failures = [];

        if (observation.requests < this.minRequests) {
            failures.push("Insufficient requests");
        }

        if (observation.errorRate > this.maxErrors) {
            failures.push("Error rate exceeds threshold");
        }

        if (observation.latency > this.maxLatency) {
            failures.push("Latency exceeds threshold");
        }

        console.log(
            `Metrics: errors=${observation.errorRate.toFixed(2)}%, ` +
            `p95=${observation.latency.toFixed(2)}ms, ` +
            `requests=${observation.requests}`
        );

        if (failures.length > 0) {
            this.rollback();
            failures.forEach(message => console.log(`FAILED: ${message}`));
            return false;
        }

        console.log("Health checks passed.");
        return true;
    }

    rollback() {
        this.status = STATUS.ROLLED_BACK;
        this.traffic = 0;
        console.log("AUTOMATIC ROLLBACK: Previous stable version restored.");
    }

    run(observations) {
        if (this.status !== STATUS.IN_PROGRESS) {
            throw new Error("Deployment has already been processed.");
        }

        if (observations.length !== this.stages.length) {
            throw new ValidationError(
                `${this.strategy} requires ${this.stages.length} observations.`
            );
        }

        console.log(`\nStarting ${this.strategy} deployment.`);

        for (let i = 0; i < this.stages.length; i++) {
            const target = this.stages[i];

            console.log(`\nStage ${i + 1}: target traffic = ${target}%`);

            if (!this.evaluate(observations[i])) {
                return;
            }

            this.traffic = target;
            this.stage = i + 1;

            console.log(`Traffic successfully shifted to ${target}%.`);
        }

        this.status = STATUS.PROMOTED;
        this.traffic = 100;

        console.log("\nAUTOMATIC PROMOTION SUCCESSFUL.");
        console.log("New application version is fully deployed.");
    }

    report() {
        console.log("\n========== DEPLOYMENT REPORT ==========");
        console.log(`Strategy: ${this.strategy}`);
        console.log(`Status: ${this.status}`);
        console.log(`Completed stages: ${this.stage}`);
        console.log(`Final traffic: ${this.traffic}%`);
        console.log("=======================================");
    }
}

function parseArguments(args) {
    const options = {
        strategy: null,
        maxErrors: 2,
        maxLatency: 500,
        minRequests: 100
    };

    for (let i = 0; i < args.length; i++) {
        const key = args[i];

        if (key === "--strategy" ||
            key === "--max-errors" ||
            key === "--max-latency" ||
            key === "--min-requests") {

            if (i + 1 >= args.length) {
                throw new ValidationError(`Missing value for ${key}.`);
            }

            const value = args[++i];

            if (key === "--strategy") {
                options.strategy = value;
            } else {
                const number = Number(value);

                if (!Number.isFinite(number)) {
                    throw new ValidationError(`Invalid value for ${key}.`);
                }

                if (key === "--max-errors") options.maxErrors = number;
                if (key === "--max-latency") options.maxLatency = number;

                if (key === "--min-requests") {
                    if (!/^\d+$/.test(value)) {
                        throw new ValidationError("Minimum requests must be an integer.");
                    }
                    options.minRequests = number;
                }
            }
        } else {
            throw new ValidationError(`Unknown argument: ${key}`);
        }
    }

    if (!options.strategy) {
        throw new ValidationError("--strategy is required.");
    }

    return options;
}

async function readObservations() {
    const rl = readline.createInterface({
        input: process.stdin,
        crlfDelay: Infinity
    });

    const observations = [];
    let lineNumber = 0;

    console.log(
        "Enter observations: error_rate_pct,p95_latency_ms,requests"
    );
    console.log("Enter EOF when finished.");

    for await (const line of rl) {
        lineNumber++;

        if (!line.trim()) continue;

        const parts = line.split(",");

        if (parts.length !== 3) {
            throw new ValidationError(
                `Line ${lineNumber}: expected three comma-separated values.`
            );
        }

        const values = parts.map(value => value.trim());

        if (values.some(value => value === "")) {
            throw new ValidationError(`Line ${lineNumber}: empty value.`);
        }

        const errorRate = Number(values[0]);
        const latency = Number(values[1]);

        if (!/^\d+$/.test(values[2])) {
            throw new ValidationError(
                `Line ${lineNumber}: requests must be an integer.`
            );
        }

        observations.push(
            new Observation(errorRate, latency, Number(values[2]))
        );
    }

    return observations;
}

async function main() {
    try {
        const options = parseArguments(process.argv.slice(2));
        const observations = await readObservations();

        const deployment = new ProgressiveDeployment(
            options.strategy,
            options
        );

        deployment.run(observations);
        deployment.report();

        process.exitCode =
            deployment.status === STATUS.PROMOTED ? 0 : 1;

    } catch (error) {
        console.error(`ERROR: ${error.message}`);
        process.exitCode = 2;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    Observation,
    ProgressiveDeployment,
    STRATEGIES,
    STATUS
};
