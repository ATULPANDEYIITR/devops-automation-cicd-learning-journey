/*
 * GitOps Architecture Validator
 * Java 17 implementation.
 *
 * Compile:
 *   javac --release 17 GitOpsValidator.java
 *
 * Run:
 *   java GitOpsValidator
 *   java GitOpsValidator architecture.gitops
 */

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Pattern;

public class GitOpsValidator {

    private static final long MAX_FILE_SIZE = 1_000_000;

    private static final Pattern NAME_PATTERN =
        Pattern.compile("^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$");

    private static final Pattern BRANCH_PATTERN =
        Pattern.compile("^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$");

    private static final Pattern PATH_PATTERN =
        Pattern.compile("^[a-zA-Z0-9._-]+(?:/[a-zA-Z0-9._-]+)*$");

    private record Environment(
        String name,
        String cluster,
        String rootRepository,
        String rootPath
    ) {}

    private record Repository(
        String name,
        String url,
        String branch,
        String kind
    ) {}

    private record Application(
        String name,
        String environment,
        String repository,
        String path,
        int syncWave
    ) {}

    private final Map<String, Environment> environments =
        new TreeMap<>();

    private final Map<String, Repository> repositories =
        new HashMap<>();

    private final List<Application> applications =
        new ArrayList<>();

    private final List<String> errors =
        new ArrayList<>();

    private final List<String> warnings =
        new ArrayList<>();

    private static boolean validName(String value) {
        return NAME_PATTERN.matcher(value).matches();
    }

    private static boolean validURL(String url) {
        return url.startsWith("https://")
            || url.startsWith("ssh://")
            || url.matches("^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+:.+$");
    }

    private static boolean validPath(String value) {
        if (!PATH_PATTERN.matcher(value).matches()) {
            return false;
        }

        for (String segment : value.split("/")) {
            if (segment.equals(".") || segment.equals("..")) {
                return false;
            }
        }

        return true;
    }

    private void validateName(String value, String field) {
        if (!validName(value)) {
            throw new IllegalArgumentException(
                "Invalid " + field + " name: " + value
            );
        }
    }

    private void parseRecord(String[] fields) {
        String type = fields[0];

        switch (type) {
            case "ENV" -> {
                if (fields.length != 5) {
                    throw new IllegalArgumentException(
                        "ENV requires 5 fields."
                    );
                }

                String name = fields[1];
                String cluster = fields[2];
                String rootRepository = fields[3];
                String rootPath = fields[4];

                validateName(name, "environment");
                validateName(cluster, "cluster");

                if (environments.containsKey(name)) {
                    throw new IllegalArgumentException(
                        "Duplicate environment: " + name
                    );
                }

                if (!validPath(rootPath)) {
                    throw new IllegalArgumentException(
                        "Invalid environment root path."
                    );
                }

                environments.put(
                    name,
                    new Environment(
                        name, cluster, rootRepository, rootPath
                    )
                );
            }

            case "REPO" -> {
                if (fields.length != 5) {
                    throw new IllegalArgumentException(
                        "REPO requires 5 fields."
                    );
                }

                String name = fields[1];
                String url = fields[2];
                String branch = fields[3];
                String kind = fields[4];

                validateName(name, "repository");

                if (repositories.containsKey(name)) {
                    throw new IllegalArgumentException(
                        "Duplicate repository: " + name
                    );
                }

                if (!validURL(url)) {
                    throw new IllegalArgumentException(
                        "Invalid repository URL: " + url
                    );
                }

                if (!BRANCH_PATTERN.matcher(branch).matches()) {
                    throw new IllegalArgumentException(
                        "Invalid repository branch."
                    );
                }

                if (!kind.equals("app-of-apps")
                    && !kind.equals("application")) {
                    throw new IllegalArgumentException(
                        "Invalid repository type: " + kind
                    );
                }

                repositories.put(
                    name,
                    new Repository(name, url, branch, kind)
                );
            }

            case "APP" -> {
                if (fields.length != 6) {
                    throw new IllegalArgumentException(
                        "APP requires 6 fields."
                    );
                }

                String name = fields[1];
                String environment = fields[2];
                String repository = fields[3];
                String appPath = fields[4];

                validateName(name, "application");

                if (!validPath(appPath)) {
                    throw new IllegalArgumentException(
                        "Invalid application path."
                    );
                }

                if (!fields[5].matches("-?\\d+")) {
                    throw new IllegalArgumentException(
                        "Sync wave must be an integer."
                    );
                }

                int wave;

                try {
                    wave = Integer.parseInt(fields[5]);
                } catch (NumberFormatException exception) {
                    throw new IllegalArgumentException(
                        "Invalid sync wave."
                    );
                }

                if (wave < -100 || wave > 100) {
                    throw new IllegalArgumentException(
                        "Sync wave must be between -100 and 100."
                    );
                }

                applications.add(
                    new Application(
                        name, environment, repository, appPath, wave
                    )
                );
            }

            default -> throw new IllegalArgumentException(
                "Unknown record type: " + type
            );
        }
    }

    public void load(String filename) throws IOException {
        Path file = Paths.get(filename);

        if (!Files.isRegularFile(file)) {
            throw new IOException(
                "Configuration file does not exist or is not a regular file."
            );
        }

        long size = Files.size(file);

        if (size > MAX_FILE_SIZE) {
            throw new IOException(
                "Configuration file exceeds maximum size."
            );
        }

        List<String> lines = Files.readAllLines(
            file, StandardCharsets.UTF_8
        );

        for (int i = 0; i < lines.size(); i++) {
            String line = lines.get(i).trim();

            if (line.isEmpty() || line.startsWith("#")) {
                continue;
            }

            try {
                parseRecord(line.split("\\|", -1));
            } catch (IllegalArgumentException exception) {
                errors.add(
                    "Line " + (i + 1) + ": " + exception.getMessage()
                );
            }
        }
    }

    public boolean validate() {
        if (environments.isEmpty()) {
            errors.add("At least one environment is required.");
        }

        if (repositories.isEmpty()) {
            errors.add("At least one repository is required.");
        }

        if (applications.isEmpty()) {
            warnings.add("No applications are configured.");
        }

        for (Environment env : environments.values()) {
            Repository repository =
                repositories.get(env.rootRepository());

            if (repository == null) {
                errors.add(
                    "Environment " + env.name()
                    + ": root repository does not exist."
                );
            } else if (!repository.kind().equals("app-of-apps")) {
                errors.add(
                    "Environment " + env.name()
                    + ": root repository must have app-of-apps type."
                );
            }
        }

        Set<String> seen = new HashSet<>();
        Map<String, Integer> applicationCounts = new HashMap<>();

        for (Application app : applications) {
            String identity = app.name() + "\u0000" + app.environment();

            if (!seen.add(identity)) {
                errors.add(
                    "Duplicate application " + app.name()
                    + " in " + app.environment() + "."
                );
            }

            if (!environments.containsKey(app.environment())) {
                errors.add(
                    "Application " + app.name()
                    + ": unknown environment " + app.environment() + "."
                );
            } else {
                applicationCounts.merge(
                    app.environment(), 1, Integer::sum
                );
            }

            Repository repository = repositories.get(app.repository());

            if (repository == null) {
                errors.add(
                    "Application " + app.name()
                    + ": unknown repository " + app.repository() + "."
                );
            } else if (!repository.kind().equals("application")) {
                errors.add(
                    "Application " + app.name()
                    + ": repository must have application type."
                );
            }
        }

        for (String name : environments.keySet()) {
            if (!applicationCounts.containsKey(name)) {
                warnings.add(
                    "Environment " + name + " has no applications."
                );
            }
        }

        return errors.isEmpty();
    }

    public void report() {
        System.out.println(
            "\n========== GITOPS ARCHITECTURE REPORT =========="
        );

        System.out.println("Environments: " + environments.size());
        System.out.println("Repositories: " + repositories.size());
        System.out.println("Applications: " + applications.size());

        Comparator<Application> order =
            Comparator.comparingInt(Application::syncWave)
                .thenComparing(Application::name);

        for (Environment env : environments.values()) {
            System.out.println("\nEnvironment: " + env.name());
            System.out.println("  Cluster: " + env.cluster());
            System.out.println(
                "  App-of-Apps repository: " + env.rootRepository()
            );
            System.out.println("  Root path: " + env.rootPath());

            applications.stream()
                .filter(app -> app.environment().equals(env.name()))
                .sorted(order)
                .forEach(app -> System.out.println(
                    "  Application: " + app.name()
                    + " | Repository: " + app.repository()
                    + " | Path: " + app.path()
                    + " | Sync wave: " + app.syncWave()
                ));
        }

        if (!warnings.isEmpty()) {
            System.out.println("\nWARNINGS:");

            warnings.forEach(
                warning -> System.out.println("  WARNING: " + warning)
            );
        }

        if (!errors.isEmpty()) {
            System.out.println("\nVALIDATION ERRORS:");

            errors.forEach(
                error -> System.out.println("  ERROR: " + error)
            );
        }

        System.out.println(
            "\nRESULT: " + (errors.isEmpty() ? "VALID" : "INVALID")
        );
    }

    private static void createSample(String filename)
        throws IOException {

        String sample = """
            # GitOps Architecture Configuration
            # ENV|name|cluster|root_repository|root_path
            # REPO|name|url|branch|kind
            # APP|name|environment|repository|path|sync_wave

            REPO|platform-config|https://github.com/example/platform-config.git|main|app-of-apps
            REPO|payments-service|https://github.com/example/payments.git|main|application
            REPO|identity-service|https://github.com/example/identity.git|main|application
            REPO|monitoring-service|https://github.com/example/monitoring.git|main|application

            ENV|development|cluster-dev|platform-config|clusters/development
            ENV|staging|cluster-staging|platform-config|clusters/staging
            ENV|production|cluster-production|platform-config|clusters/production

            APP|payments-api|development|payments-service|deploy/development|-1
            APP|identity-api|development|identity-service|deploy/development|0
            APP|monitoring|development|monitoring-service|deploy/development|1

            APP|payments-api|staging|payments-service|deploy/staging|-1
            APP|identity-api|staging|identity-service|deploy/staging|0
            APP|monitoring|staging|monitoring-service|deploy/staging|1

            APP|payments-api|production|payments-service|deploy/production|-1
            APP|identity-api|production|identity-service|deploy/production|0
            APP|monitoring|production|monitoring-service|deploy/production|1
            """;

        Files.writeString(
            Paths.get(filename),
            sample,
            StandardCharsets.UTF_8
        );
    }

    public static void main(String[] args) {
        String filename = args.length > 0
            ? args[0]
            : "architecture.gitops";

        try {
            if (args.length == 0 && !Files.exists(Paths.get(filename))) {
                createSample(filename);
                System.out.println(
                    "Created sample configuration: " + filename
                );
            }

            GitOpsValidator validator = new GitOpsValidator();

            validator.load(filename);

            boolean valid = validator.validate();

            validator.report();

            System.exit(valid ? 0 : 1);

        } catch (IOException | SecurityException exception) {
            System.err.println(
                "FATAL ERROR: " + exception.getMessage()
            );

            System.exit(2);
        }
    }
}
