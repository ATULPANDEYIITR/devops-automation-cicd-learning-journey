// Day 111: DevSecOps learning lab.
// Metric: security finding severity rank (1=low through 5=critical); review when signal >= 4.
// Compile/run: javac day_111_devsecops.java && java day_111_devsecops
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public class day_111_devsecops {
    private static final double THRESHOLD = 4;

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
            new Observation("dependency-audit", "dependencies", 5, "CRITICAL", "known critical dependency advisory"),
            new Observation("secret-scan", "source-repository", 4, "HIGH", "possible credential pattern needs verification"),
            new Observation("sast-review", "application-code", 2, "LOW", "low-severity static analysis observation"),
            new Observation("container-policy", "build-image", 3, "MEDIUM", "base image requires routine patch review")
        );
        Map<String, Integer> stateCounts = new TreeMap<>();
        List<String> results = new ArrayList<>();
        for (Observation record : observations) {
            boolean review = needsAttention(record);
            stateCounts.merge(record.state, 1, Integer::sum);
            results.add((review ? "[REVIEW] " : "[OK] ") + record.name + " (" +
                    record.scope + "): " + record.signal + " - " + record.context);
        }
        System.out.println("Day 111 - DevSecOps");
        System.out.println("Metric: security finding severity rank (1=low through 5=critical); review when signal >= " + THRESHOLD);
        results.forEach(System.out::println);
        System.out.println("Summary by state: " + stateCounts);
        System.out.println("Review means investigate the evidence; it does not trigger an automated change.");
    }
}
