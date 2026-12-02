import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Enterprise Kubernetes configuration governance.
 *
 * Java 17
 * No external dependencies.
 *
 * Features:
 * - ConfigMap and Secret domain types
 * - Environment variable resolution
 * - Configuration precedence
 * - Immutable resource management
 * - Application validation
 * - Pod state transitions
 * - Configuration change detection
 * - Secret redaction
 */
public class KubernetesConfigurationManager {

    enum ResourceKind {
        CONFIG_MAP,
        SECRET
    }

    enum PodState {
        PENDING,
        RUNNING,
        FAILED
    }

    enum EnvironmentSource {
        CONFIG_MAP,
        SECRET,
        EXPLICIT
    }

    static final Pattern RESOURCE_NAME =
        Pattern.compile(
            "^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$"
        );

    static final Pattern KEY_PATTERN =
        Pattern.compile("^[A-Za-z0-9._-]+$");

    static final Pattern ENV_PATTERN =
        Pattern.compile("^[A-Za-z_][A-Za-z0-9_]*$");

    static class ConfigurationException
            extends RuntimeException {

        ConfigurationException(String message) {
            super(message);
        }
    }

    record ResourceId(
        ResourceKind kind,
        String namespace,
        String name
    ) {
        ResourceId {
            Objects.requireNonNull(kind);
            validateResourceName(namespace);
            validateResourceName(name);
        }

        @Override
        public String toString() {
            return kind + ":" + namespace + "/" + name;
        }
    }

    interface KubernetesConfigurationResource {
        ResourceId id();

        boolean immutable();

        long resourceVersion();
    }

    static void validateResourceName(String name) {
        if (
            name == null ||
            !RESOURCE_NAME.matcher(name).matches()
        ) {
            throw new ConfigurationException(
                "Invalid Kubernetes resource name: " + name
            );
        }
    }

    static void validateEntries(Map<String, String> data) {
        if (data == null || data.isEmpty()) {
            throw new ConfigurationException(
                "Configuration data cannot be empty."
            );
        }

        data.forEach((key, value) -> {
            if (
                key == null ||
                !KEY_PATTERN.matcher(key).matches()
            ) {
                throw new ConfigurationException(
                    "Invalid configuration key: " + key
                );
            }

            if (value == null) {
                throw new ConfigurationException(
                    "Null configuration value: " + key
                );
            }
        });
    }

    record ConfigMap(
        String namespace,
        String name,
        Map<String, String> data,
        boolean immutable,
        long resourceVersion
    ) implements KubernetesConfigurationResource {

        ConfigMap {
            validateResourceName(namespace);
            validateResourceName(name);
            validateEntries(data);

            data = Collections.unmodifiableMap(
                new LinkedHashMap<>(data)
            );

            if (resourceVersion < 1) {
                throw new ConfigurationException(
                    "Invalid resource version."
                );
            }
        }

        ConfigMap(
            String namespace,
            String name,
            Map<String, String> data,
            boolean immutable
        ) {
            this(namespace, name, data, immutable, 1);
        }

        @Override
        public ResourceId id() {
            return new ResourceId(
                ResourceKind.CONFIG_MAP,
                namespace,
                name
            );
        }

        String get(String key) {
            String value = data.get(key);

            if (value == null) {
                throw new ConfigurationException(
                    "Missing ConfigMap key: " + key
                );
            }

            return value;
        }

        ConfigMap nextVersion(
            Map<String, String> updatedData
        ) {
            return new ConfigMap(
                namespace,
                name,
                updatedData,
                immutable,
                resourceVersion + 1
            );
        }
    }

    static final class Secret
            implements KubernetesConfigurationResource {

        private final String namespace;
        private final String name;
        private final Map<String, String> data;
        private final boolean immutable;
        private final long resourceVersion;

        Secret(
            String namespace,
            String name,
            Map<String, String> values,
            boolean immutable
        ) {
            this(namespace, name, values, immutable, 1);
        }

        private Secret(
            String namespace,
            String name,
            Map<String, String> values,
            boolean immutable,
            long version
        ) {
            validateResourceName(namespace);
            validateResourceName(name);
            validateEntries(values);

            this.namespace = namespace;
            this.name = name;
            this.data = Collections.unmodifiableMap(
                new LinkedHashMap<>(values)
            );
            this.immutable = immutable;
            this.resourceVersion = version;
        }

        @Override
        public ResourceId id() {
            return new ResourceId(
                ResourceKind.SECRET,
                namespace,
                name
            );
        }

        @Override
        public boolean immutable() {
            return immutable;
        }

        @Override
        public long resourceVersion() {
            return resourceVersion;
        }

        String get(String key) {
            String value = data.get(key);

            if (value == null) {
                throw new ConfigurationException(
                    "Missing Secret key: " + key
                );
            }

            return value;
        }

        String fingerprint() {
            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                data.entrySet().stream()
                    .sorted(Map.Entry.comparingByKey())
                    .forEach(entry -> {
                        digest.update(
                            entry.getKey().getBytes(
                                StandardCharsets.UTF_8
                            )
                        );
                        digest.update((byte) 0);
                        digest.update(
                            entry.getValue().getBytes(
                                StandardCharsets.UTF_8
                            )
                        );
                        digest.update((byte) 0);
                    });

                byte[] result = digest.digest();
                StringBuilder output = new StringBuilder();

                for (byte value : result) {
                    output.append(
                        String.format("%02x", value)
                    );
                }

                return output.toString();

            } catch (NoSuchAlgorithmException exception) {
                throw new IllegalStateException(
                    "SHA-256 is unavailable.",
                    exception
                );
            }
        }

        @Override
        public String toString() {
            return "Secret{" +
                "namespace='" + namespace + '\'' +
                ", name='" + name + '\'' +
                ", data='[REDACTED]'" +
                ", immutable=" + immutable +
                ", resourceVersion=" + resourceVersion +
                '}';
        }
    }

    static final class ResourceRegistry {

        private final Map<ResourceId,
            KubernetesConfigurationResource> resources =
                new HashMap<>();

        void register(
            KubernetesConfigurationResource resource
        ) {
            Objects.requireNonNull(resource);

            var existing = resources.get(resource.id());

            if (existing != null && existing.immutable()) {
                throw new ConfigurationException(
                    "Immutable resource cannot be modified: " +
                    resource.id()
                );
            }

            resources.put(resource.id(), resource);
        }

        ConfigMap getConfigMap(
            String namespace,
            String name
        ) {
            var resource = resources.get(
                new ResourceId(
                    ResourceKind.CONFIG_MAP,
                    namespace,
                    name
                )
            );

            if (!(resource instanceof ConfigMap configMap)) {
                throw new ConfigurationException(
                    "ConfigMap does not exist."
                );
            }

            return configMap;
        }

        Secret getSecret(
            String namespace,
            String name
        ) {
            var resource = resources.get(
                new ResourceId(
                    ResourceKind.SECRET,
                    namespace,
                    name
                )
            );

            if (!(resource instanceof Secret secret)) {
                throw new ConfigurationException(
                    "Secret does not exist."
                );
            }

            return secret;
        }
    }

    record KeyReference(
        String environmentName,
        String resourceKey
    ) {
        KeyReference {
            if (
                !ENV_PATTERN.matcher(
                    environmentName
                ).matches()
            ) {
                throw new ConfigurationException(
                    "Invalid environment name: " +
                    environmentName
                );
            }

            if (
                !KEY_PATTERN.matcher(resourceKey).matches()
            ) {
                throw new ConfigurationException(
                    "Invalid resource key: " + resourceKey
                );
            }
        }
    }

    record EnvironmentValue(
        String value,
        EnvironmentSource source
    ) {
        EnvironmentValue {
            Objects.requireNonNull(value);
            Objects.requireNonNull(source);
        }
    }

    static final class EnvironmentResolver {

        private final Map<String, EnvironmentValue> values =
            new LinkedHashMap<>();

        void addConfigMap(
            ConfigMap configMap,
            List<KeyReference> references
        ) {
            for (KeyReference reference : references) {
                values.put(
                    reference.environmentName(),
                    new EnvironmentValue(
                        configMap.get(reference.resourceKey()),
                        EnvironmentSource.CONFIG_MAP
                    )
                );
            }
        }

        void addSecret(
            Secret secret,
            List<KeyReference> references
        ) {
            for (KeyReference reference : references) {
                values.put(
                    reference.environmentName(),
                    new EnvironmentValue(
                        secret.get(reference.resourceKey()),
                        EnvironmentSource.SECRET
                    )
                );
            }
        }

        void addExplicit(Map<String, String> explicit) {
            explicit.forEach((key, value) -> {
                if (
                    !ENV_PATTERN.matcher(key).matches()
                ) {
                    throw new ConfigurationException(
                        "Invalid environment variable: " + key
                    );
                }

                values.put(
                    key,
                    new EnvironmentValue(
                        value,
                        EnvironmentSource.EXPLICIT
                    )
                );
            });
        }

        Map<String, String> resolve() {
            Map<String, String> result =
                new LinkedHashMap<>();

            values.forEach((key, value) ->
                result.put(key, value.value())
            );

            return Collections.unmodifiableMap(result);
        }

        Map<String, EnvironmentSource> provenance() {
            Map<String, EnvironmentSource> result =
                new LinkedHashMap<>();

            values.forEach((key, value) ->
                result.put(key, value.source())
            );

            return Collections.unmodifiableMap(result);
        }
    }

    record ApplicationConfiguration(
        String databaseHost,
        int databasePort,
        String databaseName,
        String databaseUser,
        String databasePassword,
        String logLevel,
        boolean featureEnabled
    ) {

        static final Set<String> LOG_LEVELS = Set.of(
            "DEBUG",
            "INFO",
            "WARNING",
            "ERROR",
            "CRITICAL"
        );

        static ApplicationConfiguration parse(
            Map<String, String> environment
        ) {
            List<String> required = List.of(
                "DB_HOST",
                "DB_PORT",
                "DB_NAME",
                "DB_USER",
                "DB_PASSWORD"
            );

            List<String> missing = required.stream()
                .filter(key ->
                    environment.get(key) == null ||
                    environment.get(key).isBlank()
                )
                .toList();

            if (!missing.isEmpty()) {
                throw new ConfigurationException(
                    "Missing settings: " + missing
                );
            }

            int port;

            try {
                port = Integer.parseInt(
                    environment.get("DB_PORT")
                );
            } catch (NumberFormatException exception) {
                throw new ConfigurationException(
                    "DB_PORT must be numeric."
                );
            }

            if (port < 1 || port > 65535) {
                throw new ConfigurationException(
                    "DB_PORT must be between 1 and 65535."
                );
            }

            String logLevel = environment.getOrDefault(
                "LOG_LEVEL",
                "INFO"
            );

            if (!LOG_LEVELS.contains(logLevel)) {
                throw new ConfigurationException(
                    "Unsupported LOG_LEVEL."
                );
            }

            String feature = environment.getOrDefault(
                "FEATURE_ENABLED",
                "false"
            );

            if (
                !feature.equals("true") &&
                !feature.equals("false")
            ) {
                throw new ConfigurationException(
                    "FEATURE_ENABLED must be true or false."
                );
            }

            return new ApplicationConfiguration(
                environment.get("DB_HOST"),
                port,
                environment.get("DB_NAME"),
                environment.get("DB_USER"),
                environment.get("DB_PASSWORD"),
                logLevel,
                Boolean.parseBoolean(feature)
            );
        }

        @Override
        public String toString() {
            return "ApplicationConfiguration{" +
                "databaseHost='" + databaseHost + '\'' +
                ", databasePort=" + databasePort +
                ", databaseName='" + databaseName + '\'' +
                ", databaseUser='" + databaseUser + '\'' +
                ", databasePassword='[REDACTED]'" +
                ", logLevel='" + logLevel + '\'' +
                ", featureEnabled=" + featureEnabled +
                '}';
        }
    }

    static final class Pod {

        private final String name;
        private final String namespace;
        private PodState state = PodState.PENDING;
        private long generation;
        private ApplicationConfiguration configuration;

        Pod(String name, String namespace) {
            validateResourceName(name);
            validateResourceName(namespace);

            this.name = name;
            this.namespace = namespace;
        }

        void start(Map<String, String> environment) {
            state = PodState.PENDING;

            try {
                // Validate before changing the active configuration.
                ApplicationConfiguration candidate =
                    ApplicationConfiguration.parse(environment);

                configuration = candidate;
                generation++;
                state = PodState.RUNNING;

            } catch (ConfigurationException exception) {
                state = PodState.FAILED;
                throw exception;
            }
        }

        void printStatus() {
            System.out.println(
                "\nPod: " + name +
                "\nNamespace: " + namespace +
                "\nState: " + state +
                "\nGeneration: " + generation
            );

            if (configuration != null) {
                System.out.println(configuration);
            }
        }
    }

    static Map<String, String> resolveConfiguration(
        ConfigMap configMap,
        Secret secret
    ) {
        EnvironmentResolver resolver =
            new EnvironmentResolver();

        resolver.addConfigMap(
            configMap,
            List.of(
                new KeyReference("DB_HOST", "DB_HOST"),
                new KeyReference("DB_PORT", "DB_PORT"),
                new KeyReference("DB_NAME", "DB_NAME"),
                new KeyReference("DB_USER", "DB_USER"),
                new KeyReference("LOG_LEVEL", "LOG_LEVEL"),
                new KeyReference(
                    "FEATURE_ENABLED",
                    "FEATURE_ENABLED"
                )
            )
        );

        resolver.addSecret(
            secret,
            List.of(
                new KeyReference(
                    "DB_PASSWORD",
                    "DB_PASSWORD"
                )
            )
        );

        // Highest precedence.
        resolver.addExplicit(
            Map.of("LOG_LEVEL", "DEBUG")
        );

        return resolver.resolve();
    }

    public static void main(String[] args) {
        ResourceRegistry registry = new ResourceRegistry();

        ConfigMap configMap = new ConfigMap(
            "production",
            "inventory-config",
            Map.of(
                "DB_HOST",
                "postgres.production.svc.cluster.local",
                "DB_PORT", "5432",
                "DB_NAME", "inventory",
                "DB_USER", "inventory_app",
                "LOG_LEVEL", "INFO",
                "FEATURE_ENABLED", "true"
            ),
            false
        );

        Secret secret = new Secret(
            "production",
            "inventory-credentials",
            Map.of(
                "DB_PASSWORD",
                "Example-Only-Password-Change-Me"
            ),
            false
        );

        registry.register(configMap);
        registry.register(secret);

        Pod pod = new Pod(
            "inventory-api",
            "production"
        );

        Map<String, String> environment =
            resolveConfiguration(
                registry.getConfigMap(
                    "production",
                    "inventory-config"
                ),
                registry.getSecret(
                    "production",
                    "inventory-credentials"
                )
            );

        pod.start(environment);
        pod.printStatus();

        // Update ConfigMap and create a new resource version.
        ConfigMap updatedConfig = configMap.nextVersion(
            Map.of(
                "DB_HOST",
                "postgres.production.svc.cluster.local",
                "DB_PORT", "5432",
                "DB_NAME", "inventory",
                "DB_USER", "inventory_app",
                "LOG_LEVEL", "WARNING",
                "FEATURE_ENABLED", "true"
            )
        );

        registry.register(updatedConfig);

        System.out.println(
            "\nUpdated ConfigMap version: " +
            updatedConfig.resourceVersion()
        );

        // Existing environment configuration remains unchanged
        // until the Pod is recreated or restarted.
        System.out.println(
            "Existing Pod configuration: " +
            pod.configuration.logLevel()
        );

        Map<String, String> refreshedEnvironment =
            resolveConfiguration(
                updatedConfig,
                secret
            );

        pod.start(refreshedEnvironment);
        pod.printStatus();

        System.out.println(
            "\nSecret fingerprint: " +
            secret.fingerprint().substring(0, 16)
        );

        try {
            Map<String, String> invalid =
                new HashMap<>(refreshedEnvironment);

            invalid.put("DB_PORT", "70000");
            pod.start(invalid);

        } catch (ConfigurationException exception) {
            System.out.println(
                "Expected validation failure: " +
                exception.getMessage()
            );
        }

        ConfigMap immutable = new ConfigMap(
            "production",
            "locked-config",
            Map.of("MODE", "strict"),
            true
        );

        registry.register(immutable);

        try {
            registry.register(
                new ConfigMap(
                    "production",
                    "locked-config",
                    Map.of("MODE", "permissive"),
                    false
                )
            );
        } catch (ConfigurationException exception) {
            System.out.println(
                "Expected immutability failure: " +
                exception.getMessage()
            );
        }

        System.out.println(
            "\nConfiguration management demonstration completed."
        );
    }
}
