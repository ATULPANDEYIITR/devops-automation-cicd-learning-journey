// Day 119: Enterprise DevOps Architecture. Java 11+ synthetic learning lab.
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
public class day_119_enterprise_devops_architecture{
 private static final double THRESHOLD=15;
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
   new Observation("payments-release","payments-domain",21,"ELEVATED","release required emergency remediation"),
   new Observation("customer-portal","digital-channel",8,"NORMAL","release passed verification"),
   new Observation("data-platform","analytics-domain",17,"ELEVATED","configuration drift caused rollback"),
   new Observation("identity-release","shared-services",4,"NORMAL","small batch with automated checks")
  );
  Map<String,Integer> counts=new TreeMap<>();
  System.out.println("Day 119 - Enterprise DevOps Architecture");
  System.out.println("Metric: change failure rate percentage; review when signal >= "+THRESHOLD);
  for(Observation r:rows){
   boolean flag=needsAttention(r);counts.merge(r.state,1,Integer::sum);
   System.out.println((flag?"[REVIEW] ":"[OK] ")+r.name+" ("+r.scope+"): "+r.signal+" - "+r.context);
  }
  System.out.println("Summary by state: "+counts);
 }
}
