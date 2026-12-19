// Day 116: Self-Service Infrastructure. Build with g++ -std=c++17 -O2 day_116_self_service_infrastructure.cpp -o demo
// Metric: failed self-service provisioning percentage; review when signal >= 10. Synthetic data only.
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=10;
bool needsAttention(const Observation& r){
 if(r.name.empty()||r.scope.empty()||r.state.empty()||!std::isfinite(r.signal)||r.signal<0)
   throw std::invalid_argument("invalid observation");
 return r.signal >= THRESHOLD;
}
int main(){
 const std::vector<Observation> rows={
        {"dev-environment","development",2,"HEALTHY","template completed with standard policy"},
        {"staging-database","staging",18,"DEGRADED","quota and configuration validation failures"},
        {"preview-stack","preview",0,"HEALTHY","ephemeral environment created successfully"},
        {"test-cluster","testing",9,"WATCH","failure rate approaches the alert threshold"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 116 - Self-Service Infrastructure\n";
 std::cout<<"Metric: failed self-service provisioning percentage; review when signal >= "<<THRESHOLD<<"\n";
 for(const auto& r:rows){
  bool flag=needsAttention(r);++counts[r.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<r.name<<" ("<<r.scope<<"): "<<r.signal<<" - "<<r.context<<"\n";
 }
 assert(!rows.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts) std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
