// Day 120: Capstone Project. Java 11+ synthetic learning lab.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_120_capstone_project{
 private static final double THRESHOLD=90;
 private static final class Observation{
  final String name,scope,state,context;final double signal;
  Observation(String n,String sc,double v,String st,String c){
   if(n==null||n.isBlank()||sc==null||sc.isBlank()||st==null||st.isBlank()||!Double.isFinite(v)||v<0)
    throw new IllegalArgumentException("invalid observation");
   name=n;scope=sc;signal=v;state=st;context=c;
  }
 }
 private static boolean needsAttention(Observation r){return r.signal < THRESHOLD;}
 public static void main(String[] args){
  List<Observation> rows=List.of(
   new Observation("build-stage","CI-pipeline",96,"READY","tests and quality gates passed"),
   new Observation("security-stage","security-gates",72,"BLOCKED","image scan and provenance checks incomplete"),
   new Observation("gitops-stage","deployment-sync",94,"READY","desired state reconciled successfully"),
   new Observation("recovery-stage","recovery-test",84,"REVIEW","restore evidence needs improvement")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 120 - Capstone Project");
  System.out.println("Metric: release readiness score from 0 to 100; review when signal < "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
