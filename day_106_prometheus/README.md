# Prometheus Metrics Collection, Exporters, and PromQL

## 1. Project Overview

This project demonstrates the fundamentals of Prometheus monitoring through five independent implementations:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL

The project implements a simplified monitoring system that demonstrates metric registration, collection, storage, exposition, and querying.

The objective is to understand how applications expose monitoring data and how Prometheus-compatible metrics can be collected and analyzed.

## 2. Problem Statement

Modern applications require continuous monitoring to identify performance problems, infrastructure failures, resource consumption, and service availability.

Prometheus addresses these requirements through a time-series monitoring architecture.

The project demonstrates three fundamental metric types:

### Counter

A counter represents a cumulative value that increases over time.

Example:

http_requests_total 10

Typical applications:
- HTTP request totals.
- Successful transactions.
- Error counts.
- Processed messages.

Counters should not decrease during normal operation.

### Gauge

A gauge represents a value that can increase or decrease.

Example:

active_connections 5

Typical applications:
- Active connections.
- Memory consumption.
- CPU utilization.
- Queue size.

### Histogram

A histogram measures the distribution of observed values.

Example:

request_duration_seconds_count 2
request_duration_seconds_sum 0.37

Typical applications:
- HTTP response latency.
- Database query duration.
- Request processing time.
- Resource utilization measurements.

A production Prometheus histogram also exposes bucket counters ending in _bucket, including a cumulative +Inf bucket. The demonstration implementations provide the count and sum components.

## 3. Architecture

Application
    |
    v
Metric Instrumentation
    |
    v
Metrics Registry
    |
    v
Metrics Exporter
    |
    v
HTTP /metrics Endpoint
    |
    v
Prometheus Server
    |
    v
Time-Series Database
    |
    v
PromQL Queries
    |
    v
Grafana Dashboards and Alerts

The application exposes metrics through an HTTP endpoint.

Prometheus periodically scrapes that endpoint and stores collected samples in its time-series database.

PromQL provides the query language used to analyze the collected data.

## 4. Implementation Details

### Python

File: prometheus_metrics.py

Features:
- Custom metric classes.
- Counter, Gauge, and Histogram.
- Thread-safe metric updates.
- Metrics registry.
- HTTP metrics exporter.
- Health endpoint.
- Input validation.
- Command-line configuration.

Run:

python prometheus_metrics.py

Custom port:

python prometheus_metrics.py --port 8000

Access:

http://127.0.0.1:8000/metrics

http://127.0.0.1:8000/health

### JavaScript

File: prometheus_metrics.js

Requirements:
- Node.js 18 or later.

Features:
- Native HTTP server.
- Map-based metric registry.
- Counter, Gauge, and Histogram.
- Metrics exposition.
- Endpoint validation.
- Graceful shutdown.

Run:

node prometheus_metrics.js

Custom configuration:

Windows PowerShell:

$env:PORT=8001
$env:HOST="127.0.0.1"
node prometheus_metrics.js

Access:

http://127.0.0.1:8001/metrics

### C++17

File: prometheus_metrics.cpp

Features:
- Object-oriented metric implementation.
- Enum-based metric types.
- Mutex-protected updates.
- Metric registry.
- Exception handling.
- Prometheus text exposition.

Compile:

g++ -std=c++17 -O2 -Wall -Wextra -pedantic prometheus_metrics.cpp -o prometheus_metrics

Run:

./prometheus_metrics

Windows:

.\prometheus_metrics.exe

The C++ implementation demonstrates metric generation and collection without requiring an external HTTP library.

### Java 17

File: PrometheusMetrics.java

Features:
- Enum-based metric classification.
- Concurrent numeric accumulators.
- Atomic gauge updates.
- LinkedHashMap registry.
- Input validation.
- Metric exposition.

Compile:

javac PrometheusMetrics.java

Run:

java PrometheusMetrics

The Java implementation demonstrates thread-safe metric updates and registry management.

### PostgreSQL

File: prometheus_metrics.sql

Requirements:
- PostgreSQL 14 or later.

Features:
- Monitoring schema.
- Metric registry.
- Metric sample storage.
- Foreign key constraints.
- Metric validation.
- Indexed time-series queries.
- Aggregation views.
- Stored procedures.
- Time-range filtering.

Execute:

psql -U postgres -d monitoring_db -f prometheus_metrics.sql

The script creates the monitoring schema and example metrics.

Important: The database implementation is a simplified metric storage demonstration. It does not implement Prometheus remote-write compatibility or replace the Prometheus time-series database.

## 5. Prometheus Configuration

The Python HTTP exporter can be scraped directly by Prometheus.

Create a configuration file named prometheus.yml:

global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:
  - job_name: application
    metrics_path: /metrics
    static_configs:
      - targets:
          - 127.0.0.1:8000

Start Prometheus:

prometheus --config.file=prometheus.yml

Open the Prometheus web interface:

http://localhost:9090

The exporter must be running before Prometheus can successfully scrape its metrics.

For Docker-based deployments, use a network-reachable service name instead of assuming that 127.0.0.1 identifies the host machine.

## 6. PromQL Queries

PromQL is the Prometheus Query Language.

It supports instant-vector queries, range-vector queries, aggregation, functions, and arithmetic operations.

### Select all HTTP requests

http_requests_total

### Calculate request rate

rate(http_requests_total[5m])

### Calculate the total increase in requests

increase(http_requests_total[1h])

### Calculate average observed request duration

rate(request_duration_seconds_sum[5m])
/
rate(request_duration_seconds_count[5m])

### Find active connections

active_connections

### Calculate average CPU usage

avg(rate(process_cpu_seconds_total[5m]))

### Find the highest request rate

topk(5, rate(http_requests_total[5m]))

These are actual PromQL query examples for appropriately instrumented and scraped metrics.

The custom query methods in the demonstration implementations perform metric selection rather than implementing the complete PromQL grammar.

## 7. Exporters

Exporters expose metrics from systems that do not directly provide Prometheus-compatible instrumentation.

Common exporters include:

### Node Exporter

Collects operating system and hardware metrics.

Examples:
- CPU utilization.
- Memory usage.
- Disk activity.
- Filesystem capacity.
- Network statistics.

### Blackbox Exporter

Monitors external endpoints.

Examples:
- HTTP availability.
- DNS resolution.
- TCP connectivity.
- ICMP reachability.
- TLS certificate information.

### PostgreSQL Exporter

Collects PostgreSQL database metrics.

Examples:
- Database connections.
- Transaction activity.
- Database statistics.
- Cache performance.
- Replication information.

### cAdvisor

Collects container resource metrics.

Examples:
- CPU consumption.
- Memory usage.
- Container network activity.
- Container resource statistics.

## 8. Validation and Security

The implementations include validation for:

- Metric names.
- Metric types.
- Duplicate registration.
- Counter increments.
- Gauge values.
- Histogram observations.
- Invalid metric values.
- HTTP methods.
- HTTP endpoint paths.
- Database constraints.
- SQL query time ranges.

Production deployment should also include:

- Authentication and authorization.
- TLS encryption.
- Network access restrictions.
- Firewall configuration.
- Scrape endpoint protection.
- Appropriate retention policies.
- Resource and cardinality limits.
- Monitoring of Prometheus itself.

Prometheus exporters should not expose sensitive application information.

Avoid placing passwords, API keys, personal information, or other secrets in metric labels.

High-cardinality labels can significantly increase storage consumption and query costs.

## 9. Testing

### Python

Run:

python prometheus_metrics.py

Open:

http://127.0.0.1:8000/metrics

Expected metric names:

http_requests_total
active_connections
request_duration_seconds_count
request_duration_seconds_sum

### JavaScript

Run:

node prometheus_metrics.js

Open:

http://127.0.0.1:8000/metrics

### C++17

Compile and execute:

g++ -std=c++17 -O2 prometheus_metrics.cpp -o prometheus_metrics

./prometheus_metrics

### Java 17

Compile and execute:

javac PrometheusMetrics.java

java PrometheusMetrics

### PostgreSQL

Execute:

psql -U postgres -d monitoring_db -f prometheus_metrics.sql

Verify:

SELECT * FROM monitoring.metric_registry;

SELECT * FROM monitoring.metric_summary;

SELECT *
FROM monitoring.query_metric('http_requests_total');

## 10. Complexity Analysis

Let:

n = Number of registered metrics.

m = Number of stored metric samples.

### Metric Operations

| Operation | Average Complexity |
|---|---|
| Counter increment | O(1) |
| Gauge update | O(1) |
| Histogram observation | O(1) |
| Metric registration | O(1) average with hash-based registries |
| Metric lookup | O(1) average |
| Metrics collection | O(n) |
| Metric exposition | O(n) |

The C++ and Java implementations use ordered or insertion-ordered registries, so registry lookup and registration characteristics depend on the underlying data structure.

### Database Operations

| Operation | Complexity |
|---|---|
| Metric lookup | O(log n) with an appropriate index |
| Sample insertion | O(log m) for indexed insertion, excluding storage overhead |
| Metric aggregation | O(k) for k matching samples |
| Time-range filtering | Index-dependent |
| Summary generation | Proportional to matching samples |

Database query performance depends on data volume, index selectivity, retention, and query execution plans.

## 11. Technical Considerations

### Pull-Based Monitoring

Prometheus normally uses a pull-based monitoring model.

The Prometheus server periodically requests metrics from configured targets.

### Scrape Interval

The scrape interval determines how frequently Prometheus collects metrics.

A shorter interval provides more frequent observations but increases collection and storage overhead.

### Time-Series Identification

A Prometheus time series is identified by its metric name and complete set of labels.

For example:

http_requests_total{method="GET",status="200"}

### Metric Cardinality

Each unique combination of label values creates a separate time series.

Unbounded labels such as user IDs and request IDs should be avoided.

### Histograms and Percentiles

Production Prometheus histograms use cumulative buckets.

For example, a 95th percentile latency query can use:

histogram_quantile(
    0.95,
    sum by (le) (
        rate(http_request_duration_seconds_bucket[5m])
    )
)

The demonstration histogram implementations do not provide bucket-level percentile calculations.

### Monitoring and Alerting

Prometheus supports alerting through Prometheus alerting rules and Alertmanager.

Example:

groups:
  - name: application-alerts
    rules:
      - alert: HighRequestRate
        expr: rate(http_requests_total[5m]) > 100
        for: 2m
        labels:
          severity: warning
        annotations:
          summary: Application request rate is high

## 12. Learning Outcomes

After completing this project, developers should understand:

1. Prometheus monitoring architecture.
2. Metric instrumentation.
3. Counter, Gauge, and Histogram behavior.
4. Metrics registry design.
5. Prometheus exposition format.
6. HTTP metrics exporters.
7. Prometheus scrape configuration.
8. Exporter architecture.
9. PromQL query fundamentals.
10. Time-series database design.
11. Monitoring performance considerations.
12. Metrics security and cardinality management.

## 13. Future Extensions

Possible production-oriented extensions include:

- Native Prometheus client libraries.
- Complete histogram bucket support.
- Summary metrics.
- Label-based metric registration.
- Prometheus recording rules.
- Alertmanager integration.
- Grafana dashboards.
- Node Exporter integration.
- PostgreSQL Exporter integration.
- Docker Compose deployment.
- Kubernetes ServiceMonitor configuration.
- OpenTelemetry integration.
- Remote Write support.
- Metric retention and downsampling.
- Automated integration tests.

## 14. Conclusion

This project provides independent implementations of fundamental Prometheus monitoring concepts across five technologies.

It demonstrates how applications generate metrics, expose monitoring data, store observations, and perform metric queries.

The examples provide a foundation for developing production monitoring systems using Prometheus, PromQL, exporters, and Grafana.
