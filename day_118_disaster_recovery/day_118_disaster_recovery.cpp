// Day 118: Disaster Recovery. C++17 synthetic learning lab.
// Metric: observed recovery time in minutes; review when signal >= 60.
// Build: g++ -std=c++17 -O2 day_118_disaster_recovery.cpp -o demo
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=60;
bool needsAttention(const Observation& row){
 if(row.name.empty()||row.scope.empty()||row.state.empty()||!std::isfinite(row.signal)||row.signal<0)
  throw std::invalid_argument("invalid observation");
 return row.signal >= THRESHOLD;
}
int main(){
 const std::vector<Observation> observations={
        {"primary-database","database",38,"WITHIN_RTO","restore completed inside the 60-minute objective"},
        {"object-storage","object-store",92,"RTO_BREACH","recovery took longer than objective"},
        {"identity-service","identity",54,"WATCH","recovery close to the objective boundary"},
        {"message-broker","messaging",21,"WITHIN_RTO","replica promoted and backlog replayed"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 118 - Disaster Recovery\n";
 std::cout<<"Metric: observed recovery time in minutes; review when signal >= "<<THRESHOLD<<"\n";
 for(const auto& row:observations){
  bool flag=needsAttention(row);++counts[row.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<row.name<<" ("<<row.scope<<"): "<<row.signal<<" - "<<row.context<<"\n";
 }
 assert(!observations.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts)std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
