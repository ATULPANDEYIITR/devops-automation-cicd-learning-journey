// Day 113: Container Security Scanning
// Metric: critical or high vulnerability count; review when signal >= 1.
// Compile: g++ -std=c++17 -O2 day_113_container_security_scanning.cpp -o demo
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct Observation { std::string name, scope; double signal; std::string state, context; };
constexpr double THRESHOLD = 1;

bool needsAttention(const Observation& row) {
    if (row.name.empty() || row.scope.empty() || row.state.empty() ||
        !std::isfinite(row.signal) || row.signal < 0) {
        throw std::invalid_argument("invalid observation");
    }
    return row.signal >= THRESHOLD;
}

int main() {
    const std::vector<Observation> observations = {
        {"api-image", "registry/api:1.4", 3, "BLOCK", "critical package vulnerability detected"},
        {"web-image", "registry/web:2.1", 0, "PASS", "no critical or high findings in sample"},
        {"worker-image", "registry/worker:3.0", 1, "REVIEW", "one high finding requires triage"},
        {"agent-image", "registry/agent:1.8", 0, "PASS", "base image meets the sample threshold"}
    };
    std::map<std::string, int> counts;
    assert(!observations.empty());
    std::cout << "Day 113: Container Security Scanning\n";
    std::cout << "Metric: critical or high vulnerability count; review when signal >= " << THRESHOLD << "\n";
    for (const auto& row : observations) {
        const bool review = needsAttention(row);
        ++counts[row.state];
        std::cout << (review ? "[REVIEW] " : "[OK] ") << row.name
                  << " (" << row.scope << "): " << row.signal << " - " << row.context << "\n";
    }
    std::cout << "Summary by state:\n";
    for (const auto& [state, count] : counts) std::cout << "  " << state << ": " << count << "\n";
    std::cout << "A review flag requires human triage.\n";
    return 0;
}
