"use strict";

/*
 * Grafana-Style Monitoring Dashboard
 * Runtime: Node.js
 *
 * Features:
 * - Metric collection
 * - Dashboard aggregation
 * - Alert evaluation
 * - Service-level monitoring
 * - JSON dashboard export
 */

const fs = require("node:fs");

class Metric {
    constructor(
        timestamp,
        service,
        responseTime,
        statusCode,
        cpuUsage,
        memoryUsage
    ) {
        this.timestamp = timestamp;
        this.service = service;
        this.responseTime = responseTime;
        this.statusCode = statusCode;
        this.cpuUsage = cpuUsage;
        this.memoryUsage = memoryUsage;
    }

    validate() {
        if (
            typeof this.service !== "string" ||
            this.service.trim().length === 0
        ) {
            throw new Error("Invalid service name.");
        }

        if (
            !Number.isFinite(this.responseTime) ||
            this.responseTime < 0
        ) {
            throw new Error("Invalid response time.");
        }

        if (
            !Number.isInteger(this.statusCode) ||
            this.statusCode < 100 ||
            this.statusCode > 599
        ) {
            throw new Error("Invalid HTTP status code.");
        }

        if (
            !Number.isFinite(this.cpuUsage) ||
            this.cpuUsage < 0 ||
            this.cpuUsage > 100
        ) {
            throw new Error("Invalid CPU usage.");
        }

        if (
            !Number.isFinite(this.memoryUsage) ||
            this.memoryUsage < 0 ||
            this.memoryUsage > 100
        ) {
            throw new Error("Invalid memory usage.");
        }
    }
}

class MonitoringSystem {

    constructor(thresholds = {}) {

        this.thresholds = {
            responseTime: thresholds.responseTime ?? 500,
            errorRate: thresholds.errorRate ?? 5,
            cpuUsage: thresholds.cpuUsage ?? 80,
            memoryUsage: thresholds.memoryUsage ?? 85
        };

        for (const [name, value] of Object.entries(this.thresholds)) {
            if (!Number.isFinite(value) || value < 0) {
                throw new Error(`Invalid threshold: ${name}`);
            }
        }

        if (
            this.thresholds.errorRate > 100 ||
            this.thresholds.cpuUsage > 100 ||
            this.thresholds.memoryUsage > 100
        ) {
            throw new Error("Percentage threshold exceeds 100.");
        }

        this.metrics = [];
    }

    recordMetric(metric) {

        if (!(metric instanceof Metric)) {
            throw new Error("Expected a Metric instance.");
        }

        metric.validate();

        if (!Number.isFinite(Date.parse(metric.timestamp))) {
            throw new Error("Invalid timestamp.");
        }

        this.metrics.push(metric);
    }

    average(values) {

        if (values.length === 0) {
            return 0;
        }

        return values.reduce((sum, value) => sum + value, 0)
            / values.length;
    }

    calculateDashboard() {

        const total = this.metrics.length;

        if (total === 0) {
            return {
                totalRequests: 0,
                averageResponseTime: 0,
                errorRate: 0,
                averageCPU: 0,
                averageMemory: 0,
                services: {}
            };
        }

        const averageResponse = this.average(
            this.metrics.map(m => m.responseTime)
        );

        const errors = this.metrics.filter(
            m => m.statusCode >= 500
        ).length;

        const errorRate = errors / total * 100;

        const averageCPU = this.average(
            this.metrics.map(m => m.cpuUsage)
        );

        const averageMemory = this.average(
            this.metrics.map(m => m.memoryUsage)
        );

        const services = {};

        for (const metric of this.metrics) {

            if (!services[metric.service]) {
                services[metric.service] = [];
            }

            services[metric.service].push(metric);
        }

        const serviceDashboard = {};

        for (const [name, records] of Object.entries(services)) {

            const serviceErrors = records.filter(
                m => m.statusCode >= 500
            ).length;

            serviceDashboard[name] = {
                requests: records.length,
                averageResponseTime: Number(
                    this.average(
                        records.map(m => m.responseTime)
                    ).toFixed(2)
                ),
                errorRate: Number(
                    (serviceErrors / records.length * 100).toFixed(2)
                )
            };
        }

        return {
            generatedAt: new Date().toISOString(),
            totalRequests: total,
            averageResponseTime: Number(averageResponse.toFixed(2)),
            errorRate: Number(errorRate.toFixed(2)),
            averageCPU: Number(averageCPU.toFixed(2)),
            averageMemory: Number(averageMemory.toFixed(2)),
            services: serviceDashboard
        };
    }

    evaluateAlerts() {

        const dashboard = this.calculateDashboard();

        const checks = [
            {
                metric: "responseTime",
                value: dashboard.averageResponseTime,
                threshold: this.thresholds.responseTime,
                severity: "WARNING"
            },
            {
                metric: "errorRate",
                value: dashboard.errorRate,
                threshold: this.thresholds.errorRate,
                severity: "CRITICAL"
            },
            {
                metric: "cpuUsage",
                value: dashboard.averageCPU,
                threshold: this.thresholds.cpuUsage,
                severity: "WARNING"
            },
            {
                metric: "memoryUsage",
                value: dashboard.averageMemory,
                threshold: this.thresholds.memoryUsage,
                severity: "WARNING"
            }
        ];

        return checks
            .filter(check => check.value > check.threshold)
            .map(check => ({
                ...check,
                message:
                    `${check.metric} exceeded threshold: ` +
                    `${check.value} > ${check.threshold}`
            }));
    }

    exportDashboard(filename = "grafana_dashboard.json") {

        if (
            typeof filename !== "string" ||
            filename.trim().length === 0
        ) {
            throw new Error("Invalid export filename.");
        }

        const output = {
            dashboard: this.calculateDashboard(),
            alerts: this.evaluateAlerts()
        };

        fs.writeFileSync(
            filename,
            JSON.stringify(output, null, 4),
            { encoding: "utf8", flag: "w" }
        );

        console.log(`Dashboard exported: ${filename}`);
    }

    displayDashboard() {

        console.log("\n========== MONITORING DASHBOARD ==========");

        console.log(
            JSON.stringify(this.calculateDashboard(), null, 4)
        );

        console.log("\n========== ACTIVE ALERTS ==========");

        const alerts = this.evaluateAlerts();

        if (alerts.length === 0) {
            console.log("No active alerts.");
        } else {
            console.table(alerts);
        }
    }
}

function main() {

    const monitoring = new MonitoringSystem({
        responseTime: 500,
        errorRate: 5,
        cpuUsage: 80,
        memoryUsage: 85
    });

    const samples = [
        new Metric("2026-12-16T10:00:00Z", "api-service",
            120, 200, 45, 60),

        new Metric("2026-12-16T10:01:00Z", "api-service",
            650, 500, 85, 75),

        new Metric("2026-12-16T10:02:00Z", "database",
            300, 200, 70, 90),

        new Metric("2026-12-16T10:03:00Z", "database",
            700, 503, 90, 95),

        new Metric("2026-12-16T10:04:00Z", "api-service",
            250, 200, 55, 65)
    ];

    try {

        for (const sample of samples) {
            monitoring.recordMetric(sample);
        }

        monitoring.displayDashboard();
        monitoring.exportDashboard();

    } catch (error) {
        console.error("Monitoring error:", error.message);
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    Metric,
    MonitoringSystem
};
