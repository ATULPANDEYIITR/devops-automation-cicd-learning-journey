"""
Grafana-Style Monitoring Dashboard and Alerting System
Python 3

Features:
- Metric collection and validation
- Dashboard visualization data
- Average response time
- Error rate calculation
- CPU and memory monitoring
- Threshold-based alerts
- Alert severity classification
- JSON dashboard export
"""

import json
import logging
import statistics
from dataclasses import dataclass, asdict
from datetime import datetime, timezone
from typing import List, Dict, Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

LOGGER = logging.getLogger("monitoring")


@dataclass
class Metric:
    timestamp: str
    service: str
    response_time_ms: float
    status_code: int
    cpu_usage: float
    memory_usage: float

    def validate(self):
        if not self.service or not self.service.strip():
            raise ValueError("Service name cannot be empty.")

        if self.response_time_ms < 0:
            raise ValueError("Response time cannot be negative.")

        if not 100 <= self.status_code <= 599:
            raise ValueError("Invalid HTTP status code.")

        if not 0 <= self.cpu_usage <= 100:
            raise ValueError("CPU usage must be between 0 and 100.")

        if not 0 <= self.memory_usage <= 100:
            raise ValueError("Memory usage must be between 0 and 100.")


@dataclass
class Alert:
    service: str
    metric: str
    value: float
    threshold: float
    severity: str
    message: str


class MonitoringSystem:

    def __init__(
        self,
        response_threshold=500.0,
        error_threshold=5.0,
        cpu_threshold=80.0,
        memory_threshold=85.0
    ):
        thresholds = [
            response_threshold,
            error_threshold,
            cpu_threshold,
            memory_threshold
        ]

        if any(value < 0 for value in thresholds):
            raise ValueError("Thresholds cannot be negative.")

        if error_threshold > 100 or cpu_threshold > 100:
            raise ValueError("Percentage thresholds cannot exceed 100.")

        if memory_threshold > 100:
            raise ValueError("Memory threshold cannot exceed 100.")

        self.thresholds = {
            "response_time": response_threshold,
            "error_rate": error_threshold,
            "cpu_usage": cpu_threshold,
            "memory_usage": memory_threshold
        }

        self.metrics: List[Metric] = []

    def record_metric(self, metric: Metric):
        metric.validate()
        self.metrics.append(metric)

    def calculate_dashboard(self) -> Dict[str, Any]:

        if not self.metrics:
            return {
                "total_requests": 0,
                "average_response_time_ms": 0,
                "error_rate_percent": 0,
                "average_cpu_usage": 0,
                "average_memory_usage": 0,
                "services": {}
            }

        total = len(self.metrics)

        average_response = statistics.fmean(
            m.response_time_ms for m in self.metrics
        )

        errors = sum(
            1 for m in self.metrics if m.status_code >= 500
        )

        error_rate = (errors / total) * 100

        average_cpu = statistics.fmean(
            m.cpu_usage for m in self.metrics
        )

        average_memory = statistics.fmean(
            m.memory_usage for m in self.metrics
        )

        services = {}

        for metric in self.metrics:
            services.setdefault(metric.service, []).append(metric)

        service_data = {}

        for name, records in services.items():
            service_data[name] = {
                "requests": len(records),
                "average_response_time_ms": round(
                    statistics.fmean(
                        r.response_time_ms for r in records
                    ), 2
                ),
                "error_rate_percent": round(
                    sum(r.status_code >= 500 for r in records)
                    / len(records) * 100,
                    2
                )
            }

        return {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "total_requests": total,
            "average_response_time_ms": round(average_response, 2),
            "error_rate_percent": round(error_rate, 2),
            "average_cpu_usage": round(average_cpu, 2),
            "average_memory_usage": round(average_memory, 2),
            "services": service_data
        }

    def evaluate_alerts(self) -> List[Alert]:

        dashboard = self.calculate_dashboard()
        alerts = []

        checks = [
            (
                "response_time",
                dashboard["average_response_time_ms"],
                self.thresholds["response_time"],
                "WARNING"
            ),
            (
                "error_rate",
                dashboard["error_rate_percent"],
                self.thresholds["error_rate"],
                "CRITICAL"
            ),
            (
                "cpu_usage",
                dashboard["average_cpu_usage"],
                self.thresholds["cpu_usage"],
                "WARNING"
            ),
            (
                "memory_usage",
                dashboard["average_memory_usage"],
                self.thresholds["memory_usage"],
                "WARNING"
            )
        ]

        for name, value, threshold, severity in checks:
            if value > threshold:
                alerts.append(
                    Alert(
                        service="system",
                        metric=name,
                        value=value,
                        threshold=threshold,
                        severity=severity,
                        message=(
                            f"{name} exceeded threshold: "
                            f"{value} > {threshold}"
                        )
                    )
                )

        return alerts

    def export_dashboard(self, filename="grafana_dashboard.json"):

        dashboard = self.calculate_dashboard()

        alerts = [
            asdict(alert)
            for alert in self.evaluate_alerts()
        ]

        output = {
            "dashboard": dashboard,
            "alerts": alerts
        }

        with open(filename, "w", encoding="utf-8") as file:
            json.dump(output, file, indent=4)

        LOGGER.info("Dashboard exported to %s", filename)

    def display_dashboard(self):

        dashboard = self.calculate_dashboard()

        print("\n========== MONITORING DASHBOARD ==========")

        for key, value in dashboard.items():
            print(f"{key}: {value}")

        print("\n========== ACTIVE ALERTS ==========")

        alerts = self.evaluate_alerts()

        if not alerts:
            print("No active alerts.")
        else:
            for alert in alerts:
                print(
                    f"[{alert.severity}] {alert.message}"
                )


def main():

    monitoring = MonitoringSystem(
        response_threshold=500,
        error_threshold=5,
        cpu_threshold=80,
        memory_threshold=85
    )

    sample_data = [
        Metric("2026-12-16T10:00:00Z", "api-service",
               120, 200, 45, 60),

        Metric("2026-12-16T10:01:00Z", "api-service",
               650, 500, 85, 75),

        Metric("2026-12-16T10:02:00Z", "database",
               300, 200, 70, 90),

        Metric("2026-12-16T10:03:00Z", "database",
               700, 503, 90, 95),

        Metric("2026-12-16T10:04:00Z", "api-service",
               250, 200, 55, 65)
    ]

    try:
        for metric in sample_data:
            monitoring.record_metric(metric)

        monitoring.display_dashboard()
        monitoring.export_dashboard()

    except (ValueError, OSError) as error:
        LOGGER.error("Monitoring failure: %s", error)


if __name__ == "__main__":
    main()
