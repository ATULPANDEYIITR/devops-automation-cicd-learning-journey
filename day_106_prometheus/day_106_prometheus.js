"use strict";

/**
 * Prometheus Metrics Exporter.
 *
 * Features:
 * - Counter, Gauge, Histogram.
 * - Metrics registry.
 * - HTTP metrics endpoint.
 * - Health endpoint.
 * - Basic PromQL-style metric selection.
 */

const http = require("node:http");

class Metric {
    constructor(name, type, help) {
        if (!/^[a-zA-Z_:][a-zA-Z0-9_:]*$/.test(name)) {
            throw new Error("Invalid metric name");
        }

        if (!["counter", "gauge", "histogram"].includes(type)) {
            throw new Error("Unsupported metric type");
        }

        this.name = name;
        this.type = type;
        this.help = String(help).replace(/[\r\n]/g, " ");
        this.value = 0;
        this.count = 0;
        this.sum = 0;
    }

    inc(amount = 1) {
        if (this.type !== "counter") {
            throw new Error("inc() requires a counter");
        }

        if (!Number.isFinite(amount) || amount < 0) {
            throw new Error("Invalid counter increment");
        }

        this.value += amount;
    }

    set(value) {
        if (this.type !== "gauge") {
            throw new Error("set() requires a gauge");
        }

        if (!Number.isFinite(value)) {
            throw new Error("Invalid gauge value");
        }

        this.value = value;
    }

    observe(value) {
        if (this.type !== "histogram") {
            throw new Error("observe() requires a histogram");
        }

        if (!Number.isFinite(value) || value < 0) {
            throw new Error("Invalid histogram observation");
        }

        this.count++;
        this.sum += value;
    }

    export() {
        if (this.type === "histogram") {
            return [
                `${this.name}_count ${this.count}`,
                `${this.name}_sum ${this.sum}`
            ].join("\n");
        }

        return `${this.name} ${this.value}`;
    }
}

class MetricsRegistry {
    constructor() {
        this.metrics = new Map();
    }

    register(metric) {
        if (this.metrics.has(metric.name)) {
            throw new Error("Duplicate metric registration");
        }

        this.metrics.set(metric.name, metric);
    }

    get(name) {
        return this.metrics.get(name);
    }

    collect() {
        const output = [];

        for (const metric of this.metrics.values()) {
            output.push(`# HELP ${metric.name} ${metric.help}`);
            output.push(`# TYPE ${metric.name} ${metric.type}`);
            output.push(metric.export());
        }

        return output.join("\n") + "\n";
    }

    query(metricName) {
        const metric = this.get(metricName);

        if (!metric) {
            throw new Error("Metric not found");
        }

        return metric.export();
    }
}

const registry = new MetricsRegistry();

const requests = new Metric(
    "http_requests_total",
    "counter",
    "Total HTTP requests"
);

const connections = new Metric(
    "active_connections",
    "gauge",
    "Currently active connections"
);

const duration = new Metric(
    "request_duration_seconds",
    "histogram",
    "Request duration observations"
);

registry.register(requests);
registry.register(connections);
registry.register(duration);

requests.inc(10);
connections.set(5);
duration.observe(0.12);
duration.observe(0.25);

function sendResponse(res, status, contentType, body) {
    res.writeHead(status, {
        "Content-Type": contentType,
        "Content-Length": Buffer.byteLength(body),
        "X-Content-Type-Options": "nosniff"
    });

    res.end(body);
}

const server = http.createServer((req, res) => {
    if (req.method !== "GET") {
        return sendResponse(
            res,
            405,
            "text/plain",
            "Method not allowed\n"
        );
    }

    let pathname;

    try {
        pathname = new URL(
            req.url,
            "http://localhost"
        ).pathname;
    } catch {
        return sendResponse(
            res,
            400,
            "text/plain",
            "Invalid request\n"
        );
    }

    if (pathname === "/metrics") {
        return sendResponse(
            res,
            200,
            "text/plain; version=0.0.4; charset=utf-8",
            registry.collect()
        );
    }

    if (pathname === "/health") {
        return sendResponse(
            res,
            200,
            "text/plain",
            "OK\n"
        );
    }

    return sendResponse(
        res,
        404,
        "text/plain",
        "Not found\n"
    );
});

const PORT = Number(process.env.PORT || 8000);
const HOST = process.env.HOST || "127.0.0.1";

if (!Number.isInteger(PORT) || PORT < 1 || PORT > 65535) {
    throw new Error("Invalid PORT configuration");
}

server.listen(PORT, HOST, () => {
    console.log(`Prometheus exporter listening on ${HOST}:${PORT}`);
    console.log(`Metrics: http://${HOST}:${PORT}/metrics`);
});

server.on("error", error => {
    console.error("Server error:", error.message);
    process.exitCode = 1;
});

function shutdown() {
    server.close(error => {
        if (error) {
            console.error(error);
            process.exitCode = 1;
        }
    });
}

process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
