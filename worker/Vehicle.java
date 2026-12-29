import java.util.*;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.motor.*;
import info.openrocket.core.masscalc.RigidBody;
import info.openrocket.core.masscalc.MassCalculator;
import info.openrocket.core.aerodynamics.BarrowmanCalculator;
import info.openrocket.core.aerodynamics.FlightConditions;
import info.openrocket.core.logging.WarningSet;

/**
 * Vehicle physics for every configuration a flight passes through: the full stack at lift-off, then the stack left
 * after each separation. Mass, CG and inertia come from OpenRocket's MassCalculator per stage; CP and CNα from its
 * Barrowman calculator at Mach 0.3, zero angle of attack. Pure calculation: no simulation, no judgement.
 */
final class Vehicle {
    /** Axisymmetric mass properties along the rocket axis. Pitch inertia is kept about the origin so parts add linearly. */
    record Mass(double m,double x,double roll,double pitchO){
        static final Mass ZERO=new Mass(0,0,0,0);
        static Mass of(RigidBody b){double m=b.getMass(),x=b.getCM().x;return new Mass(m,m>0?x:0,b.getIxx(),b.getIyy()+m*x*x);}
        Mass plus(Mass o,double sign){
            double mm=m+sign*o.m;
            return new Mass(mm,Math.abs(mm)>1e-12?(m*x+sign*o.m*o.x)/mm:0,roll+sign*o.roll,pitchO+sign*o.pitchO);
        }
        double pitch(){return pitchO-m*x*x;}
    }
    /** Structure, loaded motors and spent motors of one stage alone. */
    record StageMass(AxialStage stage,Mass structure,Mass full,Mass spent){}

    static StageMass stageMass(FlightConfiguration flown,AxialStage stage){
        var only=flown.clone();
        only.setOnlyStage(stage.getStageNumber());
        var structure=Mass.of(MassCalculator.calculateStructure(only));
        var full=Mass.of(MassCalculator.calculateLaunch(only)).plus(structure,-1);
        var spent=Mass.of(MassCalculator.calculateBurnout(only)).plus(structure,-1);
        return new StageMass(stage,structure,full,spent);
    }
    /** OpenRocket's launch-stage test, which throws when no core stage is active (an empty new design). */
    static boolean isLaunch(AxialStage s,FlightConfiguration c){try{return s.isLaunchStage(c);}catch(RuntimeException e){return false;}}
    /** True when a motor in this stage lights at lift-off (explicit LAUNCH, or AUTOMATIC on a launch stage). */
    static boolean lightsAtLaunch(FlightConfiguration config,AxialStage stage){
        var id=config.getFlightConfigurationID();
        for(var c:Assembly.walk(config.getRocket())){
            if(!(c instanceof MotorMount mount)||!mount.isMotorMount()||c.getStage()!=stage)continue;
            var mc=mount.getMotorConfig(id);
            if(mc.getMotor()==null)continue;
            var e=mc.getIgnitionEvent();
            if(e==IgnitionEvent.LAUNCH||e==IgnitionEvent.AUTOMATIC&&isLaunch(stage,config))return true;
        }
        return false;
    }
    static Map<String,Object> state(Mass m,double cp,double ref){
        return Engine.map("mass",m.m*1000,"cg",m.x*1000,"margin",Engine.finite(ref>0?(cp-m.x)/ref:Double.NaN),
            "pitchInertia",Engine.finite(m.pitch()),"rollInertia",Engine.finite(m.roll));
    }

    /** Mass, CG and margin of the whole stack at lift-off, as in the first entry of phases(). */
    static Map<String,Object> liftOff(FlightConfiguration flown){
        if(!flown.hasMotors())return null;
        var cond=new FlightConditions(flown);
        cond.setMach(0.3);
        return state(Mass.of(MassCalculator.calculateLaunch(flown)),new BarrowmanCalculator().getCP(flown,cond,new WarningSet()).x,cond.getRefLength());
    }
    /** One entry per flight phase. Each has the stack at the start (motors of this phase loaded) and at their burnout. */
    static Map<String,Object> phases(FlightConfiguration flown){
        var active=new ArrayList<>(flown.getActiveStages());
        active.sort(Comparator.comparingInt(AxialStage::getStageNumber));
        var masses=new LinkedHashMap<AxialStage,StageMass>();
        for(var s:active)masses.put(s,stageMass(flown,s));
        // Internal consistency: the stages, each calculated alone, must add up to the whole stack.
        var sum=Mass.ZERO;
        for(var sm:masses.values())sum=sum.plus(sm.structure,1).plus(sm.full,1);
        var whole=Mass.of(MassCalculator.calculateLaunch(flown));
        double consistency=Math.max(Math.abs(sum.m-whole.m)/Math.max(1e-9,whole.m),Math.abs(sum.x-whole.x)/Math.max(1e-9,Math.abs(whole.x)+0.01));

        var spent=new HashSet<AxialStage>();
        var phases=new ArrayList<Object>();
        var cfg=flown.clone();
        var stack=new ArrayList<>(active);
        var aero=new BarrowmanCalculator();
        for(int k=0;!stack.isEmpty();k++){
            var bottom=stack.get(stack.size()-1);
            var lighting=new ArrayList<AxialStage>();
            if(k==0){for(var s:stack)if(lightsAtLaunch(flown,s))lighting.add(s);}
            else if(!spent.contains(bottom)&&masses.get(bottom).full.m>0)lighting.add(bottom);
            var start=Mass.ZERO;var end=Mass.ZERO;
            for(var s:stack){
                var sm=masses.get(s);
                start=start.plus(sm.structure,1).plus(spent.contains(s)?sm.spent:sm.full,1);
                end=end.plus(sm.structure,1).plus(spent.contains(s)||lighting.contains(s)?sm.spent:sm.full,1);
            }
            var cond=new FlightConditions(cfg);
            cond.setMach(0.3);
            var cp=aero.getCP(cfg,cond,new WarningSet());
            double ref=cond.getRefLength();
            var names=new ArrayList<String>();
            for(var s:stack)names.add(s.getName());
            var lit=new ArrayList<String>();
            for(var s:lighting)lit.add(s.getName());
            phases.add(Engine.map("name",k==0?"Lift-off":"After "+active.get(active.size()-k).getName()+" separates",
                "stages",names,"lighting",lit,"cp",Engine.finite(cp.x*1000),"cna",Engine.finite(cp.weight),"reference",ref*1000,
                "length",cfg.getLengthAerodynamic()*1000,"start",state(start,cp.x,ref),"burnout",state(end,cp.x,ref)));
            spent.addAll(lighting);
            stack.remove(stack.size()-1);
            cfg.clearStage(bottom.getStageNumber());
        }
        var stages=new ArrayList<Object>();
        for(var sm:masses.values())stages.add(Engine.map("name",sm.stage.getName(),"number",sm.stage.getStageNumber(),
            "structure",sm.structure.m*1000,"motors",sm.full.m*1000,"spentMotors",sm.spent.m*1000,"cg",sm.structure.x*1000));
        return Engine.map("phases",phases,"stages",stages,"consistency",consistency);
    }
}
