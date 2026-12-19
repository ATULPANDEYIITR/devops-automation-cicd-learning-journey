// Day 116: Self-Service Infrastructure. Java 11+; synthetic data only.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_116_self_service_infrastructure{
 private static final double THRESHOLD=10;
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
            new Observation("dev-environment","development",2,"HEALTHY","template completed with standard policy"),
            new Observation("staging-database","staging",18,"DEGRADED","quota and configuration validation failures"),
            new Observation("preview-stack","preview",0,"HEALTHY","ephemeral environment created successfully"),
            new Observation("test-cluster","testing",9,"WATCH","failure rate approaches the alert threshold")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 116 - Self-Service Infrastructure");
  System.out.println("Metric: failed self-service provisioning percentage; review when signal >= "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
