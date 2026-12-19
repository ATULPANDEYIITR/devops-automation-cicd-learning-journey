// Day 117: Multi-Cloud DevOps. Java 11+; synthetic data only.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_117_multi_cloud_devops{
 private static final double THRESHOLD=250;
 private static final class Observation{
  final String name,scope,state,context;final double signal;
  Observation(String n,String s,double v,String st,String c){
   if(n==null||n.isBlank()||s==null||s.isBlank()||st==null||st.isBlank()||!Double.isFinite(v)||v<0)
    throw new IllegalArgumentException("invalid observation");
   name=n;scope=s;signal=v;state=st;context=c;
  }
 }
 private static boolean needsAttention(Observation r){return r.signal >= THRESHOLD;}
 public static void main(String[] args){
  List<Observation> rows=List.of(
            new Observation("aws-primary","aws/us-east",120,"HEALTHY","primary region within latency objective"),
            new Observation("azure-secondary","azure/west-europe",290,"DEGRADED","inter-cloud route adds latency"),
            new Observation("gcp-analytics","gcp/europe-west",180,"HEALTHY","analytics workload meets target"),
            new Observation("cross-cloud-replica","aws-to-azure",410,"SLOW","replication path needs capacity review")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 117 - Multi-Cloud DevOps");
  System.out.println("Metric: cross-cloud request latency in milliseconds; review when signal >= "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
