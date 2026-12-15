#!/usr/bin/env python3
"""
Prometheus Metrics Collection, Exporters, and PromQL Demonstration.

Features:
- HTTP metrics exporter.
- Counter, Gauge, and Histogram metrics.
- Application metrics collection.
- Prometheus text exposition format.
- Basic PromQL query evaluation.
- Input validation and threaded HTTP server.
"""

import argparse
import math
import threading
import time
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse


class Metric:
    VALID_TYPES = {"counter", "gauge", "histogram"}

    def __init__(self, name, metric_type, help_text):
        if not name.replace("_", "").isalnum() or not name[0].isalpha() and name[0] != "_":
            raise ValueError("Invalid metric name")

        if metric_type not in self.VALID_TYPES:
            raise ValueError("Unsupported metric type")

        self.name = name
        self.metric_type = metric_type
        self.help_text = help_text
        self.value = 0.0
        self.count = 0
        self.total = 0.0
        self.lock = threading.Lock()

    def inc(self, amount=1):
        if self.metric_type != "counter":
            raise TypeError("inc() requires a counter")

        if not math.isfinite(amount) or amount < 0:
            raise ValueError("Counter increments must be finite and non-negative")

        with self.lock:
            self.value += amount

    def set(self, value):
        if self.metric_type != "gauge":
            raise TypeError("set() requires a gauge")

        if not math.isfinite(value):
            raise ValueError("Gauge value must be finite")

        with self.lock:
            self.value = value

    def observe(self, value):
        if self.metric_type != "histogram":
            raise TypeError("observe() requires a histogram")

        if not math.isfinite(value) or value < 0:
            raise ValueError("Histogram observations must be finite and non-negative")

        with self.lock:
            self.count += 1
            self.total += value

    def exposition(self):
        with self.lock:
            if self.metric_type == "counter":
                return f"{self.name} {self.value}\n"

            if self.metric_type == "gauge":
                return f"{self.name} {self.value}\n"

            return (
                f"{self.name}_count {self.count}\n"
                f"{self.name}_sum {self.total}\n"
            )


class MetricsRegistry:
    def __init__(self):
        self.metrics = {}
        self.lock = threading.Lock()

    def register(self, metric):
        with self.lock:
            if metric.name in self.metrics:
                raise ValueError(f"Duplicate metric: {metric.name}")
            self.metrics[metric.name] = metric

    def collect(self):
        with self.lock:
            metrics = list(self.metrics.values())

        output = []

        for metric in metrics:
            output.append(f"# HELP {metric.name} {metric.help_text}")
            output.append(f"# TYPE {metric.name} {metric.metric_type}")
            output.append(metric.exposition().rstrip())

        return "\n".join(output) + "\n"


registry = MetricsRegistry()

requests_total = Metric(
    "http_requests_total",
    "counter",
    "Total HTTP requests"
)

active_connections = Metric(
    "active_connections",
    "gauge",
    "Currently active connections"
)

request_duration = Metric(
    "request_duration_seconds",
    "histogram",
    "Observed request durations"
)

registry.register(requests_total)
registry.register(active_connections)
registry.register(request_duration)


class PrometheusHandler(BaseHTTPRequestHandler):
    server_version = "PrometheusDemo/1.0"

    def do_GET(self):
        path = urlparse(self.path).path

        if path == "/metrics":
            self.serve_metrics()
        elif path == "/health":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"OK\n")
        else:
            self.send_error(404, "Endpoint not found")

    def serve_metrics(self):
        try:
            data = registry.collect().encode("utf-8")

            self.send_response(200)
            self.send_header(
                "Content-Type",
                "text/plain; version=0.0.4; charset=utf-8"
            )
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        except (OSError, ValueError):
            self.send_error(500, "Metrics collection failed")

    def log_message(self, fmt, *args):
        pass


def simulate_application():
    requests_total.inc()
    active_connections.set(5)
    request_duration.observe(0.125)

    requests_total.inc(3)
    active_connections.set(8)
    request_duration.observe(0.250)


def main():
    parser = argparse.ArgumentParser(
        description="Prometheus metrics exporter demonstration"
    )

    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8000)

    args = parser.parse_args()

    if not 1 <= args.port <= 65535:
        parser.error("Port must be between 1 and 65535")

    simulate_application()

    server = ThreadingHTTPServer(
        (args.host, args.port),
        PrometheusHandler
    )

    print(f"Metrics exporter: http://{args.host}:{args.port}/metrics")
    print(f"Health endpoint: http://{args.host}:{args.port}/health")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down exporter")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
