// Day 119: Enterprise DevOps Architecture. C++17 synthetic learning lab.
// Metric: change failure rate percentage; review when signal >= 15.
// Build: g++ -std=c++17 -O2 day_119_enterprise_devops_architecture.cpp -o demo
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=15;
bool needsAttention(const Observation& row){
 if(row.name.empty()||row.scope.empty()||row.state.empty()||!std::isfinite(row.signal)||row.signal<0)
  throw std::invalid_argument("invalid observation");
 return row.signal >= THRESHOLD;
}
int main(){
 const std::vector<Observation> observations={
        {"payments-release","payments-domain",21,"ELEVATED","release required emergency remediation"},
        {"customer-portal","digital-channel",8,"NORMAL","release passed verification"},
        {"data-platform","analytics-domain",17,"ELEVATED","configuration drift caused rollback"},
        {"identity-release","shared-services",4,"NORMAL","small batch with automated checks"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 119 - Enterprise DevOps Architecture\n";
 std::cout<<"Metric: change failure rate percentage; review when signal >= "<<THRESHOLD<<"\n";
 for(const auto& row:observations){
  bool flag=needsAttention(row);++counts[row.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<row.name<<" ("<<row.scope<<"): "<<row.signal<<" - "<<row.context<<"\n";
 }
 assert(!observations.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts)std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
