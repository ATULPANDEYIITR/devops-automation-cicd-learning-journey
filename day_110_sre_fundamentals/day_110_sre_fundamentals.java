// Day 110: SRE Fundamentals learning lab.
// Metric: observed availability percentage; review when signal < 99.9.
// Compile/run: javac day_110_sre_fundamentals.java && java day_110_sre_fundamentals
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_110_sre_fundamentals {
    private static final double THRESHOLD = 99.9;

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
        return record.signal < THRESHOLD;
    }

    public static void main(String[] args) {
        List<Observation> observations = List.of(
            new Observation("availability-24h", "last-24h", 99.97, "OK", "availability within objective"),
            new Observation("availability-7d", "last-7d", 99.88, "WATCH", "slightly below the 99.9 percent objective"),
            new Observation("availability-30d", "last-30d-identity", 99.5, "BREACH", "error budget consumed faster than planned"),
            new Observation("availability-catalog", "last-30d-catalog", 99.995, "OK", "strong availability; review latency too")
        );
        Map<String, Integer> stateCounts = new TreeMap<>();
        List<String> results = new ArrayList<>();
        for (Observation record : observations) {
            boolean review = needsAttention(record);
            stateCounts.merge(record.state, 1, Integer::sum);
            results.add((review ? "[REVIEW] " : "[OK] ") + record.name + " (" +
                    record.scope + "): " + record.signal + " - " + record.context);
        }
        System.out.println("Day 110 - SRE Fundamentals");
        System.out.println("Metric: observed availability percentage; review when signal < " + THRESHOLD);
        results.forEach(System.out::println);
        System.out.println("Summary by state: " + stateCounts);
        System.out.println("Review means investigate the evidence; it does not trigger an automated change.");
    }
}
