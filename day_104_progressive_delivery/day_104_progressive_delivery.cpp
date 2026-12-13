#include <algorithm>
#include <cmath>
#include <exception>
#include <iostream>
#include <limits>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Progressive Delivery Simulator
 * C++17 implementation of canary and blue-green deployments.
 */

enum class Strategy {
    CANARY,
    BLUE_GREEN
};

enum class Status {
    IN_PROGRESS,
    PROMOTED,
    ROLLED_BACK
};

struct Thresholds {
    double maxErrors = 2.0;
    double maxLatency = 500.0;
    long long minRequests = 100;
};

struct Observation {
    double errorRate;
    double latency;
    long long requests;

    void validate() const {
        if (!isfinite(errorRate) ||
            errorRate < 0 || errorRate > 100) {
            throw invalid_argument("Invalid error rate.");
        }

        if (!isfinite(latency) ||
            latency < 0 || latency > 10000000) {
            throw invalid_argument("Invalid latency.");
        }

        if (requests < 0 ||
            requests > numeric_limits<int>::max()) {
            throw invalid_argument("Invalid request count.");
        }
    }
};

class ProgressiveDeployment {
private:
    Strategy strategy;
    Thresholds thresholds;
    Status status = Status::IN_PROGRESS;
    int traffic = 0;
    int completedStages = 0;
    vector<int> stages;

public:
    ProgressiveDeployment(
        Strategy deploymentStrategy,
        const Thresholds& deploymentThresholds
    ) : strategy(deploymentStrategy), thresholds(deploymentThresholds) {

        if (strategy == Strategy::CANARY) {
            stages = {5, 25, 50, 100};
        } else {
            stages = {0, 100};
        }

        if (!isfinite(thresholds.maxErrors) ||
            thresholds.maxErrors < 0 ||
            thresholds.maxErrors > 100) {
            throw invalid_argument("Invalid error threshold.");
        }

        if (!isfinite(thresholds.maxLatency) ||
            thresholds.maxLatency < 0 ||
            thresholds.maxLatency > 10000000) {
            throw invalid_argument("Invalid latency threshold.");
        }

        if (thresholds.minRequests < 1 ||
            thresholds.minRequests > numeric_limits<int>::max()) {
            throw invalid_argument("Invalid minimum requests.");
        }
    }

    bool evaluate(const Observation& observation) const {
        observation.validate();

        vector<string> failures;

        if (observation.requests < thresholds.minRequests) {
            failures.emplace_back("Insufficient requests");
        }

        if (observation.errorRate > thresholds.maxErrors) {
            failures.emplace_back("Error rate exceeds threshold");
        }

        if (observation.latency > thresholds.maxLatency) {
            failures.emplace_back("Latency exceeds threshold");
        }

        cout << "Metrics: errors=" << observation.errorRate
             << "%, p95=" << observation.latency
             << "ms, requests=" << observation.requests << '\n';

        if (!failures.empty()) {
            for (const string& failure : failures) {
                cout << "FAILED: " << failure << '\n';
            }
            return false;
        }

        cout << "Health checks passed.\n";
        return true;
    }

    void rollback() {
        status = Status::ROLLED_BACK;
        traffic = 0;
        cout << "AUTOMATIC ROLLBACK: "
             << "Previous stable version restored.\n";
    }

    void run(const vector<Observation>& observations) {
        if (status != Status::IN_PROGRESS) {
            throw logic_error("Deployment already processed.");
        }

        if (observations.size() != stages.size()) {
            throw invalid_argument(
                "Incorrect number of observations. Expected " +
                to_string(stages.size()) + "."
            );
        }

        cout << "\nStarting "
             << (strategy == Strategy::CANARY ? "canary" : "blue-green")
             << " deployment.\n";

        for (size_t i = 0; i < stages.size(); ++i) {
            cout << "\nStage " << i + 1
                 << ": target traffic = " << stages[i] << "%\n";

            if (!evaluate(observations[i])) {
                rollback();
                return;
            }

            traffic = stages[i];
            completedStages++;

            cout << "Traffic successfully shifted to "
                 << traffic << "%.\n";
        }

        traffic = 100;
        status = Status::PROMOTED;

        cout << "\nAUTOMATIC PROMOTION SUCCESSFUL.\n";
        cout << "New application version is fully deployed.\n";
    }

    void report() const {
        cout << "\n========== DEPLOYMENT REPORT ==========\n";

        cout << "Strategy: "
             << (strategy == Strategy::CANARY ? "canary" : "blue-green")
             << '\n';

        cout << "Status: ";

        switch (status) {
            case Status::IN_PROGRESS:
                cout << "IN_PROGRESS";
                break;
            case Status::PROMOTED:
                cout << "PROMOTED";
                break;
            case Status::ROLLED_BACK:
                cout << "ROLLED_BACK";
                break;
        }

        cout << "\nCompleted stages: " << completedStages;
        cout << "\nFinal traffic: " << traffic << "%\n";
        cout << "=======================================\n";
    }

    Status getStatus() const {
        return status;
    }
};

vector<Observation> readObservations() {
    vector<Observation> observations;
    string line;
    int lineNumber = 0;

    cout << "Enter observations: error_rate_pct,p95_latency_ms,requests\n";
    cout << "Finish input with EOF (Ctrl+Z on Windows, Ctrl+D on Unix).\n";

    while (getline(cin, line)) {
        lineNumber++;

        if (line.find_first_not_of(" \t\r\n") == string::npos) {
            continue;
        }

        stringstream stream(line);
        string error, latency, requests, extra;

        if (!getline(stream, error, ',') ||
            !getline(stream, latency, ',') ||
            !getline(stream, requests, ',') ||
            getline(stream, extra, ',')) {
            throw invalid_argument(
                "Line " + to_string(lineNumber) +
                ": expected exactly three values."
            );
        }

        size_t position = 0;
        double errorRate = stod(error, &position);

        if (position != error.size()) {
            throw invalid_argument("Invalid error rate.");
        }

        position = 0;
        double p95 = stod(latency, &position);

        if (position != latency.size()) {
            throw invalid_argument("Invalid latency.");
        }

        position = 0;
        long long count = stoll(requests, &position);

        if (position != requests.size()) {
            throw invalid_argument("Invalid request count.");
        }

        Observation observation{errorRate, p95, count};
        observation.validate();

        observations.push_back(observation);
    }

    return observations;
}

int main(int argc, char* argv[]) {
    try {
        string strategyArgument;
        Thresholds thresholds;

        for (int i = 1; i < argc; ++i) {
            string argument = argv[i];

            if (i + 1 >= argc) {
                throw invalid_argument("Missing argument value.");
            }

            string value = argv[++i];

            if (argument == "--strategy") {
                strategyArgument = value;
            } else if (argument == "--max-errors") {
                size_t position = 0;
                thresholds.maxErrors = stod(value, &position);
                if (position != value.size()) {
                    throw invalid_argument("Invalid error threshold.");
                }
            } else if (argument == "--max-latency") {
                size_t position = 0;
                thresholds.maxLatency = stod(value, &position);
                if (position != value.size()) {
                    throw invalid_argument("Invalid latency threshold.");
                }
            } else if (argument == "--min-requests") {
                size_t position = 0;
                thresholds.minRequests = stoll(value, &position);
                if (position != value.size()) {
                    throw invalid_argument("Invalid request threshold.");
                }
            } else {
                throw invalid_argument("Unknown argument: " + argument);
            }
        }

        Strategy strategy;

        if (strategyArgument == "canary") {
            strategy = Strategy::CANARY;
        } else if (strategyArgument == "blue-green") {
            strategy = Strategy::BLUE_GREEN;
        } else {
            throw invalid_argument(
                "--strategy must be canary or blue-green."
            );
        }

        vector<Observation> observations = readObservations();

        ProgressiveDeployment deployment(strategy, thresholds);
        deployment.run(observations);
        deployment.report();

        return deployment.getStatus() == Status::PROMOTED ? 0 : 1;

    } catch (const exception& error) {
        cerr << "ERROR: " << error.what() << '\n';
        return 2;
    }
}
