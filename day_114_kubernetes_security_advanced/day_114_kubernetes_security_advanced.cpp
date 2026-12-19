// Day 114: Kubernetes Security Advanced
// Metric: admission or runtime policy violation count; review when signal >= 1.
// Compile: g++ -std=c++17 -O2 day_114_kubernetes_security_advanced.cpp -o demo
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
        {"privileged-pod", "payments-namespace", 2, "DENY", "privileged container and host namespace requested"},
        {"restricted-pod", "catalog-namespace", 0, "ALLOW", "restricted security context satisfies policy"},
        {"unbounded-workload", "batch-namespace", 1, "DENY", "resource limits are missing"},
        {"signed-image", "platform-namespace", 0, "ALLOW", "image signature and identity are accepted"}
    };
    std::map<std::string, int> counts;
    assert(!observations.empty());
    std::cout << "Day 114: Kubernetes Security Advanced\n";
    std::cout << "Metric: admission or runtime policy violation count; review when signal >= " << THRESHOLD << "\n";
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
