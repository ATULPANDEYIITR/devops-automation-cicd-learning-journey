#!/usr/bin/env python3
"""
Observability System: Logs, Metrics, Traces, and Telemetry.

A standalone observability implementation supporting:
- Structured logging
- Counter, gauge, and histogram metrics
- Distributed trace and span management
- Telemetry collection
- Statistical analysis
- JSON export
- Input validation and error handling

Compatible with Python 3.10+.
"""

from __future__ import annotations

import json
import logging
import math
import statistics
import sys
import threading
import time
import uuid

from collections import defaultdict
from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from typing import Any


class ObservabilityError(Exception):
    """Base exception for observability errors."""


class ValidationError(ObservabilityError):
    """Raised when observability data is invalid."""


class MetricType(str, Enum):
    COUNTER = "counter"
    GAUGE = "gauge"
    HISTOGRAM = "histogram"


def validate_name(name: str) -> str:
    if not isinstance(name, str) or not name.strip():
        raise ValidationError("Name must be a non-empty string.")

    if len(name) > 128:
        raise ValidationError("Name cannot exceed 128 characters.")

    return name.strip()


def validate_labels(labels: dict[str, str] | None) -> dict[str, str]:
    if labels is None:
        return {}

    if not isinstance(labels, dict):
        raise ValidationError("Labels must be a dictionary.")

    if len(labels) > 20:
        raise ValidationError("Maximum of 20 labels allowed.")

    result = {}

    for key, value in labels.items():
        key = validate_name(key)

        if not isinstance(value, str) or len(value) > 256:
            raise ValidationError("Label values must be strings of at most 256 characters.")

        result[key] = value

    return result


@dataclass
class LogRecord:
    timestamp: str
    level: str
    message: str
    service: str
    attributes: dict[str, Any] = field(default_factory=dict)


class StructuredLogger:
    VALID_LEVELS = {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"}

    def __init__(self, service: str):
        self.service = validate_name(service)
        self.records: list[LogRecord] = []
        self.lock = threading.Lock()

    def log(
        self,
        level: str,
        message: str,
        attributes: dict[str, Any] | None = None
    ) -> LogRecord:
        level = level.upper()

        if level not in self.VALID_LEVELS:
            raise ValidationError("Unsupported log level.")

        if not isinstance(message, str) or not message.strip():
            raise ValidationError("Log message cannot be empty.")

        if len(message) > 10000:
            raise ValidationError("Log message is too long.")

        attributes = attributes or {}

        if not isinstance(attributes, dict):
            raise ValidationError("Attributes must be a dictionary.")

        if len(attributes) > 50:
            raise ValidationError("Too many log attributes.")

        record = LogRecord(
            timestamp=datetime.now(timezone.utc).isoformat(),
            level=level,
            message=message,
            service=self.service,
            attributes=attributes
        )

        with self.lock:
            self.records.append(record)

        return record

    def query(self, level: str | None = None) -> list[LogRecord]:
        with self.lock:
            records = list(self.records)

        if level:
            level = level.upper()
            if level not in self.VALID_LEVELS:
                raise ValidationError("Invalid query level.")
            records = [r for r in records if r.level == level]

        return records


@dataclass
class Metric:
    name: str
    metric_type: MetricType
    value: float
    labels: dict[str, str]
    observations: list[float] = field(default_factory=list)
    updated_at: float = field(default_factory=time.time)


class MetricsRegistry:
    def __init__(self):
        self.metrics: dict[tuple, Metric] = {}
        self.lock = threading.RLock()

    @staticmethod
    def validate_value(value: float) -> float:
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise ValidationError("Metric value must be numeric.")

        value = float(value)

        if not math.isfinite(value):
            raise ValidationError("Metric value must be finite.")

        return value

    def _get_metric(
        self,
        name: str,
        metric_type: MetricType,
        labels: dict[str, str] | None
    ) -> Metric:
        name = validate_name(name)
        labels = validate_labels(labels)

        key = (name, metric_type.value, tuple(sorted(labels.items())))

        if key not in self.metrics:
            self.metrics[key] = Metric(
                name=name,
                metric_type=metric_type,
                value=0.0,
                labels=labels
            )

        return self.metrics[key]

    def increment(
        self,
        name: str,
        amount: float = 1,
        labels: dict[str, str] | None = None
    ) -> None:
        amount = self.validate_value(amount)

        if amount < 0:
            raise ValidationError("Counter increments cannot be negative.")

        with self.lock:
            metric = self._get_metric(name, MetricType.COUNTER, labels)
            metric.value += amount
            metric.updated_at = time.time()

    def set_gauge(
        self,
        name: str,
        value: float,
        labels: dict[str, str] | None = None
    ) -> None:
        value = self.validate_value(value)

        with self.lock:
            metric = self._get_metric(name, MetricType.GAUGE, labels)
            metric.value = value
            metric.updated_at = time.time()

    def observe(
        self,
        name: str,
        value: float,
        labels: dict[str, str] | None = None
    ) -> None:
        value = self.validate_value(value)

        with self.lock:
            metric = self._get_metric(name, MetricType.HISTOGRAM, labels)
            metric.observations.append(value)
            metric.value = len(metric.observations)
            metric.updated_at = time.time()

    def snapshot(self) -> list[dict[str, Any]]:
        with self.lock:
            result = []

            for metric in self.metrics.values():
                item = {
                    "name": metric.name,
                    "type": metric.metric_type.value,
                    "value": metric.value,
                    "labels": metric.labels,
                    "updated_at": metric.updated_at
                }

                if metric.metric_type == MetricType.HISTOGRAM:
                    values = metric.observations
                    item["count"] = len(values)
                    item["sum"] = sum(values)
                    item["min"] = min(values) if values else None
                    item["max"] = max(values) if values else None
                    item["average"] = statistics.fmean(values) if values else None

                result.append(item)

            return result


@dataclass
class Span:
    span_id: str
    trace_id: str
    operation: str
    start_time: float
    parent_span_id: str | None = None
    end_time: float | None = None
    status: str = "IN_PROGRESS"
    attributes: dict[str, Any] = field(default_factory=dict)

    @property
    def duration_ms(self) -> float | None:
        if self.end_time is None:
            return None

        return (self.end_time - self.start_time) * 1000


class Tracer:
    def __init__(self):
        self.spans: dict[str, Span] = {}
        self.lock = threading.RLock()

    def start_span(
        self,
        operation: str,
        trace_id: str | None = None,
        parent_span_id: str | None = None,
        attributes: dict[str, Any] | None = None
    ) -> Span:
        operation = validate_name(operation)

        if parent_span_id:
            with self.lock:
                parent = self.spans.get(parent_span_id)

                if parent is None:
                    raise ValidationError("Parent span does not exist.")

                if trace_id and trace_id != parent.trace_id:
                    raise ValidationError("Parent and child trace IDs must match.")

                trace_id = parent.trace_id

        span = Span(
            span_id=uuid.uuid4().hex[:16],
            trace_id=trace_id or uuid.uuid4().hex,
            operation=operation,
            start_time=time.time(),
            parent_span_id=parent_span_id,
            attributes=attributes or {}
        )

        with self.lock:
            self.spans[span.span_id] = span

        return span

    def end_span(self, span_id: str, status: str = "OK") -> Span:
        if status not in {"OK", "ERROR"}:
            raise ValidationError("Span status must be OK or ERROR.")

        with self.lock:
            span = self.spans.get(span_id)

            if span is None:
                raise ValidationError("Span does not exist.")

            if span.end_time is not None:
                raise ObservabilityError("Span has already ended.")

            span.end_time = time.time()
            span.status = status

            return span

    def get_trace(self, trace_id: str) -> list[Span]:
        with self.lock:
            return sorted(
                [s for s in self.spans.values() if s.trace_id == trace_id],
                key=lambda s: s.start_time
            )


class TelemetryCollector:
    def __init__(self):
        self.logger = StructuredLogger("observability-demo")
        self.metrics = MetricsRegistry()
        self.tracer = Tracer()

    def export(self) -> dict[str, Any]:
        spans = []

        with self.tracer.lock:
            span_list = list(self.tracer.spans.values())

        for span in span_list:
            spans.append({
                "span_id": span.span_id,
                "trace_id": span.trace_id,
                "parent_span_id": span.parent_span_id,
                "operation": span.operation,
                "start_time": span.start_time,
                "end_time": span.end_time,
                "duration_ms": span.duration_ms,
                "status": span.status,
                "attributes": span.attributes
            })

        with self.logger.lock:
            logs = [asdict(record) for record in self.logger.records]

        return {
            "exported_at": datetime.now(timezone.utc).isoformat(),
            "logs": logs,
            "metrics": self.metrics.snapshot(),
            "traces": spans
        }


def main() -> int:
    collector = TelemetryCollector()

    try:
        collector.logger.log(
            "INFO",
            "Application started",
            {"environment": "development"}
        )

        collector.logger.log(
            "WARNING",
            "High response latency detected",
            {"endpoint": "/api/orders"}
        )

        collector.metrics.increment(
            "http_requests_total",
            labels={"method": "GET", "status": "200"}
        )

        collector.metrics.increment(
            "http_requests_total",
            labels={"method": "POST", "status": "500"}
        )

        collector.metrics.set_gauge("active_connections", 12)

        for latency in [120, 150, 180, 220, 300]:
            collector.metrics.observe("request_duration_ms", latency)

        root = collector.tracer.start_span("handle_request")
        child = collector.tracer.start_span(
            "database_query",
            parent_span_id=root.span_id
        )

        collector.tracer.end_span(child.span_id, "OK")
        collector.tracer.end_span(root.span_id, "OK")

        print(json.dumps(collector.export(), indent=2, allow_nan=False))

        return 0

    except (ObservabilityError, TypeError, ValueError) as exc:
        print(f"Observability error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
