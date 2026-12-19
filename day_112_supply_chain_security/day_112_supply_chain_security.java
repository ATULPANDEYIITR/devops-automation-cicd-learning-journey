// Day 112: Supply Chain Security. Java 11+.
// Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= 70.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_112_supply_chain_security {
    private static final double THRESHOLD = 70;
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
            new Observation("release-api", "api-service", 88, "UNVERIFIED", "provenance statement is missing"),
            new Observation("release-web", "web-frontend", 24, "VERIFIED", "signed artifact and build attestation found"),
            new Observation("release-worker", "async-worker", 73, "REVIEW", "dependency inventory contains an unresolved item"),
            new Observation("release-cli", "deployment-cli", 12, "VERIFIED", "digest and signature match expected values")
        );
        Map<String, Integer> counts = new TreeMap<>();
        System.out.println("Day 112: Supply Chain Security");
        System.out.println("Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= " + THRESHOLD);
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
