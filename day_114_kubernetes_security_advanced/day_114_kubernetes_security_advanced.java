// Day 114: Kubernetes Security Advanced. Java 11+.
// Metric: admission or runtime policy violation count; review when signal >= 1.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_114_kubernetes_security_advanced {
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
            new Observation("privileged-pod", "payments-namespace", 2, "DENY", "privileged container and host namespace requested"),
            new Observation("restricted-pod", "catalog-namespace", 0, "ALLOW", "restricted security context satisfies policy"),
            new Observation("unbounded-workload", "batch-namespace", 1, "DENY", "resource limits are missing"),
            new Observation("signed-image", "platform-namespace", 0, "ALLOW", "image signature and identity are accepted")
        );
        Map<String, Integer> counts = new TreeMap<>();
        System.out.println("Day 114: Kubernetes Security Advanced");
        System.out.println("Metric: admission or runtime policy violation count; review when signal >= " + THRESHOLD);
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
