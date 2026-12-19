// Day 111: DevSecOps learning lab.
// Metric: security finding severity rank (1=low through 5=critical); review when signal >= 4.
// Synthetic records only. Compile with: g++ -std=c++17 -O2 day_111_devsecops.cpp -o demo
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double THRESHOLD = 4;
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
        {"dependency-audit", "dependencies", 5, "CRITICAL", "known critical dependency advisory"},
        {"secret-scan", "source-repository", 4, "HIGH", "possible credential pattern needs verification"},
        {"sast-review", "application-code", 2, "LOW", "low-severity static analysis observation"},
        {"container-policy", "build-image", 3, "MEDIUM", "base image requires routine patch review"}
    };
    std::map<std::string, int> stateCounts;
    std::cout << "Day 111 - DevSecOps\n";
    std::cout << "Metric: security finding severity rank (1=low through 5=critical); review when signal >= "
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
