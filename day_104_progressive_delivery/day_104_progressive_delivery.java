import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Progressive Delivery Simulator.
 *
 * Supports:
 * - Canary deployments
 * - Blue-green deployments
 * - Automated health checks
 * - Automatic promotion
 * - Automatic rollback
 *
 * Java 17
 */
public class ProgressiveDelivery {

    enum Strategy {
        CANARY,
        BLUE_GREEN
    }

    enum Status {
        IN_PROGRESS,
        PROMOTED,
        ROLLED_BACK
    }

    record Thresholds(
        double maxErrors,
        double maxLatency,
        int minRequests
    ) {
        Thresholds {
            if (!Double.isFinite(maxErrors) ||
                maxErrors < 0 || maxErrors > 100) {
                throw new IllegalArgumentException(
                    "Invalid error threshold."
                );
            }

            if (!Double.isFinite(maxLatency) ||
                maxLatency < 0 || maxLatency > 10_000_000) {
                throw new IllegalArgumentException(
                    "Invalid latency threshold."
                );
            }

            if (minRequests < 1) {
                throw new IllegalArgumentException(
                    "Minimum requests must be positive."
                );
            }
        }
    }

    record Observation(
        double errorRate,
        double latency,
        int requests
    ) {
        Observation {
            if (!Double.isFinite(errorRate) ||
                errorRate < 0 || errorRate > 100) {
                throw new IllegalArgumentException(
                    "Invalid error rate."
                );
            }

            if (!Double.isFinite(latency) ||
                latency < 0 || latency > 10_000_000) {
                throw new IllegalArgumentException(
                    "Invalid latency."
                );
            }

            if (requests < 0) {
                throw new IllegalArgumentException(
                    "Invalid request count."
                );
            }
        }
    }

    static class Deployment {

        private final Strategy strategy;
        private final Thresholds thresholds;
        private final int[] stages;

        private Status status = Status.IN_PROGRESS;
        private int traffic = 0;
        private int completedStages = 0;

        Deployment(Strategy strategy, Thresholds thresholds) {
            this.strategy = strategy;
            this.thresholds = thresholds;

            this.stages = strategy == Strategy.CANARY
                ? new int[]{5, 25, 50, 100}
                : new int[]{0, 100};
        }

        private boolean evaluate(Observation observation) {
            List<String> failures = new ArrayList<>();

            if (observation.requests() < thresholds.minRequests()) {
                failures.add("Insufficient requests");
            }

            if (observation.errorRate() > thresholds.maxErrors()) {
                failures.add("Error rate exceeds threshold");
            }

            if (observation.latency() > thresholds.maxLatency()) {
                failures.add("Latency exceeds threshold");
            }

            System.out.printf(
                Locale.ROOT,
                "Metrics: errors=%.2f%%, p95=%.2fms, requests=%d%n",
                observation.errorRate(),
                observation.latency(),
                observation.requests()
            );

            if (!failures.isEmpty()) {
                failures.forEach(
                    failure -> System.out.println("FAILED: " + failure)
                );
                return false;
            }

            System.out.println("Health checks passed.");
            return true;
        }

        private void rollback() {
            status = Status.ROLLED_BACK;
            traffic = 0;

            System.out.println(
                "AUTOMATIC ROLLBACK: Previous stable version restored."
            );
        }

        public void run(List<Observation> observations) {
            if (status != Status.IN_PROGRESS) {
                throw new IllegalStateException(
                    "Deployment has already been processed."
                );
            }

            if (observations.size() != stages.length) {
                throw new IllegalArgumentException(
                    strategy + " requires exactly " +
                    stages.length + " observations."
                );
            }

            System.out.println(
                "\nStarting " + strategy.name().toLowerCase() +
                " deployment."
            );

            for (int i = 0; i < stages.length; i++) {
                int target = stages[i];

                System.out.printf(
                    "%nStage %d: target traffic = %d%%%n",
                    i + 1,
                    target
                );

                if (!evaluate(observations.get(i))) {
                    rollback();
                    return;
                }

                traffic = target;
                completedStages++;

                System.out.println(
                    "Traffic successfully shifted to " + target + "%."
                );
            }

            traffic = 100;
            status = Status.PROMOTED;

            System.out.println("\nAUTOMATIC PROMOTION SUCCESSFUL.");
            System.out.println(
                "New application version is fully deployed."
            );
        }

        public void report() {
            System.out.println(
                "\n========== DEPLOYMENT REPORT =========="
            );

            System.out.println(
                "Strategy: " + strategy.name().toLowerCase()
            );
            System.out.println("Status: " + status);
            System.out.println("Completed stages: " + completedStages);
            System.out.println("Final traffic: " + traffic + "%");

            System.out.println(
                "======================================="
            );
        }

        public Status getStatus() {
            return status;
        }
    }

    private static List<Observation> readObservations()
        throws IOException {

        List<Observation> observations = new ArrayList<>();

        BufferedReader reader = new BufferedReader(
            new InputStreamReader(System.in)
        );

        System.out.println(
            "Enter observations: error_rate_pct,p95_latency_ms,requests"
        );
        System.out.println(
            "Finish input with EOF (Ctrl+Z on Windows, Ctrl+D on Unix)."
        );

        String line;
        int lineNumber = 0;

        while ((line = reader.readLine()) != null) {
            lineNumber++;

            if (line.isBlank()) {
                continue;
            }

            String[] fields = line.split(",", -1);

            if (fields.length != 3) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber + ": expected three values."
                );
            }

            try {
                double errors = Double.parseDouble(fields[0].trim());
                double latency = Double.parseDouble(fields[1].trim());
                int requests = Integer.parseInt(fields[2].trim());

                observations.add(
                    new Observation(errors, latency, requests)
                );

            } catch (NumberFormatException exception) {
                throw new IllegalArgumentException(
                    "Invalid input on line " + lineNumber + ".",
                    exception
                );
            }
        }

        return observations;
    }

    private static double parseDoubleArgument(
        String value,
        String name
    ) {
        try {
            double result = Double.parseDouble(value);

            if (!Double.isFinite(result)) {
                throw new NumberFormatException();
            }

            return result;

        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException(
                "Invalid value for " + name + "."
            );
        }
    }

    public static void main(String[] args) {
        try {
            String strategyValue = null;
            double maxErrors = 2.0;
            double maxLatency = 500.0;
            int minRequests = 100;

            for (int i = 0; i < args.length; i++) {
                String argument = args[i];

                if (i + 1 >= args.length) {
                    throw new IllegalArgumentException(
                        "Missing value for " + argument
                    );
                }

                String value = args[++i];

                switch (argument) {
                    case "--strategy" -> strategyValue = value;
                    case "--max-errors" ->
                        maxErrors = parseDoubleArgument(value, argument);
                    case "--max-latency" ->
                        maxLatency = parseDoubleArgument(value, argument);
                    case "--min-requests" -> {
                        try {
                            minRequests = Integer.parseInt(value);
                        } catch (NumberFormatException exception) {
                            throw new IllegalArgumentException(
                                "Invalid minimum request count."
                            );
                        }
                    }
                    default -> throw new IllegalArgumentException(
                        "Unknown argument: " + argument
                    );
                }
            }

            if (strategyValue == null) {
                throw new IllegalArgumentException(
                    "--strategy is required."
                );
            }

            Strategy strategy = switch (strategyValue) {
                case "canary" -> Strategy.CANARY;
                case "blue-green" -> Strategy.BLUE_GREEN;
                default -> throw new IllegalArgumentException(
                    "Strategy must be canary or blue-green."
                );
            };

            Thresholds thresholds = new Thresholds(
                maxErrors,
                maxLatency,
                minRequests
            );

            List<Observation> observations = readObservations();

            Deployment deployment = new Deployment(
                strategy,
                thresholds
            );

            deployment.run(observations);
            deployment.report();

            System.exit(
                deployment.getStatus() == Status.PROMOTED ? 0 : 1
            );

        } catch (IllegalArgumentException | IllegalStateException |
                 IOException exception) {

            System.err.println("ERROR: " + exception.getMessage());
            System.exit(2);
        }
    }
}
