// Day 115: Platform Engineering. Java 11+; synthetic data only.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_115_platform_engineering{
 private static final double THRESHOLD=30;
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
            new Observation("golden-path-api","service-template",12,"ON_TRACK","standard service template provisioned"),
            new Observation("custom-cluster","cluster-request",74,"SLOW","manual approvals create a queue"),
            new Observation("preview-env","preview-environment",18,"ON_TRACK","environment created from a reusable template"),
            new Observation("database-request","database-service",42,"SLOW","team waits for a manual ticket")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 115 - Platform Engineering");
  System.out.println("Metric: developer platform request lead time in minutes; review when signal >= "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
