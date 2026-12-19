// Day 109: Distributed Tracing learning lab.
// Metric: span duration in milliseconds; review when signal >= 500.
// Compile/run: javac day_109_distributed_tracing.java && java day_109_distributed_tracing
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_109_distributed_tracing {
    private static final double THRESHOLD = 500;

    private static final class Observation {
        final String name, scope, state, context;
        final double signal;
        Observation(String name, String scope, double signal, String state, String context) {
            if (name == null || name.isBlank() || scope == null || scope.isBlank()
                    || state == null || state.isBlank() || !Double.isFinite(signal) || signal < 0) {
                throw new IllegalArgumentException("invalid observation");
            }
            this.name = name;
            this.scope = scope;
            this.signal = signal;
            this.state = state;
            this.context = context;
        }
    }

    private static boolean needsAttention(Observation record) {
        return record.signal >= THRESHOLD;
    }

    public static void main(String[] args) {
        List<Observation> observations = List.of(
            new Observation("checkout-trace", "checkout-service", 920, "SLOW", "database span dominates end-to-end latency"),
            new Observation("catalog-trace", "catalog-service", 180, "OK", "cache hit; short service span"),
            new Observation("payment-trace", "payment-service", 640, "SLOW", "external provider call is slow"),
            new Observation("profile-trace", "profile-service", 410, "WATCH", "near the latency objective")
        );
        Map<String, Integer> stateCounts = new TreeMap<>();
        List<String> results = new ArrayList<>();
        for (Observation record : observations) {
            boolean review = needsAttention(record);
            stateCounts.merge(record.state, 1, Integer::sum);
            results.add((review ? "[REVIEW] " : "[OK] ") + record.name + " (" +
                    record.scope + "): " + record.signal + " - " + record.context);
        }
        System.out.println("Day 109 - Distributed Tracing");
        System.out.println("Metric: span duration in milliseconds; review when signal >= " + THRESHOLD);
        results.forEach(System.out::println);
        System.out.println("Summary by state: " + stateCounts);
        System.out.println("Review means investigate the evidence; it does not trigger an automated change.");
    }
}
