/*
 * GitOps Architecture Validator
 * C++17 implementation.
 *
 * Usage:
 *   g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops_validator.cpp -o gitops_validator
 *   ./gitops_validator
 *   ./gitops_validator architecture.gitops
 */

#include <algorithm>
#include <cctype>
#include <fstream>
#include <iostream>
#include <limits>
#include <map>
#include <regex>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

struct Environment {
    string name;
    string cluster;
    string rootRepository;
    string rootPath;
};

struct Repository {
    string name;
    string url;
    string branch;
    string kind;
};

struct Application {
    string name;
    string environment;
    string repository;
    string path;
    int syncWave;
};

class GitOpsValidator {
private:
    map<string, Environment> environments;
    map<string, Repository> repositories;
    vector<Application> applications;
    vector<string> errors;
    vector<string> warnings;

    const regex namePattern(
        "^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$"
    );

    const regex branchPattern(
        "^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$"
    );

    const regex pathPattern(
        "^[a-zA-Z0-9._-]+(/[a-zA-Z0-9._-]+)*$"
    );

    static string trim(const string& input) {
        const auto first = input.find_first_not_of(" \t\r\n");

        if (first == string::npos) {
            return "";
        }

        const auto last = input.find_last_not_of(" \t\r\n");

        return input.substr(first, last - first + 1);
    }

    static vector<string> split(const string& input, char delimiter) {
        vector<string> result;
        string field;
        stringstream stream(input);

        while (getline(stream, field, delimiter)) {
            result.push_back(trim(field));
        }

        if (!input.empty() && input.back() == delimiter) {
            result.emplace_back("");
        }

        return result;
    }

    void validateName(const string& name, const string& field) {
        if (!regex_match(name, namePattern)) {
            throw invalid_argument("Invalid " + field + " name: " + name);
        }
    }

    static bool validURL(const string& url) {
        static const regex sshGitPattern(
            "^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+:.+$"
        );

        return url.rfind("https://", 0) == 0 ||
               url.rfind("ssh://", 0) == 0 ||
               regex_match(url, sshGitPattern);
    }

    bool validPath(const string& path) const {
        if (!regex_match(path, pathPattern)) {
            return false;
        }

        stringstream stream(path);
        string segment;

        while (getline(stream, segment, '/')) {
            if (segment == "." || segment == "..") {
                return false;
            }
        }

        return true;
    }

    void parseRecord(const vector<string>& fields) {
        if (fields.empty()) {
            return;
        }

        const string& type = fields[0];

        if (type == "ENV") {
            if (fields.size() != 5) {
                throw invalid_argument("ENV requires 5 fields.");
            }

            Environment env{
                fields[1], fields[2], fields[3], fields[4]
            };

            validateName(env.name, "environment");
            validateName(env.cluster, "cluster");

            if (environments.count(env.name)) {
                throw invalid_argument(
                    "Duplicate environment: " + env.name
                );
            }

            if (!validPath(env.rootPath)) {
                throw invalid_argument("Invalid environment root path.");
            }

            environments.emplace(env.name, env);

        } else if (type == "REPO") {
            if (fields.size() != 5) {
                throw invalid_argument("REPO requires 5 fields.");
            }

            Repository repo{
                fields[1], fields[2], fields[3], fields[4]
            };

            validateName(repo.name, "repository");

            if (repositories.count(repo.name)) {
                throw invalid_argument(
                    "Duplicate repository: " + repo.name
                );
            }

            if (!validURL(repo.url)) {
                throw invalid_argument("Invalid repository URL.");
            }

            if (!regex_match(repo.branch, branchPattern)) {
                throw invalid_argument("Invalid repository branch.");
            }

            if (repo.kind != "app-of-apps" &&
                repo.kind != "application") {
                throw invalid_argument("Invalid repository type.");
            }

            repositories.emplace(repo.name, repo);

        } else if (type == "APP") {
            if (fields.size() != 6) {
                throw invalid_argument("APP requires 6 fields.");
            }

            Application app;

            app.name = fields[1];
            app.environment = fields[2];
            app.repository = fields[3];
            app.path = fields[4];

            validateName(app.name, "application");

            if (!validPath(app.path)) {
                throw invalid_argument("Invalid application path.");
            }

            size_t consumed = 0;
            long long wave;

            try {
                wave = stoll(fields[5], &consumed);
            } catch (...) {
                throw invalid_argument("Sync wave must be an integer.");
            }

            if (consumed != fields[5].size() ||
                wave < -100 || wave > 100) {
                throw invalid_argument(
                    "Sync wave must be between -100 and 100."
                );
            }

            app.syncWave = static_cast<int>(wave);

            applications.push_back(app);

        } else {
            throw invalid_argument("Unknown record type: " + type);
        }
    }

public:
    void load(const string& filename) {
        ifstream file(filename, ios::binary);

        if (!file) {
            throw runtime_error(
                "Cannot open configuration file: " + filename
            );
        }

        file.seekg(0, ios::end);

        const auto size = file.tellg();

        if (size < 0 || size > 1000000) {
            throw runtime_error(
                "Configuration file exceeds maximum size."
            );
        }

        file.seekg(0, ios::beg);

        string line;
        size_t lineNumber = 0;

        while (getline(file, line)) {
            ++lineNumber;

            line = trim(line);

            if (line.empty() || line[0] == '#') {
                continue;
            }

            try {
                parseRecord(split(line, '|'));
            } catch (const exception& error) {
                errors.push_back(
                    "Line " + to_string(lineNumber) +
                    ": " + error.what()
                );
            }
        }

        if (file.bad()) {
            throw runtime_error("Error reading configuration file.");
        }
    }

    bool validate() {
        if (environments.empty()) {
            errors.push_back("At least one environment is required.");
        }

        if (repositories.empty()) {
            errors.push_back("At least one repository is required.");
        }

        if (applications.empty()) {
            warnings.push_back("No applications are configured.");
        }

        for (const auto& [name, env] : environments) {
            auto repo = repositories.find(env.rootRepository);

            if (repo == repositories.end()) {
                errors.push_back(
                    "Environment " + name +
                    ": root repository does not exist."
                );
            } else if (repo->second.kind != "app-of-apps") {
                errors.push_back(
                    "Environment " + name +
                    ": root repository must have app-of-apps type."
                );
            }
        }

        set<pair<string, string>> seen;
        map<string, size_t> applicationCounts;

        for (const auto& app : applications) {
            pair<string, string> identity{
                app.name, app.environment
            };

            if (!seen.insert(identity).second) {
                errors.push_back(
                    "Duplicate application " + app.name +
                    " in " + app.environment + "."
                );
            }

            auto env = environments.find(app.environment);

            if (env == environments.end()) {
                errors.push_back(
                    "Application " + app.name +
                    ": unknown environment " + app.environment + "."
                );
            } else {
                ++applicationCounts[app.environment];
            }

            auto repo = repositories.find(app.repository);

            if (repo == repositories.end()) {
                errors.push_back(
                    "Application " + app.name +
                    ": unknown repository " + app.repository + "."
                );
            } else if (repo->second.kind != "application") {
                errors.push_back(
                    "Application " + app.name +
                    ": repository must have application type."
                );
            }
        }

        for (const auto& [name, env] : environments) {
            if (applicationCounts[name] == 0) {
                warnings.push_back(
                    "Environment " + name + " has no applications."
                );
            }
        }

        return errors.empty();
    }

    void report() const {
        cout << "\n========== GITOPS ARCHITECTURE REPORT ==========\n";
        cout << "Environments: " << environments.size() << '\n';
        cout << "Repositories: " << repositories.size() << '\n';
        cout << "Applications: " << applications.size() << '\n';

        for (const auto& [name, env] : environments) {
            cout << "\nEnvironment: " << name << '\n';
            cout << "  Cluster: " << env.cluster << '\n';
            cout << "  App-of-Apps repository: "
                 << env.rootRepository << '\n';
            cout << "  Root path: " << env.rootPath << '\n';

            vector<Application> matching;

            for (const auto& app : applications) {
                if (app.environment == name) {
                    matching.push_back(app);
                }
            }

            sort(
                matching.begin(),
                matching.end(),
                [](const Application& a, const Application& b) {
                    if (a.syncWave != b.syncWave) {
                        return a.syncWave < b.syncWave;
                    }
                    return a.name < b.name;
                }
            );

            for (const auto& app : matching) {
                cout << "  Application: " << app.name
                     << " | Repository: " << app.repository
                     << " | Path: " << app.path
                     << " | Sync wave: " << app.syncWave << '\n';
            }
        }

        if (!warnings.empty()) {
            cout << "\nWARNINGS:\n";

            for (const auto& warning : warnings) {
                cout << "  WARNING: " << warning << '\n';
            }
        }

        if (!errors.empty()) {
            cout << "\nVALIDATION ERRORS:\n";

            for (const auto& error : errors) {
                cout << "  ERROR: " << error << '\n';
            }
        }

        cout << "\nRESULT: "
             << (errors.empty() ? "VALID" : "INVALID")
             << '\n';
    }
};

static void createSample(const string& filename) {
    ofstream file(filename, ios::out | ios::trunc);

    if (!file) {
        throw runtime_error("Cannot create sample configuration.");
    }

    file << R"(# GitOps Architecture Configuration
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
)";

    if (!file) {
        throw runtime_error("Failed to write sample configuration.");
    }
}

int main(int argc, char* argv[]) {
    const string filename =
        argc > 1 ? argv[1] : "architecture.gitops";

    try {
        if (argc == 1) {
            ifstream existing(filename);

            if (!existing.good()) {
                createSample(filename);
                cout << "Created sample configuration: "
                     << filename << '\n';
            }
        }

        GitOpsValidator validator;

        validator.load(filename);

        const bool valid = validator.validate();

        validator.report();

        return valid ? 0 : 1;

    } catch (const exception& error) {
        cerr << "FATAL ERROR: " << error.what() << '\n';
        return 2;
    }
}
