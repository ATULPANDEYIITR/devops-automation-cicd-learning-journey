// Day 108: Centralized Logging learning lab.
// Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= 5.
// Synthetic records only. Compile with: g++ -std=c++17 -O2 day_108_centralized_logging.cpp -o demo
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double THRESHOLD = 5;
struct Observation {
    std::string name;
    std::string scope;
    double signal;
    std::string state;
    std::string context;
};

bool valid(const Observation& record) {
    return !record.name.empty() && !record.scope.empty() &&
           !record.state.empty() && std::isfinite(record.signal) && record.signal >= 0.0;
}

bool needsAttention(const Observation& record) {
    if (!valid(record)) throw std::invalid_argument("invalid observation: " + record.name);
    return record.signal >= THRESHOLD;
}
}

int main() {
    const std::vector<Observation> observations = {
        {"api-gateway", "production", 6, "CRITICAL", "upstream connection pool exhausted"},
        {"worker-retry", "production", 4, "WARN", "retry count approaching limit"},
        {"auth-failure", "production", 5, "ERROR", "token validation failures increased"},
        {"health-probe", "staging", 2, "DEBUG", "readiness probe completed"}
    };
    std::map<std::string, int> stateCounts;
    std::cout << "Day 108 - Centralized Logging\n";
    std::cout << "Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= "
              << THRESHOLD << "\n";
    for (const auto& record : observations) {
        const bool review = needsAttention(record);
        ++stateCounts[record.state];
        std::cout << (review ? "[REVIEW] " : "[OK] ")
                  << record.name << " (" << record.scope << "): "
                  << record.signal << " - " << record.context << "\n";
    }
    std::cout << "Summary by state:\n";
    for (const auto& [state, count] : stateCounts)
        std::cout << "  " << state << ": " << count << "\n";
    std::cout << "A review flag requests investigation, not automatic remediation.\n";
    return observations.empty() ? 1 : 0;
}
