import java.util.*;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.motor.*;

/**
 * Validation rules, kept apart from the solver. "error" means the configuration is physically impossible to fly
 * (no thrust at launch, a motor that does not fit, a stage without mass) and the run is refused; an event that can never
 * happen is legal physics (the stage stays attached, the motor stays unlit) and is a strong warning; "warning" means it flies but an engineer should look; "info" is context. Rules never change
 * the design: a suggestion is a staging spec fragment the user may choose to apply.
 */
final class Checks {
    static Map<String,Object> item(String severity,String code,String stage,String message,Object suggestion){
        return Engine.map("severity",severity,"code",code,"stage",stage,"message",message,"suggestion",suggestion);
    }
    static Map<String,Object> fix(String label,int stageIndex,String event){
        return Engine.map("label",label,"stages",List.of(Engine.map("stage",stageIndex,"separation",Engine.map("event",event))));
    }
    static String mm(double m){return String.format(Locale.US,"%.1f mm",m*1000);}
    static String s(double v){return String.format(Locale.US,"%.2f",v);}

    static boolean gimbal(FlightConfiguration config){
        for(var c:config.getActiveComponents())if(c instanceof TvcMount t&&t.hw.enabled)return true;
        return false;
    }
    /** Centre of gravity (m from the tip) when a stage's motor lights: stages below that have dropped by then do not count. */
    static double cgAtIgnition(FlightConfiguration config,AxialStage stage){
        var cfg=config;
        if(!Vehicle.lightsAtLaunch(config,stage)){
            var below=new ArrayList<AxialStage>();
            for(var s:config.getActiveStages())if(s.getStageNumber()>stage.getStageNumber())below.add(s);
            below.sort(Comparator.comparingInt(AxialStage::getStageNumber));
            boolean dropped=false;
            for(var s:below){
                dropped|=s.getSeparationConfigurations().get(config.getFlightConfigurationID()).getSeparationEvent()!=StageSeparationConfiguration.SeparationEvent.NEVER;
                if(!dropped)continue;
                if(cfg==config)cfg=config.clone();
                cfg.clearStage(s.getStageNumber());
            }
        }
        return info.openrocket.core.masscalc.MassCalculator.calculateLaunch(cfg).getCM().x;
    }
    /** Thrust vector control hardware: placement, motor fit, pivot, clearance and controller sampling. */
    static List<Object> tvc(FlightConfiguration config){
        var out=new ArrayList<Object>();
        var id=config.getFlightConfigurationID();
        for(var c:config.getActiveComponents()){
            if(!(c instanceof TvcMount t))continue;
            String where=config.getActiveStageCount()>1?t.getStage().getName():null;   // which gimbal, when stages could have one each
            var hw=t.hw;String name="“"+t.getName()+"”";
            if(!hw.enabled){out.add(item("info","tvcOff",where,name+" is disabled: the nozzle is locked straight and only its mass counts.",null));continue;}
            var parent=t.getParent();
            if(!(parent instanceof MotorMount mount)||!mount.isMotorMount()){
                out.add(item("error","tvcMount",where,name+" must sit inside a motor-mount tube. Turn on “Use as motor mount” for its tube, or move it into the motor mount.",null));continue;}
            if(parent.getInstanceCount()>1){out.add(item("error","tvcCluster",where,name+" is in a clustered mount. A gimbal steers one motor on the rocket axis; clusters are not supported.",null));continue;}
            boolean offAxis=false;
            for(var p:parent.toAbsolute(info.openrocket.core.util.Coordinate.NUL))if(Math.hypot(p.y,p.z)>1e-6)offAxis=true;
            if(offAxis){out.add(item("error","tvcAxis",where,name+" is off the rocket axis (in a pod or offset mount). A gimbal must be on the axis.",null));continue;}
            var mc=mount.getMotorConfig(id);
            var motor=mc.getMotor();
            if(motor==null){out.add(item("warning","tvcNoMotor",where,name+": its mount has no motor in this configuration, so the gimbal has nothing to steer.",null));continue;}
            double bore=t.boreDiameter();
            if(bore>0&&motor.getDiameter()>bore+1e-6){
                out.add(item("error","tvcBore",where,name+": the "+motor.getDesignation()+" ("+mm(motor.getDiameter())+") is wider than the gimbal bore ("+mm(bore)+").",null));continue;}
            double cg=cgAtIgnition(config,t.getStage());
            double front=t.toAbsolute(info.openrocket.core.util.Coordinate.NUL)[0].x,pivot=front+t.getLength()-hw.pivot;
            if(pivot<=cg+1e-6){out.add(item("error","tvcPivot",where,name+": the pivot ("+mm(pivot)+" from the tip) is not aft of the centre of gravity ("+mm(cg)+"). Thrust vectoring there would steer the wrong way.",null));continue;}
            // Clearance: the motor's forward end swings into the tube wall before the nozzle reaches its limit.
            var pc=(RocketComponent)mount;
            double aft=pc.toAbsolute(info.openrocket.core.util.Coordinate.NUL)[0].x+pc.getLength()+mount.getMotorOverhang();
            double top=aft-motor.getLength(),reach=pivot-top,rm=motor.getDiameter()/2;
            double ri=parent instanceof InnerTube it?it.getInnerRadius():parent instanceof BodyTube bt?bt.getInnerRadius():Double.NaN;
            if(reach>0&&ri>0){
                double arm=Math.hypot(reach,rm),limit=ri>=arm?90:Math.toDegrees(Math.asin(ri/arm)-Math.atan2(rm,reach));
                if(limit<hw.maxAngle)out.add(item("warning","tvcClearance",where,String.format(Locale.US,"%s: the motor's forward end touches the tube wall at %.1f°, before the %.1f° gimbal limit. Use a wider tube, a shorter motor, or a smaller limit.",name,Math.max(0,limit),hw.maxAngle),null));
            }
            var ctl=t.ctl;
            if(ctl.control==TvcMount.Control.AUTOMATIC&&ctl.bandwidth>2*Math.PI*ctl.rate/10)
                out.add(item("warning","tvcRate",where,String.format(Locale.US,"%s: a %.0f Hz update rate supports a bandwidth up to about %.0f rad/s; %.1f rad/s may oscillate.",name,ctl.rate,2*Math.PI*ctl.rate/10,ctl.bandwidth),null));
            if(ctl.control==TvcMount.Control.AUTOMATIC&&ctl.bandwidth*(hw.latency+hw.tau)>0.5)
                out.add(item("warning","tvcLag",where,String.format(Locale.US,"%s: latency plus response time (%.0f ms) is long for a %.1f rad/s bandwidth; expect overshoot or oscillation.",name,(hw.latency+hw.tau)*1000,ctl.bandwidth),null));
        }
        return out;
    }
    /** Rules on the design and staging alone, using the phase physics from Vehicle. */
    @SuppressWarnings("unchecked")
    static List<Object> design(FlightConfiguration config,Map<String,Object> vehicle){
        var out=new ArrayList<Object>();
        var id=config.getFlightConfigurationID();
        var parts=Assembly.walk(config.getRocket());
        var index=new IdentityHashMap<RocketComponent,Integer>();
        for(int i=0;i<parts.size();i++)index.put(parts.get(i),i);
        var stages=new ArrayList<>(config.getActiveStages());
        stages.sort(Comparator.comparingInt(AxialStage::getStageNumber));
        // Per stage: its motor configurations, and whether any of them can make an ejection charge.
        var motorsOf=new LinkedHashMap<AxialStage,List<MotorConfiguration>>();
        for(var s:stages)motorsOf.put(s,new ArrayList<>());
        for(var c:parts)if(c instanceof MotorMount mount&&mount.isMotorMount()&&motorsOf.containsKey(c.getStage())){
            var mc=mount.getMotorConfig(id);
            if(mc.getMotor()!=null)motorsOf.get(c.getStage()).add(mc);
        }
        boolean any=false,atLaunch=false;
        for(var s:stages){
            if(!motorsOf.get(s).isEmpty())any=true;
            if(Vehicle.lightsAtLaunch(config,s))atLaunch=true;
        }
        if(!any)out.add(item("error","noMotor",null,"No stage has a motor. Choose a motor for at least one mount.",null));
        else if(!atLaunch)out.add(item("error","noLaunchMotor",null,"No motor ignites at launch, so the rocket never leaves the pad. Set the bottom stage's motor to ignite at launch (Automatic or Launch).",null));

        for(var s:stages){
            var below=new ArrayList<AxialStage>();
            for(var t:stages)if(t!=s&&t.getUpperStage()==s)below.add(t);
            boolean belowCharge=false,belowMotor=false;
            for(var t:below)for(var mc:motorsOf.get(t)){belowMotor=true;if(!Double.isInfinite(mc.getEjectionDelay()))belowCharge=true;}
            for(var mc:motorsOf.get(s)){
                var mount=mc.getMount();var m=mc.getMotor();
                String where=((RocketComponent)mount).getName();
                if(m.getDiameter()>mount.getMotorMountDiameter()+0.0005)
                    out.add(item("error","motorTooWide",s.getName(),m.getDesignation()+" (Ø "+mm(m.getDiameter())+") does not fit "+where+" (Ø "+mm(mount.getMotorMountDiameter())+" inside).",null));
                var e=mc.getIgnitionEvent();
                boolean launch=Vehicle.isLaunch(s,config);
                if(e==IgnitionEvent.NEVER)
                    out.add(item("warning","neverIgnites",s.getName(),m.getDesignation()+" in "+where+" is set to never ignite; it is carried as dead weight.",null));
                else if((e==IgnitionEvent.EJECTION_CHARGE||e==IgnitionEvent.AUTOMATIC&&!launch)&&!belowCharge)
                    out.add(item("warning","ignitionImpossible",s.getName(),m.getDesignation()+" in "+where+" waits for the ejection charge of the stage below, but "
                        +(below.isEmpty()?"there is no stage below":belowMotor?"the motor below is plugged (no ejection charge)":"the stage below has no motor")+", so it never ignites and is carried as dead weight.",null));
                else if(e==IgnitionEvent.BURNOUT&&!launch&&!belowMotor)
                    out.add(item("warning","ignitionImpossible",s.getName(),m.getDesignation()+" in "+where+" waits for burnout of the stage below, but "+(below.isEmpty()?"there is no stage below":"the stage below has no motor")+", so it never ignites and is carried as dead weight.",null));
                if(mc.getIgnitionDelay()>3&&e!=IgnitionEvent.NEVER)
                    out.add(item("info","longIgnitionDelay",s.getName(),m.getDesignation()+" lights "+s(mc.getIgnitionDelay())+" s after its event. The longer the coast, the more the rocket tilts and slows before ignition; check the tilt in the flight results.",null));
            }
            if(s.getStageNumber()==0)continue;
            var sep=s.getSeparationConfigurations().get(id);
            var ev=sep.getSeparationEvent();
            double burn=0;
            for(var mc:motorsOf.get(s))burn=Math.max(burn,mc.getMotor().getBurnTimeEstimate()+(mc.getIgnitionEvent()==IgnitionEvent.LAUNCH||mc.getIgnitionEvent()==IgnitionEvent.AUTOMATIC?mc.getIgnitionDelay():0));
            boolean upperLights=false;
            var upper=s.getUpperStage();
            if(upper!=null&&motorsOf.containsKey(upper))for(var mc:motorsOf.get(upper))if(mc.getIgnitionEvent()!=IgnitionEvent.NEVER&&!Vehicle.lightsAtLaunch(config,upper))upperLights=true;
            int si=index.get(s);
            switch(ev){
                case NEVER -> { if(upperLights)out.add(item("warning","noSeparation",s.getName(),s.getName()+" never separates, so the stage above ignites with it still attached and carries its weight and drag.",fix("Separate when the upper stage ignites",si,"UPPER_IGNITION"))); }
                case LAUNCH, IGNITION -> { if(burn>0&&sep.getSeparationDelay()<burn)out.add(item("warning","separatesBurning",s.getName(),s.getName()+" separates "+s(sep.getSeparationDelay())+" s after "+(ev==StageSeparationConfiguration.SeparationEvent.LAUNCH?"launch":"its ignition")+", while its motor still burns (about "+s(burn)+" s).",fix("Separate at burnout",si,"BURNOUT"))); }
                case EJECTION -> {
                    boolean charge=false;for(var mc:motorsOf.get(s))if(!Double.isInfinite(mc.getEjectionDelay()))charge=true;
                    if(!charge)out.add(item("warning","separationImpossible",s.getName(),s.getName()+" separates on its ejection charge, but "+(motorsOf.get(s).isEmpty()?"it has no motor":"its motor is plugged")+", so it never separates and rides along for the whole flight.",fix("Separate when the upper stage ignites",si,"UPPER_IGNITION")));
                }
                case BURNOUT, UPPER_IGNITION -> {
                    if(ev==StageSeparationConfiguration.SeparationEvent.BURNOUT&&motorsOf.get(s).isEmpty())
                        out.add(item("warning","separationImpossible",s.getName(),s.getName()+" separates at its motor burnout, but it has no motor, so it never separates and rides along for the whole flight.",fix("Separate when the upper stage ignites",si,"UPPER_IGNITION")));
                    if(ev==StageSeparationConfiguration.SeparationEvent.UPPER_IGNITION&&!upperLights)
                        out.add(item("warning","separationImpossible",s.getName(),s.getName()+" waits for the stage above to ignite, but nothing above lights in flight, so it never separates.",fix("Separate at burnout",si,"BURNOUT")));
                }
                default -> {}
            }
            boolean recovery=false;
            for(var c:parts)if(c instanceof RecoveryDevice&&c.getStage()==s)recovery=true;
            if(!recovery)out.add(item("warning","noRecovery",s.getName(),s.getName()+" has no parachute or streamer, so it falls freely after separation. See its landing speed in the flight results.",null));
        }
        // Stage structure must have mass, and every phase should be stable.
        for(var o:(List<Object>)vehicle.get("stages")){
            var st=(Map<String,Object>)o;
            if(!((Double)st.get("structure")>1e-3))out.add(item("error","massless",(String)st.get("name"),st.get("name")+" has no mass. Add its parts, or remove the stage.",null));
        }
        for(var o:(List<Object>)vehicle.get("phases")){
            var ph=(Map<String,Object>)o;
            for(String when:List.of("start","burnout")){
                var st=(Map<String,Object>)ph.get(when);
                if(!(st.get("margin") instanceof Double margin))continue;
                String label=ph.get("name")+(when.equals("start")?" (motors loaded)":" (after its motors burn out)");
                if(margin<0)out.add(item("warning","unstable",null,label+": stability margin "+s(margin)+" cal. CP is ahead of CG, so this configuration is passively unstable"+(gimbal(config)?". Thrust vector control can only correct it while its motor burns; whether it holds is decided by the flight, not assumed.":" and will not fly straight."),null));
                else if(margin<1)out.add(item("warning","marginLow",null,label+": stability margin "+s(margin)+" cal, below the usual 1 cal minimum.",null));
                else if(margin>6)out.add(item("info","marginHigh",null,label+": stability margin "+s(margin)+" cal. Very stable rockets turn into the wind more.",null));
            }
        }
        out.addAll(tvc(config));
        return out;
    }

    /** Rules that need the flight itself: tilt and speed at in-flight ignitions, coast, and how spent stages land. */
    @SuppressWarnings("unchecked")
    static List<Object> flight(List<Map<String,Object>> branches,double tiltLimit){
        var out=new ArrayList<Object>();
        if(branches.isEmpty())return out;
        var main=branches.get(0);
        for(var o:(List<Object>)main.get("ignitions")){
            var ig=(Map<String,Object>)o;
            if(!(ig.get("tilt") instanceof Double tilt))continue;
            double limit=tiltLimit>0?tiltLimit:20;
            String what=ig.get("motor")+" at "+s((Double)ig.get("time"))+" s";
            if(Boolean.TRUE.equals(ig.get("inhibited")))out.add(item("warning","ignitionInhibited",(String)ig.get("stage"),what+" was inhibited by the tilt lockout: the rocket was "+s(tilt)+"° off vertical (limit "+s(limit)+"°).",null));
            else if(tilt>limit)out.add(item("warning","ignitionTilt",(String)ig.get("stage"),what+" ignited "+s(tilt)+"° off vertical, beyond the "+s(limit)+"° most flight rules allow for in-flight ignition. Shorten the coast or set a tilt lockout.",null));
            if(ig.get("speed") instanceof Double v&&v<25)out.add(item("warning","ignitionSlow",(String)ig.get("stage"),what+" ignited at only "+s(v)+" m/s; fins have little authority at low speed, so the stage may weathercock.",null));
            if(ig.get("coast") instanceof Double coast&&coast>2)out.add(item("info","coast",(String)ig.get("stage"),what+" followed a "+s(coast)+" s coast.",null));
        }
        for(int i=1;i<branches.size();i++){
            var b=branches.get(i);
            var land=(Map<String,Object>)b.get("landing");
            if(land==null||!(land.get("speed") instanceof Double v))continue;
            boolean recovered=Boolean.TRUE.equals(b.get("recovered"));
            if(v>10)out.add(item("warning","hardLanding",(String)b.get("name"),b.get("name")+" lands at "+s(v)+" m/s"+(recovered?".":" with no recovery deployed.")+" Above about 10 m/s parts break and people are at risk.",null));
            else if(!recovered)out.add(item("info","tumbleLanding",(String)b.get("name"),b.get("name")+" has no recovery deployed and lands at "+s(v)+" m/s, slowed by its own drag (tumble recovery).",null));
        }
        return out;
    }
}
