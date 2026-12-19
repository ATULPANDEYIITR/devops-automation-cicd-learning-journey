// Day 113: Container Security Scanning. Java 11+.
// Metric: critical or high vulnerability count; review when signal >= 1.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_113_container_security_scanning {
    private static final double THRESHOLD = 1;
    private static final class Observation {
        final String name, scope, state, context;
        final double signal;
        Observation(String name, String scope, double signal, String state, String context) {
            if (name == null || name.isBlank() || scope == null || scope.isBlank()
                    || state == null || state.isBlank() || !Double.isFinite(signal) || signal < 0) {
                throw new IllegalArgumentException("invalid observation");
            }
            this.name = name; this.scope = scope; this.signal = signal;
            this.state = state; this.context = context;
        }
    }
    private static boolean needsAttention(Observation row) {
        return row.signal >= THRESHOLD;
    }
    public static void main(String[] args) {
        List<Observation> observations = List.of(
            new Observation("api-image", "registry/api:1.4", 3, "BLOCK", "critical package vulnerability detected"),
            new Observation("web-image", "registry/web:2.1", 0, "PASS", "no critical or high findings in sample"),
            new Observation("worker-image", "registry/worker:3.0", 1, "REVIEW", "one high finding requires triage"),
            new Observation("agent-image", "registry/agent:1.8", 0, "PASS", "base image meets the sample threshold")
        );
        Map<String, Integer> counts = new TreeMap<>();
        System.out.println("Day 113: Container Security Scanning");
        System.out.println("Metric: critical or high vulnerability count; review when signal >= " + THRESHOLD);
        for (Observation row : observations) {
            boolean review = needsAttention(row);
            counts.merge(row.state, 1, Integer::sum);
            System.out.println((review ? "[REVIEW] " : "[OK] ") + row.name + " (" +
                    row.scope + "): " + row.signal + " - " + row.context);
        }
        System.out.println("Summary by state: " + counts);
        System.out.println("A review flag requires human triage, not an automatic production action.");
    }
}
