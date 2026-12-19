// Day 115: Platform Engineering. Build with g++ -std=c++17 -O2 day_115_platform_engineering.cpp -o demo
// Metric: developer platform request lead time in minutes; review when signal >= 30. Synthetic data only.
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=30;
bool needsAttention(const Observation& r){
 if(r.name.empty()||r.scope.empty()||r.state.empty()||!std::isfinite(r.signal)||r.signal<0)
   throw std::invalid_argument("invalid observation");
 return r.signal >= THRESHOLD;
}
int main(){
 const std::vector<Observation> rows={
        {"golden-path-api","service-template",12,"ON_TRACK","standard service template provisioned"},
        {"custom-cluster","cluster-request",74,"SLOW","manual approvals create a queue"},
        {"preview-env","preview-environment",18,"ON_TRACK","environment created from a reusable template"},
        {"database-request","database-service",42,"SLOW","team waits for a manual ticket"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 115 - Platform Engineering\n";
 std::cout<<"Metric: developer platform request lead time in minutes; review when signal >= "<<THRESHOLD<<"\n";
 for(const auto& r:rows){
  bool flag=needsAttention(r);++counts[r.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<r.name<<" ("<<r.scope<<"): "<<r.signal<<" - "<<r.context<<"\n";
 }
 assert(!rows.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts) std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
