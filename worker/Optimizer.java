import com.google.gson.*;
import info.openrocket.core.document.Simulation;
import java.util.*;
import java.util.concurrent.*;

/**
 * Design optimizer. It sits outside the solver and only calls Engine.flight(): every candidate is one ordinary
 * deterministic flight of that exact design (fresh copy, the setup's own flight seed), so every number it reports is a
 * real simulated result. Nothing is interpolated or modelled by a surrogate.
 *
 * Search, in a unit cube over the variables' bounds:
 *   1. the current design plus a Latin-hypercube sample (seeded), flown in parallel;
 *   2. a parallel generalised pattern search from the best point: each round flies the 2d compass points at the current
 *      step together, moves to the best improvement or halves the step; stops at step < 1e-3, at the budget or on cancel.
 * With motor candidates the budget is split evenly and the search is repeated per motor. Candidates are ranked by value
 * only (then by order of creation), so the outcome is identical for any number of threads.
 */
final class Optimizer {
    interface Builder{Simulation build(JsonObject edits) throws Exception;}
    record Var(String part,String prop,String label,String unit,double lo,double hi,double start,boolean integer){}
    record Eval(int n,String motor,double[] x,double[] values,double objective,boolean feasible,Map<String,Object> metrics,List<String> violations,String error){}

    static final String[] KINDS={"targetApogee","maxApogee","minDrift","minLiftoffMass"};
    static double opt(JsonObject o,String k,double def,double lo,double hi){return o.has(k)&&!o.get(k).isJsonNull()?Engine.number(o,k,lo,hi):def;}

    final JsonObject baseEdits,settings,goal,limits;
    final List<Var> vars=new ArrayList<>();
    final Builder builder;
    final String kind;
    final double target;
    final Integer mount;
    final ExecutorService pool;
    final Map<String,Eval> cache=new HashMap<>();
    final List<Eval> all=new ArrayList<>();
    final List<Object[]> history=new ArrayList<>();
    final int budget,threads;
    final long start=System.nanoTime();
    int flights,doneFor;
    Eval bestAll;
    String currentMotor="";
    int flightSeed;

    Optimizer(JsonObject edits,Builder builder,JsonObject settings,JsonObject problem,int threads){
        this.baseEdits=edits==null?new JsonObject():edits;this.builder=builder;this.settings=settings;this.threads=threads;
        goal=problem.getAsJsonObject("goal");
        kind=goal.get("kind").getAsString();
        if(!Arrays.asList(KINDS).contains(kind))throw new IllegalArgumentException("Unknown optimization goal");
        target=goal.has("target")&&!goal.get("target").isJsonNull()?Engine.number(goal,"target",1,200000):Double.NaN;
        if((kind.equals("targetApogee")||kind.equals("minLiftoffMass"))&&Double.isNaN(target))throw new IllegalArgumentException("Enter a target apogee");
        limits=problem.has("constraints")?problem.getAsJsonObject("constraints"):new JsonObject();
        budget=(int)Engine.number(problem,"budget",10,2000);
        var vs=problem.getAsJsonArray("variables");
        if(vs==null||vs.size()<1||vs.size()>8)throw new IllegalArgumentException("Choose 1 to 8 design variables");
        var seen=new HashSet<String>();
        for(var e:vs){
            var v=e.getAsJsonObject();
            String part=v.get("part").getAsString(),prop=v.get("prop").getAsString();
            if(!seen.add(part+"/"+prop))throw new IllegalArgumentException("Each variable can be chosen once");
            double lo=v.get("min").getAsDouble(),hi=v.get("max").getAsDouble();
            if(!(Double.isFinite(lo)&&Double.isFinite(hi)&&hi>lo))throw new IllegalArgumentException("Each variable needs a minimum below its maximum");
            double s=v.has("value")&&!v.get("value").isJsonNull()?v.get("value").getAsDouble():(lo+hi)/2;
            vars.add(new Var(part,prop,v.has("label")?v.get("label").getAsString():prop,v.has("unit")?v.get("unit").getAsString():"",
                lo,hi,Math.max(lo,Math.min(hi,s)),v.has("integer")&&v.get("integer").getAsBoolean()));
        }
        mount=problem.has("mount")&&!problem.get("mount").isJsonNull()?problem.get("mount").getAsInt():null;
        pool=Executors.newFixedThreadPool(threads,r->{var t=new Thread(r,"optimizer");t.setDaemon(true);return t;});
    }

    static Object run(JsonObject edits,Builder builder,JsonObject settings,JsonObject problem) throws Exception {
        int cores=Runtime.getRuntime().availableProcessors();
        int threads=(int)opt(problem,"threads",0,0,64);
        threads=Math.max(1,threads==0?Math.min(Math.max(1,cores-1),6):threads);   // see MonteCarlo: no gain past 6
        var motors=new ArrayList<String>();
        if(problem.has("motors"))for(var m:problem.getAsJsonArray("motors"))motors.add(m.getAsString());
        if(motors.size()>12)throw new IllegalArgumentException("Choose at most 12 motors");
        if(!motors.isEmpty()&&!problem.has("mount"))throw new IllegalArgumentException("Choose the motor mount for the motor candidates");
        for(var m:motors)if(!Engine.motors.containsKey(m))throw new IllegalArgumentException("Motor unavailable: "+m);
        long seed=(long)opt(problem,"seed",1,0,9.007199254740991E15);
        var o=new Optimizer(edits,builder,settings,problem,threads);
        // One flight seed for every candidate, so wind turbulence is the same for all of them and results repeat exactly:
        // the setup's own seed if it has one, otherwise one derived from the optimization seed.
        o.flightSeed=settings.has("seed")?(int)Engine.number(settings,"seed",0,Integer.MAX_VALUE):new SplittableRandom(seed^0x5DEECE66DL).nextInt(Integer.MAX_VALUE);
        try{return o.solve(motors,seed);}finally{o.pool.shutdownNow();}
    }

    // ---- one flight ----
    double value(Var v,double x){
        double raw=v.lo+x*(v.hi-v.lo);
        return v.integer?Math.rint(raw):Math.rint(raw*100)/100;   // 0.01 in the property's unit: the value the design gets
    }
    JsonObject editsFor(double[] values){
        var e=baseEdits.deepCopy();
        for(int i=0;i<vars.size();i++){
            var v=vars.get(i);
            var p=e.has(v.part)?e.getAsJsonObject(v.part):new JsonObject();
            p.addProperty(v.prop,values[i]);e.add(v.part,p);
        }
        return e;
    }
    JsonObject settingsFor(String motor){
        var s=settings.deepCopy();
        s.addProperty("seed",flightSeed);
        // Gusts off: OpenRocket's turbulence does not repeat exactly from its seed, and a noisy result would mislead
        // the search. Candidates fly the steady average wind (each wind level keeps its speed and direction).
        s.addProperty("deviation",0);
        if(s.has("levels"))for(var l:s.getAsJsonArray("levels"))l.getAsJsonObject().addProperty("deviation",0);
        if(!motor.isEmpty()){s.addProperty("motor",motor);s.addProperty("mount",mount);}
        return s;
    }
    String key(String motor,double[] values){return motor+"|"+Arrays.toString(values);}

    @SuppressWarnings("unchecked")
    Eval fly(int n,String motor,double[] x,double[] values){
        try{
            var sim=builder.build(editsFor(values));
            var f=(Map<String,Object>)Engine.flight(sim,settingsFor(motor));
            var a=(Map<String,Object>)f.get("analysis");
            var rows=(List<Double[]>)f.get("rows");
            double accel=0,mach=0,mass=Double.NaN;
            for(var r:rows){if(r[3]!=null)accel=Math.max(accel,r[3]);if(r[8]!=null)mach=Math.max(mach,r[8]);}
            if(!rows.isEmpty()&&rows.get(0)[9]!=null)mass=rows.get(0)[9]*1000;
            var m=new LinkedHashMap<String,Object>();
            m.put("apogee",f.get("apogee"));m.put("speed",f.get("speed"));
            m.put("minStability",a.get("minStability"));m.put("rodSpeed",a.get("rodSpeed"));
            m.put("groundSpeed",a.get("groundSpeed"));m.put("drift",a.get("drift"));
            m.put("liftoffMass",Engine.finite(mass));m.put("maxAccel",accel/9.80665);m.put("maxMach",mach);
            m.put("deploySpeed",a.get("deploySpeed"));m.put("duration",f.get("duration"));
            var viol=new ArrayList<String>();
            double pen=penalty(m,viol);
            double obj=objective(m);
            boolean ok=viol.isEmpty()&&Double.isFinite(obj);
            return new Eval(n,motor,x,values,ok?obj:1e3+pen+(Double.isFinite(obj)?Math.atan(obj)/10:1),ok,m,viol,null);
        }catch(Exception e){
            String msg=e.getMessage()==null?e.getClass().getSimpleName():e.getMessage();
            return new Eval(n,motor,x,values,1e6,false,Map.of(),List.of(msg),msg);
        }
    }
    static double num(Map<String,Object> m,String k){return m.get(k) instanceof Number v?v.doubleValue():Double.NaN;}
    double objective(Map<String,Object> m){
        double ap=num(m,"apogee");
        return switch(kind){
            case "targetApogee"->Math.abs(ap-target)/target;
            case "maxApogee"->-ap/1000;
            case "minDrift"->num(m,"drift")/1000;
            default->num(m,"liftoffMass")/1000;
        };
    }
    boolean on(String k){return limits.has(k)&&!limits.get(k).isJsonNull();}
    double lim(String k){return limits.get(k).getAsDouble();}
    /** Sum of normalized limit violations; each violated limit is named. A missing value counts as violated. */
    double penalty(Map<String,Object> m,List<String> out){
        double p=0;
        if(on("minStability")){double v=num(m,"minStability"),l=lim("minStability");if(!(v>=l)){p+=Double.isNaN(v)?1:(l-v)/Math.max(l,0.1);out.add("minStability");}}
        if(on("maxStability")){double v=num(m,"minStability"),l=lim("maxStability");if(!(v<=l)){p+=Double.isNaN(v)?1:(v-l)/Math.max(l,0.1);out.add("maxStability");}}
        if(on("rodSpeed")){double v=num(m,"rodSpeed"),l=lim("rodSpeed");if(!(v>=l)){p+=Double.isNaN(v)?1:(l-v)/Math.max(l,1);out.add("rodSpeed");}}
        if(on("groundSpeed")){double v=num(m,"groundSpeed"),l=lim("groundSpeed");if(!(v<=l)){p+=Double.isNaN(v)?1:(v-l)/Math.max(l,1);out.add("groundSpeed");}}
        if(on("maxAccel")){double v=num(m,"maxAccel"),l=lim("maxAccel");if(!(v<=l)){p+=Double.isNaN(v)?1:(v-l)/Math.max(l,1);out.add("maxAccel");}}
        if(kind.equals("minLiftoffMass")){
            double tol=on("apogeeTolerance")?lim("apogeeTolerance"):2,ap=num(m,"apogee"),err=Math.abs(ap-target)/target*100;
            if(!(err<=tol)){p+=Double.isNaN(err)?1:(err-tol)/100;out.add("apogeeTolerance");}
        }
        return p;
    }

    // ---- batches ----
    /** Flies the points not seen before (in parallel, in list order), then returns all of them in list order. */
    List<Eval> batch(String motor,List<double[]> xs) throws Exception {
        var out=new Eval[xs.size()];
        var todo=new ArrayList<Integer>();var futures=new ArrayList<Future<Eval>>();
        var pending=new HashMap<String,Integer>();
        for(int i=0;i<xs.size();i++){
            var x=xs.get(i);var values=new double[vars.size()];
            for(int j=0;j<values.length;j++)values[j]=value(vars.get(j),x[j]);
            String k=key(motor,values);
            if(cache.containsKey(k)){out[i]=cache.get(k);continue;}
            if(pending.containsKey(k))continue;
            if(flights+todo.size()>=doneFor||Engine.cancelled)continue;
            pending.put(k,i);todo.add(i);
            final int n=flights+todo.size();
            futures.add(pool.submit(()->Engine.cancelled?null:fly(n,motor,x,values)));
        }
        for(int t=0;t<todo.size();t++){
            var e=futures.get(t).get();
            if(e==null)continue;
            flights++;
            out[todo.get(t)]=e;cache.put(key(motor,e.values),e);all.add(e);
            if(bestAll==null||better(e,bestAll))bestAll=e;
            history.add(new Object[]{flights,display(bestAll),bestAll.feasible});
        }
        // Duplicates inside the batch take the flown result.
        for(int i=0;i<xs.size();i++)if(out[i]==null){
            var values=new double[vars.size()];
            for(int j=0;j<values.length;j++)values[j]=value(vars.get(j),xs.get(i)[j]);
            out[i]=cache.get(key(motor,values));
        }
        Engine.progress(Engine.map("op","optimize","done",flights,"total",budget,"motor",currentMotor,
            "best",bestAll==null?null:display(bestAll),"feasible",bestAll!=null&&bestAll.feasible,"elapsed",(System.nanoTime()-start)/1e9));
        var list=new ArrayList<Eval>();
        for(var e:out)list.add(e);
        return list;
    }
    static boolean better(Eval a,Eval b){return a.objective<b.objective-1e-12||(Math.abs(a.objective-b.objective)<=1e-12&&a.n<b.n);}
    /** The objective in the user's terms: metres off target, metres of apogee or drift, grams. */
    Double display(Eval e){
        if(e.metrics.isEmpty())return null;
        return Engine.finite(switch(kind){
            case "targetApogee"->num(e.metrics,"apogee")-target;
            case "maxApogee"->num(e.metrics,"apogee");
            case "minDrift"->num(e.metrics,"drift");
            default->num(e.metrics,"liftoffMass");
        });
    }

    // ---- search ----
    Eval search(String motor,SplittableRandom r,int share,Eval[] baselineOut) throws Exception {
        currentMotor=motor;
        doneFor=Math.min(budget,flights+share);
        int d=vars.size();
        var start=new double[d];
        for(int j=0;j<d;j++){var v=vars.get(j);start[j]=(v.start-v.lo)/(v.hi-v.lo);}
        int n0=Math.max(2,Math.min(Math.max(12,4*d),share/2));
        var pts=new ArrayList<double[]>();pts.add(start);
        var perm=new int[d][n0];
        for(int j=0;j<d;j++){
            for(int i=0;i<n0;i++)perm[j][i]=i;
            for(int i=n0-1;i>0;i--){int k=r.nextInt(i+1),t=perm[j][i];perm[j][i]=perm[j][k];perm[j][k]=t;}
        }
        for(int i=0;i<n0;i++){var x=new double[d];for(int j=0;j<d;j++)x[j]=(perm[j][i]+r.nextDouble())/n0;pts.add(x);}
        var first=batch(motor,pts);
        if(baselineOut!=null)baselineOut[0]=first.get(0);
        Eval center=null;
        for(var e:first)if(e!=null&&(center==null||better(e,center)))center=e;
        if(center==null)return null;
        double step=0.25;
        while(step>=1e-3&&flights<doneFor&&!Engine.cancelled){
            var polls=new ArrayList<double[]>();
            for(int j=0;j<d;j++)for(int s=-1;s<=1;s+=2){
                var x=center.x.clone();x[j]=Math.max(0,Math.min(1,x[j]+s*step));
                if(x[j]!=center.x[j])polls.add(x);
            }
            Eval bestPoll=null;
            for(var e:batch(motor,polls))if(e!=null&&(bestPoll==null||better(e,bestPoll)))bestPoll=e;
            if(bestPoll!=null&&bestPoll.objective<center.objective-1e-12)center=bestPoll;
            else step/=2;
        }
        return center;
    }

    Object solve(List<String> motors,long seed) throws Exception {
        var root=new SplittableRandom(seed);
        var runs=new ArrayList<Object>();
        Eval baseline=null;
        var list=motors.isEmpty()?List.of(""):motors;
        for(int i=0;i<list.size()&&!Engine.cancelled;i++){
            int share=(budget-flights)/(list.size()-i);
            var b=new Eval[1];
            var best=search(list.get(i),root.split(),share,i==0?b:null);
            if(i==0)baseline=b[0];
            if(!list.get(i).isEmpty()){
                var m=Engine.motors.get(list.get(i));
                runs.add(Engine.map("motor",list.get(i),"code",m.getDesignation(),"best",best==null?null:describe(best)));
            }
        }
        if(bestAll==null)throw new java.io.IOException("Optimization stopped before any flight finished");
        // Top designs: distinct candidates, best first.
        var sorted=new ArrayList<>(all);
        sorted.sort((a,b)->better(a,b)?-1:better(b,a)?1:0);
        var top=new ArrayList<Object>();
        for(var e:sorted){if(top.size()>=10)break;top.add(describe(e));}
        var vlist=new ArrayList<Object>();
        for(int j=0;j<vars.size();j++){
            var v=vars.get(j);
            vlist.add(Engine.map("part",v.part,"prop",v.prop,"label",v.label,"unit",v.unit,"min",v.lo,"max",v.hi,
                "baseline",baseline==null?v.start:baseline.values[j],"best",bestAll.values[j],
                "atBound",bestAll.values[j]<=v.lo+1e-9||bestAll.values[j]>=v.hi-1e-9));
        }
        var edits=new JsonObject();
        for(int j=0;j<vars.size();j++){
            var v=vars.get(j);
            var p=edits.has(v.part)?edits.getAsJsonObject(v.part):new JsonObject();
            p.addProperty(v.prop,bestAll.values[j]);edits.add(v.part,p);
        }
        var cons=new ArrayList<Object>();
        for(var k:List.of("minStability","maxStability","rodSpeed","groundSpeed","maxAccel")){
            if(!on(k))continue;
            String metric=k.equals("maxStability")?"minStability":k;
            double v=num(bestAll.metrics,metric),l=lim(k);
            cons.add(Engine.map("name",k,"limit",l,"value",Engine.finite(v),"ok",!bestAll.violations.contains(k),
                "active",Double.isFinite(v)&&Math.abs(v-l)<=0.03*Math.max(Math.abs(l),1)));
        }
        if(kind.equals("minLiftoffMass"))cons.add(Engine.map("name","apogeeTolerance","limit",on("apogeeTolerance")?lim("apogeeTolerance"):2,
            "value",Engine.finite(Math.abs(num(bestAll.metrics,"apogee")-target)/target*100),"ok",!bestAll.violations.contains("apogeeTolerance"),"active",false));
        var hist=new ArrayList<Object>();
        for(var h:history)hist.add(Arrays.asList(h));
        String message=bestAll.feasible?null:bestAll.error!=null&&bestAll.metrics.isEmpty()?"No candidate could fly: "+bestAll.error
            :"No design met every limit. The closest one is shown; widen the variable ranges or relax the limits.";
        var lims=List.of(
            "Nominal conditions only: the setup's wind and launch, with one flight seed for every candidate. Check the chosen design with a Monte Carlo study.",
            "Gusts are turned off during the search (steady average wind, flight seed "+flightSeed+") so every candidate compares fairly and repeats exactly. A normal run with your setup's gusts can differ slightly; the Monte Carlo check covers gusts and other scatter.",
            "A local optimum inside the ranges you gave; a different start or wider ranges can find another.",
            "Values are rounded to 0.01 in each property's unit; whole-number properties to whole numbers.",
            "Stability limits use the lowest stability in powered and coasting flight reported by the solver; landing speed is the sustainer's.",
            "Parts you do not choose keep their current values; masses and CG follow from OpenRocket's own component model.");
        return Engine.map("goal",kind,"target",Engine.finite(target),"variables",vlist,"edits",edits,
            "baseline",baseline==null?null:describe(baseline),"best",describe(bestAll),"feasible",bestAll.feasible,"message",message,
            "constraints",cons,"history",hist,"top",top,"motors",runs,"evaluations",flights,"budget",budget,"cancelled",Engine.cancelled,
            "threads",threads,"seed",seed,"flightSeed",flightSeed,"elapsed",(System.nanoTime()-start)/1e9,"name",settings.has("title")?settings.get("title").getAsString():"",
            "assumptions","Every candidate is a full OpenRocket flight of that exact design; nothing is interpolated. Latin-hypercube start, then parallel pattern search.",
            "limitations",lims);
    }
    Map<String,Object> describe(Eval e){
        return Engine.map("n",e.n,"motor",e.motor,"code",e.motor.isEmpty()?"":Engine.motors.get(e.motor).getDesignation(),
            "values",e.values,"objective",display(e),"feasible",e.feasible,"metrics",e.metrics,"violations",e.violations,"error",e.error);
    }
}
