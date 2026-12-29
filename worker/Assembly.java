import com.google.gson.*;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.rocketcomponent.position.AxialMethod;
import info.openrocket.core.preset.ComponentPreset;
import info.openrocket.core.startup.Application;
import info.openrocket.core.masscalc.MassCalculator;
import info.openrocket.core.database.Databases;
import info.openrocket.core.aerodynamics.*;
import info.openrocket.core.util.Coordinate;
import java.util.*;
import java.util.function.*;
import static info.openrocket.core.preset.ComponentPreset.*;

final class Assembly {
    static final String EMPTY="AERION empty project v1";
    final Map<String,RocketComponent> nodes=new LinkedHashMap<>();
    final Map<RocketComponent,String> keys=new IdentityHashMap<>();
    static final Map<String,Class<? extends RocketComponent>> types=new LinkedHashMap<>();
    static {
        for(var t:List.of(AxialStage.class,ParallelStage.class,PodSet.class,NoseCone.class,
            BodyTube.class,Transition.class,TrapezoidFinSet.class,EllipticalFinSet.class,
            FreeformFinSet.class,TubeFinSet.class,LaunchLug.class,RailButton.class,
            InnerTube.class,TubeCoupler.class,CenteringRing.class,Bulkhead.class,EngineBlock.class,
            MassComponent.class,Parachute.class,Streamer.class,ShockCord.class,TvcMount.class))
            types.put(t.getSimpleName(),t);
    }

    /** One editable property: how it is labelled, limited, read and written. Values use display units (mm, g, degrees). */
    static final class Prop {
        final Class<? extends RocketComponent> on;
        final String key,label,group,unit,type;
        double min=-1e9,max=1e9,hi=100;
        String enable="",tip="";
        List<String[]> choices=List.of();
        Predicate<RocketComponent> when=c->true;
        Function<RocketComponent,double[]> range;
        ToDoubleFunction<RocketComponent> top;
        Function<RocketComponent,Object> get;
        BiConsumer<RocketComponent,JsonElement> set;
        Prop(Class<? extends RocketComponent> on,String key,String label,String group,String unit,String type){
            this.on=on;this.key=key;this.label=label;this.group=group;this.unit=unit;this.type=type;
        }
        Prop when(Predicate<RocketComponent> p){when=p;return this;}
        Prop enable(String e){enable=e;return this;}
        /** What the value does physically, shown as the field's tooltip. */
        Prop tip(String t){tip=t;return this;}
        // Where the slider ends for this part, in the property's unit (typing can still go beyond it).
        <T extends RocketComponent> Prop top(Class<T> as,ToDoubleFunction<T> f){top=c->f.applyAsDouble(as.cast(c));return this;}
        double hi(RocketComponent c){
            if(top==null)return hi;
            double t=top.applyAsDouble(c);
            return Double.isFinite(t)&&t>0?t:hi;
        }
        boolean applies(RocketComponent c){return on.isInstance(c)&&when.test(c);}
        double[] limits(RocketComponent c){return range==null?new double[]{min,max}:range.apply(c);}
        double number(RocketComponent c,JsonElement v){
            double n=v.getAsDouble(),lim[]=limits(c);
            if(!(n>=lim[0]-1e-9&&n<=lim[1]+1e-9))throw new IllegalArgumentException(label+" must be within "+fmt(lim[0])+" to "+fmt(lim[1])+(unit.isEmpty()?"":" "+unit));
            if(type.equals("int")&&n!=Math.rint(n))throw new IllegalArgumentException(label+" must be a whole number");
            return Math.max(lim[0],Math.min(lim[1],n));
        }
        static String fmt(double v){return v==Math.rint(v)?String.valueOf((long)v):String.valueOf(v);}
    }
    static final List<Prop> props=new ArrayList<>();
    static <T extends RocketComponent> Prop num(Class<T> on,String key,String label,String group,String unit,double min,double max,double hi,ToDoubleFunction<T> get,ObjDoubleConsumer<T> set){
        var p=new Prop(on,key,label,group,unit,"num");
        p.min=min;p.max=max;p.hi=hi;
        p.get=c->Engine.finite(get.applyAsDouble(on.cast(c)));
        p.set=(c,v)->set.accept(on.cast(c),p.number(c,v));
        props.add(p);return p;
    }
    static <T extends RocketComponent> Prop count(Class<T> on,String key,String label,String group,int min,int max,ToIntFunction<T> get,ObjIntConsumer<T> set){
        var p=new Prop(on,key,label,group,"","int");
        p.min=min;p.max=max;p.hi=max;
        p.get=c->get.applyAsInt(on.cast(c));
        p.set=(c,v)->set.accept(on.cast(c),(int)p.number(c,v));
        props.add(p);return p;
    }
    static <T extends RocketComponent> Prop flag(Class<T> on,String key,String label,String group,Predicate<T> get,BiConsumer<T,Boolean> set){
        var p=new Prop(on,key,label,group,"","bool");
        p.get=c->get.test(on.cast(c));
        p.set=(c,v)->set.accept(on.cast(c),v.getAsBoolean());
        props.add(p);return p;
    }
    static <T extends RocketComponent,E extends Enum<E>> Prop choice(Class<T> on,String key,String label,String group,Class<E> kind,String[][] names,Function<T,E> get,BiConsumer<T,E> set){
        var p=new Prop(on,key,label,group,"","choice");
        p.choices=Arrays.asList(names);
        p.get=c->get.apply(on.cast(c)).name();
        p.set=(c,v)->{
            String name=v.getAsString();
            if(p.choices.stream().noneMatch(x->x[0].equals(name)))throw new IllegalArgumentException("Unknown "+label.toLowerCase()+": "+name);
            set.accept(on.cast(c),Enum.valueOf(kind,name));
        };
        props.add(p);return p;
    }
    static double m(double mm){return mm/1000;}
    /** A TVC mount goes only into a motor-mount tube, one per tube. */
    static void placeTvc(RocketComponent part,RocketComponent dest){
        if(!(part instanceof TvcMount))return;
        if(!(dest instanceof InnerTube||dest instanceof BodyTube))throw new IllegalArgumentException("A TVC mount fits inside a motor-mount tube (inner tube or body tube)");
        for(var c:dest.getChildren())if(c instanceof TvcMount&&c!=part)throw new IllegalArgumentException("This motor mount already has a TVC mount");
    }
    /** Whether a gimbal can be added here: a motor-mount tube without one. */
    static boolean holdsTvc(RocketComponent c){
        if(!(c instanceof InnerTube||c instanceof BodyTube)||!((MotorMount)c).isMotorMount())return false;
        for(var x:c.getChildren())if(x instanceof TvcMount)return false;
        return true;
    }
    static <T> void tvc(TvcMount c,java.util.function.Consumer<TvcMount> change){change.accept(c);c.changed();}
    static DeploymentConfiguration deployment(RecoveryDevice c){
        var set=c.getDeploymentConfigurations();
        var rocket=c.getRocket();
        return rocket==null?set.getDefault():set.get(rocket.getSelectedConfiguration().getId());
    }
    static void deployAll(RecoveryDevice c,java.util.function.Consumer<DeploymentConfiguration> change){
        var set=c.getDeploymentConfigurations();
        change.accept(set.getDefault());
        for(var id:set.getIds())change.accept(set.get(id));
    }
    static final double R=Math.PI/180;
    static boolean plainTransition(RocketComponent c){return !(c instanceof NoseCone);}
    static {
        String G="General",S="Shoulder",F="Fin tabs",P="Placement",O="Override",K="Packed size",M="Motor mount";
        // Thrust vector control: hardware first (it is part of the rocket's mass model), then the flight computer.
        {
            String B="TVC · Basic",N="TVC · Nozzle and motor (advanced)",A="TVC · Actuator (advanced)",C="TVC · Flight controller";
            Class<TvcMount> T=TvcMount.class;
            flag(T,"tvcOn","Enabled (gimbal flies)",B,c->c.hw.enabled,(c,v)->tvc(c,x->x.hw.enabled=v))
                .tip("On: the flight computer steers the motor during its burn. Off: the nozzle is locked straight; the housing still counts as mass.");
            num(T,"tvcLength","Housing length",B,"mm",1,1000,200,c->c.getLength()*1000,(c,v)->tvc(c,x->x.setLength(m(v))))
                .tip("Axial length of the gimbal housing: its mass distribution (inertia) and drawing.");
            num(T,"tvcDiameter","Housing outer diameter",B,"mm",1,1000,150,c->c.getRadius()*2000,(c,v)->tvc(c,x->x.setRadius(m(v)/2)))
                .tip("Outer diameter of the housing: its inertia and drawing. Typing a value turns off fitting to the tube.");
            flag(T,"tvcFit","Fit housing to the mount tube",B,MassObject::isRadiusAutomatic,(c,v)->tvc(c,x->x.setRadiusAutomatic(v)))
                .tip("On: the housing diameter follows the inside of the motor-mount tube. Changes its inertia and drawing.");
            num(T,"tvcMass","Housing mass",B,"g",0,100000,300,c->c.getComponentMass()*1000,(c,v)->tvc(c,x->x.setComponentMass(v/1000)))
                .tip("Mass of the gimbal housing, servos and electronics. Added to the rocket's mass, CG and inertia.");
            var pivot=num(T,"tvcPivot","Pivot above housing aft end",B,"mm",0,1000,100,c->c.hw.pivot*1000,(c,v)->tvc(c,x->x.hw.pivot=m(v)))
                .tip("Where the nozzle rotates. Sets the moment arm from the pivot to the centre of gravity, and the animation pivot.");
            pivot.range=c->new double[]{0,c.getLength()*1000};
            pivot.top(T,c->c.getLength()*1000);
            num(T,"tvcMaxAngle","Max gimbal angle",B,"°",0.5,20,15,c->c.hw.maxAngle,(c,v)->tvc(c,x->x.hw.maxAngle=v))
                .tip("Mechanical deflection limit on each axis. Commands beyond it saturate.");
            num(T,"tvcMaxRate","Max gimbal rate",B,"°/s",5,1000,500,c->c.hw.maxRate,(c,v)->tvc(c,x->x.hw.maxRate=v))
                .tip("Fastest the actuators can turn the nozzle (servo speed).");
            num(T,"tvcMoving","Moving hardware mass",N,"g",0,10000,200,c->c.hw.movingMass*1000,(c,v)->tvc(c,x->x.hw.movingMass=v/1000))
                .tip("Gimbal ring and nozzle hardware that turns with the motor. With the motor it sets the moving inertia, which the actuator torque must accelerate and which reacts on the rocket.");
            num(T,"tvcMovingOffset","Moving hardware CG from pivot",N,"mm",0,500,100,c->c.hw.movingOffset*1000,(c,v)->tvc(c,x->x.hw.movingOffset=m(v)))
                .tip("Distance from the pivot to the moving hardware's centre of mass (moving inertia).");
            num(T,"tvcBore","Gimbal bore",N,"mm",0,1000,100,c->c.hw.bore*1000,(c,v)->tvc(c,x->x.hw.bore=m(v)))
                .tip("Largest motor diameter the gimbal accepts. 0 uses the mount tube's inner diameter. A larger motor is refused.");
            num(T,"tvcNozzleLength","Nozzle length (drawing only)",N,"mm",0,500,60,c->c.hw.nozzleLength*1000,(c,v)->tvc(c,x->x.hw.nozzleLength=m(v)))
                .tip("Drawing and plume origin only. It has no effect on the flight: OpenRocket's motor model sets the thrust.");
            num(T,"tvcNozzleExit","Nozzle exit diameter (drawing only)",N,"mm",1,500,60,c->c.hw.nozzleExit*1000,(c,v)->tvc(c,x->x.hw.nozzleExit=m(v)))
                .tip("Drawing and plume width only. It has no effect on the flight.");
            num(T,"tvcTau","Response time",A,"ms",0,500,100,c->c.hw.tau*1000,(c,v)->tvc(c,x->x.hw.tau=v/1000))
                .tip("First-order lag of the actuator: time to cover 63% of a commanded change (before rate and torque limits).");
            num(T,"tvcLatency","Latency",A,"ms",0,200,50,c->c.hw.latency*1000,(c,v)->tvc(c,x->x.hw.latency=v/1000))
                .tip("Delay between the flight computer's command and the actuator starting to move.");
            num(T,"tvcTorque","Max actuator torque",A,"N·m",0.001,100,2,c->c.hw.torque,(c,v)->tvc(c,x->x.hw.torque=v))
                .tip("Limits the nozzle's angular acceleration to torque ÷ moving inertia (motor + hardware about the pivot).");
            num(T,"tvcDeadband","Deadband",A,"°",0,5,1,c->c.hw.deadband,(c,v)->tvc(c,x->x.hw.deadband=v))
                .tip("Command changes smaller than this are ignored.");
            num(T,"tvcBacklash","Backlash",A,"°",0,5,1,c->c.hw.backlash,(c,v)->tvc(c,x->x.hw.backlash=v))
                .tip("Free play in the linkage: on reversal the actuator moves this far before the nozzle follows.");
            num(T,"tvcResolution","Angular resolution",A,"°",0,2,0.5,c->c.hw.resolution,(c,v)->tvc(c,x->x.hw.resolution=v))
                .tip("Smallest step the actuator can make; commands are rounded to it.");
            choice(T,"tvcControl","Control law",C,TvcMount.Control.class,new String[][]{{"AUTOMATIC","Automatic (gains from the rocket)"},{"MANUAL","Manual PID"}},
                c->c.ctl.control,(c,v)->tvc(c,x->x.ctl.control=v))
                .tip("Automatic: gains are set from the rocket's inertia, thrust and lever arm at every sample. Manual: a fixed PID on the attitude error.");
            choice(T,"tvcTarget","Target attitude",C,TvcMount.Target.class,new String[][]{{"VERTICAL","Hold vertical"},{"LAUNCH","Hold launch direction"},{"TILT","Hold a tilt"}},
                c->c.ctl.target,(c,v)->tvc(c,x->x.ctl.target=v))
                .tip("The attitude the controller holds: straight up, the direction the rocket left the launch guide, or a set tilt toward an azimuth.");
            num(T,"tvcTilt","Tilt from vertical",C,"°",0,60,30,c->c.ctl.tilt,(c,v)->tvc(c,x->x.ctl.tilt=v)).when(c->((TvcMount)c).ctl.target==TvcMount.Target.TILT)
                .tip("Attitude the controller holds: this far from vertical…");
            num(T,"tvcAzimuth","Tilt toward (azimuth)",C,"°",0,360,360,c->c.ctl.azimuth,(c,v)->tvc(c,x->x.ctl.azimuth=v)).when(c->((TvcMount)c).ctl.target==TvcMount.Target.TILT)
                .tip("…toward this compass direction (0° north, 90° east).");
            num(T,"tvcRate","Update rate",C,"Hz",10,1000,500,c->c.ctl.rate,(c,v)->tvc(c,x->x.ctl.rate=v))
                .tip("How often the flight computer reads the attitude and commands the gimbal. The simulation step is limited to a quarter of this period.");
            Predicate<RocketComponent> auto=c->((TvcMount)c).ctl.control==TvcMount.Control.AUTOMATIC;
            num(T,"tvcBandwidth","Bandwidth ωn",C,"rad/s",0.5,50,20,c->c.ctl.bandwidth,(c,v)->tvc(c,x->x.ctl.bandwidth=v)).when(auto)
                .tip("Automatic: how fast errors are corrected. Gains are recomputed from inertia, thrust and moment arm at every sample: δ = I/(T·L)·(ωn²·error − 2ζωn·rate).");
            num(T,"tvcDamping","Damping ζ",C,"",0.1,2,1.5,c->c.ctl.damping,(c,v)->tvc(c,x->x.ctl.damping=v)).when(auto)
                .tip("Automatic: 0.7 is a quick response with little overshoot; lower overshoots more.");
            num(T,"tvcKp","Kp",C,"°/°",0,20,5,c->c.ctl.kp,(c,v)->tvc(c,x->x.ctl.kp=v)).when(auto.negate())
                .tip("Manual PID: gimbal degrees per degree of attitude error.");
            num(T,"tvcKi","Ki",C,"°/(°·s)",0,20,5,c->c.ctl.ki,(c,v)->tvc(c,x->x.ctl.ki=v)).when(auto.negate())
                .tip("Manual PID: integral gain (stops growing while saturated).");
            num(T,"tvcKd","Kd",C,"°/(°/s)",0,10,2,c->c.ctl.kd,(c,v)->tvc(c,x->x.ctl.kd=v)).when(auto.negate())
                .tip("Manual PID: gimbal degrees per degree/second of body rate.");
        }
        // Shape first so the shape parameter limits below match it.
        choice(Transition.class,"shape","Shape",G,Transition.Shape.class,new String[][]{{"CONICAL","Conical"},{"OGIVE","Ogive"},{"ELLIPSOID","Ellipsoid"},{"POWER","Power series"},{"PARABOLIC","Parabolic series"},{"HAACK","Haack series"}},
            Transition::getShapeType,Transition::setShapeType);
        var shape=num(Transition.class,"shapeParam","Shape parameter",G,"",0,1,1,Transition::getShapeParameter,Transition::setShapeParameter)
            .when(c->((Transition)c).getShapeType().usesParameter());
        shape.range=c->new double[]{((Transition)c).getShapeParameterMin(),((Transition)c).getShapeParameterMax()};
        num(SymmetricComponent.class,"length","Length",G,"mm",0.1,100000,1000,c->c.getLength()*1000,(c,v)->c.setLength(m(v)));
        num(NoseCone.class,"base","Base diameter",G,"mm",0,100000,200,c->c.getBaseRadius()*2000,(c,v)->c.setBaseRadius(m(v)/2));
        flag(NoseCone.class,"baseAuto","Automatic base diameter",G,NoseCone::isBaseRadiusAutomatic,NoseCone::setBaseRadiusAutomatic);
        num(Transition.class,"front","Fore diameter",G,"mm",0,100000,200,c->c.getForeRadius()*2000,(c,v)->c.setForeRadius(m(v)/2)).when(Assembly::plainTransition);
        flag(Transition.class,"frontAuto","Automatic fore diameter",G,Transition::isForeRadiusAutomatic,Transition::setForeRadiusAutomatic).when(Assembly::plainTransition);
        num(Transition.class,"aft","Aft diameter",G,"mm",0,100000,200,c->c.getAftRadius()*2000,(c,v)->c.setAftRadius(m(v)/2)).when(Assembly::plainTransition);
        flag(Transition.class,"aftAuto","Automatic aft diameter",G,Transition::isAftRadiusAutomatic,Transition::setAftRadiusAutomatic).when(Assembly::plainTransition);
        num(BodyTube.class,"diameter","Outer diameter",G,"mm",0.1,10000,200,c->c.getOuterRadius()*2000,(c,v)->c.setOuterRadius(m(v)/2));
        flag(BodyTube.class,"diameterAuto","Automatic diameter",G,BodyTube::isOuterRadiusAutomatic,BodyTube::setOuterRadiusAutomatic);
        num(SymmetricComponent.class,"thickness","Wall thickness",G,"mm",0.01,10000,10,c->c.getThickness()*1000,(c,v)->c.setThickness(m(v)));
        flag(SymmetricComponent.class,"filled","Filled (solid)",G,SymmetricComponent::isFilled,SymmetricComponent::setFilled);
        flag(NoseCone.class,"flipped","Flip to tail cone",G,NoseCone::isFlipped,NoseCone::setFlipped);

        // Fins
        count(FinSet.class,"count","Fin count",G,1,8,FinSet::getFinCount,FinSet::setFinCount);
        num(TrapezoidFinSet.class,"root","Root chord",G,"mm",0.1,10000,300,c->c.getRootChord()*1000,(c,v)->c.setRootChord(m(v)));
        num(TrapezoidFinSet.class,"tip","Tip chord",G,"mm",0,10000,300,c->c.getTipChord()*1000,(c,v)->c.setTipChord(m(v)));
        num(TrapezoidFinSet.class,"height","Span",G,"mm",0.1,10000,200,c->c.getHeight()*1000,(c,v)->c.setHeight(m(v)));
        num(TrapezoidFinSet.class,"sweep","Sweep length",G,"mm",-100000,100000,300,c->c.getSweep()*1000,(c,v)->c.setSweep(m(v)));
        num(EllipticalFinSet.class,"root","Root chord",G,"mm",0.1,10000,300,c->c.getLength()*1000,(c,v)->c.setLength(m(v)));
        num(EllipticalFinSet.class,"height","Span",G,"mm",0.1,10000,200,c->c.getHeight()*1000,(c,v)->c.setHeight(m(v)));
        num(FinSet.class,"thickness","Thickness",G,"mm",0.01,10000,10,c->c.getThickness()*1000,(c,v)->c.setThickness(m(v)));
        choice(FinSet.class,"section","Cross section",G,FinSet.CrossSection.class,new String[][]{{"SQUARE","Square"},{"ROUNDED","Rounded"},{"AIRFOIL","Airfoil"}},FinSet::getCrossSection,FinSet::setCrossSection);
        num(FinSet.class,"cant","Cant angle",G,"°",-15,15,15,c->c.getCantAngle()/R,(c,v)->c.setCantAngle(v*R));
        num(FinSet.class,"rotation","Axial rotation",G,"°",-360,360,180,c->c.getBaseRotation()/R,(c,v)->c.setBaseRotation(v*R));
        num(FinSet.class,"tabHeight","Tab height",F,"mm",0,10000,50,c->c.getTabHeight()*1000,(c,v)->c.setTabHeight(m(v)));
        num(FinSet.class,"tabLength","Tab length",F,"mm",0,10000,300,c->c.getTabLength()*1000,(c,v)->c.setTabLength(m(v)));
        count(TubeFinSet.class,"count","Tube count",G,1,8,TubeFinSet::getFinCount,TubeFinSet::setFinCount);
        num(TubeFinSet.class,"length","Length",G,"mm",0.1,100000,300,c->c.getLength()*1000,(c,v)->c.setLength(m(v)));
        num(TubeFinSet.class,"diameter","Outer diameter",G,"mm",0.1,10000,100,c->c.getOuterRadius()*2000,(c,v)->c.setOuterRadius(m(v)/2));
        flag(TubeFinSet.class,"diameterAuto","Automatic diameter",G,TubeFinSet::isOuterRadiusAutomatic,TubeFinSet::setOuterRadiusAutomatic);
        num(TubeFinSet.class,"rotation","Axial rotation",G,"°",-360,360,180,c->c.getBaseRotation()/R,(c,v)->c.setBaseRotation(v*R));

        // Lugs and buttons
        num(LaunchLug.class,"length","Length",G,"mm",0.1,100000,200,c->c.getLength()*1000,(c,v)->c.setLength(m(v)));
        num(LaunchLug.class,"diameter","Outer diameter",G,"mm",0.1,10000,30,c->c.getOuterRadius()*2000,(c,v)->c.setOuterRadius(m(v)/2));
        num(LaunchLug.class,"bore","Inner diameter",G,"mm",0,10000,30,c->c.getInnerRadius()*2000,(c,v)->c.setInnerRadius(m(v)/2));
        num(RailButton.class,"diameter","Outer diameter",G,"mm",0.1,1000,30,c->c.getOuterDiameter()*1000,(c,v)->c.setOuterDiameter(m(v)));
        num(RailButton.class,"bore","Inner diameter",G,"mm",0.1,1000,30,c->c.getInnerDiameter()*1000,(c,v)->c.setInnerDiameter(m(v)));
        num(RailButton.class,"height","Total height",G,"mm",0.1,1000,30,c->c.getTotalHeight()*1000,(c,v)->c.setTotalHeight(m(v)));
        count(LaunchLug.class,"instances","Instances",G,1,20,LaunchLug::getInstanceCount,LaunchLug::setInstanceCount);
        num(LaunchLug.class,"spacing","Spacing",G,"mm",0,100000,500,c->c.getInstanceSeparation()*1000,(c,v)->c.setInstanceSeparation(m(v)));
        num(LaunchLug.class,"angle","Radial angle",G,"°",-180,180,180,c->c.getAngleOffset()/R,(c,v)->c.setAngleOffset(v*R));
        count(RailButton.class,"instances","Instances",G,1,20,RailButton::getInstanceCount,RailButton::setInstanceCount);
        num(RailButton.class,"spacing","Spacing",G,"mm",0,100000,500,c->c.getInstanceSeparation()*1000,(c,v)->c.setInstanceSeparation(m(v)));
        num(RailButton.class,"angle","Radial angle",G,"°",-180,180,180,c->c.getAngleOffset()/R,(c,v)->c.setAngleOffset(v*R));

        // Internal rings and tubes
        num(RingComponent.class,"length","Length",G,"mm",0.01,100000,300,c->c.getLength()*1000,(c,v)->c.setLength(m(v)));
        num(RingComponent.class,"diameter","Outer diameter",G,"mm",0.1,10000,200,c->c.getOuterRadius()*2000,(c,v)->c.setOuterRadius(m(v)/2));
        num(RingComponent.class,"bore","Inner diameter",G,"mm",0,10000,200,c->c.getInnerRadius()*2000,(c,v)->c.setInnerRadius(m(v)/2)).when(c->!(c instanceof Bulkhead));

        // Recovery and mass items
        num(Parachute.class,"canopy","Canopy diameter",G,"mm",1,100000,3000,c->c.getDiameter()*1000,(c,v)->c.setDiameter(m(v)));
        count(Parachute.class,"lines","Shroud lines",G,0,64,Parachute::getLineCount,Parachute::setLineCount);
        num(Parachute.class,"lineLength","Line length",G,"mm",0,100000,3000,c->c.getLineLength()*1000,(c,v)->c.setLineLength(m(v)));
        num(Streamer.class,"stripLength","Strip length",G,"mm",1,100000,3000,c->c.getStripLength()*1000,(c,v)->c.setStripLength(m(v)));
        num(Streamer.class,"stripWidth","Strip width",G,"mm",1,10000,300,c->c.getStripWidth()*1000,(c,v)->c.setStripWidth(m(v)));
        num(RecoveryDevice.class,"cd","Drag coefficient",G,"",0,10,2,RecoveryDevice::getCD,RecoveryDevice::setCD);
        flag(RecoveryDevice.class,"cdAuto","Automatic drag coefficient",G,RecoveryDevice::isCDAutomatic,RecoveryDevice::setCDAutomatic);
        // Deployment: what opens the device, then how long after that event. Written to every flight configuration.
        String D="Deployment";
        choice(RecoveryDevice.class,"deployEvent","Deploys",D,DeploymentConfiguration.DeployEvent.class,new String[][]{
                {"APOGEE","At apogee"},{"EJECTION","At the motor ejection charge"},{"ALTITUDE","At an altitude on the way down"},
                {"LAUNCH","A set time after launch"},{"LOWER_STAGE_SEPARATION","When the lower stage separates"},{"NEVER","Never"}},
            c->deployment(c).getDeployEvent(),(c,v)->deployAll(c,d->d.setDeployEvent(v)));
        num(RecoveryDevice.class,"deployDelay","Delay after the event",D,"s",0,600,10,c->deployment(c).getDeployDelay(),(c,v)->deployAll(c,d->d.setDeployDelay(v)))
            .when(c->deployment((RecoveryDevice)c).getDeployEvent()!=DeploymentConfiguration.DeployEvent.NEVER);
        num(RecoveryDevice.class,"deployAltitude","Deploy altitude",D,"m",0,100000,500,c->deployment(c).getDeployAltitude(),(c,v)->deployAll(c,d->d.setDeployAltitude(v)))
            .when(c->deployment((RecoveryDevice)c).getDeployEvent()==DeploymentConfiguration.DeployEvent.ALTITUDE);
        num(ShockCord.class,"cordLength","Cord length",G,"mm",0,1000000,5000,c->c.getCordLength()*1000,(c,v)->c.setCordLength(m(v)));
        choice(MassComponent.class,"massType","Item type",G,MassComponent.MassComponentType.class,new String[][]{{"MASSCOMPONENT","Mass component"},{"ALTIMETER","Altimeter"},{"FLIGHTCOMPUTER","Flight computer"},{"DEPLOYMENTCHARGE","Deployment charge"},{"TRACKER","Tracker"},{"PAYLOAD","Payload"},{"RECOVERYHARDWARE","Recovery hardware"},{"BATTERY","Battery"}},
            MassComponent::getMassComponentType,MassComponent::setMassComponentType).when(c->!(c instanceof TvcMount));
        num(MassComponent.class,"itemMass","Item mass",G,"g",0,1000000,500,c->c.getComponentMass()*1000,(c,v)->c.setComponentMass(v/1000)).when(c->!(c instanceof TvcMount));
        num(MassObject.class,"length","Packed length",K,"mm",0.01,100000,300,c->c.getLength()*1000,(c,v)->c.setLength(m(v))).when(c->!(c instanceof TvcMount));
        num(MassObject.class,"diameter","Packed diameter",K,"mm",0.01,10000,100,c->c.getRadius()*2000,(c,v)->c.setRadius(m(v)/2)).when(c->!(c instanceof TvcMount));
        flag(MassObject.class,"diameterAuto","Fit diameter to parent",K,MassObject::isRadiusAutomatic,MassObject::setRadiusAutomatic).when(c->!(c instanceof TvcMount));

        // Pods and boosters
        count(PodSet.class,"instances","Copies",G,1,16,PodSet::getInstanceCount,PodSet::setInstanceCount);
        num(PodSet.class,"radius","Radial offset",G,"mm",0,100000,300,c->c.getRadiusOffset()*1000,(c,v)->c.setRadiusOffset(m(v)));
        num(PodSet.class,"angle","Angle",G,"°",-180,180,180,c->c.getAngleOffset()/R,(c,v)->c.setAngleOffset(v*R));
        count(ParallelStage.class,"instances","Boosters",G,1,16,ParallelStage::getInstanceCount,ParallelStage::setInstanceCount);
        num(ParallelStage.class,"radius","Radial offset",G,"mm",0,100000,300,c->c.getRadiusOffset()*1000,(c,v)->c.setRadiusOffset(m(v)));
        num(ParallelStage.class,"angle","Angle",G,"°",-180,180,180,c->c.getAngleOffset()/R,(c,v)->c.setAngleOffset(v*R));

        // Surface
        choice(ExternalComponent.class,"finish","Surface finish",G,ExternalComponent.Finish.class,new String[][]{{"ROUGH","Rough"},{"ROUGHUNFINISHED","Rough unfinished"},{"UNFINISHED","Unfinished"},{"NORMAL","Regular paint"},{"SMOOTH","Smooth paint"},{"OPTIMUM","Optimum paint"},{"POLISHED","Polished"},{"FINISHPOLISHED","Finish polished"},{"MIRROR","Mirror"}},
            ExternalComponent::getFinish,ExternalComponent::setFinish);

        // Shoulders
        num(NoseCone.class,"shDia","Shoulder diameter",S,"mm",0,10000,200,c->c.getShoulderRadius()*2000,(c,v)->c.setShoulderRadius(m(v)/2)).top(NoseCone.class,c->c.getBaseRadius()*2000);
        num(NoseCone.class,"shLen","Shoulder length",S,"mm",0,100000,200,c->c.getShoulderLength()*1000,(c,v)->{
            c.setShoulderLength(m(v));
            if(v>0&&c.getShoulderRadius()<=0){c.setShoulderRadius(fit(c,c.isFlipped()?c.getPreviousSymmetricComponent():c.getNextSymmetricComponent(),c.getBaseRadius()));}
            if(v>0&&c.getShoulderThickness()<=0)c.setShoulderThickness(Math.min(c.getThickness(),c.getShoulderRadius()));
        }).top(NoseCone.class,c->Math.max(50,c.getBaseRadius()*2000*3));
        num(NoseCone.class,"shWall","Shoulder wall",S,"mm",0,10000,10,c->c.getShoulderThickness()*1000,(c,v)->c.setShoulderThickness(m(v))).top(NoseCone.class,c->(c.getShoulderRadius()>0?c.getShoulderRadius():c.getBaseRadius())*1000);
        flag(NoseCone.class,"shCap","Capped shoulder",S,NoseCone::isShoulderCapped,NoseCone::setShoulderCapped);
        num(Transition.class,"fsDia","Fore shoulder diameter",S,"mm",0,10000,200,c->c.getForeShoulderRadius()*2000,(c,v)->c.setForeShoulderRadius(m(v)/2)).when(Assembly::plainTransition).top(Transition.class,c->c.getForeRadius()*2000);
        num(Transition.class,"fsLen","Fore shoulder length",S,"mm",0,100000,200,c->c.getForeShoulderLength()*1000,(c,v)->{
            c.setForeShoulderLength(m(v));
            if(v>0&&c.getForeShoulderRadius()<=0)c.setForeShoulderRadius(fit(c,c.getPreviousSymmetricComponent(),c.getForeRadius()));
            if(v>0&&c.getForeShoulderThickness()<=0)c.setForeShoulderThickness(Math.min(c.getThickness(),c.getForeShoulderRadius()));
        }).when(Assembly::plainTransition).top(Transition.class,c->Math.max(50,c.getForeRadius()*2000*3));
        num(Transition.class,"fsWall","Fore shoulder wall",S,"mm",0,10000,10,c->c.getForeShoulderThickness()*1000,(c,v)->c.setForeShoulderThickness(m(v))).when(Assembly::plainTransition).top(Transition.class,c->(c.getForeShoulderRadius()>0?c.getForeShoulderRadius():c.getForeRadius())*1000);
        flag(Transition.class,"fsCap","Capped fore shoulder",S,Transition::isForeShoulderCapped,Transition::setForeShoulderCapped).when(Assembly::plainTransition);
        num(Transition.class,"asDia","Aft shoulder diameter",S,"mm",0,10000,200,c->c.getAftShoulderRadius()*2000,(c,v)->c.setAftShoulderRadius(m(v)/2)).when(Assembly::plainTransition).top(Transition.class,c->c.getAftRadius()*2000);
        num(Transition.class,"asLen","Aft shoulder length",S,"mm",0,100000,200,c->c.getAftShoulderLength()*1000,(c,v)->{
            c.setAftShoulderLength(m(v));
            if(v>0&&c.getAftShoulderRadius()<=0)c.setAftShoulderRadius(fit(c,c.getNextSymmetricComponent(),c.getAftRadius()));
            if(v>0&&c.getAftShoulderThickness()<=0)c.setAftShoulderThickness(Math.min(c.getThickness(),c.getAftShoulderRadius()));
        }).when(Assembly::plainTransition).top(Transition.class,c->Math.max(50,c.getAftRadius()*2000*3));
        num(Transition.class,"asWall","Aft shoulder wall",S,"mm",0,10000,10,c->c.getAftShoulderThickness()*1000,(c,v)->c.setAftShoulderThickness(m(v))).when(Assembly::plainTransition).top(Transition.class,c->(c.getAftShoulderRadius()>0?c.getAftShoulderRadius():c.getAftRadius())*1000);
        flag(Transition.class,"asCap","Capped aft shoulder",S,Transition::isAftShoulderCapped,Transition::setAftShoulderCapped).when(Assembly::plainTransition);

        // Motor mount
        var mount=new Prop(RocketComponent.class,"mount","Use as motor mount",M,"","bool");
        mount.when=c->c instanceof MotorMount;
        mount.get=c->((MotorMount)c).isMotorMount();
        mount.set=(c,v)->((MotorMount)c).setMotorMount(v.getAsBoolean());
        props.add(mount);
        var overhang=new Prop(RocketComponent.class,"overhang","Motor overhang",M,"mm","num");
        overhang.min=-10000;overhang.max=10000;overhang.hi=100;overhang.enable="mount";
        overhang.when=c->c instanceof MotorMount;
        overhang.get=c->((MotorMount)c).getMotorOverhang()*1000;
        overhang.set=(c,v)->((MotorMount)c).setMotorOverhang(m(overhang.number(c,v)));
        props.add(overhang);

        // Placement for parts positioned along their parent
        Predicate<RocketComponent> placed=c->c.getParent()!=null&&!(c instanceof BodyComponent)&&(!(c instanceof AxialStage)||c instanceof ParallelStage);
        choice(RocketComponent.class,"method","Measured from",P,AxialMethod.class,new String[][]{{"TOP","Top of parent"},{"MIDDLE","Middle of parent"},{"BOTTOM","Bottom of parent"},{"ABSOLUTE","Tip of rocket"}},
            RocketComponent::getAxialMethod,RocketComponent::setAxialMethod).when(placed);
        num(RocketComponent.class,"offset","Axial offset",P,"mm",-100000,100000,500,c->c.getAxialOffset()*1000,(c,v)->c.setAxialOffset(m(v))).when(placed);

        // Overrides keep a stored value distinct from whether it is active.
        Predicate<RocketComponent> part=c->!(c instanceof ComponentAssembly);
        num(RocketComponent.class,"mass","Mass",O,"g",0,1000000,500,c->(c.isMassOverridden()?c.getOverrideMass():c.getMass())*1000,
            (c,v)->{c.setOverrideMass(v/1000);c.setMassOverridden(true);}).when(part).enable("massOn");
        flag(RocketComponent.class,"massOn","Override mass",O,RocketComponent::isMassOverridden,RocketComponent::setMassOverridden).when(part);
        num(RocketComponent.class,"cg","Centre of gravity from top",O,"mm",-100000,100000,500,c->(c.isCGOverridden()?c.getOverrideCGX():c.getComponentCG().x)*1000,
            (c,v)->{c.setOverrideCGX(m(v));c.setCGOverridden(true);}).when(part).enable("cgOn");
        flag(RocketComponent.class,"cgOn","Override centre of gravity",O,RocketComponent::isCGOverridden,RocketComponent::setCGOverridden).when(part);
        Predicate<RocketComponent> drag=c->c instanceof ExternalComponent||(c instanceof AxialStage);
        num(RocketComponent.class,"cdOverride","Drag coefficient",O,"",0,10,2,RocketComponent::getOverrideCD,
            (c,v)->{c.setOverrideCD(v);c.setCDOverridden(true);}).when(drag).enable("cdOn");
        flag(RocketComponent.class,"cdOn","Override drag coefficient",O,RocketComponent::isCDOverridden,RocketComponent::setCDOverridden).when(drag);
    }

    /** Shoulder radius that slides into the neighbouring tube, or sits just inside this part's own end. */
    static double fit(SymmetricComponent c,SymmetricComponent next,double end){
        if(next instanceof BodyTube t&&t.getInnerRadius()>0)return t.getInnerRadius();
        if(next!=null&&next.getThickness()>0)return Math.max(0,next.getForeRadius()-next.getThickness());
        return Math.max(0,end-Math.max(c.getThickness(),0.0005));
    }
    static ArrayList<RocketComponent> walk(RocketComponent root){
        var parts=new ArrayList<RocketComponent>();
        root.iterator(true).forEachRemaining(parts::add);
        return parts;
    }
    void register(String id,RocketComponent node){
        if(nodes.size()>=2000||nodes.putIfAbsent(id,node)!=null)throw new IllegalArgumentException("Invalid or excessive component count");
        keys.put(node,id);
    }
    static String label(RocketComponent c){return c.getName()==null||c.getName().isBlank()?c.getClass().getSimpleName():c.getName();}
    RocketComponent node(JsonObject entry,String field){
        return Objects.requireNonNull(nodes.get(entry.get(field).getAsString()),"Missing component");
    }
    RocketComponent destination(JsonObject entry,RocketComponent moving){
        var dest=node(entry,"parent");
        for(var p=dest;p!=null;p=p.getParent())if(p==moving)throw new IllegalArgumentException("A part cannot be placed inside itself");
        if(!dest.isCompatible(moving.getClass()))throw new IllegalArgumentException(label(dest)+" cannot hold "+label(moving));
        return dest;
    }
    Assembly(Rocket root,JsonObject edits) throws Exception {
        for(var c:walk(root))register(""+nodes.size(),c);
        if(edits.has("_tree")){
            int i=0;
            for(var event:edits.getAsJsonArray("_tree")){
                if(i>=2000)throw new IllegalArgumentException("Assembly history limit reached");
                var entry=event.getAsJsonObject();
                var c=node(entry,"target");
                String action=entry.get("action").getAsString();
                var parent=c.getParent();
                int pos=parent==null?-1:parent.getChildPosition(c);
                if(!action.equals("add")&&!action.equals("stage")&&parent==null)throw new IllegalArgumentException("Select a child component");
                switch(action){
                    case "add" -> {
                        var type=types.get(entry.get("kind").getAsString());
                        if(type==null||!c.isCompatible(type))throw new IllegalArgumentException("Incompatible parent component");
                        var part=type.getConstructor().newInstance();
                        if(part instanceof FreeformFinSet f)f.setPoints(new Coordinate[]{new Coordinate(0,0),new Coordinate(.02,.03),new Coordinate(.05,.02),new Coordinate(.05,0)});
                        if(part instanceof InnerTube tube)tube.setMotorMount(true);
                        if(part instanceof BodyTube tube && !(c instanceof PodSet))tube.setMotorMount(true);
                        placeTvc(part,c);
                        if(part instanceof NoseCone)c.addChild(part,0);else c.addChild(part);
                        register("n"+i+".0",part);
                    }
                    case "stage" -> {
                        if(c!=root)throw new IllegalArgumentException("Stages are added to the rocket");
                        var spec=entry.getAsJsonObject("spec");
                        var stage=StageBuilder.build(root,spec);
                        int at=Math.max(1,Math.min(spec.has("index")?spec.get("index").getAsInt():root.getChildCount(),root.getChildCount()));
                        root.addChild(stage,at);
                        int j=0;
                        for(var part:walk(stage))register("n"+i+"."+j++,part);
                    }
                    case "copy" -> {
                        var copy=c.copy();
                        placeTvc(copy,parent);
                        parent.addChild(copy,pos+1);
                        int j=0;
                        for(var part:walk(copy))register("n"+i+"."+j++,part);
                    }
                    case "paste" -> {
                        var dest=destination(entry,c);
                        int index=Math.max(0,Math.min(entry.get("index").getAsInt(),dest.getChildCount()));
                        var copy=c.copy();
                        placeTvc(copy,dest);
                        dest.addChild(copy,index);
                        int j=0;
                        for(var part:walk(copy))register("n"+i+"."+j++,part);
                    }
                    case "move" -> {
                        var dest=destination(entry,c);
                        int index=entry.get("index").getAsInt();
                        if(dest==parent&&index>pos)index--;
                        if(dest!=parent)placeTvc(c,dest);
                        if(parent==root&&dest!=root&&root.getChildCount()==1)throw new IllegalArgumentException("Keep one sustainer stage");
                        parent.removeChild(c);
                        dest.addChild(c,Math.max(0,Math.min(index,dest.getChildCount())));
                    }
                    case "up","down" -> {
                        int dest=pos+(action.equals("up")?-1:1);
                        if(dest<0||dest>=parent.getChildCount())throw new IllegalArgumentException("Invalid position");
                        parent.moveChild(c,dest);
                    }
                    case "delete" -> {
                        if(parent==root&&root.getChildCount()==1)throw new IllegalArgumentException("Keep one sustainer stage");
                        for(var part:walk(c))nodes.remove(keys.get(part));
                        parent.removeChild(c);
                    }
                    default -> throw new IllegalArgumentException("Unknown assembly action");
                }
                i++;
            }
        }
        for(var c:walk(root)){
            var key=keys.get(c);
            if(edits.has(key)){
                var p=edits.getAsJsonObject(key);
                if(p.has("preset")){
                    var preset=Application.getComponentPresetDao().listForType(c.getPresetType()).stream()
                        .filter(v->v.getDigest().equals(p.get("preset").getAsString())).findFirst()
                        .orElseThrow(()->new IllegalArgumentException("Component preset unavailable"));
                    c.loadPreset(preset);
                }
                apply(c,p);
            }
        }
        // Shoulders are clamped to their part's end radius. With an automatic diameter that radius comes from the next
        // part, which may not have its own edits yet on the first pass (OpenRocket then reports -1 m). So they are set
        // again once every part is settled, and a shoulder still left negative is refitted to the next tube.
        for(var c:walk(root)){
            var key=keys.get(c);
            if(!edits.has(key))continue;
            var p=edits.getAsJsonObject(key);
            for(var prop:props)if(SHOULDER.contains(prop.key)&&p.has(prop.key)&&prop.applies(c))prop.set.accept(c,p.get(prop.key));
        }
        for(var c:walk(root))if(c instanceof Transition t){
            if(t.getAftShoulderLength()>0&&!(t.getAftShoulderRadius()>0))
                t.setAftShoulderRadius(fit(t,t.getNextSymmetricComponent(),Math.max(0,t.getAftRadius())));
            if(t.getForeShoulderLength()>0&&!(t.getForeShoulderRadius()>0))
                t.setForeShoulderRadius(fit(t,t.getPreviousSymmetricComponent(),Math.max(0,t.getForeRadius())));
            if(t.getAftShoulderRadius()<0)t.setAftShoulderRadius(0);
            if(t.getForeShoulderRadius()<0)t.setForeShoulderRadius(0);
            if(t.getAftShoulderThickness()<0||t.getAftShoulderThickness()>t.getAftShoulderRadius())
                t.setAftShoulderThickness(Math.max(0,Math.min(t.getThickness(),t.getAftShoulderRadius())));
            if(t.getForeShoulderThickness()<0||t.getForeShoulderThickness()>t.getForeShoulderRadius())
                t.setForeShoulderThickness(Math.max(0,Math.min(t.getThickness(),t.getForeShoulderRadius())));
        }
    }
    static final Set<String> SHOULDER=Set.of("shDia","shLen","shWall","fsDia","fsLen","fsWall","asDia","asLen","asWall");
    static void apply(RocketComponent c,JsonObject p){
        if(p.has("name"))c.setName(p.get("name").getAsString());
        if(p.has("comment"))c.setComment(p.get("comment").getAsString());
        if(p.has("material")){
            String name=p.get("material").getAsString();
            var mat=Databases.BULK_MATERIAL.stream().filter(x->x.getName().equals(name)).findFirst()
                .orElseThrow(()->new IllegalArgumentException("Missing material: "+name));
            if(c instanceof ExternalComponent part)part.setMaterial(mat);
            else if(c instanceof StructuralComponent part)part.setMaterial(mat);
            else throw new IllegalArgumentException("This part has no bulk material");
        }
        for(var prop:props)if(p.has(prop.key)&&prop.applies(c))prop.set.accept(c,p.get(prop.key));
        if(c instanceof FreeformFinSet f&&p.has("points")){
            var values=p.get("points").getAsJsonArray();
            if(values.size()<3||values.size()>256)throw new IllegalArgumentException("Enter 3 to 256 outline points");
            var points=new Coordinate[values.size()];
            for(int j=0;j<points.length;j++){
                var pair=values.get(j).getAsJsonArray();
                double x=pair.get(0).getAsDouble(),y=pair.get(1).getAsDouble();
                if(!Double.isFinite(x+y)||Math.abs(x)>10000||Math.abs(y)>10000)throw new IllegalArgumentException("Invalid fin point");
                points[j]=new Coordinate(x/1000,y/1000);
            }
            if(points[0].x!=0||points[0].y!=0||points[points.length-1].y!=0)throw new IllegalArgumentException("Start at 0,0 and end on the root line");
            f.setPoints(points);
            var result=f.getFinPoints();
            if(result.length!=points.length)throw new IllegalArgumentException("Engine rejected the outline");
            for(int i=0;i<result.length;i++)if(Math.abs(result[i].x-points[i].x)>1e-6||Math.abs(result[i].y-points[i].y)>1e-6)
                throw new IllegalArgumentException("Outline could not be applied. Check for crossings and invalid points.");
        }
    }
    static Object presets(String type){
        var rows=new ArrayList<Object>();
        for(var p:Application.getComponentPresetDao().listForType(ComponentPreset.Type.valueOf(type))){
            rows.add(Engine.map("maker",p.getManufacturer().toString(),"code",p.getPartNo(),
                "label",p.has(DESCRIPTION)?p.get(DESCRIPTION):"","id",p.getDigest(),
                "legacy",Boolean.TRUE.equals(p.getLegacy()),
                "od",p.has(OUTER_DIAMETER)?1000*p.get(OUTER_DIAMETER):p.has(AFT_OUTER_DIAMETER)?1000*p.get(AFT_OUTER_DIAMETER):null,
                "inner",p.has(INNER_DIAMETER)?1000*p.get(INNER_DIAMETER):null,
                "len",p.has(LENGTH)?1000*p.get(LENGTH):null));
        }
        return rows;
    }
    static List<String> materials(){
        var names=new ArrayList<String>();
        for(var mat:Databases.BULK_MATERIAL)names.add(mat.getName());
        return names;
    }
    void describe(RocketComponent c,Map<String,Object> row,Map<String,Object> fields){
        var parent=c.getParent();
        row.put("key",keys.get(c));
        row.put("parent",parent==null?"":keys.get(parent));
        row.put("position",parent==null?-1:parent.getChildPosition(c));
        row.put("children",c.getChildCount());
        row.put("mountable",c instanceof MotorMount);
        row.put("comment",c.getComment());
        if(c instanceof StructuralComponent b)row.put("material",b.getMaterial().getName());
        if(c.getPresetType()!=null)row.put("presetType",c.getPresetType().name());
        var allowed=new ArrayList<String>();
        if(c.allowsChildren())types.forEach((name,cls)->{if(c.isCompatible(cls)&&(cls!=TvcMount.class||holdsTvc(c)))allowed.add(name);});
        row.put("allowed",allowed);
        var spec=new ArrayList<Object>();
        for(var p:props){
            if(!p.applies(c))continue;
            Object value;
            try{value=p.get.apply(c);}catch(RuntimeException e){continue;}
            var lim=p.limits(c);
            var entry=Engine.map("key",p.key,"label",p.label,"group",p.group,"unit",p.unit,"type",p.type,"value",value,"enable",p.enable);
            if(p.type.equals("num")||p.type.equals("int")){
                entry.put("min",Engine.finite(lim[0]));entry.put("max",Engine.finite(lim[1]));entry.put("hi",Engine.finite(p.hi(c)));
                fields.put(p.key,value);
            }
            if(p.type.equals("choice"))entry.put("choices",p.choices);
            if(!p.tip.isEmpty())entry.put("tip",p.tip);
            spec.add(entry);
        }
        row.put("spec",spec);
    }
    /** What the 2D and 3D views and the tree show of a part: masses, shoulders, motor and gimbal geometry. */
    void drawing(RocketComponent c,Map<String,Object> row){
        // Own mass (with any override) and the mass of this part plus everything inside it, in grams.
        try{
            row.put("partMass",Engine.finite(c.getMass()*1000));
            row.put("sectionMass",Engine.finite(c.getSectionMass()*1000));
        }catch(RuntimeException ignored){}
        var shoulders=new ArrayList<double[]>();
        if(c instanceof NoseCone n){
            if(n.getShoulderLength()>0&&n.getShoulderRadius()>0)
                shoulders.add(n.isFlipped()?new double[]{-n.getShoulderLength(),0,n.getShoulderRadius()}:new double[]{n.getLength(),n.getLength()+n.getShoulderLength(),n.getShoulderRadius()});
        }else if(c instanceof Transition t){
            if(t.getForeShoulderLength()>0&&t.getForeShoulderRadius()>0)shoulders.add(new double[]{-t.getForeShoulderLength(),0,t.getForeShoulderRadius()});
            if(t.getAftShoulderLength()>0&&t.getAftShoulderRadius()>0)shoulders.add(new double[]{t.getLength(),t.getLength()+t.getAftShoulderLength(),t.getAftShoulderRadius()});
        }
        if(!shoulders.isEmpty())row.put("shoulders",shoulders);
        if(c instanceof MotorMount mm&&mm.isMotorMount()){
            row.put("mountDiameter",Engine.finite(mm.getMotorMountDiameter()*1000));
            row.put("mountLength",c.getLength()*1000);
            row.put("overhang",mm.getMotorOverhang()*1000);
            try{
                var id=c.getRocket().getSelectedConfiguration().getId();
                var config=mm.getMotorConfig(id);
                var motor=config==null?null:config.getMotor();
                if(motor!=null){
                    var info=Engine.motorInfo("",motor,"");
                    info.remove("curve");
                    info.put("delay",Engine.finite(config.getEjectionDelay()));
                    row.put("motor",info);
                }
            }catch(RuntimeException ignored){}
        }
        if(c instanceof LaunchLug || c instanceof TubeFinSet || c instanceof MassObject){
            double radius=c instanceof LaunchLug r?r.getOuterRadius():c instanceof TubeFinSet f?f.getOuterRadius():((MassObject)c).getRadius();
            row.put("profile",new double[][]{{0,radius},{c.getLength(),radius}});
            if(c instanceof MassObject)row.put("inside",true);
        }
        // Gimbal geometry for the 2D/3D views (metres from the housing's front; angles in degrees).
        if(c instanceof TvcMount t){
            var hw=t.hw;
            row.put("tvc",Engine.map("pivot",t.getLength()-hw.pivot,"maxAngle",hw.maxAngle,"enabled",hw.enabled,
                "nozzleLength",hw.nozzleLength,"nozzleExit",hw.nozzleExit/2,"mount",t.mount()==null?null:keys.get((RocketComponent)t.mount())));
        }
        if(c instanceof MotorMount)for(var child:c.getChildren())if(child instanceof TvcMount t){row.put("gimbal",keys.get(t));break;}
    }
    static Object summary(Rocket rocket,List<String> report){
        var result=Engine.map();
        var config=rocket.getSelectedConfiguration();
        try{
            var body=MassCalculator.calculateStructure(config);
            result.put("mass",Engine.finite(body.getMass()*1000));
            if(body.getMass()>0)result.put("cg",Engine.finite(body.getCM().x*1000));
            var conditions=new FlightConditions(config);
            conditions.setMach(0.3);
            var cp=new BarrowmanCalculator().getCP(config,conditions,new info.openrocket.core.logging.WarningSet());
            if(cp!=null && cp.weight>0)result.put("cp",Engine.finite(cp.x*1000));
            double ref=conditions.getRefLength();
            result.put("diameter",Engine.finite(ref*1000));
            var launch=MassCalculator.calculateLaunch(config);
            if(launch.getMass()>body.getMass()+1e-9){
                result.put("launchMass",Engine.finite(launch.getMass()*1000));
                result.put("launchCg",Engine.finite(launch.getCM().x*1000));
            }
            if(cp!=null&&cp.weight>0&&ref>0){
                double cg=(launch.getMass()>0?launch.getCM().x:body.getCM().x);
                result.put("stability",Engine.finite((cp.x-cg)/ref));
                if(body.getMass()>0)result.put("dryStability",Engine.finite((cp.x-body.getCM().x)/ref));
            }
        }catch(RuntimeException e){report.add("Partial design summary: "+e.getMessage());}
        return result;
    }
}
