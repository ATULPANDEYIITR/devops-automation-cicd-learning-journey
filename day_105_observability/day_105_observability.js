"use strict";

/**
 * Observability System
 * Logs, Metrics, Distributed Traces, and Telemetry.
 *
 * Requirements: Node.js 18+
 */

const crypto = require("node:crypto");

class ObservabilityError extends Error {}
class ValidationError extends ObservabilityError {}

function validateName(name) {
    if (typeof name !== "string" || name.trim().length === 0) {
        throw new ValidationError("Name must be a non-empty string.");
    }

    if (name.trim().length > 128) {
        throw new ValidationError("Name cannot exceed 128 characters.");
    }

    return name.trim();
}

function validateLabels(labels = {}) {
    if (
        labels === null ||
        typeof labels !== "object" ||
        Array.isArray(labels)
    ) {
        throw new ValidationError("Labels must be an object.");
    }

    const entries = Object.entries(labels);

    if (entries.length > 20) {
        throw new ValidationError("Maximum of 20 labels allowed.");
    }

    const result = {};

    for (const [key, value] of entries) {
        const validKey = validateName(key);

        if (typeof value !== "string" || value.length > 256) {
            throw new ValidationError("Label values must be strings of at most 256 characters.");
        }

        result[validKey] = value;
    }

    return result;
}

class StructuredLogger {
    static LEVELS = new Set([
        "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
    ]);

    constructor(service) {
        this.service = validateName(service);
        this.records = [];
    }

    log(level, message, attributes = {}) {
        level = String(level).toUpperCase();

        if (!StructuredLogger.LEVELS.has(level)) {
            throw new ValidationError("Unsupported log level.");
        }

        if (
            typeof message !== "string" ||
            message.trim().length === 0 ||
            message.length > 10000
        ) {
            throw new ValidationError("Invalid log message.");
        }

        if (
            attributes === null ||
            typeof attributes !== "object" ||
            Array.isArray(attributes) ||
            Object.keys(attributes).length > 50
        ) {
            throw new ValidationError("Invalid log attributes.");
        }

        const record = Object.freeze({
            timestamp: new Date().toISOString(),
            level,
            message,
            service: this.service,
            attributes: structuredClone(attributes)
        });

        this.records.push(record);
        return record;
    }

    query(level = null) {
        if (level === null) {
            return [...this.records];
        }

        level = String(level).toUpperCase();

        if (!StructuredLogger.LEVELS.has(level)) {
            throw new ValidationError("Invalid query level.");
        }

        return this.records.filter(record => record.level === level);
    }
}

class MetricsRegistry {
    constructor() {
        this.metrics = new Map();
    }

    static validateValue(value) {
        if (
            typeof value !== "number" ||
            !Number.isFinite(value)
        ) {
            throw new ValidationError("Metric value must be finite.");
        }

        return value;
    }

    getMetric(name, type, labels = {}) {
        name = validateName(name);
        labels = validateLabels(labels);

        const normalizedLabels = Object.fromEntries(
            Object.entries(labels).sort(([a], [b]) => a.localeCompare(b))
        );

        const key = JSON.stringify([name, type, normalizedLabels]);

        if (!this.metrics.has(key)) {
            this.metrics.set(key, {
                name,
                type,
                value: 0,
                labels: normalizedLabels,
                observations: [],
                updatedAt: Date.now()
            });
        }

        return this.metrics.get(key);
    }

    increment(name, amount = 1, labels = {}) {
        amount = MetricsRegistry.validateValue(amount);

        if (amount < 0) {
            throw new ValidationError("Counter increments cannot be negative.");
        }

        const metric = this.getMetric(name, "counter", labels);
        metric.value += amount;
        metric.updatedAt = Date.now();
    }

    setGauge(name, value, labels = {}) {
        value = MetricsRegistry.validateValue(value);

        const metric = this.getMetric(name, "gauge", labels);
        metric.value = value;
        metric.updatedAt = Date.now();
    }

    observe(name, value, labels = {}) {
        value = MetricsRegistry.validateValue(value);

        const metric = this.getMetric(name, "histogram", labels);
        metric.observations.push(value);
        metric.value = metric.observations.length;
        metric.updatedAt = Date.now();
    }

    snapshot() {
        return Array.from(this.metrics.values(), metric => {
            const result = {
                name: metric.name,
                type: metric.type,
                value: metric.value,
                labels: { ...metric.labels },
                updatedAt: metric.updatedAt
            };

            if (metric.type === "histogram") {
                const values = metric.observations;
                const sum = values.reduce((total, value) => total + value, 0);

                Object.assign(result, {
                    count: values.length,
                    sum,
                    min: values.length ? Math.min(...values) : null,
                    max: values.length ? Math.max(...values) : null,
                    average: values.length ? sum / values.length : null
                });
            }

            return result;
        });
    }
}

class Tracer {
    constructor() {
        this.spans = new Map();
    }

    startSpan(operation, traceId = null, parentSpanId = null, attributes = {}) {
        operation = validateName(operation);

        if (
            attributes === null ||
            typeof attributes !== "object" ||
            Array.isArray(attributes)
        ) {
            throw new ValidationError("Span attributes must be an object.");
        }

        if (parentSpanId !== null) {
            const parent = this.spans.get(parentSpanId);

            if (!parent) {
                throw new ValidationError("Parent span does not exist.");
            }

            if (traceId !== null && traceId !== parent.traceId) {
                throw new ValidationError("Parent and child trace IDs must match.");
            }

            traceId = parent.traceId;
        }

        const span = {
            spanId: crypto.randomBytes(8).toString("hex"),
            traceId: traceId || crypto.randomUUID().replaceAll("-", ""),
            parentSpanId,
            operation,
            startTime: Date.now(),
            endTime: null,
            status: "IN_PROGRESS",
            attributes: structuredClone(attributes)
        };

        this.spans.set(span.spanId, span);
        return span;
    }

    endSpan(spanId, status = "OK") {
        if (!["OK", "ERROR"].includes(status)) {
            throw new ValidationError("Invalid span status.");
        }

        const span = this.spans.get(spanId);

        if (!span) {
            throw new ValidationError("Span does not exist.");
        }

        if (span.endTime !== null) {
            throw new ObservabilityError("Span has already ended.");
        }

        span.endTime = Date.now();
        span.status = status;

        return span;
    }

    getTrace(traceId) {
        return Array.from(this.spans.values())
            .filter(span => span.traceId === traceId)
            .sort((a, b) => a.startTime - b.startTime)
            .map(span => ({
                ...span,
                durationMs: span.endTime === null
                    ? null
                    : span.endTime - span.startTime
            }));
    }

    snapshot() {
        return Array.from(this.spans.values(), span => ({
            ...span,
            durationMs: span.endTime === null
                ? null
                : span.endTime - span.startTime
        }));
    }
}

class TelemetryCollector {
    constructor() {
        this.logger = new StructuredLogger("observability-demo");
        this.metrics = new MetricsRegistry();
        this.tracer = new Tracer();
    }

    export() {
        return {
            exportedAt: new Date().toISOString(),
            logs: [...this.logger.records],
            metrics: this.metrics.snapshot(),
            traces: this.tracer.snapshot()
        };
    }
}

function main() {
    try {
        const collector = new TelemetryCollector();

        collector.logger.log(
            "INFO",
            "Application started",
            { environment: "development" }
        );

        collector.logger.log(
            "WARNING",
            "High response latency detected",
            { endpoint: "/api/orders" }
        );

        collector.metrics.increment(
            "http_requests_total",
            1,
            { method: "GET", status: "200" }
        );

        collector.metrics.increment(
            "http_requests_total",
            1,
            { method: "POST", status: "500" }
        );

        collector.metrics.setGauge("active_connections", 12);

        [120, 150, 180, 220, 300].forEach(value => {
            collector.metrics.observe("request_duration_ms", value);
        });

        const root = collector.tracer.startSpan("handle_request");

        const child = collector.tracer.startSpan(
            "database_query",
            null,
            root.spanId
        );

        collector.tracer.endSpan(child.spanId);
        collector.tracer.endSpan(root.spanId);

        process.stdout.write(
            JSON.stringify(collector.export(), null, 2) + "\n"
        );

    } catch (error) {
        console.error(`Observability error: ${error.message}`);
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    StructuredLogger,
    MetricsRegistry,
    Tracer,
    TelemetryCollector,
    ValidationError,
    ObservabilityError
};
