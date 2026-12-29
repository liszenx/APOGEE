import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.zip.*;
import javax.xml.parsers.DocumentBuilderFactory;
import javax.xml.transform.*;
import javax.xml.transform.dom.DOMSource;
import javax.xml.transform.stream.StreamResult;
import com.google.gson.*;
import info.openrocket.core.startup.*;
import info.openrocket.core.document.*;
import info.openrocket.core.file.GeneralRocketLoader;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.simulation.*;
import info.openrocket.core.motor.*;
import static info.openrocket.core.simulation.FlightDataType.*;
import info.openrocket.core.models.wind.WindModelType;
import info.openrocket.core.simulation.listeners.AbstractSimulationListener;
import info.openrocket.core.simulation.listeners.SimulationListener;
import info.openrocket.core.masscalc.RigidBody;
import info.openrocket.core.masscalc.MassCalculator;
import info.openrocket.core.aerodynamics.AerodynamicForces;

public final class Engine {
    static final Gson json = new GsonBuilder().serializeNulls().create();
    static final String VERSION = "OpenRocket 24.12";
    static final int LIMIT = 32 * 1024 * 1024;
    static final Map<String,ThrustCurveMotor> motors = new LinkedHashMap<>();
    static final Map<String,List<Double>> motorDelays = new HashMap<>();
    static final List<Object> catalog = new ArrayList<>();
    static final FlightDataType[] series = {TYPE_TIME, TYPE_ALTITUDE, TYPE_VELOCITY_TOTAL,
        TYPE_ACCELERATION_TOTAL, TYPE_POSITION_X, TYPE_POSITION_Y, TYPE_ORIENTATION_THETA,
        TYPE_ORIENTATION_PHI, TYPE_MACH_NUMBER, TYPE_MASS, TYPE_CG_LOCATION, TYPE_CP_LOCATION,
        TYPE_VELOCITY_Z, TYPE_AOA, TYPE_STABILITY, TYPE_THRUST_FORCE, TYPE_DRAG_FORCE};

    // Static margin of the configuration as flown (motor loaded), at Mach 0.3, in calibers.
    static double loadedStability(FlightConfiguration config) {
        try {
            var cond=new info.openrocket.core.aerodynamics.FlightConditions(config);
            cond.setMach(0.3);
            var cp=new info.openrocket.core.aerodynamics.BarrowmanCalculator().getCP(config,cond,new info.openrocket.core.logging.WarningSet());
            double ref=cond.getRefLength();
            if(cp==null||!(cp.weight>0)||!(ref>0))return Double.NaN;
            return (cp.x-MassCalculator.calculateLaunch(config).getCM().x)/ref;
        } catch(RuntimeException e) { return Double.NaN; }
    }
    // Turns an aborted OpenRocket flight into a reason a designer can act on.
    static String abortReason(Simulation sim,FlightDataBranch b,List<String> warnings) {
        FlightEvent abort=null;
        for(var e:b.getEvents()) if(e.getType()==FlightEvent.Type.SIM_ABORT) abort=e;
        String detail=abort==null||abort.getData()==null?"":String.valueOf(abort.getData());
        double stab=loadedStability(sim.getActiveConfiguration());
        String margin=Double.isFinite(stab)?String.format(Locale.US,"%.2f cal",stab):null;
        var s=new StringBuilder("The flight stopped");
        if(abort!=null) s.append(String.format(Locale.US," at %.2f s",abort.getTime()));
        if(detail.toLowerCase(Locale.ROOT).contains("tumble")) {
            s.append(" because the rocket turned sideways while the motor was still burning, so it is not stable with this motor.");
            if(margin!=null) s.append(" Stability with the motor loaded: ").append(margin).append(Double.isFinite(stab)&&stab<1?" (needs about 1 cal or more).":".");
            s.append("\n\nA heavy motor moves the CG back toward the fins. Try nose weight, larger or further-aft fins, a longer body, or a lighter motor.");
        } else {
            s.append(detail.isBlank()?" before reaching apogee.":": "+detail+".");
            if(margin!=null) s.append(" Stability with the motor loaded: ").append(margin).append('.');
        }
        if(!warnings.isEmpty()) s.append("\n\nEngine warnings: ").append(String.join("; ",warnings));
        return s.toString();
    }
    // The last parsed design, kept so live edits copy it instead of parsing the file again. Each thread has its own,
    // so the flights of a study build their designs at the same time (OpenRocket's parts must not be shared between threads).
    record Template(String source,OpenRocketDocument doc,List<String> report){}
    static final ThreadLocal<Template> templates=new ThreadLocal<>();
    static final Object PARSE=new Object();
    static final boolean CACHE=!Boolean.getBoolean("aerion.nocache");
    static OpenRocketDocument working(String source,List<String> report) throws Exception {
        var kept=templates.get();
        if(!CACHE||kept==null||!source.equals(kept.source)){
            var notes=new ArrayList<String>();
            OpenRocketDocument doc;
            synchronized(PARSE){
                byte[] xml=clean(Base64.getDecoder().decode(source),notes);
                var loader=new GeneralRocketLoader((File)null);
                doc=loader.load(new ByteArrayInputStream(xml),"design");
                for(var w:loader.getWarnings())notes.add(w.toString());
            }
            if(!CACHE){report.addAll(notes);return doc;}
            templates.set(kept=new Template(source,doc,List.copyOf(notes)));
        }
        report.addAll(kept.report);
        var template=kept.doc;
        var rocket=template.getRocket().copyWithOriginalID();
        rocket.enableEvents();
        var doc=OpenRocketDocumentFactory.createDocumentFromRocket(rocket);
        for(var s:template.getSimulations()){
            var sim=new Simulation(doc,rocket);
            sim.setName(s.getName());
            sim.setFlightConfigurationId(s.getFlightConfigurationId());
            sim.copySimulationOptionsFrom(s.getOptions());
            doc.addSimulation(sim);
        }
        return doc;
    }
    // Motor files the user brought in (RASP .eng, RockSim .rse or a ZIP of them), registered alongside the catalogue.
    static final Map<String,List<Object>> importedFiles=new HashMap<>();
    static void importAll(JsonArray files,List<Object> found) throws IOException {
        if(files==null)return;
        if(files.size()>200)throw new IOException("Import at most 200 motor files at once");
        for(var f:files){
            var o=f.getAsJsonObject();
            String name=o.get("name").getAsString(),source=o.get("source").getAsString();
            String id=name+"|"+Integer.toHexString(source.hashCode())+"|"+source.length();
            var known=importedFiles.get(id);
            if(known==null){known=importMotorFile(name,Base64.getDecoder().decode(source));importedFiles.put(id,known);}
            found.addAll(known);
        }
    }
    static List<Object> importMotorFile(String name,byte[] data) throws IOException {
        if(data.length>4*1024*1024)throw new IOException(name+": motor files are limited to 4 MiB");
        String lower=name.toLowerCase(Locale.ROOT);
        if(!lower.endsWith(".eng")&&!lower.endsWith(".rse")&&!lower.endsWith(".zip"))throw new IOException(name+": use a RASP .eng, RockSim .rse or .zip motor file");
        List<ThrustCurveMotor.Builder> builders;
        try{builders=new info.openrocket.core.file.motor.GeneralMotorLoader().load(new ByteArrayInputStream(data),name);}
        catch(Exception e){
            String why=String.valueOf(e.getMessage()).replaceAll("<br>|&nbsp;?"," ").replaceAll("<[^>]*>","").replaceAll("\\s+"," ").trim();
            throw new IOException(name+" is not a readable motor file. "+why);
        }
        var out=new ArrayList<Object>();
        for(var builder:builders){
            ThrustCurveMotor m;
            try{m=builder.build();}catch(RuntimeException e){throw new IOException(name+": "+e.getMessage());}
            String key=m.getManufacturer()+" / "+m.getDesignation()+" / "+m.getDigest();
            var delays=new ArrayList<Double>();
            for(double d:m.getStandardDelays())delays.add(d);
            if(!motors.containsKey(key)){
                motors.put(key,m);
                var info=motorInfo(key,m,delays.toString());
                info.put("imported",true);info.put("file",name);
                catalog.add(info);
                motorDelays.put(key,delays);
            }
            for(var c:catalog)if(c instanceof Map<?,?> mm&&key.equals(mm.get("key"))){out.add(c);break;}
        }
        if(out.isEmpty())throw new IOException(name+": no motors found in the file");
        return out;
    }
    static Map<String,Object> map(Object... kv) {
        var m = new LinkedHashMap<String,Object>();
        for (int i=0;i<kv.length;i+=2) m.put((String) kv[i],kv[i+1]);
        return m;
    }
    static Double finite(double x) { return Double.isFinite(x) ? x : null; }
    static String impulseClass(double ns) {
        if (!(ns>0)) return "?";
        if (ns<=0.625) return "1/4A";
        if (ns<=1.25) return "1/2A";
        if (ns<=2.5) return "A";
        int k=(int)Math.ceil(Math.log(ns/2.5)/Math.log(2)-1e-9);
        return k<26?String.valueOf((char)('A'+k)):"Z+";
    }
    /** Motor facts used to choose a motor: impulse, thrust, timing, masses and a sampled thrust curve. Lengths mm, masses g. */
    static Map<String,Object> motorInfo(String key,Motor m,String delays) {
        var curve=new ArrayList<double[]>();
        if (m instanceof ThrustCurveMotor t) {
            double[] time=t.getTimePoints(),thrust=t.getThrustPoints();
            int stride=Math.max(1,time.length/48);
            for (int i=0;i<time.length;i+=stride) curve.add(new double[]{time[i],thrust[i]});
            if ((time.length-1)%stride!=0) curve.add(new double[]{time[time.length-1],thrust[thrust.length-1]});
        }
        double impulse=m.getTotalImpulseEstimate();
        return map("key",key,"maker",m instanceof ThrustCurveMotor tm&&tm.getManufacturer()!=null?tm.getManufacturer().toString():"","code",m.getDesignation(),
            "diameter",m.getDiameter()*1000,"length",m.getLength()*1000,
            "available",!(m instanceof ThrustCurveMotor t2)||t2.isAvailable(),"type",m.getMotorType().toString(),"delays",delays,
            "impulse",finite(impulse),"class",impulseClass(impulse),"avgThrust",finite(m.getAverageThrustEstimate()),
            "maxThrust",finite(m.getMaxThrustEstimate()),"burn",finite(m.getBurnTimeEstimate()),
            "mass",finite(m.getLaunchMass()*1000),"prop",finite((m.getLaunchMass()-m.getBurnoutMass())*1000),
            "cgx",finite(m.getLaunchCGx()*1000),"curve",curve);
    }
    static double number(JsonObject p,String key,double min,double max) {
        double n = p.get(key).getAsDouble();
        if (!(n>=min && n<=max)) throw new IllegalArgumentException(key+" must be within "+min+" to "+max);
        return n;
    }
    static void init() {
        // OpenRocket logs every debug message to the console unless told otherwise, which slows each flight and floods the app.
        if(org.slf4j.LoggerFactory.getLogger(org.slf4j.Logger.ROOT_LOGGER_NAME) instanceof ch.qos.logback.classic.Logger log)log.setLevel(ch.qos.logback.classic.Level.WARN);
        OpenRocketCore.initialize(new info.openrocket.core.plugin.PluginModule(), binder -> binder.bind(info.openrocket.core.database.ComponentPresetDao.class).to(info.openrocket.core.database.ComponentPresetDatabase.class));
        CachedPrefs.install();
        for (var set : Application.getThrustCurveMotorSetDatabase().getMotorSets()) {
            for (var m : set.getMotors()) {
                String key = m.getManufacturer()+" / "+m.getDesignation()+" / "+m.getDigest();
                if (motors.putIfAbsent(key,m)!=null) continue;
                catalog.add(motorInfo(key,m,set.getDelays().toString()));
                motorDelays.put(key,new ArrayList<>(set.getDelays()));
            }
        }
    }

    // The project retains the raw source. Only a bounded, inert XML copy reaches the loader.
    static byte[] clean(byte[] bytes, List<String> report) throws Exception {
        if (bytes.length>LIMIT || bytes.length<10) throw new IOException("Invalid source size (32 MiB maximum)");
        InputStream in = new ByteArrayInputStream(bytes);
        if (bytes[0]=='P' && bytes[1]=='K') {
            var zip = new ZipInputStream(in);
            var entry = zip.getNextEntry();
            if (entry==null || !entry.getName().toLowerCase(Locale.ROOT).matches(".*\\.(ork|rkt|cdx1)"))
                throw new IOException("Expected a design as the first ZIP member");
            in=zip;
        } else if ((bytes[0]&255)==31 && (bytes[1]&255)==139) in=new GZIPInputStream(in);
        byte[] xml = in.readNBytes(LIMIT+1);
        in.close();
        if (xml.length>LIMIT) throw new IOException("Expanded XML exceeds 32 MiB");
        var f=DocumentBuilderFactory.newInstance();
        f.setFeature("http://apache.org/xml/features/disallow-doctype-decl",true);
        f.setFeature("http://xml.org/sax/features/external-general-entities",false);
        f.setFeature("http://xml.org/sax/features/external-parameter-entities",false);
        f.setXIncludeAware(false);
        var doc=f.newDocumentBuilder().parse(new ByteArrayInputStream(xml));
        var root=doc.getDocumentElement();
        if (!Set.of("openrocket","RockSimDocument","RASAeroDocument").contains(root.getTagName()))
            throw new IOException("Unknown design format");
        report.add(root.getTagName()+" "+root.getAttribute("version")+" · original retained, including embedded resources.");
        for (String tag: List.of("extension","listener","script","customexpressions","decal","texture")) {
            var nodes=doc.getElementsByTagName(tag);
            if (nodes.getLength()>0) report.add("Excluded from working copy: "+tag+" × "+nodes.getLength());
            while(nodes.getLength()>0) {
                var node=nodes.item(0);
                node.getParentNode().removeChild(node);
            }
        }
        var out=new ByteArrayOutputStream();
        var t=TransformerFactory.newInstance().newTransformer();
        t.setOutputProperty(OutputKeys.OMIT_XML_DECLARATION,"yes");
        t.transform(new DOMSource(root),new StreamResult(out));
        return out.toByteArray();
    }
    /** Fingerprint of a part's reply row, so the app can keep what it already shows when nothing in it changed. */
    static String print(Object row){String s=json.toJson(row);long h=1125899906842597L;for(int i=0;i<s.length();i++)h=31*h+s.charAt(i);return Long.toHexString(h);}
    static Map<String,Object> describe(RocketComponent c,int depth,Assembly assembly) {
        var row=describe(c,depth,assembly,true);
        row.put("print",print(row));
        return row;
    }
    /** One part. Not full: only what the drawings and the assembly tree show (geometry and masses), for live previews. */
    static Map<String,Object> describe(RocketComponent c,int depth,Assembly assembly,boolean full) {
        var fields=map();
        var row=full?map("name",c.getName(),"kind",c.getClass().getSimpleName(),"depth",depth,
            "mass",finite(c.getMass()*1000),"fields",fields,"mount",c instanceof MotorMount m && m.isMotorMount()):map();
        if(full&&c instanceof ExternalComponent b) row.put("material",b.getMaterial().getName());
        if(c instanceof SymmetricComponent b) {
            var points=new ArrayList<double[]>();
            int n=b instanceof BodyTube ? 1 : 32;
            for(int i=0;i<=n;i++) {
                double x=b.getLength()*i/n;
                points.add(new double[]{x,b.getRadius(x)});
            }
            row.put("profile",points);
        } else if(c instanceof FinSet fin) {
            var points=new ArrayList<double[]>();
            for(var p:fin.getFinPoints()) points.add(new double[]{p.x,p.y});
            row.put("outline",points);
            row.put("width",fin.getThickness());
        } else if(c instanceof RingComponent r) {
            row.put("profile",new double[][]{{0,r.getOuterRadius()},{r.getLength(),r.getOuterRadius()}});
            row.put("inside",true);
        }
        if(full)assembly.describe(c,row,fields);
        assembly.drawing(c,row);
        if(row.containsKey("profile") || row.containsKey("outline")) {
            var pos=new ArrayList<double[]>();
            var angles=c.getComponentAngles();
            int i=0;
            for(var p:c.getComponentLocations()) pos.add(new double[]{p.x,p.y,p.z,angles[i++].x});
            row.put("instances",pos);
        }
        return row;
    }
    static Object flight(Simulation sim,JsonObject settings) throws Exception {return flight(sim,settings,new SimulationListener[0]);}
    static Object flight(Simulation sim,JsonObject settings,SimulationListener... listeners) throws Exception {
        var opt=sim.getOptions();
        if(settings.has("title"))sim.setName(settings.get("title").getAsString());
        if(settings.has("windType"))opt.setWindModelType(WindModelType.valueOf(settings.get("windType").getAsString()));
        var wind=opt.getAverageWindModel();
        if(settings.has("wind"))wind.setAverage(number(settings,"wind",0,150));
        if(settings.has("deviation"))wind.setStandardDeviation(number(settings,"deviation",0,100));
        if(settings.has("direction"))wind.setDirection(Math.toRadians(number(settings,"direction",0,360)));
        if(settings.has("levels")){
            var layers=opt.getMultiLevelWindModel();
            var rows=settings.getAsJsonArray("levels");
            if(rows.size()<1||rows.size()>100)throw new IOException("Use 1 to 100 wind levels");
            layers.clearLevels();
            double last=-1000;
            for(var value:rows){
                var p=value.getAsJsonObject();
                double altitude=number(p,"altitude",-500,100000);
                if(altitude<=last)throw new IOException("Wind levels must be in ascending order");
                last=altitude;
                layers.addWindLevel(altitude,number(p,"speed",0,150),Math.toRadians(number(p,"direction",0,360)),number(p,"deviation",0,100));
            }
        }
        if(settings.has("latitude"))opt.setLaunchLatitude(number(settings,"latitude",-90,90));
        if(settings.has("longitude"))opt.setLaunchLongitude(number(settings,"longitude",-180,180));
        if(settings.has("rodLength"))opt.setLaunchRodLength(number(settings,"rodLength",0.01,100));
        if(settings.has("rodAngle"))opt.setLaunchRodAngle(Math.toRadians(number(settings,"rodAngle",-60,60)));
        if(settings.has("intoWind"))opt.setLaunchIntoWind(settings.get("intoWind").getAsBoolean());
        if(settings.has("rodDirection"))opt.setLaunchRodDirection(Math.toRadians(number(settings,"rodDirection",0,360)));
        if(settings.has("elevation")) opt.setLaunchAltitude(number(settings,"elevation",-500,10000));
        if(settings.has("isa"))opt.setISAAtmosphere(settings.get("isa").getAsBoolean());
        if(!opt.isISAAtmosphere()){
            if(settings.has("temperature"))opt.setLaunchTemperature(number(settings,"temperature",-100,100)+273.15);
            if(settings.has("pressure"))opt.setLaunchPressure(number(settings,"pressure",1,2000)*100);
        }
        if(settings.has("step")) opt.setTimeStep(number(settings,"step",0.001,0.2));
        if(settings.has("stepAngle")) opt.setMaximumStepAngle(Math.toRadians(number(settings,"stepAngle",0.1,30)));
        if(settings.has("maxTime")) opt.setMaxSimulationTime(number(settings,"maxTime",1,3600));
        if(settings.has("geodetic")) opt.setGeodeticComputation(info.openrocket.core.util.GeodeticComputationStrategy.valueOf(settings.get("geodetic").getAsString()));
        if(settings.has("seed")) opt.setRandomSeed((int)number(settings,"seed",0,Integer.MAX_VALUE));
        Staging.apply(sim,settings,motors);
        var config=sim.getActiveConfiguration();
        if(!config.hasMotors())throw new IOException("No motor in this configuration. Select a mount and a motor in Simulation.");
        // Inconsistent staging is refused before flying; warnings travel with the result.
        List<Object> design;
        try{design=Checks.design(config,Vehicle.phases(config));}
        catch(RuntimeException x){design=List.of(Checks.item("info","checksUnavailable",null,"Staging checks could not run on this design ("+x.getMessage()+").",null));}
        var errors=design.stream().map(o->(Map<?,?>)o).filter(o->"error".equals(o.get("severity"))).map(o->"• "+o.get("message")).toList();
        if(!errors.isEmpty())throw new IOException("This setup cannot fly as configured:\n"+String.join("\n",errors));
        var spec=settings.has("staging")&&settings.get("staging").isJsonObject()?settings.getAsJsonObject("staging"):new JsonObject();
        double tiltLimit=spec.has("tiltLimit")?number(spec,"tiltLimit",0,90):0;
        var all=new ArrayList<SimulationListener>(Arrays.asList(listeners));
        all.add(0,new FastFlight());
        TiltLock lock=null;
        if(tiltLimit>0){lock=new TiltLock(tiltLimit);all.add(lock);}
        if(settings.has("_dragScale"))all.add(new Vary(1,1,number(settings,"_dragScale",0,2)));
        // Thrust vector control: only an enabled gimbal in a motor mount flies; a disabled one is just its hardware mass.
        double gimbalRate=0;   // the fastest controller sets the step
        for(var c:config.getActiveComponents())if(c instanceof TvcMount t&&t.hw.enabled&&t.mount()!=null)gimbalRate=Math.max(gimbalRate,t.ctl.rate);
        Tvc tvc=null;
        double step=opt.getTimeStep(),tvcStep=Double.NaN;
        if(gimbalRate>0){
            double[] fixed=null;
            if(settings.has("_tvcFixed")){var a=settings.getAsJsonArray("_tvcFixed");fixed=new double[]{a.get(0).getAsDouble(),a.get(1).getAsDouble()};}
            tvc=new Tvc(fixed);all.add(tvc);
            tvcStep=Math.min(step,1/(4*gimbalRate));
            opt.setTimeStep(tvcStep);
            tvc.fine=tvcStep;tvc.coarse=step;
        }
        var log=new MotorLog();all.add(log);
        sim.getSimulationExtensions().clear();
        try{sim.simulate(all.toArray(new SimulationListener[0]));}
        finally{opt.setTimeStep(step);}
        var data=sim.getSimulatedData();
        if (data==null || data.getBranches().isEmpty()) throw new IOException("Engine returned no flight");
        var warnings=new ArrayList<String>();
        for (var w:data.getWarningSet()) warnings.add(tvc!=null&&w.toString().startsWith("Listeners modified")?"Thrust vector control applied by APOGEE (see the TVC summary).":w.toString());
        var b=data.getBranch(0);
        // With thrust vector control a tumble under thrust is a flight result (loss of control), not a design error:
        // the flight up to that moment is returned and reported, so it can be studied and replayed.
        FlightEvent tumble=null;
        for(var e:b.getEvents())if(e.getType()==FlightEvent.Type.SIM_ABORT&&String.valueOf(e.getData()).toLowerCase(Locale.ROOT).contains("tumble"))tumble=e;
        boolean lost=tvc!=null&&tumble!=null&&b.getLength()>=2&&Double.isFinite(data.getMaxAltitude());
        if (!lost&&(sim.hasErrors() || b.getLength()<2 || !Double.isFinite(data.getMaxAltitude())))
            throw new IOException(abortReason(sim,b,warnings));
        var branches=new ArrayList<Map<String,Object>>();
        // OpenRocket flies a copy of the rocket that keeps component IDs, so events are matched to parts by ID.
        var where=new HashMap<UUID,Integer>();
        var walked=Assembly.walk(sim.getRocket());
        for(int k=0;k<walked.size();k++)where.put(walked.get(k).getID(),k);
        for(int k=0;k<data.getBranchCount();k++)branches.add(branch(data.getBranch(k),k,lock,where,log.motors));
        for(var c:walked)if(c instanceof AxialStage st&&!(c instanceof ParallelStage)&&st.getStageNumber()==0){branches.get(0).put("stage",where.get(c.getID()));break;}
        for(var br:branches.subList(1,branches.size())){
            var sep=(Map<?,?>)br.get("separation");
            if(sep==null||!(sep.get("time") instanceof Double ts))continue;
            for(var o:(List<?>)branches.get(0).get("events")){
                var ev=(Map<?,?>)o;
                if(FlightEvent.Type.STAGE_SEPARATION.toString().equals(ev.get("name"))&&ev.get("time") instanceof Double et&&Math.abs(et-ts)<1e-6&&ev.get("sourceIndex")!=null){br.put("stage",ev.get("sourceIndex"));break;}
            }
        }
        var main=branches.get(0);
        double landed=firstEvent(b,FlightEvent.Type.GROUND_HIT);
        var checks=new ArrayList<Object>();
        // The flight knows how each spent stage actually lands, so the design-time "no recovery" note is replaced by that.
        for(var o:design){var m=(Map<?,?>)o;if(!"error".equals(m.get("severity"))&&!"noRecovery".equals(m.get("code")))checks.add(o);}
        checks.addAll(Checks.flight(branches,tiltLimit));
        var tvcSummary=tvc==null?null:tvc.summary(where);
        if(lost){
            String msg=String.format(Locale.US,"Loss of control at %.2f s: the rocket tumbled while its motor was burning and OpenRocket stopped the flight there. The results cover the flight up to that moment.",tumble.getTime());
            checks.add(Checks.item("error","tvcTumble",null,msg,null));
            if(tvcSummary!=null)tvcSummary.put("ended",Engine.map("time",tumble.getTime(),"reason",msg));
        }
        // With several gimbals each one's findings name its stage.
        boolean many=tvcSummary!=null&&tvcSummary.get("gimbals")!=null;
        if(tvcSummary!=null)for(var g:many?(List<?>)tvcSummary.get("gimbals"):List.of(tvcSummary))for(var o:(List<?>)((Map<?,?>)g).get("warnings")){var w=(Map<?,?>)o;
            checks.add(Checks.item("danger".equals(w.get("level"))?"error":"info".equals(w.get("level"))?"info":"warning",(String)w.get("code"),many?(String)((Map<?,?>)g).get("stage"):null,(String)w.get("message"),null));}
        return map("engine",VERSION,"name",sim.getName(),"rows",main.get("rows"),"warnings",warnings,"events",main.get("events"),
            "apogee",finite(data.getMaxAltitude()),"speed",finite(data.getMaxVelocity()),"duration",finite(Double.isFinite(landed)?Math.min(landed,data.getFlightTime()):data.getFlightTime()),
            "seed",opt.getRandomSeed(),"wind",opt.getAverageWindModel().getAverage(),"windType",opt.getWindModelType().toString(),
            "elevation",opt.getLaunchAltitude(),"step",opt.getTimeStep(),"branches",data.getBranchCount(),
            "stages",branches.size()>1?branches:List.of(),"checks",checks,"tiltLimit",tiltLimit,
            "tvc",tvcSummary,"gimbals",main.get("gimbals"),"motorThrust",main.get("motorThrust"),"tvcStep",finite(tvcStep),"aborted",lost?map("time",tumble.getTime(),"reason","tumble"):null,
            "analysis",main.get("analysis"),
            "assumptions","Baseline settings with overrides. All flight branches (each separated stage) returned; top-level rows are the sustainer. Mounts sharing a motor type get separate burn clocks (works around an OpenRocket 24.12 mass-model fault). Extensions disabled. No uncertainty estimate.");
    }
    /** One flight branch: its samples up to landing, events, apogee, landing point and the in-flight ignitions it saw. */
    static Map<String,Object> branch(FlightDataBranch b,int k,TiltLock lock,Map<UUID,Integer> where,Map<String,String> motorNames){
        double landed=firstEvent(b,FlightEvent.Type.GROUND_HIT);
        var events=new ArrayList<Object>();
        var ignitions=new ArrayList<Object>();
        double lastBurnout=Double.NaN;
        for(var e:b.getEvents()){
            if(Double.isFinite(landed)&&e.getTime()>landed+1e-6)continue;
            var src=e.getSource();
            events.add(map("time",finite(e.getTime()),"name",e.getType().toString(),"detail",String.valueOf(e.getData()),"source",src==null?null:src.getName(),"sourceIndex",src==null?null:where.get(src.getID())));
            if(e.getType()==FlightEvent.Type.BURNOUT)lastBurnout=e.getTime();
            if(e.getType()==FlightEvent.Type.IGNITION&&e.getTime()>0.05){
                double t=e.getTime();
                ignitions.add(map("time",t,"motor",String.valueOf(e.getData()),"stage",src==null||src.getStage()==null?null:src.getStage().getName(),
                    "tilt",finite(90-at(b,TYPE_ORIENTATION_THETA,t)*180/Math.PI),"speed",finite(at(b,TYPE_VELOCITY_TOTAL,t)),
                    "altitude",finite(at(b,TYPE_ALTITUDE,t)),"coast",finite(t-lastBurnout),"inhibited",false));
            }
        }
        if(lock!=null&&k==0)for(var x:lock.inhibited){events.add(x);ignitions.add(x);}
        events.sort(Comparator.comparingDouble(o->((Map<?,?>)o).get("time") instanceof Double d?d:0));
        var rows=new ArrayList<Double[]>();
        var columns=new ArrayList<>(Arrays.stream(series).map(b::get).toList());
        // Gimbal columns only exist on a branch that flew an enabled TVC (indices 17-23).
        if(b.get(Tvc.PITCH)!=null)for(var t:Tvc.COLUMNS)columns.add(b.get(t));
        var clock=b.get(TYPE_TIME);
        double maxAlt=Double.NaN,maxSpeed=Double.NaN;
        for(int i=0;i<b.getLength();i++) {
            if(Double.isFinite(landed)&&clock.get(i)>landed+1e-6)break;
            Double[] row=new Double[columns.size()];
            for(int j=0;j<row.length;j++) if(columns.get(j)!=null) row[j]=finite(columns.get(j).get(i));
            if(row[1]!=null&&!(row[1]<=maxAlt))maxAlt=row[1];
            if(row[2]!=null&&!(row[2]<=maxSpeed))maxSpeed=row[2];
            rows.add(row);
        }
        var analysis=analysis(b);
        var motorThrust=new ArrayList<Object>();
        for(var t:b.getTypes()){
            if(!t.getName().startsWith(MotorLog.PREFIX))continue;
            String id=t.getName().substring(MotorLog.PREFIX.length());
            var values=b.get(t);var thrust=new ArrayList<Double>();
            for(int i=0;i<rows.size();i++)thrust.add(finite(values.get(i)));
            Integer index=null;try{index=where.get(UUID.fromString(id));}catch(IllegalArgumentException ignored){}
            motorThrust.add(map("mount",index,"motor",motorNames.get(id),"thrust",thrust));
        }
        // Several gimbals: the thrust direction of each (east, north, up) per row, empty once its stage has left.
        var gimbals=new ArrayList<Object>();
        for(var t:b.getTypes()){
            if(!t.getName().startsWith(Tvc.PREFIX)||!t.getName().endsWith(Tvc.AXES[0]))continue;
            String id=t.getName().substring(Tvc.PREFIX.length(),t.getName().length()-Tvc.AXES[0].length());
            var g=map("part",where.get(UUID.fromString(id)));
            for(var axis:Tvc.AXES)for(var u:b.getTypes())if(u.getName().equals(Tvc.PREFIX+id+axis)){
                var values=b.get(u);var list=new ArrayList<Double>();
                for(int i=0;i<rows.size();i++)list.add(finite(values.get(i)));
                g.put(axis.trim(),list);
            }
            gimbals.add(g);
        }
        double end=Double.isFinite(landed)?landed:clock.get(clock.size()-1);
        return map("name",b.getName(),"index",k,"stage",null,"rows",rows,"events",events,"apogee",finite(maxAlt),"maxSpeed",finite(maxSpeed),
            "separation",k==0?null:map("time",finite(b.getSeparationTime()),"altitude",finite(at(b,TYPE_ALTITUDE,b.getSeparationTime())),
                "speed",finite(at(b,TYPE_VELOCITY_TOTAL,b.getSeparationTime()))),
            "landing",map("time",finite(end),"east",finite(at(b,TYPE_POSITION_X,end)),"north",finite(at(b,TYPE_POSITION_Y,end)),
                "speed",finite(at(b,TYPE_VELOCITY_TOTAL,end)),"landed",Double.isFinite(landed)),
            "recovered",analysis.get("deployTime")!=null,"ignitions",ignitions,"analysis",analysis,"motorThrust",motorThrust,"gimbals",gimbals.isEmpty()?null:gimbals);
    }
    /**
     * Tilt lockout, as flight computers do it: an in-flight ignition is refused when the rocket is too far off vertical,
     * and the motor stays unlit for the rest of the flight. The ignition event is dropped before OpenRocket handles it
     * (its motorIgnition hook runs after the motor is already lit, so it cannot inhibit).
     */
    static final class TiltLock extends AbstractSimulationListener {
        final double limit;final List<Map<String,Object>> inhibited=new ArrayList<>();
        TiltLock(double limit){this.limit=limit;}
        @Override public boolean handleFlightEvent(SimulationStatus s,FlightEvent e){
            if(e.getType()!=FlightEvent.Type.IGNITION||e.getTime()<0.05)return true;
            var axis=s.getRocketOrientationQuaternion().rotateZ();
            double tilt=Math.toDegrees(Math.acos(Math.max(-1,Math.min(1,axis.z/Math.max(1e-12,axis.length())))));
            if(tilt<=limit)return true;
            var c=e.getSource();
            String motor=e.getData() instanceof MotorClusterState st?st.getMotor().getDesignation():String.valueOf(e.getData());
            inhibited.add(map("time",e.getTime(),"name","Ignition inhibited","detail",motor,"source",c==null?null:c.getName(),
                "motor",motor,"stage",c==null||c.getStage()==null?null:c.getStage().getName(),"tilt",tilt,
                "speed",finite(s.getRocketVelocity().length()),"altitude",finite(s.getRocketPosition().z),"inhibited",true));
            return false;
        }
    }
    /** Mass properties and geometry of every part in absolute coordinates (validation and engineering reports). */
    static Object partPhysics(Rocket rocket){
        var out=new ArrayList<Object>();
        for(var c:Assembly.walk(rocket)){
            var row=map("name",c.getName(),"kind",c.getClass().getSimpleName(),"x",c.toAbsolute(info.openrocket.core.util.Coordinate.NUL)[0].x,
                "length",c.getLength(),"mass",c.getComponentMass(),"cg",c.getComponentCG().x,
                "unitRoll",c.getRotationalUnitInertia(),"unitPitch",c.getLongitudinalUnitInertia());
            if(c instanceof ExternalComponent e)row.put("density",e.getMaterial().getDensity());
            if(c instanceof StructuralComponent s)row.put("density",s.getMaterial().getDensity());
            if(c instanceof SymmetricComponent s){
                row.put("foreRadius",s.getForeRadius());row.put("aftRadius",s.getAftRadius());row.put("thickness",s.getThickness());row.put("filled",s.isFilled());
                var prof=new ArrayList<double[]>();
                for(int i=0;i<=200;i++){double x=s.getLength()*i/200;prof.add(new double[]{x,s.getRadius(x)});}
                row.put("profile",prof);
            }
            if(c instanceof Transition tr)row.put("shape",tr.getShapeType().name());
            if(c instanceof TrapezoidFinSet f){row.put("count",f.getFinCount());row.put("root",f.getRootChord());row.put("tip",f.getTipChord());
                row.put("span",f.getSpan());row.put("sweep",f.getSweep());row.put("bodyRadius",f.getBodyRadius());}
            out.add(row);
        }
        return out;
    }
    /** Staging as the configuration will fly, the physics of each flight phase, and the rule checks. No simulation. */
    static Object vehicle(Simulation sim,JsonObject settings) throws Exception {
        if(settings.has("stagePlan"))return map("plan",StageBuilder.preview(sim.getRocket(),settings.getAsJsonObject("stagePlan")));
        try{Staging.apply(sim,settings,motors);}
        catch(IOException|RuntimeException e){return map("error",String.valueOf(e.getMessage()),"staging",Staging.read(sim.getActiveConfiguration()));}
        var config=sim.getActiveConfiguration();
        try{
            var phases=Vehicle.phases(config);
            return map("staging",Staging.read(config),"vehicle",phases,"checks",Checks.design(config,phases));
        }catch(RuntimeException x){return map("error","Vehicle physics unavailable for this design: "+x.getMessage(),"staging",List.of());}
    }
    /** Value of a flight channel at a time, linearly interpolated; NaN when the channel is missing. */
    static double at(FlightDataBranch b,FlightDataType type,double t){
        var time=b.get(TYPE_TIME);var v=b.get(type);
        if(time==null||v==null||time.isEmpty()||Double.isNaN(t))return Double.NaN;
        for(int i=1;i<time.size();i++)if(time.get(i)>=t){
            double t0=time.get(i-1),t1=time.get(i),f=t1>t0?(t-t0)/(t1-t0):1;
            return v.get(i-1)+(v.get(i)-v.get(i-1))*Math.max(0,Math.min(1,f));
        }
        return v.get(v.size()-1);
    }
    static double firstEvent(FlightDataBranch b,info.openrocket.core.simulation.FlightEvent.Type type){
        for(var e:b.getEvents())if(e.getType()==type)return e.getTime();
        return Double.NaN;
    }
    /** Safety-relevant numbers measured from the primary flight branch. Values the flight never reached stay null. */
    static Map<String,Object> analysis(FlightDataBranch b){
        double rod=firstEvent(b,info.openrocket.core.simulation.FlightEvent.Type.LAUNCHROD);
        double apogee=firstEvent(b,info.openrocket.core.simulation.FlightEvent.Type.APOGEE);
        double eject=firstEvent(b,info.openrocket.core.simulation.FlightEvent.Type.EJECTION_CHARGE);
        double deploy=firstEvent(b,info.openrocket.core.simulation.FlightEvent.Type.RECOVERY_DEVICE_DEPLOYMENT);
        double ground=firstEvent(b,info.openrocket.core.simulation.FlightEvent.Type.GROUND_HIT);
        // A device that opens only after landing did nothing for the descent.
        boolean lateDeploy=!Double.isNaN(deploy)&&!Double.isNaN(ground)&&deploy>ground;
        if(lateDeploy){deploy=Double.NaN;eject=Double.NaN;}
        double burnout=Double.NaN;
        for(var e:b.getEvents())if(e.getType()==info.openrocket.core.simulation.FlightEvent.Type.BURNOUT&&(Double.isNaN(apogee)||e.getTime()<=apogee))burnout=e.getTime();
        var time=b.get(TYPE_TIME);var stab=b.get(TYPE_STABILITY);var vel=b.get(TYPE_VELOCITY_TOTAL);var rho=b.get(TYPE_AIR_DENSITY);var vz=b.get(TYPE_VELOCITY_Z);var mass=b.get(TYPE_MASS);
        double rodStab=Double.NaN,minStab=Double.NaN,minStabAt=Double.NaN,maxQ=Double.NaN,maxQAt=Double.NaN;
        double until=Double.isNaN(deploy)?apogee:Double.isNaN(apogee)?deploy:Math.min(apogee,deploy);
        int n=time==null?0:time.size();
        for(int i=0;i<n;i++){
            double t=time.get(i);
            // Stability only means something with real airflow: from rod clearance, above 10 m/s, before apogee or deployment.
            if(stab!=null&&vel!=null&&!Double.isNaN(rod)&&t>=rod&&(Double.isNaN(until)||t<=until)&&vel.get(i)>=10){
                double v=stab.get(i);
                if(Double.isFinite(v)){
                    if(Double.isNaN(rodStab))rodStab=v;
                    if(Double.isNaN(minStab)||v<minStab){minStab=v;minStabAt=t;}
                }
            }
            if(rho!=null&&vel!=null){
                double q=0.5*rho.get(i)*vel.get(i)*vel.get(i);
                if(Double.isFinite(q)&&(Double.isNaN(maxQ)||q>maxQ)){maxQ=q;maxQAt=t;}
            }
        }
        // Descent rate: mean sink speed from 2 s after deployment until 0.5 s before landing.
        double descent=Double.NaN;
        if(vz!=null&&!Double.isNaN(deploy)){
            double end=Double.isNaN(ground)?time.get(n-1):ground,sum=0;int k=0;
            for(int i=0;i<n;i++){double t=time.get(i);if(t>=deploy+2&&t<=end-0.5&&Double.isFinite(vz.get(i))){sum+=-vz.get(i);k++;}}
            if(k>0)descent=sum/k;
        }
        double endSpeed=vel==null||n==0?Double.NaN:Double.isNaN(ground)?vel.get(n-1):at(b,TYPE_VELOCITY_TOTAL,ground);
        double endMass=mass==null||n==0?Double.NaN:Double.isNaN(ground)?mass.get(n-1):at(b,TYPE_MASS,ground);
        var out=new LinkedHashMap<String,Object>();
        out.put("rodTime",finite(rod));out.put("rodSpeed",finite(at(b,TYPE_VELOCITY_TOTAL,rod)));out.put("rodStability",finite(rodStab));
        out.put("minStability",finite(minStab));out.put("minStabilityAt",finite(minStabAt));
        out.put("maxQ",finite(maxQ));out.put("maxQAt",finite(maxQAt));
        out.put("burnout",finite(burnout));out.put("apogeeTime",finite(apogee));
        out.put("bestDelay",finite(apogee-burnout));out.put("ejection",finite(eject));out.put("delay",finite(eject-burnout));
        out.put("deployTime",finite(deploy));out.put("deployOffset",finite(deploy-apogee));
        out.put("deploySpeed",finite(at(b,TYPE_VELOCITY_TOTAL,deploy)));out.put("deployAltitude",finite(at(b,TYPE_ALTITUDE,deploy)));
        out.put("descentRate",finite(descent));out.put("groundSpeed",finite(endSpeed));out.put("landingMass",finite(endMass));
        out.put("landingEnergy",finite(0.5*endMass*endSpeed*endSpeed));
        double landAt=Double.isNaN(ground)?1e9:ground;
        out.put("drift",finite(Math.hypot(at(b,TYPE_POSITION_X,landAt),at(b,TYPE_POSITION_Y,landAt))));
        out.put("lateDeploy",lateDeploy);
        return out;
    }
    /** Scales thrust, structure mass and drag by fixed factors for one run (uncertainty studies). */
    static final class Vary extends AbstractSimulationListener {
        final double thrust,mass,drag;
        Object seen;double structure=Double.NaN;
        Vary(double thrust,double mass,double drag){this.thrust=thrust;this.mass=mass;this.drag=drag;}
        @Override public double postSimpleThrustCalculation(SimulationStatus s,double v){return v*thrust;}
        @Override public RigidBody postMassCalculation(SimulationStatus s,RigidBody body){
            if(mass==1)return body;
            var config=s.getConfiguration();
            if(!Objects.equals(config.getModID(),seen)){seen=config.getModID();structure=MassCalculator.calculateStructure(config).getMass();}
            // The stepper asks for structure and motor mass separately; only the structure is varied.
            if(Math.abs(body.getMass()-structure)>1e-9*Math.max(1,structure))return body;
            return new RigidBody(body.getCenterOfMass().setWeight(body.getMass()*mass),body.getIxx()*mass,body.getIyy()*mass,body.getIzz()*mass);
        }
        @Override public AerodynamicForces postAerodynamicCalculation(SimulationStatus s,AerodynamicForces f){
            f.setCDaxial(f.getCDaxial()*drag);f.setCD(f.getCD()*drag);return f;
        }
    }
    /** Flies the same setup on each listed motor. The delay closest to the best one the motor offers is used. */
    static Object sweep(Simulation sim,JsonObject settings,JsonArray keys) throws Exception {
        if(keys.size()<1||keys.size()>24)throw new IOException("Compare 1 to 24 motors");
        var rows=new ArrayList<Object>();
        for(var k:keys){
            String key=k.getAsString();
            var m=motors.get(key);
            var row=new LinkedHashMap<String,Object>();
            row.put("key",key);
            if(m==null){row.put("error","Unknown motor");rows.add(row);continue;}
            row.put("code",m.getDesignation());row.put("maker",m.getManufacturer().getDisplayName());
            row.put("impulse",finite(m.getTotalImpulseEstimate()));row.put("class",impulseClass(m.getTotalImpulseEstimate()));
            try{
                var s=settings.deepCopy();s.addProperty("motor",key);
                if(!s.has("delay"))s.addProperty("delay",5);
                @SuppressWarnings("unchecked") var f=(Map<String,Object>)flight(sim,s);
                @SuppressWarnings("unchecked") var a=(Map<String,Object>)f.get("analysis");
                Object best=a.get("bestDelay");
                if(best instanceof Double bd){
                    double pick=Math.max(0,Math.round(bd));
                    var offered=motorDelays.getOrDefault(key,List.of());
                    double closest=Double.NaN;
                    for(double d:offered)if(Double.isFinite(d)&&(Double.isNaN(closest)||Math.abs(d-bd)<Math.abs(closest-bd)))closest=d;
                    if(!Double.isNaN(closest))pick=closest;
                    if(Math.abs(pick-s.get("delay").getAsDouble())>0.25){
                        s.addProperty("delay",Math.min(120,pick));
                        @SuppressWarnings("unchecked") var g=(Map<String,Object>)flight(sim,s);
                        f=g;@SuppressWarnings("unchecked") var a2=(Map<String,Object>)g.get("analysis");a=a2;
                    }
                }
                @SuppressWarnings("unchecked") var data=(List<Double[]>)f.get("rows");
                double mach=0,acc=0;
                for(var r:data){if(r[8]!=null)mach=Math.max(mach,r[8]);if(r[3]!=null)acc=Math.max(acc,r[3]);}
                row.put("delayUsed",s.get("delay").getAsDouble());
                row.put("apogee",f.get("apogee"));row.put("speed",f.get("speed"));row.put("duration",f.get("duration"));
                row.put("mach",mach);row.put("accel",acc);row.put("analysis",a);
                @SuppressWarnings("unchecked") var w=(List<String>)f.get("warnings");row.put("warnings",w);
            }catch(Exception e){row.put("error",String.valueOf(e.getMessage()));}
            rows.add(row);
        }
        return map("runs",rows,"name",sim.getName(),
            "assumptions","Each motor flies the same setup. Its ejection delay is the offered delay closest to the best delay from a first run (whole seconds if the motor lists none). Engine turbulence follows the setup seed.");
    }
    /** Monte Carlo study: repeat one setup with randomized launch conditions. A fixed study seed makes it reproducible. */
    static Object handle(JsonObject q) throws Exception {
        if(q.get("v").getAsInt()!=1) throw new IOException("Protocol version mismatch");
        String op=q.get("op").getAsString();
        if(op.equals("measured")){
            byte[] bytes=Base64.getDecoder().decode(q.get("source").getAsString());
            if(bytes.length>8*1024*1024)throw new IOException("CSV exceeds 8 MiB");
            var reader=new BufferedReader(new InputStreamReader(new ByteArrayInputStream(bytes),StandardCharsets.UTF_8));
            String header=reader.readLine();
            if(header==null)throw new IOException("Empty CSV");
            String sep=header.contains(";")?";":header.contains("\t")?"\t":",";
            int cols=header.split(sep,-1).length,t=q.get("t").getAsInt(),h=q.get("h").getAsInt();
            if(t==h||Math.min(t,h)<0||Math.max(t,h)>=cols)throw new IOException("Choose distinct time and altitude columns");
            var rows=new ArrayList<Double[]>();
            double first=0,last=-1,max=-Double.MAX_VALUE;
            String line;
            while((line=reader.readLine())!=null) {
                if(line.isBlank())continue;
                String[] cells=line.split(sep,-1);
                if(cells.length!=cols)throw new IOException("Check delimiters after sample "+rows.size());
                double time=Double.parseDouble(cells[t].replace("\"","").trim())*(q.get("ms").getAsBoolean()?0.001:1);
                double altitude=Double.parseDouble(cells[h].replace("\"","").trim())*(q.get("ft").getAsBoolean()?0.3048:1);
                if(rows.isEmpty())first=time;
                time-=first;
                if(!Double.isFinite(time)||!Double.isFinite(altitude)||time<=last)throw new IOException("Invalid or non-increasing time or altitude after sample "+rows.size());
                if(rows.size()>=100000)throw new IOException("Maximum 100,000 samples");
                Double[] row=new Double[series.length];
                row[0]=time;row[1]=altitude;
                rows.add(row);last=time;max=Math.max(max,altitude);
            }
            if(rows.size()<2)throw new IOException("At least two samples required");
            return map("engine","Measured CSV","name",q.get("name").getAsString(),"measured",true,
                "rows",rows,"events",List.of(),"warnings",List.of(),"apogee",max,"duration",last,
                "assumptions","Time relative to first row. Altitude datum unchanged. Only time and altitude mapped.");
        }
        if(q.has("edits")&&q.get("edits").isJsonObject()&&q.getAsJsonObject("edits").has("_motors"))
            importAll(q.getAsJsonObject("edits").getAsJsonArray("_motors"),new ArrayList<>());
        if(op.equals("statcheck")) return Stats.coverage(q.get("seed").getAsLong(),q.get("trials").getAsInt());
        if(op.equals("motorfile")){
            var found=new ArrayList<Object>();
            importAll(q.getAsJsonArray("files"),found);
            return map("motors",found);
        }
        if(op.equals("catalog")) return catalog;
        if(op.equals("examples")) {
            var files=new TreeMap<String,String>();
            try(var jar=new java.util.jar.JarFile(new File(OpenRocketCore.class.getProtectionDomain().getCodeSource().getLocation().toURI()))) {
                jar.stream().map(e->e.getName()).filter(n->n.startsWith("datafiles/examples/")&&n.endsWith(".ork"))
                    .forEach(n->files.put(n.substring(n.lastIndexOf('/')+1),n));
            }
            return files.keySet();
        }
        if(op.equals("presets"))return Assembly.presets(q.get("type").getAsString());
        if(op.equals("export3d")) return Export.run(q);
        if(op.equals("example")) {
            if(q.get("file").getAsString().equals("__blank"))
                return Base64.getEncoder().encodeToString(Assembly.EMPTY.getBytes(StandardCharsets.UTF_8));
            String file=q.get("file").getAsString();
            if(!file.endsWith(".ork") || file.contains("/") || file.contains("\\")) throw new IOException("Invalid example");
            try(var in=Engine.class.getResourceAsStream("/datafiles/examples/"+file)) {
                return Base64.getEncoder().encodeToString(in.readAllBytes());
            }
        }
        var report=new ArrayList<String>();
        var built=build(q,report);
        OpenRocketDocument doc=built.doc();
        boolean blank=built.blank();
        var rocket=doc.getRocket();
        var assembly=built.assembly();
        var parts=Assembly.walk(rocket);
        if(op.equals("parts")) return partPhysics(doc.getRocket());
        if(op.equals("print")) return Printout.pdf(doc,q.getAsJsonObject("options"));
        if(op.equals("vehicle")) return vehicle(doc.getSimulation(q.get("index").getAsInt()),q.getAsJsonObject("settings"));
        if(op.equals("run")) return flight(doc.getSimulation(q.get("index").getAsInt()),q.getAsJsonObject("settings"));
        if(op.equals("sweep")) return sweep(doc.getSimulation(q.get("index").getAsInt()),q.getAsJsonObject("settings"),q.getAsJsonArray("motors"));
        if(op.equals("montecarlo")||op.equals("dispersion")){
            int index=q.get("index").getAsInt();
            // Each sample flies its own fresh copy of the design, copied from its thread's own parsed original.
            java.util.concurrent.Callable<Simulation> fresh=()->build(q,new ArrayList<>()).doc().getSimulation(index);
            return MonteCarlo.run(doc.getSimulation(index),fresh,q.getAsJsonObject("settings"),q.getAsJsonObject("spread"));
        }
        if(op.equals("optimize")){
            int index=q.get("index").getAsInt();
            doc.getSimulation(index);
            // Every candidate is a fresh copy of the design with its own edits, copied from its thread's own parsed original.
            Optimizer.Builder fresh=e->{var q2=new JsonObject();q2.add("source",q.get("source"));q2.add("edits",e);return build(q2,new ArrayList<>()).doc().getSimulation(index);};
            return Optimizer.run(q.getAsJsonObject("edits"),fresh,q.getAsJsonObject("settings"),q.getAsJsonObject("problem"));
        }
        if(!op.equals("inspect")) throw new IOException("Unknown operation");
        var reply=inspect(doc,blank,assembly,parts,report,built.originalCount());
        shown=new Shown(q,drawings(parts,assembly));
        return reply;
    }
    record Built(OpenRocketDocument doc,Assembly assembly,boolean blank,int originalCount){}
    static final String BLANK=Base64.getEncoder().encodeToString(Assembly.EMPTY.getBytes(StandardCharsets.UTF_8));
    /** The design a request describes: the source file (cached parse) or a blank rocket, with the edits applied. */
    static Built build(JsonObject q,List<String> report) throws Exception {
        String source=q.get("source").getAsString();
        boolean blank=source.equals(BLANK);
        OpenRocketDocument doc;
        if(blank){
            doc=OpenRocketDocumentFactory.createNewRocket();
            var r=doc.getRocket();
            r.setName("Untitled rocket");
            r.enableEvents();
            var cfg=r.createFlightConfiguration(new FlightConfigurationId("3e175688-f84b-4574-89fa-31478060bc55"));
            r.setSelectedConfiguration(cfg.getId());
        }else doc=working(source,report);
        var rocket=doc.getRocket();
        var edits=q.getAsJsonObject("edits");
        var assembly=new Assembly(rocket,edits);
        if(blank)rocket.getSelectedConfiguration().setAllStages();
        if(doc.getSimulationCount()==0) {
            for(var id:rocket.getIds()) {
                var sim=new Simulation(doc,rocket);
                sim.setFlightConfigurationId(id);
                sim.setName("Configuration "+(doc.getSimulationCount()+1));
                doc.addSimulation(sim);
            }
        }
        // Keep the original source intact. Always resolve deletions against its original order.
        int count=doc.getSimulationCount();
        if(edits.has("_removedConfigs")){
            var removed=new BitSet(count);
            for(var value:edits.getAsJsonArray("_removedConfigs")){
                int index=value.getAsInt();
                if(index<0||index>=count)throw new IOException("Invalid configuration index");
                removed.set(index);
            }
            for(int i=count-1;i>=0;i--)if(removed.get(i))doc.removeSimulation(i);
            if(count>0 && doc.getSimulationCount()==0){
                var fallback=new Simulation(doc,rocket);
                fallback.setName("Default");
                fallback.setFlightConfigurationId(rocket.getSelectedConfiguration().getId());
                doc.addSimulation(fallback);
            }
        }
        return new Built(doc,assembly,blank,count);
    }
    static Object inspect(OpenRocketDocument doc,boolean blank,Assembly assembly,List<RocketComponent> parts,List<String> report,int originalCount) throws Exception {
        var rocket=doc.getRocket();
        var configs=new ArrayList<Object>();
        for(var sim:doc.getSimulations()) {
            var opt=sim.getOptions();
            var wind=opt.getAverageWindModel();
            var layers=opt.getMultiLevelWindModel();
            var levels=new ArrayList<Object>();
            for(var layer:layers.getLevels())levels.add(map("altitude",layer.getAltitude(),"speed",layer.getSpeed(),
                "direction",Math.toDegrees(layer.getDirection()),"deviation",layer.getStandardDeviation()));
            configs.add(map("isa",opt.isISAAtmosphere(),"latitude",opt.getLaunchLatitude(),"longitude",opt.getLaunchLongitude(),
                "temperature",opt.getLaunchTemperature()-273.15,"pressure",opt.getLaunchPressure()/100,
                "intoWind",opt.getLaunchIntoWind(),"rodLength",opt.getLaunchRodLength(),"rodAngle",Math.toDegrees(opt.getLaunchRodAngle()),
                "rodDirection",Math.toDegrees(opt.getLaunchRodDirection()),"direction",Math.toDegrees(wind.getDirection()),
                "levels",levels,"reference",layers.getAltitudeReference().toString(),"deviation",wind.getStandardDeviation(),
                "hasMotor",sim.getActiveConfiguration().hasMotors(),"name",sim.getName()+"  ·  "+sim.getActiveConfiguration().getName(),
                "wind",opt.getAverageWindModel().getAverage(),"windType",opt.getWindModelType().toString(),
                "elevation",opt.getLaunchAltitude(),"step",opt.getTimeStep(),
                "stepAngle",Math.toDegrees(opt.getMaximumStepAngle()),"maxTime",opt.getMaxSimulationTime(),"geodetic",opt.getGeodeticComputation().name()));
        }
        var rows=new ArrayList<Object>();
        for(var c:parts) {
            int depth=0;
            for(var parent=c.getParent();parent!=null;parent=parent.getParent()) depth++;
            rows.add(describe(c,depth,assembly));
        }
        report.add("Only supported fields are editable. Preview omits some internals, finishes, small fittings and fin cant.");
        return map("materials",Assembly.materials(),"blank",blank,"summary",Assembly.summary(rocket,report),"title",rocket.getName(),"components",rows,"configs",configs,"originalCount",originalCount,"report",report);
    }
    /** The design the app shows (last "inspect"), with each part's drawing data as JSON: what live previews are compared with. */
    record Shown(JsonObject request,List<String> drawings){}
    static Shown shown;
    static List<String> drawings(List<RocketComponent> parts,Assembly assembly){
        var out=new ArrayList<String>(parts.size());
        for(var c:parts)out.add(json.toJson(describe(c,0,assembly,false)));
        return out;
    }
    /**
     * Live preview while a value is dragged (op "live"): the drawing data and masses of the parts that differ from the
     * shown design, and the key figures. A small part of an "inspect" reply, so it can follow the pointer frame by frame.
     */
    static Map<String,Object> live(JsonObject q) throws Exception {
        if(shown==null)throw new IOException("No design");
        var q2=new JsonObject();
        q2.add("source",shown.request.get("source"));q2.add("edits",q.get("edits"));
        var report=new ArrayList<String>();
        var built=build(q2,report);
        var parts=Assembly.walk(built.doc().getRocket());
        if(parts.size()!=shown.drawings.size())throw new IOException("The assembly changed");
        var rows=new ArrayList<Object>();
        var drawn=drawings(parts,built.assembly());
        for(int i=0;i<drawn.size();i++)if(!drawn.get(i).equals(shown.drawings.get(i)))rows.add(List.of(i,JsonParser.parseString(drawn.get(i))));
        var result=map("rows",rows,"summary",Assembly.summary(built.doc().getRocket(),report));
        // Lift-off mass, CG and margin with the chosen motors, from the same calculation as the vehicle report.
        if(q.has("settings"))try{
            var sim=built.doc().getSimulation(q.get("index").getAsInt());
            Staging.apply(sim,q.getAsJsonObject("settings"),motors);
            result.put("lift",Vehicle.liftOff(sim.getActiveConfiguration()));
        }catch(IOException|RuntimeException ignored){}   // no motors yet: the key figures without them still follow
        return result;
    }
    /** Runs the live path a few times while the engine is idle after start, so Java has compiled it before the first drag. */
    static int warmups=150;
    static void warmUp(){
        warmups--;
        try{var q=new JsonObject();q.add("edits",shown.request.get("edits"));json.toJson(live(q));}
        catch(Exception|Error e){warmups=0;}
    }
    static PrintWriter out;
    /** Set by a {"op":"cancel"} line that arrives while a long operation runs; cleared before each request. */
    static volatile boolean cancelled;
    /** A progress line for the host; only long operations send them, before their final reply. */
    static final Object OUT=new Object();
    static void progress(Map<String,Object> p){if(out!=null)synchronized(OUT){out.println(json.toJson(map("v",1,"progress",p)));}}
    static void reply(String s){synchronized(OUT){out.println(s);}}
    public static void main(String[] args) throws Exception {
        Locale.setDefault(Locale.US);
        out=new PrintWriter(System.out,true,StandardCharsets.UTF_8);
        System.setOut(System.err);
        init();
        // Requests are read on their own thread so a cancel can arrive while a study is running.
        var queue=new java.util.concurrent.LinkedBlockingQueue<Optional<String>>();
        var reader=new BufferedReader(new InputStreamReader(System.in,StandardCharsets.UTF_8));
        var input=new Thread(()->{
            try{
                String l;
                while((l=reader.readLine())!=null){
                    if(l.contains("\"cancel\"")){
                        try{if("cancel".equals(JsonParser.parseString(l).getAsJsonObject().get("op").getAsString())){cancelled=true;continue;}}catch(RuntimeException ignored){}
                    }
                    queue.put(Optional.of(l));
                }
            }catch(Exception ignored){}
            queue.add(Optional.empty());
        },"requests");
        input.setDaemon(true);input.start();
        while (true) {
            Optional<String> next=null;
            while(shown!=null&&warmups>0&&(next=queue.poll())==null)warmUp();
            String line=(next!=null?next:queue.take()).orElse(null);
            if(line==null)break;
            JsonObject request;
            try{
                request=JsonParser.parseString(line).getAsJsonObject();
                if("live".equals(request.get("op").getAsString())){
                    Object r;
                    try{r=live(request);}catch(Exception|Error e){r=map("error",String.valueOf(e.getMessage()));}
                    reply(json.toJson(map("v",1,"live",r)));
                    continue;
                }
            }catch(RuntimeException e){reply(json.toJson(map("v",1,"error","Invalid request")));continue;}
            cancelled=false;
            try { reply(json.toJson(map("v",1,"data",handle(request)))); }
            catch(Exception | Error e) {
                e.printStackTrace();
                String msg=e.getMessage();
                boolean plain=(e instanceof IOException||e instanceof IllegalArgumentException)&&msg!=null&&!msg.isBlank();
                reply(json.toJson(map("v",1,"error",plain?msg:e.toString())));
            }
        }
        System.exit(0);
    }
}
