// Day 109: Distributed Tracing learning lab.
// Metric: span duration in milliseconds; review when signal >= 500.
// Synthetic records only. Compile with: g++ -std=c++17 -O2 day_109_distributed_tracing.cpp -o demo
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double THRESHOLD = 500;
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
        {"checkout-trace", "checkout-service", 920, "SLOW", "database span dominates end-to-end latency"},
        {"catalog-trace", "catalog-service", 180, "OK", "cache hit; short service span"},
        {"payment-trace", "payment-service", 640, "SLOW", "external provider call is slow"},
        {"profile-trace", "profile-service", 410, "WATCH", "near the latency objective"}
    };
    std::map<std::string, int> stateCounts;
    std::cout << "Day 109 - Distributed Tracing\n";
    std::cout << "Metric: span duration in milliseconds; review when signal >= "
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
