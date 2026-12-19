// Day 120: Capstone Project. C++17 synthetic learning lab.
// Metric: release readiness score from 0 to 100; review when signal < 90.
// Build: g++ -std=c++17 -O2 day_120_capstone_project.cpp -o demo
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=90;
bool needsAttention(const Observation& row){
 if(row.name.empty()||row.scope.empty()||row.state.empty()||!std::isfinite(row.signal)||row.signal<0)
  throw std::invalid_argument("invalid observation");
 return row.signal < THRESHOLD;
}
int main(){
 const std::vector<Observation> observations={
        {"build-stage","CI-pipeline",96,"READY","tests and quality gates passed"},
        {"security-stage","security-gates",72,"BLOCKED","image scan and provenance checks incomplete"},
        {"gitops-stage","deployment-sync",94,"READY","desired state reconciled successfully"},
        {"recovery-stage","recovery-test",84,"REVIEW","restore evidence needs improvement"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 120 - Capstone Project\n";
 std::cout<<"Metric: release readiness score from 0 to 100; review when signal < "<<THRESHOLD<<"\n";
 for(const auto& row:observations){
  bool flag=needsAttention(row);++counts[row.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<row.name<<" ("<<row.scope<<"): "<<row.signal<<" - "<<row.context<<"\n";
 }
 assert(!observations.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts)std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
