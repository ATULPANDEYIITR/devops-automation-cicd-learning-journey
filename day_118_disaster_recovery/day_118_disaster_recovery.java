// Day 118: Disaster Recovery. Java 11+ synthetic learning lab.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_118_disaster_recovery{
 private static final double THRESHOLD=60;
 private static final class Observation{
  final String name,scope,state,context;final double signal;
  Observation(String n,String sc,double v,String st,String c){
   if(n==null||n.isBlank()||sc==null||sc.isBlank()||st==null||st.isBlank()||!Double.isFinite(v)||v<0)
    throw new IllegalArgumentException("invalid observation");
   name=n;scope=sc;signal=v;state=st;context=c;
  }
 }
 private static boolean needsAttention(Observation r){return r.signal >= THRESHOLD;}
 public static void main(String[] args){
  List<Observation> rows=List.of(
   new Observation("primary-database","database",38,"WITHIN_RTO","restore completed inside the 60-minute objective"),
   new Observation("object-storage","object-store",92,"RTO_BREACH","recovery took longer than objective"),
   new Observation("identity-service","identity",54,"WATCH","recovery close to the objective boundary"),
   new Observation("message-broker","messaging",21,"WITHIN_RTO","replica promoted and backlog replayed")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 118 - Disaster Recovery");
  System.out.println("Metric: observed recovery time in minutes; review when signal >= "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
