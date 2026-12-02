#include <algorithm>
#include <cctype>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

enum class ResourceType {
    ConfigMap,
    Secret
};

enum class PodStatus {
    Pending,
    Running,
    Failed
};

enum class ChangeType {
    Created,
    Updated
};

class ConfigurationError : public runtime_error {
public:
    explicit ConfigurationError(const string& message)
        : runtime_error(message) {}
};

bool validResourceName(const string& name) {
    if (name.empty()) return false;

    if (!islower(static_cast<unsigned char>(name.front())) &&
        !isdigit(static_cast<unsigned char>(name.front()))) {
        return false;
    }

    if (!islower(static_cast<unsigned char>(name.back())) &&
        !isdigit(static_cast<unsigned char>(name.back()))) {
        return false;
    }

    return all_of(name.begin(), name.end(), [](unsigned char c) {
        return islower(c) || isdigit(c) || c == '-';
    });
}

bool validEnvironmentName(const string& name) {
    if (name.empty()) return false;

    if (!(isalpha(static_cast<unsigned char>(name[0])) ||
          name[0] == '_')) {
        return false;
    }

    return all_of(name.begin() + 1, name.end(),
                  [](unsigned char c) {
        return isalnum(c) || c == '_';
    });
}

void validateResourceName(const string& name) {
    if (!validResourceName(name)) {
        throw ConfigurationError(
            "Invalid Kubernetes resource name: " + name
        );
    }
}

struct ConfigurationResource {
    string name;
    string namespaceName;
    ResourceType type;
    map<string, string> data;
    bool immutable = false;
    unsigned long version = 1;

    ConfigurationResource(
        string resourceName,
        string ns,
        ResourceType resourceType,
        map<string, string> values,
        bool isImmutable = false
    )
        : name(move(resourceName)),
          namespaceName(move(ns)),
          type(resourceType),
          data(move(values)),
          immutable(isImmutable) {

        validateResourceName(name);
        validateResourceName(namespaceName);

        if (data.empty()) {
            throw ConfigurationError(
                "Configuration resource cannot be empty."
            );
        }

        for (const auto& [key, value] : data) {
            if (key.empty() ||
                !all_of(key.begin(), key.end(),
                        [](unsigned char c) {
                    return isalnum(c) || c == '.' ||
                           c == '_' || c == '-';
                })) {
                throw ConfigurationError(
                    "Invalid configuration key: " + key
                );
            }
        }
    }

    string identifier() const {
        return namespaceName + "/" + name;
    }

    string get(const string& key) const {
        auto it = data.find(key);

        if (it == data.end()) {
            throw ConfigurationError(
                "Missing resource key: " + key
            );
        }

        return it->second;
    }
};

class ResourceRegistry {
private:
    map<pair<ResourceType, string>, ConfigurationResource>
        resources;

public:
    ChangeType registerResource(
        ConfigurationResource resource
    ) {
        auto key = make_pair(
            resource.type,
            resource.identifier()
        );

        auto existing = resources.find(key);

        if (existing != resources.end()) {
            if (existing->second.immutable) {
                throw ConfigurationError(
                    "Cannot modify immutable resource: " +
                    resource.identifier()
                );
            }

            resource.version = existing->second.version + 1;
            existing->second = move(resource);
            return ChangeType::Updated;
        }

        resources.emplace(key, move(resource));
        return ChangeType::Created;
    }

    const ConfigurationResource& get(
        ResourceType type,
        const string& ns,
        const string& name
    ) const {
        auto key = make_pair(type, ns + "/" + name);
        auto it = resources.find(key);

        if (it == resources.end()) {
            throw ConfigurationError(
                "Requested resource does not exist."
            );
        }

        return it->second;
    }
};

class EnvironmentResolver {
public:
    static map<string, string> resolve(
        const vector<pair<const ConfigurationResource*,
                          map<string, string>>>& references,
        const map<string, string>& explicitValues
    ) {
        map<string, string> environment;

        for (const auto& [resource, mappings] : references) {
            if (resource == nullptr) {
                throw ConfigurationError(
                    "Null configuration resource."
                );
            }

            for (const auto& [envName, sourceKey] : mappings) {
                if (!validEnvironmentName(envName)) {
                    throw ConfigurationError(
                        "Invalid environment name: " + envName
                    );
                }

                environment[envName] = resource->get(sourceKey);
            }
        }

        // Explicit container environment values override references.
        for (const auto& [key, value] : explicitValues) {
            if (!validEnvironmentName(key)) {
                throw ConfigurationError(
                    "Invalid explicit environment variable: " + key
                );
            }

            environment[key] = value;
        }

        return environment;
    }
};

struct ApplicationConfiguration {
    string databaseHost;
    int databasePort;
    string databaseName;
    string databaseUser;
    string databasePassword;
    string logLevel;
    bool featureEnabled;

    static ApplicationConfiguration parse(
        const map<string, string>& environment
    ) {
        const vector<string> required = {
            "DB_HOST",
            "DB_PORT",
            "DB_NAME",
            "DB_USER",
            "DB_PASSWORD"
        };

        for (const string& key : required) {
            auto it = environment.find(key);

            if (it == environment.end() || it->second.empty()) {
                throw ConfigurationError(
                    "Missing required environment variable: " + key
                );
            }
        }

        int port = 0;

        try {
            size_t consumed = 0;
            port = stoi(environment.at("DB_PORT"), &consumed);

            if (consumed != environment.at("DB_PORT").size()) {
                throw ConfigurationError(
                    "DB_PORT contains invalid characters."
                );
            }
        } catch (const invalid_argument&) {
            throw ConfigurationError(
                "DB_PORT must be numeric."
            );
        } catch (const out_of_range&) {
            throw ConfigurationError(
                "DB_PORT is out of range."
            );
        }

        if (port < 1 || port > 65535) {
            throw ConfigurationError(
                "DB_PORT must be between 1 and 65535."
            );
        }

        string logLevel = "INFO";
        auto log = environment.find("LOG_LEVEL");

        if (log != environment.end()) {
            logLevel = log->second;
        }

        const set<string> allowedLevels = {
            "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
        };

        if (!allowedLevels.count(logLevel)) {
            throw ConfigurationError(
                "Unsupported LOG_LEVEL."
            );
        }

        string feature = "false";
        auto featureIt = environment.find("FEATURE_ENABLED");

        if (featureIt != environment.end()) {
            feature = featureIt->second;
        }

        if (feature != "true" && feature != "false") {
            throw ConfigurationError(
                "FEATURE_ENABLED must be true or false."
            );
        }

        return {
            environment.at("DB_HOST"),
            port,
            environment.at("DB_NAME"),
            environment.at("DB_USER"),
            environment.at("DB_PASSWORD"),
            logLevel,
            feature == "true"
        };
    }

    void printSafe() const {
        cout << "Database host: " << databaseHost << '\n';
        cout << "Database port: " << databasePort << '\n';
        cout << "Database name: " << databaseName << '\n';
        cout << "Database user: " << databaseUser << '\n';
        cout << "Database password: [REDACTED]\n";
        cout << "Log level: " << logLevel << '\n';
        cout << "Feature enabled: "
             << boolalpha << featureEnabled << '\n';
    }
};

class Pod {
private:
    string name;
    string namespaceName;
    PodStatus status = PodStatus::Pending;
    unsigned long generation = 0;
    optional<ApplicationConfiguration> configuration;

public:
    Pod(string podName, string ns)
        : name(move(podName)),
          namespaceName(move(ns)) {
        validateResourceName(name);
        validateResourceName(namespaceName);
    }

    void start(
        const map<string, string>& environment
    ) {
        status = PodStatus::Pending;

        try {
            auto candidate =
                ApplicationConfiguration::parse(environment);

            // Commit new state only after validation succeeds.
            configuration = move(candidate);
            generation++;
            status = PodStatus::Running;
        } catch (...) {
            status = PodStatus::Failed;
            throw;
        }
    }

    void print() const {
        cout << "\nPod: " << name << '\n';
        cout << "Namespace: " << namespaceName << '\n';

        switch (status) {
            case PodStatus::Pending:
                cout << "Status: Pending\n";
                break;
            case PodStatus::Running:
                cout << "Status: Running\n";
                break;
            case PodStatus::Failed:
                cout << "Status: Failed\n";
                break;
        }

        cout << "Generation: " << generation << '\n';

        if (configuration) {
            configuration->printSafe();
        }
    }
};

int main() {
    try {
        ResourceRegistry registry;

        ConfigurationResource configMap(
            "inventory-config",
            "production",
            ResourceType::ConfigMap,
            {
                {"DB_HOST",
                 "postgres.production.svc.cluster.local"},
                {"DB_PORT", "5432"},
                {"DB_NAME", "inventory"},
                {"DB_USER", "inventory_app"},
                {"LOG_LEVEL", "INFO"},
                {"FEATURE_ENABLED", "true"}
            }
        );

        ConfigurationResource secret(
            "inventory-credentials",
            "production",
            ResourceType::Secret,
            {
                {"DB_PASSWORD",
                 "Example-Only-Password-Change-Me"}
            }
        );

        registry.registerResource(configMap);
        registry.registerResource(secret);

        const auto& storedConfig = registry.get(
            ResourceType::ConfigMap,
            "production",
            "inventory-config"
        );

        const auto& storedSecret = registry.get(
            ResourceType::Secret,
            "production",
            "inventory-credentials"
        );

        vector<pair<const ConfigurationResource*,
                    map<string, string>>> references = {
            {
                &storedConfig,
                {
                    {"DB_HOST", "DB_HOST"},
                    {"DB_PORT", "DB_PORT"},
                    {"DB_NAME", "DB_NAME"},
                    {"DB_USER", "DB_USER"},
                    {"LOG_LEVEL", "LOG_LEVEL"},
                    {"FEATURE_ENABLED", "FEATURE_ENABLED"}
                }
            },
            {
                &storedSecret,
                {
                    {"DB_PASSWORD", "DB_PASSWORD"}
                }
            }
        };

        auto environment = EnvironmentResolver::resolve(
            references,
            {{"LOG_LEVEL", "DEBUG"}}
        );

        Pod pod("inventory-api", "production");
        pod.start(environment);
        pod.print();

        // A ConfigMap update does not mutate an already-running
        // container's environment variables.
        ConfigurationResource updatedConfig(
            "inventory-config",
            "production",
            ResourceType::ConfigMap,
            {
                {"DB_HOST",
                 "postgres.production.svc.cluster.local"},
                {"DB_PORT", "5432"},
                {"DB_NAME", "inventory"},
                {"DB_USER", "inventory_app"},
                {"LOG_LEVEL", "WARNING"},
                {"FEATURE_ENABLED", "true"}
            }
        );

        registry.registerResource(updatedConfig);

        cout << "\nConfigMap updated. New resource version: "
             << registry.get(
                    ResourceType::ConfigMap,
                    "production",
                    "inventory-config"
                ).version
             << '\n';

        const auto& refreshedConfig = registry.get(
            ResourceType::ConfigMap,
            "production",
            "inventory-config"
        );

        vector<pair<const ConfigurationResource*,
                    map<string, string>>> refreshedReferences = {
            {
                &refreshedConfig,
                {
                    {"DB_HOST", "DB_HOST"},
                    {"DB_PORT", "DB_PORT"},
                    {"DB_NAME", "DB_NAME"},
                    {"DB_USER", "DB_USER"},
                    {"LOG_LEVEL", "LOG_LEVEL"},
                    {"FEATURE_ENABLED", "FEATURE_ENABLED"}
                }
            },
            {
                &storedSecret,
                {
                    {"DB_PASSWORD", "DB_PASSWORD"}
                }
            }
        };

        auto refreshedEnvironment =
            EnvironmentResolver::resolve(
                refreshedReferences,
                {}
            );

        pod.start(refreshedEnvironment);
        cout << "\nPod restarted with refreshed configuration.";
        pod.print();

        // Invalid values are rejected before a Pod becomes Running.
        auto invalidEnvironment = refreshedEnvironment;
        invalidEnvironment["DB_PORT"] = "70000";

        try {
            Pod invalidPod("invalid-api", "production");
            invalidPod.start(invalidEnvironment);
        } catch (const ConfigurationError& error) {
            cout << "\nExpected validation failure: "
                 << error.what() << '\n';
        }

        ConfigurationResource immutableResource(
            "locked-config",
            "production",
            ResourceType::ConfigMap,
            {{"MODE", "strict"}},
            true
        );

        registry.registerResource(immutableResource);

        try {
            registry.registerResource(
                ConfigurationResource(
                    "locked-config",
                    "production",
                    ResourceType::ConfigMap,
                    {{"MODE", "permissive"}}
                )
            );
        } catch (const ConfigurationError& error) {
            cout << "Expected immutability failure: "
                 << error.what() << '\n';
        }

    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
