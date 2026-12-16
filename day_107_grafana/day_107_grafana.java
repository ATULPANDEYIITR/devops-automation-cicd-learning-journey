import java.util.*;
import java.io.*;
import java.nio.file.*;
import java.time.Instant;

/*
 * Grafana-Style Monitoring Dashboard
 *
 * Java Version: 17
 *
 * Features:
 * - Metric collection and validation
 * - Dashboard aggregation
 * - Service-level monitoring
 * - Alert evaluation
 * - CPU and memory monitoring
 * - JSON dashboard export
 */

public class GrafanaMonitoring {

    static class Metric {

        private final String timestamp;
        private final String service;

        private final double responseTime;
        private final int statusCode;

        private final double cpuUsage;
        private final double memoryUsage;

        Metric(
            String timestamp,
            String service,
            double responseTime,
            int statusCode,
            double cpuUsage,
            double memoryUsage
        ) {

            this.timestamp = timestamp;
            this.service = service;
            this.responseTime = responseTime;
            this.statusCode = statusCode;
            this.cpuUsage = cpuUsage;
            this.memoryUsage = memoryUsage;

            validate();
        }

        private void validate() {

            if (service == null || service.isBlank()) {
                throw new IllegalArgumentException(
                    "Invalid service name."
                );
            }

            try {
                Instant.parse(timestamp);
            } catch (Exception exception) {
                throw new IllegalArgumentException(
                    "Invalid timestamp."
                );
            }

            if (!Double.isFinite(responseTime) ||
                responseTime < 0) {

                throw new IllegalArgumentException(
                    "Invalid response time."
                );
            }

            if (statusCode < 100 || statusCode > 599) {
                throw new IllegalArgumentException(
                    "Invalid HTTP status."
                );
            }

            if (!Double.isFinite(cpuUsage) ||
                cpuUsage < 0 || cpuUsage > 100) {

                throw new IllegalArgumentException(
                    "Invalid CPU usage."
                );
            }

            if (!Double.isFinite(memoryUsage) ||
                memoryUsage < 0 || memoryUsage > 100) {

                throw new IllegalArgumentException(
                    "Invalid memory usage."
                );
            }
        }
    }

    static class Alert {

        String metric;
        double value;
        double threshold;
        String severity;

        Alert(
            String metric,
            double value,
            double threshold,
            String severity
        ) {
            this.metric = metric;
            this.value = value;
            this.threshold = threshold;
            this.severity = severity;
        }
    }

    static class Dashboard {

        int totalRequests;

        double averageResponseTime;
        double errorRate;
        double averageCPU;
        double averageMemory;

        Map<String, Map<String, Double>> services =
            new TreeMap<>();
    }

    static class MonitoringSystem {

        private final List<Metric> metrics = new ArrayList<>();

        private final double responseThreshold;
        private final double errorThreshold;
        private final double cpuThreshold;
        private final double memoryThreshold;

        MonitoringSystem(
            double responseThreshold,
            double errorThreshold,
            double cpuThreshold,
            double memoryThreshold
        ) {

            if (!Double.isFinite(responseThreshold) ||
                responseThreshold < 0 ||
                !Double.isFinite(errorThreshold) ||
                errorThreshold < 0 || errorThreshold > 100 ||
                !Double.isFinite(cpuThreshold) ||
                cpuThreshold < 0 || cpuThreshold > 100 ||
                !Double.isFinite(memoryThreshold) ||
                memoryThreshold < 0 || memoryThreshold > 100) {

                throw new IllegalArgumentException(
                    "Invalid monitoring thresholds."
                );
            }

            this.responseThreshold = responseThreshold;
            this.errorThreshold = errorThreshold;
            this.cpuThreshold = cpuThreshold;
            this.memoryThreshold = memoryThreshold;
        }

        public void recordMetric(Metric metric) {

            if (metric == null) {
                throw new IllegalArgumentException(
                    "Metric cannot be null."
                );
            }

            metrics.add(metric);
        }

        private double average(List<Double> values) {

            if (values.isEmpty()) {
                return 0;
            }

            return values.stream()
                .mapToDouble(Double::doubleValue)
                .average()
                .orElse(0);
        }

        public Dashboard calculateDashboard() {

            Dashboard dashboard = new Dashboard();

            dashboard.totalRequests = metrics.size();

            if (metrics.isEmpty()) {
                return dashboard;
            }

            List<Double> responses = new ArrayList<>();
            List<Double> cpus = new ArrayList<>();
            List<Double> memories = new ArrayList<>();

            long errors = 0;

            Map<String, List<Metric>> grouped =
                new TreeMap<>();

            for (Metric metric : metrics) {

                responses.add(metric.responseTime);
                cpus.add(metric.cpuUsage);
                memories.add(metric.memoryUsage);

                if (metric.statusCode >= 500) {
                    errors++;
                }

                grouped.computeIfAbsent(
                    metric.service,
                    key -> new ArrayList<>()
                ).add(metric);
            }

            dashboard.averageResponseTime =
                average(responses);

            dashboard.errorRate =
                (double) errors / metrics.size() * 100;

            dashboard.averageCPU = average(cpus);
            dashboard.averageMemory = average(memories);

            for (Map.Entry<String, List<Metric>> entry :
                 grouped.entrySet()) {

                List<Metric> records = entry.getValue();

                double response = records.stream()
                    .mapToDouble(m -> m.responseTime)
                    .average()
                    .orElse(0);

                long serviceErrors = records.stream()
                    .filter(m -> m.statusCode >= 500)
                    .count();

                double errorRate =
                    (double) serviceErrors /
                    records.size() * 100;

                Map<String, Double> values =
                    new LinkedHashMap<>();

                values.put("requests", (double) records.size());
                values.put("averageResponseTime", response);
                values.put("errorRate", errorRate);

                dashboard.services.put(
                    entry.getKey(),
                    values
                );
            }

            return dashboard;
        }

        public List<Alert> evaluateAlerts() {

            Dashboard dashboard = calculateDashboard();

            List<Alert> alerts = new ArrayList<>();

            check(
                alerts,
                "responseTime",
                dashboard.averageResponseTime,
                responseThreshold,
                "WARNING"
            );

            check(
                alerts,
                "errorRate",
                dashboard.errorRate,
                errorThreshold,
                "CRITICAL"
            );

            check(
                alerts,
                "cpuUsage",
                dashboard.averageCPU,
                cpuThreshold,
                "WARNING"
            );

            check(
                alerts,
                "memoryUsage",
                dashboard.averageMemory,
                memoryThreshold,
                "WARNING"
            );

            return alerts;
        }

        private void check(
            List<Alert> alerts,
            String metric,
            double value,
            double threshold,
            String severity
        ) {

            if (value > threshold) {
                alerts.add(
                    new Alert(
                        metric,
                        value,
                        threshold,
                        severity
                    )
                );
            }
        }

        public void displayDashboard() {

            Dashboard dashboard = calculateDashboard();

            System.out.println(
                "\n========== MONITORING DASHBOARD =========="
            );

            System.out.printf(
                "Total Requests: %d%n",
                dashboard.totalRequests
            );

            System.out.printf(
                "Average Response Time: %.2f ms%n",
                dashboard.averageResponseTime
            );

            System.out.printf(
                "Error Rate: %.2f%%%n",
                dashboard.errorRate
            );

            System.out.printf(
                "Average CPU: %.2f%%%n",
                dashboard.averageCPU
            );

            System.out.printf(
                "Average Memory: %.2f%%%n",
                dashboard.averageMemory
            );

            System.out.println("\nService Metrics:");

            dashboard.services.forEach(
                (service, values) ->
                    System.out.println(
                        service + " -> " + values
                    )
            );

            System.out.println("\n========== ACTIVE ALERTS ==========");

            List<Alert> alerts = evaluateAlerts();

            if (alerts.isEmpty()) {
                System.out.println("No active alerts.");
            }

            for (Alert alert : alerts) {

                System.out.printf(
                    "[%s] %s: %.2f > %.2f%n",
                    alert.severity,
                    alert.metric,
                    alert.value,
                    alert.threshold
                );
            }
        }

        private static String escapeJson(String value) {

            StringBuilder result = new StringBuilder();

            for (char ch : value.toCharArray()) {

                switch (ch) {

                    case '"':
                        result.append("\\\"");
                        break;

                    case '\\':
                        result.append("\\\\");
                        break;

                    case '\n':
                        result.append("\\n");
                        break;

                    case '\r':
                        result.append("\\r");
                        break;

                    case '\t':
                        result.append("\\t");
                        break;

                    default:
                        if (ch < 32) {
                            throw new IllegalArgumentException(
                                "Unsupported control character."
                            );
                        }
                        result.append(ch);
                }
            }

            return result.toString();
        }

        public void exportDashboard(String filename)
            throws IOException {

            if (filename == null || filename.isBlank()) {
                throw new IllegalArgumentException(
                    "Invalid filename."
                );
            }

            Dashboard dashboard = calculateDashboard();

            List<Alert> alerts = evaluateAlerts();

            StringBuilder json = new StringBuilder();

            json.append("{\n");
            json.append("  \"dashboard\": {\n");

            json.append("    \"totalRequests\": ")
                .append(dashboard.totalRequests).append(",\n");

            json.append("    \"averageResponseTime\": ")
                .append(dashboard.averageResponseTime).append(",\n");

            json.append("    \"errorRate\": ")
                .append(dashboard.errorRate).append(",\n");

            json.append("    \"averageCPU\": ")
                .append(dashboard.averageCPU).append(",\n");

            json.append("    \"averageMemory\": ")
                .append(dashboard.averageMemory).append(",\n");

            json.append("    \"services\": {");

            int serviceIndex = 0;

            for (var entry : dashboard.services.entrySet()) {

                if (serviceIndex++ > 0) {
                    json.append(",");
                }

                json.append("\n      \"")
                    .append(escapeJson(entry.getKey()))
                    .append("\": {");

                int metricIndex = 0;

                for (var metric : entry.getValue().entrySet()) {

                    if (metricIndex++ > 0) {
                        json.append(",");
                    }

                    json.append("\n        \"")
                        .append(escapeJson(metric.getKey()))
                        .append("\": ")
                        .append(metric.getValue());
                }

                json.append("\n      }");
            }

            if (!dashboard.services.isEmpty()) {
                json.append("\n    ");
            }

            json.append("}\n");
            json.append("  },\n");
            json.append("  \"alerts\": [");

            for (int i = 0; i < alerts.size(); i++) {

                Alert alert = alerts.get(i);

                if (i > 0) {
                    json.append(",");
                }

                json.append("\n    {")
                    .append("\"metric\":\"")
                    .append(escapeJson(alert.metric))
                    .append("\",\"value\":")
                    .append(alert.value)
                    .append(",\"threshold\":")
                    .append(alert.threshold)
                    .append(",\"severity\":\"")
                    .append(escapeJson(alert.severity))
                    .append("\"}");
            }

            if (!alerts.isEmpty()) {
                json.append("\n  ");
            }

            json.append("]\n");
            json.append("}\n");

            Path path = Path.of(filename);

            Files.writeString(
                path,
                json.toString(),
                StandardOpenOption.CREATE,
                StandardOpenOption.TRUNCATE_EXISTING,
                StandardOpenOption.WRITE
            );

            System.out.println(
                "Dashboard exported: " + filename
            );
        }
    }

    public static void main(String[] args) {

        try {

            MonitoringSystem monitoring =
                new MonitoringSystem(500, 5, 80, 85);

            Metric[] samples = {

                new Metric(
                    "2026-12-16T10:00:00Z",
                    "api-service", 120, 200, 45, 60
                ),

                new Metric(
                    "2026-12-16T10:01:00Z",
                    "api-service", 650, 500, 85, 75
                ),

                new Metric(
                    "2026-12-16T10:02:00Z",
                    "database", 300, 200, 70, 90
                ),

                new Metric(
                    "2026-12-16T10:03:00Z",
                    "database", 700, 503, 90, 95
                ),

                new Metric(
                    "2026-12-16T10:04:00Z",
                    "api-service", 250, 200, 55, 65
                )
            };

            for (Metric metric : samples) {
                monitoring.recordMetric(metric);
            }

            monitoring.displayDashboard();

            monitoring.exportDashboard(
                "grafana_dashboard.json"
            );

        } catch (Exception exception) {

            System.err.println(
                "Monitoring error: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
