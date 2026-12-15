import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.atomic.DoubleAdder;
import java.util.concurrent.atomic.LongAdder;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;

public class PrometheusMetrics {

    enum MetricType {
        COUNTER,
        GAUGE,
        HISTOGRAM
    }

    static class Metric {

        private static final Pattern VALID_NAME =
            Pattern.compile("^[a-zA-Z_:][a-zA-Z0-9_:]*$");

        private final String name;
        private final String help;
        private final MetricType type;

        private final DoubleAdder counter = new DoubleAdder();
        private final AtomicReference<Double> gauge =
            new AtomicReference<>(0.0);

        private final DoubleAdder sum = new DoubleAdder();
        private final LongAdder count = new LongAdder();

        Metric(String name, MetricType type, String help) {

            if (name == null || !VALID_NAME.matcher(name).matches()) {
                throw new IllegalArgumentException("Invalid metric name");
            }

            if (type == null || help == null ||
                help.contains("\n") || help.contains("\r")) {
                throw new IllegalArgumentException("Invalid metric configuration");
            }

            this.name = name;
            this.type = type;
            this.help = help;
        }

        void increment(double amount) {

            if (type != MetricType.COUNTER) {
                throw new IllegalStateException("Not a counter");
            }

            if (!Double.isFinite(amount) || amount < 0) {
                throw new IllegalArgumentException("Invalid increment");
            }

            counter.add(amount);
        }

        void set(double value) {

            if (type != MetricType.GAUGE) {
                throw new IllegalStateException("Not a gauge");
            }

            if (!Double.isFinite(value)) {
                throw new IllegalArgumentException("Invalid gauge value");
            }

            gauge.set(value);
        }

        void observe(double value) {

            if (type != MetricType.HISTOGRAM) {
                throw new IllegalStateException("Not a histogram");
            }

            if (!Double.isFinite(value) || value < 0) {
                throw new IllegalArgumentException("Invalid observation");
            }

            sum.add(value);
            count.increment();
        }

        String export() {

            if (type == MetricType.HISTOGRAM) {
                return name + "_count " + count.sum() + "\n"
                     + name + "_sum " + sum.sum() + "\n";
            }

            double value = type == MetricType.COUNTER
                ? counter.sum()
                : gauge.get();

            return name + " " + value + "\n";
        }

        String getName() {
            return name;
        }

        String getHelp() {
            return help;
        }

        String getType() {
            return type.name().toLowerCase();
        }
    }

    static class MetricsRegistry {

        private final Map<String, Metric> metrics =
            new LinkedHashMap<>();

        public synchronized void register(Metric metric) {

            if (metrics.containsKey(metric.getName())) {
                throw new IllegalArgumentException("Duplicate metric");
            }

            metrics.put(metric.getName(), metric);
        }

        public synchronized String collect() {

            StringBuilder output = new StringBuilder();

            for (Metric metric : metrics.values()) {

                output.append("# HELP ")
                    .append(metric.getName())
                    .append(" ")
                    .append(metric.getHelp())
                    .append("\n");

                output.append("# TYPE ")
                    .append(metric.getName())
                    .append(" ")
                    .append(metric.getType())
                    .append("\n");

                output.append(metric.export());
            }

            return output.toString();
        }

        public synchronized String query(String name) {

            Metric metric = metrics.get(name);

            if (metric == null) {
                throw new IllegalArgumentException("Metric not found");
            }

            return metric.export();
        }
    }

    public static void main(String[] args) {

        try {

            MetricsRegistry registry = new MetricsRegistry();

            Metric requests = new Metric(
                "http_requests_total",
                MetricType.COUNTER,
                "Total HTTP requests"
            );

            Metric connections = new Metric(
                "active_connections",
                MetricType.GAUGE,
                "Currently active connections"
            );

            Metric duration = new Metric(
                "request_duration_seconds",
                MetricType.HISTOGRAM,
                "Request duration observations"
            );

            registry.register(requests);
            registry.register(connections);
            registry.register(duration);

            requests.increment(10);
            connections.set(5);

            duration.observe(0.12);
            duration.observe(0.25);

            System.out.println("# Prometheus Metrics Export");
            System.out.print(registry.collect());

            System.out.println("\n# Metric Query");
            System.out.print(registry.query("http_requests_total"));

        } catch (IllegalArgumentException |
                 IllegalStateException exception) {

            System.err.println("Error: " + exception.getMessage());
            System.exit(1);
        }
    }
}
