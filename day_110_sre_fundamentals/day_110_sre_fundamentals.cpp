// Day 110: SRE Fundamentals learning lab.
// Metric: observed availability percentage; review when signal < 99.9.
// Synthetic records only. Compile with: g++ -std=c++17 -O2 day_110_sre_fundamentals.cpp -o demo
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double THRESHOLD = 99.9;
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
    return record.signal < THRESHOLD;
}
}

int main() {
    const std::vector<Observation> observations = {
        {"availability-24h", "last-24h", 99.97, "OK", "availability within objective"},
        {"availability-7d", "last-7d", 99.88, "WATCH", "slightly below the 99.9 percent objective"},
        {"availability-30d", "last-30d-identity", 99.5, "BREACH", "error budget consumed faster than planned"},
        {"availability-catalog", "last-30d-catalog", 99.995, "OK", "strong availability; review latency too"}
    };
    std::map<std::string, int> stateCounts;
    std::cout << "Day 110 - SRE Fundamentals\n";
    std::cout << "Metric: observed availability percentage; review when signal < "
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
