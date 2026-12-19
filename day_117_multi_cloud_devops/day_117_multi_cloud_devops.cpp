// Day 117: Multi-Cloud DevOps. Build with g++ -std=c++17 -O2 day_117_multi_cloud_devops.cpp -o demo
// Metric: cross-cloud request latency in milliseconds; review when signal >= 250. Synthetic data only.
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
struct Observation{std::string name,scope;double signal;std::string state,context;};
constexpr double THRESHOLD=250;
bool needsAttention(const Observation& r){
 if(r.name.empty()||r.scope.empty()||r.state.empty()||!std::isfinite(r.signal)||r.signal<0)
   throw std::invalid_argument("invalid observation");
 return r.signal >= THRESHOLD;
}
int main(){
 const std::vector<Observation> rows={
        {"aws-primary","aws/us-east",120,"HEALTHY","primary region within latency objective"},
        {"azure-secondary","azure/west-europe",290,"DEGRADED","inter-cloud route adds latency"},
        {"gcp-analytics","gcp/europe-west",180,"HEALTHY","analytics workload meets target"},
        {"cross-cloud-replica","aws-to-azure",410,"SLOW","replication path needs capacity review"}
 };
 std::map<std::string,int> counts;
 std::cout<<"Day 117 - Multi-Cloud DevOps\n";
 std::cout<<"Metric: cross-cloud request latency in milliseconds; review when signal >= "<<THRESHOLD<<"\n";
 for(const auto& r:rows){
  bool flag=needsAttention(r);++counts[r.state];
  std::cout<<(flag?"[REVIEW] ":"[OK] ")<<r.name<<" ("<<r.scope<<"): "<<r.signal<<" - "<<r.context<<"\n";
 }
 assert(!rows.empty());
 std::cout<<"Summary by state:\n";
 for(const auto& [state,count]:counts) std::cout<<"  "<<state<<": "<<count<<"\n";
 return 0;
}
