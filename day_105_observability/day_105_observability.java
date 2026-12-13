import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicReference;
import java.util.stream.Collectors;

public class ObservabilitySystem {

    static class ObservabilityException extends RuntimeException {
        ObservabilityException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ObservabilityException {
        ValidationException(String message) {
            super(message);
        }
    }

    static String validateName(String name) {
        if (name == null || name.isBlank() || name.length() > 128) {
            throw new ValidationException("Invalid name.");
        }

        return name.trim();
    }

    static double validateValue(double value) {
        if (!Double.isFinite(value)) {
            throw new ValidationException("Metric must be finite.");
        }

        return value;
    }

    static Map<String, String> validateLabels(
        Map<String, String> labels
    ) {
        Objects.requireNonNull(labels, "Labels cannot be null.");

        if (labels.size() > 20) {
            throw new ValidationException("Too many labels.");
        }

        Map<String, String> result = new LinkedHashMap<>();

        labels.forEach((key, value) -> {
            validateName(key);

            if (value == null || value.length() > 256) {
                throw new ValidationException("Invalid label value.");
            }

            result.put(key, value);
        });

        return Map.copyOf(result);
    }

    record LogRecord(
        Instant timestamp,
        String level,
        String message,
        String service,
        Map<String, String> attributes
    ) {}

    static class StructuredLogger {

        private static final List<String> LEVELS = List.of(
            "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
        );

        private final String service;

        private final CopyOnWriteArrayList<LogRecord> records =
            new CopyOnWriteArrayList<>();

        StructuredLogger(String service) {
            this.service = validateName(service);
        }

        LogRecord log(
            String level,
            String message,
            Map<String, String> attributes
        ) {
            if (level == null) {
                throw new ValidationException("Log level is required.");
            }

            level = level.toUpperCase();

            if (!LEVELS.contains(level)) {
                throw new ValidationException("Invalid log level.");
            }

            if (
                message == null ||
                message.isBlank() ||
                message.length() > 10000
            ) {
                throw new ValidationException("Invalid log message.");
            }

            if (attributes == null || attributes.size() > 50) {
                throw new ValidationException("Invalid log attributes.");
            }

            LogRecord record = new LogRecord(
                Instant.now(),
                level,
                message,
                service,
                Map.copyOf(attributes)
            );

            records.add(record);

            return record;
        }

        List<LogRecord> query(String level) {
            if (level == null) {
                return List.copyOf(records);
            }

            String requested = level.toUpperCase();

            if (!LEVELS.contains(requested)) {
                throw new ValidationException("Invalid query level.");
            }

            return records.stream()
                .filter(record -> record.level().equals(requested))
                .toList();
        }
    }

    enum MetricType {
        COUNTER,
        GAUGE,
        HISTOGRAM
    }

    record MetricKey(
        String name,
        MetricType type,
        Map<String, String> labels
    ) {}

    static class Metric {

        final MetricKey key;

        private double value;

        private final List<Double> observations =
            new ArrayList<>();

        private Instant updatedAt = Instant.now();

        Metric(MetricKey key) {
            this.key = key;
        }

        synchronized void increment(double amount) {
            value += amount;
            updatedAt = Instant.now();
        }

        synchronized void set(double newValue) {
            value = newValue;
            updatedAt = Instant.now();
        }

        synchronized void observe(double observation) {
            observations.add(observation);
            value = observations.size();
            updatedAt = Instant.now();
        }

        synchronized Map<String, Object> snapshot() {
            Map<String, Object> result = new LinkedHashMap<>();

            result.put("name", key.name());
            result.put("type", key.type());
            result.put("value", value);
            result.put("labels", key.labels());
            result.put("updatedAt", updatedAt);

            if (key.type() == MetricType.HISTOGRAM) {
                int count = observations.size();

                double sum = observations.stream()
                    .mapToDouble(Double::doubleValue)
                    .sum();

                result.put("count", count);
                result.put("sum", sum);

                result.put(
                    "min",
                    count == 0 ? null :
                        observations.stream()
                            .mapToDouble(Double::doubleValue)
                            .min().orElseThrow()
                );

                result.put(
                    "max",
                    count == 0 ? null :
                        observations.stream()
                            .mapToDouble(Double::doubleValue)
                            .max().orElseThrow()
                );

                result.put(
                    "average",
                    count == 0 ? null : sum / count
                );
            }

            return result;
        }
    }

    static class MetricsRegistry {

        private final ConcurrentHashMap<MetricKey, Metric> metrics =
            new ConcurrentHashMap<>();

        private Metric getMetric(
            String name,
            MetricType type,
            Map<String, String> labels
        ) {
            MetricKey key = new MetricKey(
                validateName(name),
                type,
                validateLabels(labels)
            );

            return metrics.computeIfAbsent(
                key,
                Metric::new
            );
        }

        void increment(
            String name,
            double amount,
            Map<String, String> labels
        ) {
            validateValue(amount);

            if (amount < 0) {
                throw new ValidationException(
                    "Counter increments cannot be negative."
                );
            }

            getMetric(name, MetricType.COUNTER, labels)
                .increment(amount);
        }

        void setGauge(
            String name,
            double value,
            Map<String, String> labels
        ) {
            validateValue(value);

            getMetric(name, MetricType.GAUGE, labels)
                .set(value);
        }

        void observe(
            String name,
            double value,
            Map<String, String> labels
        ) {
            validateValue(value);

            getMetric(name, MetricType.HISTOGRAM, labels)
                .observe(value);
        }

        List<Map<String, Object>> snapshot() {
            return metrics.values().stream()
                .map(Metric::snapshot)
                .toList();
        }
    }

    static class Span {

        final String spanId;
        final String traceId;
        final String parentSpanId;
        final String operation;
        final long startTime;

        final Map<String, String> attributes;

        private final AtomicReference<Long> endTime =
            new AtomicReference<>(null);

        private volatile String status = "IN_PROGRESS";

        Span(
            String spanId,
            String traceId,
            String parentSpanId,
            String operation,
            Map<String, String> attributes
        ) {
            this.spanId = spanId;
            this.traceId = traceId;
            this.parentSpanId = parentSpanId;
            this.operation = operation;
            this.attributes = Map.copyOf(attributes);
            this.startTime = System.nanoTime();
        }

        void end(String newStatus) {
            if (!List.of("OK", "ERROR").contains(newStatus)) {
                throw new ValidationException("Invalid span status.");
            }

            long endingTime = System.nanoTime();

            if (!endTime.compareAndSet(null, endingTime)) {
                throw new ObservabilityException(
                    "Span has already ended."
                );
            }

            status = newStatus;
        }

        Long durationMs() {
            Long endingTime = endTime.get();

            if (endingTime == null) {
                return null;
            }

            return (endingTime - startTime) / 1_000_000L;
        }

        Map<String, Object> snapshot() {
            Map<String, Object> result = new LinkedHashMap<>();

            result.put("spanId", spanId);
            result.put("traceId", traceId);
            result.put("parentSpanId", parentSpanId);
            result.put("operation", operation);
            result.put("status", status);
            result.put("durationMs", durationMs());
            result.put("attributes", attributes);

            return result;
        }
    }

    static class Tracer {

        private final ConcurrentHashMap<String, Span> spans =
            new ConcurrentHashMap<>();

        Span startSpan(
            String operation,
            String traceId,
            String parentSpanId,
            Map<String, String> attributes
        ) {
            validateName(operation);

            if (attributes == null) {
                throw new ValidationException("Attributes are required.");
            }

            if (parentSpanId != null) {
                Span parent = spans.get(parentSpanId);

                if (parent == null) {
                    throw new ValidationException(
                        "Parent span does not exist."
                    );
                }

                if (
                    traceId != null &&
                    !traceId.equals(parent.traceId)
                ) {
                    throw new ValidationException("Trace ID mismatch.");
                }

                traceId = parent.traceId;
            }

            if (traceId == null) {
                traceId = UUID.randomUUID().toString().replace("-", "");
            }

            Span span = new Span(
                UUID.randomUUID().toString().substring(0, 16),
                traceId,
                parentSpanId,
                operation,
                attributes
            );

            Span existing = spans.putIfAbsent(span.spanId, span);

            if (existing != null) {
                throw new ObservabilityException("Span ID collision.");
            }

            return span;
        }

        void endSpan(String spanId, String status) {
            Span span = spans.get(spanId);

            if (span == null) {
                throw new ValidationException("Span does not exist.");
            }

            span.end(status);
        }

        List<Map<String, Object>> getTrace(String traceId) {
            return spans.values().stream()
                .filter(span -> span.traceId.equals(traceId))
                .sorted(Comparator.comparingLong(span -> span.startTime))
                .map(Span::snapshot)
                .toList();
        }

        List<Map<String, Object>> snapshot() {
            return spans.values().stream()
                .map(Span::snapshot)
                .toList();
        }
    }

    static class TelemetryCollector {

        final StructuredLogger logger =
            new StructuredLogger("observability-demo");

        final MetricsRegistry metrics =
            new MetricsRegistry();

        final Tracer tracer =
            new Tracer();

        Map<String, Object> export() {
            Map<String, Object> result = new LinkedHashMap<>();

            result.put("exportedAt", Instant.now());
            result.put("logs", logger.query(null));
            result.put("metrics", metrics.snapshot());
            result.put("traces", tracer.snapshot());

            return result;
        }
    }

    public static void main(String[] args) {

        try {
            TelemetryCollector collector = new TelemetryCollector();

            collector.logger.log(
                "INFO",
                "Application started",
                Map.of("environment", "development")
            );

            collector.logger.log(
                "WARNING",
                "High response latency detected",
                Map.of("endpoint", "/api/orders")
            );

            collector.metrics.increment(
                "http_requests_total",
                1,
                Map.of("method", "GET", "status", "200")
            );

            collector.metrics.increment(
                "http_requests_total",
                1,
                Map.of("method", "POST", "status", "500")
            );

            collector.metrics.setGauge(
                "active_connections",
                12,
                Map.of()
            );

            for (double latency : List.of(120, 150, 180, 220, 300)) {
                collector.metrics.observe(
                    "request_duration_ms",
                    latency,
                    Map.of()
                );
            }

            Span root = collector.tracer.startSpan(
                "handle_request",
                null,
                null,
                Map.of()
            );

            Span child = collector.tracer.startSpan(
                "database_query",
                null,
                root.spanId,
                Map.of()
            );

            collector.tracer.endSpan(child.spanId, "OK");
            collector.tracer.endSpan(root.spanId, "OK");

            System.out.println("OBSERVABILITY REPORT");
            System.out.println("====================");

            System.out.println("\nLOGS");

            collector.logger.query(null).forEach(System.out::println);

            System.out.println("\nMETRICS");

            collector.metrics.snapshot().forEach(System.out::println);

            System.out.println("\nTRACES");

            collector.tracer.snapshot().forEach(System.out::println);

        } catch (ObservabilityException | IllegalArgumentException error) {
            System.err.println(
                "Observability error: " + error.getMessage()
            );

            System.exitCode = 1;
        }
    }
}
