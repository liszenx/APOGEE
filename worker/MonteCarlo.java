import com.google.gson.*;
import info.openrocket.core.document.Simulation;
import java.util.*;
import java.util.concurrent.*;

/**
 * Optional Monte Carlo uncertainty study. It sits outside the deterministic solver and only calls Engine.flight():
 * every sample is one ordinary deterministic flight with perturbed inputs, on its own fresh copy of the design.
 *
 * Reproducibility: the study seed is split into one independent SplittableRandom stream per sample index before any
 * flight starts, each sample draws all its factors in a fixed order (even factors set to zero), and statistics are
 * taken in sample order. Results are therefore bit-identical for any number of threads.
 */
final class MonteCarlo {
    record Mount(int mount,String key,double ejection,String event,double delay,boolean varies){}
    record Stage(int stage,String event,double delay,Double altitude,boolean varies){}
    record Sample(Map<String,Object> row,List<Map<String,Object>> branches,Set<String> codes,String error){}

    static double clip(double v,double lo,double hi){return Math.max(lo,Math.min(hi,v));}
    static double opt(JsonObject o,String k,double def,double lo,double hi){return o.has(k)&&!o.get(k).isJsonNull()?Engine.number(o,k,lo,hi):def;}

    static Object run(Simulation probe,Callable<Simulation> fresh,JsonObject settings,JsonObject spread) throws Exception {
        int n=(int)Engine.number(spread,"runs",10,2000);
        long seed=(long)Engine.number(spread,"seed",0,9.007199254740991E15);
        double conf=opt(spread,"confidence",0.95,0.5,0.999);
        int cores=Runtime.getRuntime().availableProcessors();
        // Measured on a 14-core laptop: 28 flights/s on 1 thread, 69 on 6, 72 on 8, no more after that; the rest stays free for the app.
        int auto=Math.max(1,Math.min(cores-1,8));
        int threads=(int)opt(spread,"threads",0,0,64);
        threads=Math.max(1,Math.min(threads==0?auto:threads,n));
        double windSd=opt(spread,"windSd",0,0,50),dirSd=opt(spread,"directionSd",0,0,180),rodSd=opt(spread,"rodSd",0,0,30),
            thrustSd=opt(spread,"thrustSd",0,0,30)/100,massSd=opt(spread,"massSd",0,0,30)/100,dragSd=opt(spread,"dragSd",0,0,50)/100,
            ignitionSd=opt(spread,"ignitionSd",0,0,10),separationSd=opt(spread,"separationSd",0,0,10);

        // The nominal flight: the user's setup and staging resolved once, then restated in full for every sample.
        var so=probe.getOptions();
        double wind=settings.has("wind")?settings.get("wind").getAsDouble():so.getAverageWindModel().getAverage();
        double direction=settings.has("direction")?settings.get("direction").getAsDouble():Math.toDegrees(so.getAverageWindModel().getDirection());
        double rod=settings.has("rodAngle")?settings.get("rodAngle").getAsDouble():Math.toDegrees(so.getLaunchRodAngle());
        Staging.apply(probe,settings,Engine.motors);
        var mounts=new ArrayList<Mount>();var stages=new ArrayList<Stage>();
        for(var so2:Staging.read(probe.getActiveConfiguration())){
            @SuppressWarnings("unchecked") var s=(Map<String,Object>)so2;
            if(!Boolean.TRUE.equals(s.get("active")))continue;
            boolean launch=Boolean.TRUE.equals(s.get("launch"));
            @SuppressWarnings("unchecked") var ms=(List<Map<String,Object>>)s.get("mounts");
            for(var m:ms){
                @SuppressWarnings("unchecked") var motor=(Map<String,Object>)m.get("motor");
                @SuppressWarnings("unchecked") var ig=(Map<String,Object>)m.get("ignition");
                String ev=String.valueOf(ig.get("event"));
                boolean varies=motor!=null&&!ev.equals("NEVER")&&!ev.equals("LAUNCH")&&!(ev.equals("AUTOMATIC")&&launch);
                mounts.add(new Mount(((Number)m.get("mount")).intValue(),motor==null?"":String.valueOf(motor.get("key")),
                    ((Number)m.get("ejectionDelay")).doubleValue(),ev,((Number)ig.get("delay")).doubleValue(),varies));
            }
            @SuppressWarnings("unchecked") var sep=(Map<String,Object>)s.get("separation");
            if(sep!=null){
                String ev=String.valueOf(sep.get("event"));
                Object alt=sep.get("altitude");
                stages.add(new Stage(((Number)s.get("stage")).intValue(),ev,((Number)sep.get("delay")).doubleValue(),
                    alt instanceof Number a?a.doubleValue():null,!ev.equals("NEVER")));
            }
        }
        if(mounts.stream().noneMatch(m->!m.key.isEmpty()))throw new java.io.IOException("No motor selected. Choose a motor before running a study.");
        Double tilt=settings.has("staging")&&settings.getAsJsonObject("staging").has("tiltLimit")?settings.getAsJsonObject("staging").get("tiltLimit").getAsDouble():null;

        // One independent random stream per sample, split in sample order before anything runs.
        var root=new SplittableRandom(seed);
        var streams=new SplittableRandom[n];
        for(int i=0;i<n;i++)streams[i]=root.split();

        var results=new Sample[n];
        final double fWind=wind,fDir=direction,fRod=rod;
        long start=System.nanoTime();
        var pool=Executors.newFixedThreadPool(threads,r->{var t=new Thread(r,"montecarlo");t.setDaemon(true);return t;});
        var done=new ExecutorCompletionService<Integer>(pool);
        try{
            for(int i=0;i<n;i++){
                final int k=i;
                done.submit(()->{
                    if(Engine.cancelled)return -1;
                    results[k]=sample(k,streams[k],fresh,settings,mounts,stages,tilt,fWind,fDir,fRod,windSd,dirSd,rodSd,thrustSd,massSd,dragSd,ignitionSd,separationSd);
                    return k;
                });
            }
            int finished=0,failed=0;long last=0;
            for(int got=0;got<n;){
                var f=done.poll(200,TimeUnit.MILLISECONDS);
                if(f!=null){got++;int k=f.get();if(k>=0){finished++;if(results[k].error!=null)failed++;}}
                long now=System.nanoTime();
                if(now-last>250e6||got==n){
                    last=now;
                    Engine.progress(Engine.map("op","montecarlo","done",finished,"total",n,"failed",failed,"threads",threads,"elapsed",(now-start)/1e9));
                }
                if(Engine.cancelled&&f==null&&got<n){
                    // Samples already running finish; queued ones return at once.
                    continue;
                }
            }
        }finally{pool.shutdownNow();}
        return summarize(results,n,seed,conf,threads,(System.nanoTime()-start)/1e9,probe.getName(),Engine.cancelled,
            Engine.map("wind",windSd,"direction",dirSd,"rodAngle",rodSd,"thrust",thrustSd*100,"mass",massSd*100,"drag",dragSd*100,
                "ignition",ignitionSd,"separation",separationSd),
            mounts.stream().filter(Mount::varies).count(),stages.stream().filter(Stage::varies).count());
    }

    static Sample sample(int index,SplittableRandom r,Callable<Simulation> fresh,JsonObject settings,List<Mount> mounts,List<Stage> stages,Double tilt,
            double wind,double direction,double rod,double windSd,double dirSd,double rodSd,double thrustSd,double massSd,double dragSd,double ignitionSd,double separationSd){
        // Fixed draw order; every factor is drawn even when its spread is zero, so adding one never reshuffles the rest.
        double w=clip(wind+r.nextGaussian()*windSd,0,150);
        double d=((direction+r.nextGaussian()*dirSd)%360+360)%360;
        double ro=clip(rod+r.nextGaussian()*rodSd,-60,60);
        int simSeed=r.nextInt(Integer.MAX_VALUE);
        double km=clip(1+r.nextGaussian()*massSd,0.5,1.5);
        double kd=clip(1+r.nextGaussian()*dragSd,0.3,2);
        double[] kt=new double[mounts.size()],ig=new double[mounts.size()],sp=new double[stages.size()];
        for(int j=0;j<kt.length;j++)kt[j]=clip(1+r.nextGaussian()*thrustSd,0.5,1.5);
        for(int j=0;j<ig.length;j++)ig[j]=r.nextGaussian()*ignitionSd;
        for(int j=0;j<sp.length;j++)sp[j]=r.nextGaussian()*separationSd;

        var s=settings.deepCopy();
        for(var k:List.of("motor","mount","delay","levels"))s.remove(k);
        s.addProperty("windType","AVERAGE");s.addProperty("wind",w);s.addProperty("direction",d);s.addProperty("rodAngle",ro);
        s.addProperty("seed",simSeed);s.addProperty("deviation",0);
        var staging=new JsonObject();var ms=new JsonArray();var ss=new JsonArray();var thrust=new JsonArray();
        var applied=new ArrayList<Object>();
        for(int j=0;j<mounts.size();j++){
            var m=mounts.get(j);
            var row=new JsonObject();row.addProperty("mount",m.mount);row.addProperty("motor",m.key);row.addProperty("ejectionDelay",m.ejection);
            var g=new JsonObject();g.addProperty("event",m.event);
            double delay=m.varies?Math.max(0,m.delay+ig[j]):m.delay;
            g.addProperty("delay",delay);row.add("ignition",g);ms.add(row);
            if(!m.key.isEmpty()){var t=new JsonArray();t.add(m.mount);t.add(kt[j]);thrust.add(t);applied.add(Engine.map("mount",m.mount,"thrust",kt[j],"ignitionDelay",delay));}
        }
        var sepApplied=new ArrayList<Object>();
        for(int j=0;j<stages.size();j++){
            var st=stages.get(j);
            var row=new JsonObject();row.addProperty("stage",st.stage);
            var sep=new JsonObject();sep.addProperty("event",st.event);
            double delay=st.varies?Math.max(0,st.delay+sp[j]):st.delay;
            sep.addProperty("delay",delay);if(st.altitude!=null)sep.addProperty("altitude",st.altitude);
            row.add("separation",sep);ss.add(row);
            sepApplied.add(Engine.map("stage",st.stage,"delay",delay));
        }
        staging.add("motors",ms);staging.add("stages",ss);
        if(tilt!=null)staging.addProperty("tiltLimit",tilt);
        s.add("staging",staging);s.add("_thrust",thrust);

        var row=Engine.map("index",index,"wind",w,"direction",d,"rodAngle",ro,"seed",simSeed,"mass",km,"drag",kd,
            "thrust",kt.length>0?kt[0]:1.0,"motors",applied,"separations",sepApplied);
        try{
            @SuppressWarnings("unchecked") var f=(Map<String,Object>)Engine.flight(fresh.call(),s,new Engine.Vary(1,km,kd));
            @SuppressWarnings("unchecked") var data=(List<Double[]>)f.get("rows");
            @SuppressWarnings("unchecked") var a=(Map<String,Object>)f.get("analysis");
            var end=data.get(data.size()-1);
            row.put("apogee",f.get("apogee"));row.put("speed",f.get("speed"));row.put("duration",f.get("duration"));
            row.put("east",end[4]);row.put("north",end[5]);
            row.put("rodSpeed",a.get("rodSpeed"));row.put("minStability",a.get("minStability"));row.put("groundSpeed",a.get("groundSpeed"));
            var codes=new HashSet<String>();
            @SuppressWarnings("unchecked") var checks=(List<Map<String,Object>>)f.get("checks");
            if(checks!=null)for(var c:checks)codes.add(String.valueOf(c.get("code")));
            // Thrust vector control: a loss of control (error over 20° or a tumble under thrust) is a failure of this run.
            if(f.get("tvc") instanceof Map<?,?> tvc){
                row.put("tvc",true);
                boolean gone=f.get("aborted")!=null;Object worst=tvc.get("maxError");
                for(var o:tvc.get("gimbals") instanceof List<?> l?l:List.of(tvc)){
                    var g=(Map<?,?>)o;
                    gone|=g.get("lossTime")!=null;
                    if(g.get("maxError") instanceof Double e&&!(worst instanceof Double top&&top>=e))worst=e;
                }
                row.put("tvcLoss",gone);
                row.put("tvcMaxError",worst);
            }
            var branches=new ArrayList<Map<String,Object>>();
            @SuppressWarnings("unchecked") var st=(List<Map<String,Object>>)f.get("stages");
            if(st!=null&&!st.isEmpty())for(var b:st){
                @SuppressWarnings("unchecked") var l=(Map<String,Object>)b.get("landing");
                branches.add(Engine.map("name",b.get("name"),"apogee",b.get("apogee"),"east",l.get("east"),"north",l.get("north"),
                    "speed",l.get("speed"),"landed",l.get("landed"),"recovered",b.get("recovered")));
            }
            else branches.add(Engine.map("name","Rocket","apogee",f.get("apogee"),"east",end[4],"north",end[5],"speed",a.get("groundSpeed"),"landed",true,
                "recovered",a.get("deployTime") instanceof Number));
            row.put("branches",branches);
            return new Sample(row,branches,codes,null);
        }catch(Exception|Error e){
            String msg=String.valueOf(e.getMessage());
            row.put("error",msg.length()>300?msg.substring(0,300)+"…":msg);
            return new Sample(row,List.of(),Set.of(),msg);
        }
    }

    static double num(Object o){return o instanceof Number n?n.doubleValue():Double.NaN;}

    static Map<String,Object> summarize(Sample[] results,int requested,long seed,double conf,int threads,double seconds,String name,boolean cancelled,
            Map<String,Object> factors,long variedIgnitions,long variedSeparations) throws java.io.IOException {
        var done=new ArrayList<Sample>();
        for(var s:results)if(s!=null)done.add(s);
        var ok=done.stream().filter(s->s.error==null).toList();
        if(ok.isEmpty()){
            if(done.isEmpty())throw new java.io.IOException("The study was cancelled before any flight finished.");
            throw new java.io.IOException("Every flight failed: "+done.get(0).error);
        }
        var metrics=new LinkedHashMap<String,Object>();
        String[][] keys={{"apogee","Apogee","m"},{"speed","Peak speed","m/s"},{"duration","Flight time","s"},{"distance","Landing distance","m"},
            {"rodSpeed","Speed off the rod","m/s"},{"minStability","Lowest stability","cal"},{"groundSpeed","Ground-hit speed","m/s"}};
        for(var k:keys){
            var v=new ArrayList<Double>();
            for(var s:ok)v.add(k[0].equals("distance")?Math.hypot(num(s.row.get("east")),num(s.row.get("north"))):num(s.row.get(k[0])));
            var m=Stats.summary(v,conf);m.put("label",k[1]);m.put("unit",k[2]);
            metrics.put(k[0],m);
        }
        // Each flying piece: branches are matched by position (sustainer first, then separated stages in order).
        int nb=ok.stream().mapToInt(s->s.branches.size()).max().orElse(0);
        var branches=new ArrayList<Object>();
        for(int b=0;b<nb;b++){
            var ap=new ArrayList<Double>();var dist=new ArrayList<Double>();var hit=new ArrayList<Double>();var pts=new ArrayList<double[]>();
            String bname=null;int present=0,recovered=0;
            for(var s:ok){
                if(b>=s.branches.size())continue;
                var br=s.branches.get(b);present++;
                if(bname==null)bname=String.valueOf(br.get("name"));
                ap.add(num(br.get("apogee")));
                double e=num(br.get("east")),no=num(br.get("north"));
                if(Boolean.TRUE.equals(br.get("landed"))&&Double.isFinite(e)&&Double.isFinite(no)){pts.add(new double[]{e,no});dist.add(Math.hypot(e,no));}
                hit.add(num(br.get("speed")));
                if(Boolean.TRUE.equals(br.get("recovered")))recovered++;
            }
            branches.add(Engine.map("index",b,"name",bname,"samples",present,"recovered",recovered,
                "apogee",Stats.summary(ap,conf),"distance",Stats.summary(dist,conf),"landingSpeed",Stats.summary(hit,conf),
                "ellipse",Stats.ellipse(pts,conf)));
        }
        // Failure modes, each with a Wilson score interval. Aborted flights count against all attempted flights.
        var modes=new ArrayList<Object>();
        int attempted=done.size();
        addMode(modes,"aborted","Flight aborted (tumbled, or the engine stopped it)",(int)done.stream().filter(s->s.error!=null).count(),attempted,conf);
        int m=ok.size();
        addMode(modes,"unstable","Stability below 0 cal at some point (unstable)",(int)ok.stream().filter(s->num(s.row.get("minStability"))<0).count(),m,conf);
        addMode(modes,"marginal","Stability below 1 cal at some point",(int)ok.stream().filter(s->num(s.row.get("minStability"))<1).count(),m,conf);
        if(ok.stream().anyMatch(s->Boolean.TRUE.equals(s.row.get("tvc"))))
            addMode(modes,"control","Loss of thrust-vector control (attitude error over 20°, or a tumble under thrust)",(int)ok.stream().filter(s->Boolean.TRUE.equals(s.row.get("tvcLoss"))).count(),m,conf);
        addMode(modes,"rod","Leaves the rod below 15 m/s",(int)ok.stream().filter(s->num(s.row.get("rodSpeed"))<15).count(),m,conf);
        if(variedIgnitions>0||ok.stream().anyMatch(s->s.codes.contains("ignitionInhibited")))
            addMode(modes,"inhibited","An upper-stage ignition is inhibited (tilt lockout)",(int)ok.stream().filter(s->s.codes.contains("ignitionInhibited")).count(),m,conf);
        addMode(modes,"hard","A piece hits the ground faster than 10 m/s",(int)ok.stream().filter(s->s.branches.stream().anyMatch(b->num(b.get("speed"))>10)).count(),m,conf);
        if(nb>1)addMode(modes,"ballistic","A separated stage comes down with no recovery",(int)ok.stream().filter(s->s.branches.stream().skip(1).anyMatch(b->!Boolean.TRUE.equals(b.get("recovered")))).count(),m,conf);

        var runs=new ArrayList<Object>();
        for(var s:done)runs.add(s.row);
        var assumptions=new ArrayList<String>(List.of(
            "Every sample is one deterministic OpenRocket 24.12 flight of a fresh copy of the design; only its inputs differ.",
            "Inputs are independent and normally distributed around the setup values, then clipped: wind speed 0 to 150 m/s, direction wraps round, rod angle within ±60°, thrust factor 0.5 to 1.5 per motor, mass factor 0.5 to 1.5, drag factor 0.3 to 2, delays never below 0 s.",
            "Each motor gets its own thrust factor, applied to its whole thrust curve: burn time, propellant and case mass are unchanged, so total impulse scales with the factor.",
            "The mass factor scales the structure's mass and inertia, not the motors; the CG position is unchanged.",
            "The drag factor scales the axial and total drag coefficients for the whole flight.",
            "The sampled average wind replaces turbulence and any multi-level wind profile, so each flight has steady wind; gusts within a flight are not modelled.",
            "Each sample has its own random stream split from the study seed, so the same seed and inputs give identical results for any thread count."));
        if(variedIgnitions>0)assumptions.add("Ignition delays vary only for motors that do not light at launch ("+variedIgnitions+" here).");
        if(variedSeparations>0)assumptions.add("Separation delays vary for every stage that separates ("+variedSeparations+" here).");
        var limitations=List.of(
            "Not modelled: motor failures (CATO), recovery failures, structural failure, weathercocking beyond OpenRocket's model, launch-rail friction and tip-off.",
            "Mean intervals use Student's t, which needs roughly normal results or many samples. Percentile intervals use order statistics and assume nothing about the shape; with too few samples they are not given.",
            "Landing ellipses assume a two-dimensional normal spread of landings; skewed spreads (for example from strong wind) are only approximated.",
            "Failure rates use Wilson score intervals. With no failures seen, the upper bound is what the study can rule out, not proof of zero risk.",
            "Results are model predictions for the stated input spreads, not measurements; check them against flight data when you have it.");
        return Engine.map("engine","Monte Carlo · OpenRocket 24.12","name",name,"seed",seed,"requested",requested,"attempted",attempted,"n",ok.size(),
            "failed",attempted-ok.size(),"cancelled",cancelled&&attempted<requested,"confidence",conf,"threads",threads,"seconds",seconds,
            "factors",factors,"metrics",metrics,"branches",branches,"modes",modes,"runs",runs,
            "assumptions",String.join(" ",assumptions),"assumptionList",assumptions,"limitations",limitations);
    }
    static void addMode(List<Object> out,String code,String label,int k,int n,double conf){
        out.add(Engine.map("code",code,"label",label,"count",k,"of",n,"rate",n>0?(double)k/n:0,"ci",Stats.wilson(k,n,conf)));
    }
}
