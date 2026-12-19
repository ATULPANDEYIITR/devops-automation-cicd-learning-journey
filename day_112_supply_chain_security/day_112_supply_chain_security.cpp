// Day 112: Supply Chain Security
// Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= 70.
// Compile: g++ -std=c++17 -O2 day_112_supply_chain_security.cpp -o demo
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct Observation { std::string name, scope; double signal; std::string state, context; };
constexpr double THRESHOLD = 70;

bool needsAttention(const Observation& row) {
    if (row.name.empty() || row.scope.empty() || row.state.empty() ||
        !std::isfinite(row.signal) || row.signal < 0) {
        throw std::invalid_argument("invalid observation");
    }
    return row.signal >= THRESHOLD;
}

int main() {
    const std::vector<Observation> observations = {
        {"release-api", "api-service", 88, "UNVERIFIED", "provenance statement is missing"},
        {"release-web", "web-frontend", 24, "VERIFIED", "signed artifact and build attestation found"},
        {"release-worker", "async-worker", 73, "REVIEW", "dependency inventory contains an unresolved item"},
        {"release-cli", "deployment-cli", 12, "VERIFIED", "digest and signature match expected values"}
    };
    std::map<std::string, int> counts;
    assert(!observations.empty());
    std::cout << "Day 112: Supply Chain Security\n";
    std::cout << "Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= " << THRESHOLD << "\n";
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
