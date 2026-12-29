import java.io.IOException;
import java.util.*;
import com.google.gson.*;
import info.openrocket.core.document.Simulation;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.motor.*;

/**
 * Design model for staging: the motor in each mount, when it ignites, and when each stage separates.
 * A spec is plain JSON (stored in setups, varied by studies, searchable by a future optimizer):
 * {"motors":[{"mount":i,"motor":key|""|null,"ejectionDelay":s|-1,"ignition":{"event","delay"}}],
 *  "stages":[{"stage":i,"separation":{"event","delay","altitude"}}],"tiltLimit":deg}
 * Indices are positions in Assembly.walk order, the same as the inspected component list.
 * Fields left out keep the value stored in the design. Nothing here simulates or judges the design.
 */
final class Staging {
    static final List<String> IGNITION=List.of("AUTOMATIC","LAUNCH","EJECTION_CHARGE","BURNOUT","NEVER");
    static final List<String> SEPARATION=List.of("UPPER_IGNITION","IGNITION","BURNOUT","EJECTION","LAUNCH","ALTITUDE_ASCENDING","APOGEE","ALTITUDE_DESCENDING","NEVER");

    static String keyOf(Motor m){
        return m instanceof ThrustCurveMotor t?t.getManufacturer()+" / "+t.getDesignation()+" / "+t.getDigest():m==null?null:m.getDesignation();
    }
    static RocketComponent partAt(List<RocketComponent> parts,JsonElement index) throws IOException {
        int i=index.getAsInt();
        if(i<0||i>=parts.size())throw new IOException("Part "+i+" is not in the design");
        return parts.get(i);
    }
    static String pick(JsonObject o,String key,List<String> allowed) throws IOException {
        String v=o.get(key).getAsString();
        if(!allowed.contains(v))throw new IOException("Unknown "+key+" "+v);
        return v;
    }

    /** Writes a spec into the simulation's flight configuration. The legacy {motor, mount, delay} keys become one motor row. */
    static void apply(Simulation sim,JsonObject settings,Map<String,ThrustCurveMotor> catalog) throws IOException {
        var parts=Assembly.walk(sim.getRocket());
        var id=sim.getFlightConfigurationId();
        var spec=settings.has("staging")&&settings.get("staging").isJsonObject()?settings.getAsJsonObject("staging"):new JsonObject();
        var rows=new JsonArray();
        if(spec.has("motors"))rows.addAll(spec.getAsJsonArray("motors"));
        if(settings.has("motor")&&settings.has("mount")){
            var legacy=new JsonObject();
            legacy.add("mount",settings.get("mount"));legacy.add("motor",settings.get("motor"));
            if(settings.has("delay"))legacy.add("ejectionDelay",settings.get("delay"));
            // Merged into that mount's row, so its ignition settings stay.
            JsonObject same=null;
            for(var r:rows)if(r.getAsJsonObject().get("mount").getAsInt()==settings.get("mount").getAsInt())same=r.getAsJsonObject();
            if(same==null)rows.add(legacy);
            else for(var e:legacy.entrySet())same.add(e.getKey(),e.getValue());
        }
        var stages=spec.has("stages")?spec.getAsJsonArray("stages"):new JsonArray();
        if(rows.size()>256||stages.size()>64)throw new IOException("At most 256 motor mounts and 64 stages");
        for(var v:rows){
            var r=v.getAsJsonObject();
            var part=partAt(parts,r.get("mount"));
            if(!(part instanceof MotorMount mount)||!mount.isMotorMount())throw new IOException(part.getName()+" is not a motor mount. Turn on “Use as motor mount” for it first.");
            var config=new MotorConfiguration(mount,id);
            config.copyFrom(mount.getMotorConfig(id));
            if(r.has("motor")&&!r.get("motor").isJsonNull()){
                String key=r.get("motor").getAsString();
                if(key.isEmpty())config=new MotorConfiguration(mount,id);
                else{
                    var m=catalog.get(key);
                    if(m==null)throw new IOException("Motor "+key+" is not in the library. Import its file again in Motors.");
                    config.setMotor(m);
                }
            }
            if(r.has("ejectionDelay")){
                double d=r.get("ejectionDelay").getAsDouble();
                if(d<0)config.setEjectionDelay(Motor.PLUGGED_DELAY);
                else config.setEjectionDelay(Engine.number(r,"ejectionDelay",0,600));
            }
            if(r.has("ignition")){
                var ig=r.getAsJsonObject("ignition");
                if(ig.has("event"))config.setIgnitionEvent(IgnitionEvent.valueOf(pick(ig,"event",IGNITION)));
                if(ig.has("delay"))config.setIgnitionDelay(Engine.number(ig,"delay",0,600));
            }
            mount.setMotorConfig(config,id);
        }
        for(var v:stages){
            var r=v.getAsJsonObject();
            var part=partAt(parts,r.get("stage"));
            if(!(part instanceof AxialStage stage))throw new IOException(part.getName()+" is not a stage");
            if(!r.has("separation"))continue;
            if(stage.getStageNumber()==0)throw new IOException(stage.getName()+" is the top stage: there is nothing above it to separate from.");
            var s=r.getAsJsonObject("separation");
            var set=stage.getSeparationConfigurations();
            var cfg=set.get(id).copy(id);
            if(s.has("event"))cfg.setSeparationEvent(StageSeparationConfiguration.SeparationEvent.valueOf(pick(s,"event",SEPARATION)));
            if(s.has("delay"))cfg.setSeparationDelay(Engine.number(s,"delay",0,600));
            if(s.has("altitude"))cfg.setSeparationAltitude(Engine.number(s,"altitude",-500,100000));
            set.set(id,cfg);
        }
        ownMotorClocks(sim);
        if(settings.has("_thrust"))scaleThrust(sim,settings.getAsJsonArray("_thrust"));
        sim.getActiveConfiguration().update();
    }
    /**
     * OpenRocket 24.12 finds a motor's burn clock by motor object identity, so two mounts holding the same catalogue
     * motor (common in multi-stage rockets) share the first one's clock: an unlit upper motor loses propellant while the
     * booster burns. Giving each mount an identical copy keeps every clock separate; thrust and mass data are unchanged.
     */
    static void ownMotorClocks(Simulation sim){
        var id=sim.getFlightConfigurationId();
        var seen=Collections.newSetFromMap(new IdentityHashMap<Motor,Boolean>());
        for(var c:Assembly.walk(sim.getRocket())){
            if(!(c instanceof MotorMount mount)||!mount.isMotorMount())continue;
            var mc=mount.getMotorConfig(id);
            if(!(mc.getMotor() instanceof ThrustCurveMotor m))continue;
            if(seen.add(m))continue;
            var config=new MotorConfiguration(mount,id);
            config.copyFrom(mc);
            config.setMotor(copy(m));
            mount.setMotorConfig(config,id);
        }
    }
    /**
     * Monte Carlo hook: [[mount, factor], ...] scales each listed motor's thrust curve by its own factor. Burn time,
     * propellant and case mass are kept, so total impulse scales with the factor (motor-to-motor impulse spread).
     */
    static void scaleThrust(Simulation sim,JsonArray rows){
        var id=sim.getFlightConfigurationId();
        var parts=Assembly.walk(sim.getRocket());
        for(var e:rows){
            var r=e.getAsJsonArray();
            int i=r.get(0).getAsInt();double k=r.get(1).getAsDouble();
            if(i<0||i>=parts.size()||!(parts.get(i) instanceof MotorMount mount))throw new IllegalArgumentException("Thrust factor for a part that is not a motor mount");
            if(!(k>0.3&&k<2))throw new IllegalArgumentException("Thrust factor out of range");
            var mc=mount.getMotorConfig(id);
            if(!(mc.getMotor() instanceof ThrustCurveMotor m)||k==1)continue;
            double[] thrust=m.getThrustPoints().clone();
            for(int j=0;j<thrust.length;j++)thrust[j]*=k;
            var config=new MotorConfiguration(mount,id);
            config.copyFrom(mc);
            config.setMotor(copy(m,thrust));
            mount.setMotorConfig(config,id);
        }
    }
    static ThrustCurveMotor copy(ThrustCurveMotor m){return copy(m,m.getThrustPoints());}
    static ThrustCurveMotor copy(ThrustCurveMotor m,double[] thrust){
        return new ThrustCurveMotor.Builder().setManufacturer(m.getManufacturer()).setDesignation(m.getDesignation())
            .setDescription(m.getDescription()).setMotorType(m.getMotorType()).setStandardDelays(m.getStandardDelays())
            .setDiameter(m.getDiameter()).setLength(m.getLength()).setTimePoints(m.getTimePoints()).setThrustPoints(thrust)
            .setCGPoints(m.getCGPoints()).setDigest(m.getDigest()).setCaseInfo(m.getCaseInfo()).setPropellantInfo(m.getPropellantInfo())
            .setInitialMass(m.getInitialMass()).setCode(m.getCode()).setCommonName(m.getCommonName()).setAvailability(m.isAvailable()).build();
    }

    /** The staging the configuration will fly with, stage by stage from the top, for display and as an editable starting spec. */
    static List<Object> read(FlightConfiguration config){
        var rocket=config.getRocket();
        var parts=Assembly.walk(rocket);
        var index=new IdentityHashMap<RocketComponent,Integer>();
        for(int i=0;i<parts.size();i++)index.put(parts.get(i),i);
        var id=config.getFlightConfigurationID();
        var out=new ArrayList<Object>();
        for(var stage:config.getAllStages()){
            var mounts=new ArrayList<Object>();
            boolean recovery=false;
            for(var c:parts){
                if(c instanceof Rocket||c instanceof AxialStage||c.getStage()!=stage)continue;
                if(c instanceof RecoveryDevice)recovery=true;
                if(c instanceof MotorMount mount&&mount.isMotorMount()){
                    var mc=mount.getMotorConfig(id);
                    var m=mc.getMotor();
                    double delay=mc.getEjectionDelay();
                    mounts.add(Engine.map("mount",index.get(c),"name",c.getName(),"inner",mount.getMotorMountDiameter()*1000,
                        "length",mount.getLength()*1000,"instances",c.getInstanceCount(),
                        "motor",m==null?null:Engine.map("key",keyOf(m),"code",m.getDesignation(),"diameter",m.getDiameter()*1000,
                            "length",m.getLength()*1000,"burn",Engine.finite(m.getBurnTimeEstimate())),
                        "ejectionDelay",Double.isInfinite(delay)?-1:delay,
                        "ignition",Engine.map("event",mc.getIgnitionEvent().name(),"delay",mc.getIgnitionDelay())));
                }
            }
            var sep=stage.getSeparationConfigurations().get(id);
            out.add(Engine.map("stage",index.get(stage),"name",stage.getName(),"number",stage.getStageNumber(),
                "kind",stage.getClass().getSimpleName(),"active",config.isStageActive(stage.getStageNumber()),
                "launch",Vehicle.isLaunch(stage,config),"recovery",recovery,"mounts",mounts,
                "separation",stage.getStageNumber()==0?null:Engine.map("event",sep.getSeparationEvent().name(),
                    "delay",sep.getSeparationDelay(),"altitude",sep.getSeparationAltitude())));
        }
        return out;
    }
}
