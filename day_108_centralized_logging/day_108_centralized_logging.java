// Day 108: Centralized Logging learning lab.
// Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= 5.
// Compile/run: javac day_108_centralized_logging.java && java day_108_centralized_logging
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_108_centralized_logging {
    private static final double THRESHOLD = 5;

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
            new Observation("api-gateway", "production", 6, "CRITICAL", "upstream connection pool exhausted"),
            new Observation("worker-retry", "production", 4, "WARN", "retry count approaching limit"),
            new Observation("auth-failure", "production", 5, "ERROR", "token validation failures increased"),
            new Observation("health-probe", "staging", 2, "DEBUG", "readiness probe completed")
        );
        Map<String, Integer> stateCounts = new TreeMap<>();
        List<String> results = new ArrayList<>();
        for (Observation record : observations) {
            boolean review = needsAttention(record);
            stateCounts.merge(record.state, 1, Integer::sum);
            results.add((review ? "[REVIEW] " : "[OK] ") + record.name + " (" +
                    record.scope + "): " + record.signal + " - " + record.context);
        }
        System.out.println("Day 108 - Centralized Logging");
        System.out.println("Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= " + THRESHOLD);
        results.forEach(System.out::println);
        System.out.println("Summary by state: " + stateCounts);
        System.out.println("Review means investigate the evidence; it does not trigger an automated change.");
    }
}
