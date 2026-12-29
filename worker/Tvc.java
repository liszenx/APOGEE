import info.openrocket.core.aerodynamics.AerodynamicForces;
import info.openrocket.core.aerodynamics.FlightConditions;
import info.openrocket.core.masscalc.MassCalculator;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.simulation.*;
import info.openrocket.core.simulation.listeners.AbstractSimulationListener;
import info.openrocket.core.unit.UnitGroup;
import info.openrocket.core.util.Coordinate;
import java.util.*;

/**
 * Thrust vector control in OpenRocket's 6-DOF flight.
 *
 * Physics (per RK4 evaluation, after the launch guide while the gimballed motor thrusts):
 * the gimballed motor's thrust T acts along the nozzle axis d through the pivot. OpenRocket already applies T along the
 * body axis, so this adds the difference T·(d−ẑ)/m to the linear acceleration and the moment (pivot−CG)×T·d, plus the
 * actuator reaction torque −J·δ̈, divided by OpenRocket's own longitudinal inertia. Mass, CG and inertia come from
 * OpenRocket's mass model (structure + motors) once per step.
 *
 * Flight computer: samples at its update rate (zero-order hold) with ideal attitude and rate sensing, and commands each
 * gimbal axis through latency, angular resolution, deadband, first-order lag, rate limit, torque (angular acceleration)
 * limit, angle limit and backlash. The gimbal is held at 0° on the launch guide. Values are applied at step granularity;
 * the engine clamps the step to a quarter of the controller period.
 *
 * Several gimbals: every enabled gimbal has its own controller, actuator and summary. Each steers only while its own motor
 * burns and its stage is still attached. While automatic gimbals burn together they share one demand in proportion
 * to their authority (thrust × lever), and when one reaches its limit the others take the rest. A manual PID always acts on its own.
 *
 * Body frame: z along the rocket toward the nose (OpenRocket's convention), x and y lateral. Gimbal "pitch" tilts the
 * thrust toward body +x, "yaw" toward body +y.
 */
final class Tvc extends AbstractSimulationListener {
    static final FlightDataType PITCH=FlightDataType.getType("TVC gimbal pitch","δp",UnitGroup.UNITS_ANGLE);
    static final FlightDataType YAW=FlightDataType.getType("TVC gimbal yaw","δy",UnitGroup.UNITS_ANGLE);
    static final FlightDataType MOMENT=FlightDataType.getType("TVC moment","Mtvc",UnitGroup.UNITS_NONE);
    static final FlightDataType ERROR=FlightDataType.getType("TVC attitude error","εatt",UnitGroup.UNITS_ANGLE);
    static final FlightDataType DIR_E=FlightDataType.getType("Thrust direction east","dE",UnitGroup.UNITS_NONE);
    static final FlightDataType DIR_N=FlightDataType.getType("Thrust direction north","dN",UnitGroup.UNITS_NONE);
    static final FlightDataType DIR_U=FlightDataType.getType("Thrust direction up","dU",UnitGroup.UNITS_NONE);
    static final FlightDataType[] COLUMNS={PITCH,YAW,MOMENT,ERROR,DIR_E,DIR_N,DIR_U};
    /** With several gimbals each one's thrust direction is recorded too: PREFIX + part ID + " e", " n" or " u". */
    static final String PREFIX="AERION gimbal ";
    static final String[] AXES={" e"," n"," u"};
    static FlightDataType type(Gimbal g,int axis){return g.types[axis];}
    static final double LOSS=Math.toRadians(20),R=Math.PI/180;

    /** Test hook: a constant gimbal command (degrees, pitch and yaw) instead of the control law; the actuator chain still applies. */
    final double[] fixed;
    final Map<FlightDataBranch,State> states=new IdentityHashMap<>();
    Tvc(double[] fixed){this.fixed=fixed;}
    /** Integration step while the gimbal can act (fine) and after its motors burn out (the run's own step). */
    double fine=Double.NaN,coarse=Double.NaN;

    /** One gimbal axis: command path and actuator. Angles in degrees. */
    static final class Axis {
        double held,pos,rate,out,lastRaw;
        final ArrayDeque<double[]> queue=new ArrayDeque<>();
        /** The newest queued command that the latency has released by time t (0 before any). */
        double target(double t,double latency){
            double due=t-latency+1e-12;
            while(queue.size()>1){var it=queue.iterator();it.next();if(it.next()[0]<=due)queue.removeFirst();else break;}
            var first=queue.peekFirst();
            return first!=null&&first[0]<=due?first[1]:0;
        }
        void command(double t,double raw,TvcMount.Hardware h){
            lastRaw=raw;
            double c=Math.max(-h.maxAngle,Math.min(h.maxAngle,raw));
            if(h.resolution>0)c=Math.round(c/h.resolution)*h.resolution;
            c=Math.max(-h.maxAngle,Math.min(h.maxAngle,c));
            if(Math.abs(c-held)>=h.deadband)held=c;
            queue.addLast(new double[]{t,held});
        }
        /** Advances the actuator by h seconds towards the target; returns nothing, updates pos, rate and the backlash output. */
        void advance(double target,double h,TvcMount.Hardware hw,double accelLimit){
            double want=hw.tau>1e-6?(target-pos)/hw.tau:(target-pos)/h;
            want=Math.max(-hw.maxRate,Math.min(hw.maxRate,want));
            double dv=want-rate,lim=accelLimit*h;
            if(Double.isFinite(lim))dv=Math.max(-lim,Math.min(lim,dv));
            rate+=dv;
            pos+=rate*h;
            if(pos>hw.maxAngle){pos=hw.maxAngle;rate=Math.min(rate,0);}
            if(pos<-hw.maxAngle){pos=-hw.maxAngle;rate=Math.max(rate,0);}
            double gap=hw.backlash/2;
            if(pos-out>gap)out=pos-gap;else if(pos-out<-gap)out=pos+gap;
        }
    }

    /** Per flight branch (each stage after separation flies its own branch): the vehicle, and every gimbal on it. */
    static final class State {
        final List<Gimbal> gimbals=new ArrayList<>();
        Gimbal acting;               // the gimbal the flight's gimbal columns show: the one burning, else the last that did
        boolean searched;int stages=-1;
        double last=Double.NaN,mass,cg,inertia;
        Coordinate launchAxis;
        double aeroScale=Double.NaN,aeroMoment=Double.NaN,refLength=Double.NaN,windTheta,aeroX,aeroY;
    }
    static final class Gimbal {
        TvcMount tvc;MotorMount mount;final FlightDataType[] types=new FlightDataType[3];
        final Axis p=new Axis(),y=new Axis();
        double nextSample=Double.NaN,ip,iy;                          // integrals for the manual PID, deg·s
        boolean burning,spent,attached=true,active;
        double pivot,thrust,lever,moving;                            // SI
        double outP,outY,ratePrevP,ratePrevY;                        // deg, deg/s
        Coordinate target;
        double[] stash;
        // Summary
        double start=Double.NaN,end=Double.NaN,activeTime,saturated,maxAngle,maxRate,maxError,sumError2,errorAtBurnout=Double.NaN;
        double minMargin=Double.POSITIVE_INFINITY,minMarginTime=Double.NaN,lossTime=Double.NaN,afterBurnout,peak,shortfall,shortfallTime=Double.NaN,sfLever,sfThrust,sfMoment,sfError;
        boolean saturatedLow;int samples;
        Map<String,Object> initial;
        double lastError,heldAoa;int held;
    }

    State state(SimulationStatus s){
        var st=states.computeIfAbsent(s.getFlightDataBranch(),k->new State());
        if(!st.searched){
            st.searched=true;
            for(var c:s.getConfiguration().getActiveComponents())
                if(c instanceof TvcMount t&&t.hw.enabled&&t.mount()!=null){
                    var g=new Gimbal();g.tvc=t;g.mount=t.mount();st.gimbals.add(g);
                    for(int i=0;i<3;i++)g.types[i]=FlightDataType.getType(PREFIX+t.getID()+AXES[i],"d"+AXES[i].trim()+t.getID().toString().substring(0,4),UnitGroup.UNITS_NONE);
                    double front=t.toAbsolute(Coordinate.NUL)[0].x;
                    g.pivot=front+t.getLength()-t.hw.pivot;
                    // A dropped stage starts its own branch with its motor already burnt out: nothing left to steer there.
                    g.spent=s.getSimulationTime()>0&&!canBurn(s,g);
                    if(t.ctl.target==TvcMount.Target.TILT){
                        double tl=t.ctl.tilt*R,az=t.ctl.azimuth*R;
                        g.target=new Coordinate(Math.sin(tl)*Math.sin(az),Math.sin(tl)*Math.cos(az),Math.cos(tl));
                    }else if(t.ctl.target==TvcMount.Target.VERTICAL)g.target=new Coordinate(0,0,1);
                }
            if(!st.gimbals.isEmpty())st.acting=st.gimbals.get(0);
        }
        return st;
    }
    static boolean of(MotorClusterState m,Gimbal g){return m.getMount() instanceof RocketComponent rc&&rc.getID().equals(((RocketComponent)g.mount).getID());}
    static boolean canBurn(SimulationStatus s,Gimbal g){
        for(var m:s.getActiveMotors())if(of(m,g)&&!m.isSpent()&&!m.isDelaying())return true;
        return false;
    }
    /** The gimballed motors' combined thrust at time t (OpenRocket's own thrust model). */
    static double thrust(SimulationStatus s,Gimbal st,double t){
        double sum=0;
        if(!st.attached)return 0;
        for(var m:s.getActiveMotors()){
            var mm=m.getMount();
            if(mm==st.mount||(mm instanceof RocketComponent rc&&rc.getID().equals(((RocketComponent)st.mount).getID())))sum+=m.getThrust(t);
        }
        return sum;
    }
    /** Moving inertia about the pivot: the gimballed motor(s) as uniform cylinders plus the gimbal hardware. */
    static double moving(SimulationStatus s,Gimbal st,double t){
        double j=st.tvc.hw.movingMass*st.tvc.hw.movingOffset*st.tvc.hw.movingOffset;
        var mc=(RocketComponent)st.mount;
        double aft=mc.toAbsolute(Coordinate.NUL)[0].x+mc.getLength()+st.mount.getMotorOverhang();
        for(var m:s.getActiveMotors()){
            if(!(m.getMount() instanceof RocketComponent rc)||!rc.getID().equals(mc.getID()))continue;
            var motor=m.getMotor();
            double mt=Math.max(0,m.getMotorTime(t)),mass=motor.getTotalMass(mt),len=motor.getLength(),r=motor.getDiameter()/2;
            double cg=aft-len+motor.getCMx(mt),d=cg-st.pivot;
            j+=mass*((3*r*r+len*len)/12+d*d);
        }
        return j;
    }

    @Override public boolean preStep(SimulationStatus s){
        var st=state(s);
        if(st.gimbals.isEmpty()){
            // A dropped stage without a gimbal falls at the run's own step, not at the controller's.
            if(coarse==coarse&&s.getSimulationConditions().getTimeStep()!=coarse)s.getSimulationConditions().setTimeStep(coarse);
            return true;
        }
        double t=s.getSimulationTime();
        var q=s.getRocketOrientationQuaternion();
        if(st.launchAxis==null){st.launchAxis=q.rotateZ();for(var g:st.gimbals)if(g.target==null)g.target=st.launchAxis;}
        // A gimbal leaves with its stage.
        int stages=s.getConfiguration().getActiveStageCount();
        if(stages!=st.stages){
            st.stages=stages;
            var ids=new HashSet<UUID>();
            for(var c:s.getConfiguration().getActiveComponents())ids.add(c.getID());
            for(var g:st.gimbals)g.attached=ids.contains(g.tvc.getID());
        }
        // Mass model once per step.
        var body=MassCalculator.calculateStructure(s.getConfiguration()).add(MassCalculator.calculateMotor(s));
        st.mass=body.getMass();st.cg=body.getCenterOfMass().x;st.inertia=body.getLongitudinalInertia();
        boolean done=true;
        for(var g:st.gimbals){
            g.lever=g.pivot-st.cg;
            g.thrust=thrust(s,g,t);
            if(g.thrust>0)g.burning=true;else if(g.burning)g.spent=true;
            done&=g.spent||!g.attached;
        }
        // Fine steps only while a gimbal can still act: from launch until the last gimballed motor burns out. Then the run's
        // own step resumes, so the coast is integrated and recorded exactly as without TVC (and replays stay light).
        if(fine==fine&&coarse==coarse){
            double want=done?coarse:fine;
            if(s.getSimulationConditions().getTimeStep()!=want)s.getSimulationConditions().setTimeStep(want);
        }
        for(var g:st.gimbals)actuate(s,st,g,t,q);
        st.last=t;
        // Attitude error (ideal sensing), after the actuators' reactions.
        var axis=q.rotateZ();
        var wb=q.invRotate(s.getRocketRotationVelocity());
        double authority=0;            // most moment of all gimbals together (N·m)
        var sharing=new ArrayList<Gimbal>(2);   // automatic gimbals burning now
        boolean any=false;double latest=Double.NaN;
        for(var g:st.gimbals){
            g.active=s.isLaunchRodCleared()&&g.thrust>0&&g.lever>0;
            if(!g.active)continue;
            any=true;
            if(g.tvc.ctl.control==TvcMount.Control.AUTOMATIC)sharing.add(g);
            authority+=g.thrust*Math.sin(g.tvc.hw.maxAngle*R)*g.lever;
        }
        for(var g:st.gimbals){
            control(s,st,g,t,q,axis,wb,sharing,authority);
            if(g.end==g.end&&!(latest>g.end))latest=g.end;
        }
        // Drift without control counts for the gimbal that stopped last, and only while no other one steers.
        for(var g:st.gimbals)
            if(g.end==g.end&&g.end==latest&&(st.gimbals.size()==1||!any)&&s.getRocketVelocity().z>0)g.afterBurnout=Math.max(g.afterBurnout,g.lastError);
        Gimbal pick=null;
        for(var g:st.gimbals)if(g.thrust>0&&(pick==null||g.thrust*Math.abs(g.lever)>pick.thrust*Math.abs(pick.lever)))pick=g;
        if(pick!=null)st.acting=pick;
        return true;
    }
    /** Moves one gimbal's actuator from the previous step to now and gives the rocket the reaction. */
    private static void actuate(SimulationStatus s,State st,Gimbal g,double t,info.openrocket.core.util.Quaternion q){
        var hw=g.tvc.hw;
        g.moving=moving(s,g,t);
        double accel=hw.torque>0&&g.moving>0?hw.torque/g.moving/R:Double.POSITIVE_INFINITY;   // deg/s²
        // In sub-steps of at most 0.5 ms.
        if(g.attached&&Double.isFinite(st.last)&&t>st.last){
            double dt=t-st.last;int n=Math.max(1,(int)Math.ceil(dt/5e-4));double h=dt/n;
            double p0=g.p.out,y0=g.y.out,pl=p0,yl=y0;
            for(int k=1;k<=n;k++){
                double tk=st.last+k*h;
                pl=g.p.out;yl=g.y.out;
                g.p.advance(g.p.target(tk,hw.latency),h,hw,accel);
                g.y.advance(g.y.target(tk,hw.latency),h,hw,accel);
            }
            double rp=(g.p.out-p0)/dt,ry=(g.y.out-y0)/dt;
            // Actuator reaction: angular momentum is shared between the rocket and the moving motor and nozzle
            // (I·ω + J·δ̇ is unchanged by the actuator), so each change of nozzle rate turns the rocket the other way.
            // Applied as an angular-velocity impulse, which conserves momentum exactly whatever the step size.
            double ep=(g.p.out-pl)/h,ey=(g.y.out-yl)/h;
            if(st.inertia>0&&g.moving>0){
                double k=g.moving/st.inertia*R,dp=ep-g.ratePrevP,dy=ey-g.ratePrevY;
                // The nozzle turns about +y for pitch and about −x for yaw; the rocket takes the opposite change.
                var kick=new Coordinate(k*dy,-k*dp,0);
                if(kick.length()>0)s.setRocketRotationVelocity(s.getRocketRotationVelocity().add(q.rotate(kick)));
            }
            g.ratePrevP=ep;g.ratePrevY=ey;
            if(g.start==g.start&&Double.isNaN(g.end))g.maxRate=Math.max(g.maxRate,Math.hypot(rp,ry));
        }
    }
    /** One gimbal's flight computer for this step, its record and its summary. */
    private void control(SimulationStatus s,State st,Gimbal g,double t,info.openrocket.core.util.Quaternion q,Coordinate axis,Coordinate wb,List<Gimbal> sharing,double authority){
        var hw=g.tvc.hw;var ctl=g.tvc.ctl;
        var cross=axis.cross(g.target);
        double err=Math.atan2(cross.length(),axis.dot(g.target));
        var eb=cross.length()>1e-12?q.invRotate(cross.normalize()).multiply(err):Coordinate.NUL;
        if(g.active){
            if(Double.isNaN(g.start)){g.start=t;g.nextSample=t;
                g.initial=Engine.map("time",t,"thrust",g.thrust,"lever",g.lever,"inertia",st.inertia,"mass",st.mass,"cg",st.cg,"pivot",g.pivot,"moving",g.moving);}
            if(Double.isNaN(g.end)){
                while(t+1e-12>=g.nextSample){
                    double up,uy;   // wanted moment direction, as gimbal degrees
                    if(fixed!=null){up=fixed[0];uy=fixed[1];}      // test: a constant command through the whole actuator chain
                    else if(ctl.control==TvcMount.Control.AUTOMATIC){
                        // Gains scheduled from the current inertia, thrust and moment arm, plus feed-forward of the aerodynamic
                        // moment (an idealised disturbance observer: the moment of the previous integration step).
                        double wn=ctl.bandwidth,z=ctl.damping,k=1/(g.thrust*g.lever);
                        double ax=Double.isFinite(st.aeroX)?st.aeroX:0,ay=Double.isFinite(st.aeroY)?st.aeroY:0;
                        double mx=k*(st.inertia*(wn*wn*eb.x-2*z*wn*wb.x)-ax),my=k*(st.inertia*(wn*wn*eb.y-2*z*wn*wb.y)-ay);
                        if(sharing.size()>1){mx=share(mx/k,sharing,g);my=share(my/k,sharing,g);}
                        uy=Math.toDegrees(Math.asin(Math.max(-1,Math.min(1,mx))));
                        up=-Math.toDegrees(Math.asin(Math.max(-1,Math.min(1,my))));
                    }else{
                        double ex=Math.toDegrees(eb.x),ey=Math.toDegrees(eb.y),dt=1/ctl.rate;
                        double ux=ctl.kp*ex+ctl.ki*g.ip-ctl.kd*Math.toDegrees(wb.x);
                        double uyy=ctl.kp*ey+ctl.ki*g.iy-ctl.kd*Math.toDegrees(wb.y);
                        // Conditional integration: the integral stops growing while the gimbal is saturated (anti-windup).
                        if(Math.abs(ux)<hw.maxAngle)g.ip+=ex*dt;
                        if(Math.abs(uyy)<hw.maxAngle)g.iy+=ey*dt;
                        uy=ux;up=-uyy;
                    }
                    g.p.command(t,up,hw);g.y.command(t,uy,hw);
                    // Saturated until the next sample if the law asked for more than the gimbal can give.
                    g.saturatedLow=Math.abs(up)>hw.maxAngle||Math.abs(uy)>hw.maxAngle;
                    g.nextSample+=1/ctl.rate;
                }
                double dt=Double.isFinite(g.stash==null?Double.NaN:g.stash[0])?t-g.stash[0]:0;
                g.activeTime+=dt;
                if(g.saturatedLow)g.saturated+=dt;
                g.peak=Math.max(g.peak,g.thrust);
                // Authority: the most moment the gimbal can make against the aerodynamic moment. Rated over the main burn
                // (thrust at least 20 % of its peak so far), so the unavoidable fade at tail-off is not reported as a shortfall.
                if(Double.isFinite(st.aeroMoment)&&st.aeroMoment>1e-9&&g.thrust>=0.2*g.peak){
                    double margin=authority/st.aeroMoment;
                    if(margin<g.minMargin){g.minMargin=margin;g.minMarginTime=t;}
                    if(margin<1&&g.saturatedLow){g.shortfall+=dt;if(Double.isNaN(g.shortfallTime)){g.shortfallTime=t;g.sfLever=g.lever;g.sfThrust=g.thrust;g.sfMoment=st.aeroMoment;g.sfError=err;}}
                }
                g.maxAngle=Math.max(g.maxAngle,Math.hypot(g.p.out,g.y.out));
                g.maxError=Math.max(g.maxError,err);
                g.sumError2+=err*err*dt;g.samples++;
                if(err>LOSS&&Double.isNaN(g.lossTime))g.lossTime=t;
            }
        }else if(g.start==g.start&&Double.isNaN(g.end)&&s.isLaunchRodCleared()){
            g.end=t;g.errorAtBurnout=err;
        }
        g.outP=g.p.out;g.outY=g.y.out;
        g.lastError=err;
        // What this step will apply, recorded against the data point the step stores for time t.
        var d=direction(g.outP,g.outY);
        var m=moment(g,d,g.active);
        var w=q.rotate(d);
        g.stash=new double[]{t,g.outP*R,g.outY*R,m.length(),err,w.x,w.y,w.z};
    }
    /**
     * One gimbal's part (sine of its angle) of a wanted moment that several make together: the smallest angles that give it,
     * so a gimbal with a short lever, whose swinging motor would mostly shake the rocket, moves little. One that would pass
     * its limit stays there and the others take the rest; its own share is returned unclamped, which marks it as saturated.
     */
    static double share(double moment,List<Gimbal> all,Gimbal me){
        var free=new ArrayList<>(all);
        while(true){
            double sq=0;for(var g:free)sq+=g.thrust*g.lever*g.thrust*g.lever;
            Gimbal over=null;double most=1;
            for(var g:free){
                double part=Math.abs(moment*g.thrust*g.lever/sq)/Math.sin(g.tvc.hw.maxAngle*R);
                if(part>most+1e-12){most=part;over=g;}
            }
            if(over==null||over==me||free.size()==1)return moment*me.thrust*me.lever/sq;
            moment-=Math.signum(moment)*over.thrust*over.lever*Math.sin(over.tvc.hw.maxAngle*R);
            free.remove(over);
        }
    }
    static Coordinate direction(double pitchDeg,double yawDeg){
        double sx=Math.sin(pitchDeg*R),sy=Math.sin(yawDeg*R);
        return new Coordinate(sx,sy,Math.sqrt(Math.max(0,1-sx*sx-sy*sy)));
    }
    /** Body-frame moment about the CG from the vectored thrust (N·m). The actuator reaction is applied as an impulse in preStep. */
    static Coordinate moment(Gimbal st,Coordinate d,boolean active){
        if(!active)return Coordinate.NUL;
        double T=st.thrust,L=st.lever;
        return new Coordinate(L*T*d.y,-L*T*d.x,0);
    }
    /**
     * OpenRocket calls a statically unstable rocket "tumbling" as soon as its angle of attack passes the stall margin, a
     * test meant for passive rockets. While the gimbal is active and the attitude is held within 20° of the target, the
     * rocket is controlled, not tumbling, so that event is declined (as for a stable rocket at a large angle of attack, the
     * flight continues with OpenRocket's approximate large-angle aerodynamics, which the summary states). Beyond 20° error,
     * or with the gimbal inactive, OpenRocket's verdict stands.
     */
    @Override public boolean handleFlightEvent(SimulationStatus s,FlightEvent e){
        if(e.getType()!=FlightEvent.Type.TUMBLE)return true;
        var st=states.get(s.getFlightDataBranch());
        if(st==null)return true;
        boolean held=false;
        for(var g:st.gimbals){
            if(Double.isNaN(g.start)||g.end==g.end||!(g.thrust>0)||g.lastError>=LOSS)continue;
            g.held++;held=true;
            g.heldAoa=Math.max(g.heldAoa,s.getFlightDataBranch().getLast(FlightDataType.TYPE_AOA));
        }
        return !held;
    }
    @Override public void postStep(SimulationStatus s){
        var st=states.get(s.getFlightDataBranch());
        if(st==null||st.acting==null||st.acting.stash==null)return;
        var b=s.getFlightDataBranch();
        for(int i=0;i<COLUMNS.length;i++)b.setValue(COLUMNS[i],st.acting.stash[i+1]);
        if(st.gimbals.size()>1)for(var g:st.gimbals)if(g.attached&&g.stash!=null)for(int i=0;i<3;i++)b.setValue(g.types[i],g.stash[5+i]);
    }
    @Override public FlightConditions postFlightConditions(SimulationStatus s,FlightConditions fc){
        var st=states.get(s.getFlightDataBranch());
        if(st!=null&&!st.gimbals.isEmpty()){
            double v=fc.getVelocity();
            st.aeroScale=0.5*fc.getAtmosphericConditions().getDensity()*v*v*fc.getRefArea()*fc.getRefLength();
            st.refLength=fc.getRefLength();
            st.windTheta=fc.getTheta();
        }
        return null;
    }
    @Override public AerodynamicForces postAerodynamicCalculation(SimulationStatus s,AerodynamicForces f){
        var st=states.get(s.getFlightDataBranch());
        if(st!=null&&!st.gimbals.isEmpty()&&Double.isFinite(st.aeroScale)&&st.refLength>0&&st.mass>0){
            double cm=f.getCm()-f.getCN()*st.cg/st.refLength,cy=f.getCyaw()-f.getCside()*st.cg/st.refLength;
            st.aeroMoment=Math.hypot(cm,cy)*st.aeroScale;
            // Body-frame aerodynamic moment about the CG, exactly as OpenRocket's stepper applies it (aero frame turned by theta).
            double mx=-cy*st.aeroScale,my=cm*st.aeroScale,c=Math.cos(st.windTheta),sn=Math.sin(st.windTheta);
            st.aeroX=mx*c-my*sn;st.aeroY=mx*sn+my*c;
        }
        return null;
    }
    @Override public AccelerationData postAccelerationCalculation(SimulationStatus s,AccelerationData a){
        var st=states.get(s.getFlightDataBranch());
        if(st==null||st.gimbals.isEmpty()||!s.isLaunchRodCleared()||st.mass<=0||st.inertia<=0)return null;
        double t=s.getSimulationTime();
        var q=a.getRotation();
        Coordinate dLin=null,dRot=null;
        for(var g:st.gimbals){
            double T=thrust(s,g,t);
            if(!(T>0))continue;
            var d=direction(g.outP,g.outY);
            double T0=g.thrust;g.thrust=T;
            var m=moment(g,d,true);
            g.thrust=T0;
            var lin=new Coordinate(T*d.x/st.mass,T*d.y/st.mass,T*(d.z-1)/st.mass);
            var rot=new Coordinate(m.x/st.inertia,m.y/st.inertia,0);
            dLin=dLin==null?lin:dLin.add(lin);dRot=dRot==null?rot:dRot.add(rot);
        }
        if(dLin==null)return null;
        return new AccelerationData(null,null,a.getLinearAccelerationWC().add(q.rotate(dLin)),a.getRotationalAccelerationWC().add(q.rotate(dRot)),q);
    }

    /**
     * Flight summary of the gimbal that steered longest. With several gimbals "gimbals" lists every one, in the order they
     * steered. A gimbal that rode on several branches is taken from the one where it was active.
     */
    Map<String,Object> summary(Map<UUID,Integer> where){
        var each=new LinkedHashMap<UUID,Gimbal>();
        for(var st:states.values())for(var g:st.gimbals)each.merge(g.tvc.getID(),g,(a,b)->b.activeTime>a.activeTime?b:a);
        if(each.isEmpty())return null;
        var list=new ArrayList<>(each.values());
        list.sort(Comparator.comparingInt((Gimbal g)->where.getOrDefault(g.tvc.getID(),0)));
        Gimbal best=null;
        for(var g:list)if(best==null||g.activeTime>best.activeTime)best=g;
        var out=describe(best,where);
        if(list.size()>1){
            list.sort(Comparator.comparingDouble((Gimbal g)->g.start==g.start?g.start:Double.MAX_VALUE));
            var all=new ArrayList<Object>();
            for(var g:list)all.add(describe(g,where));
            out.put("gimbals",all);
        }
        return out;
    }
    private Map<String,Object> describe(Gimbal st,Map<UUID,Integer> where){
        var hw=st.tvc.hw;var ctl=st.tvc.ctl;
        var warnings=new ArrayList<Object>();
        boolean flew=st.start==st.start;
        if(!flew)warnings.add(Map.of("level","warning","code","tvcInactive","message","The gimbal never became active: its motor did not thrust after the launch guide, or the pivot is not aft of the centre of gravity."));
        double sat=st.activeTime>0?st.saturated/st.activeTime:0;
        if(sat>0.25)warnings.add(Map.of("level","warning","code","tvcSaturated","message",String.format(Locale.ROOT,"The gimbal was at its %.1f° limit for %.0f%% of the controlled burn.",hw.maxAngle,sat*100)));
        if(st.lossTime==st.lossTime)warnings.add(Map.of("level","danger","code","tvcLoss","message",String.format(Locale.ROOT,"Loss of control: attitude error passed 20° at %.2f s while the gimbal was active.",st.lossTime)));
        if(st.shortfall>=0.05){
            double need=st.sfMoment/(st.sfThrust*Math.sin(hw.maxAngle*R)),ratio=need/st.sfLever,angle=st.sfMoment/(st.sfThrust*st.sfLever);
            String msg;
            if(Math.toDegrees(st.sfError)>1.5){
                // The error had already grown before the gimbal ran out: the aerodynamic moment is large because the attitude
                // was lost, so asking for more moment would be the wrong fix. The actuator or the tuning was too slow or too loose.
                msg=String.format(Locale.ROOT,"Control lost before authority ran out: the gimbal first saturated at %.2f s, when the attitude error had already grown to %.1f°. "
                    +"This rocket diverges faster than this gimbal reacts: its lag (%.0f ms response, %.0f ms latency, %.0f Hz) and slop (%.2f° deadband, %.2f° backlash, %.2f° steps) let the error build up. "
                    +"Use a faster, tighter actuator (try the Fast response preset); the Ideal actuator preset shows whether the design can be held at all. Fins that reduce the instability also help.",
                    st.shortfallTime,Math.toDegrees(st.sfError),hw.tau*1000,hw.latency*1000,ctl.rate,hw.deadband,hw.backlash,hw.resolution);
            }else{
                String angleFix=angle<Math.sin(Math.toRadians(20))?String.format(Locale.ROOT,"a max gimbal angle of about %.0f°",Math.ceil(Math.toDegrees(Math.asin(angle)))):"a bigger gimbal angle alone cannot do it (over 20° needed)";
                msg=String.format(Locale.ROOT,"Insufficient control authority: at %.2f s the aerodynamic moment (%.3f N·m) was %.1f× the most the gimbal can make (%.1f N thrust, %.1f° limit, %.1f cm from pivot to CG), with the error still only %.1f°. "
                    +"To hold it you would need about %.1f cm from pivot to CG (move the CG forward: nose weight or a longer rocket), or %s, or less passive instability (small fins move the CP aft), or more thrust.",
                    st.shortfallTime,st.sfMoment,ratio,st.sfThrust,hw.maxAngle,st.sfLever*100,Math.toDegrees(st.sfError),need*100,angleFix);
            }
            warnings.add(Map.of("level","danger","code","tvcAuthority","message",msg+String.format(Locale.ROOT," (%.2f s short in all.)",st.shortfall)));
        }
        if(st.afterBurnout>Math.toRadians(30))warnings.add(Map.of("level","warning","code","tvcUnstable","message",String.format(Locale.ROOT,"No control after burnout: the attitude drifted %.0f° from the target during the coast. TVC acts only while its motor burns, so a passively unstable rocket is not stabilised after that.",Math.toDegrees(st.afterBurnout))));
        if(st.held>0)warnings.add(Map.of("level","info","code","tvcHighAoa","message",String.format(Locale.ROOT,"Angle of attack reached %.0f° while the gimbal held the attitude, so the flight continued past OpenRocket's tumble test for passive rockets. OpenRocket's aerodynamics are approximate at such angles.",Math.toDegrees(st.heldAoa))));
        return Engine.map("enabled",true,"name",st.tvc.getName(),"stage",st.tvc.getStage().getName(),"part",where.get(st.tvc.getID()),"mount",where.get(((RocketComponent)st.mount).getID()),"active",flew,"start",Engine.finite(st.start),"end",Engine.finite(st.end),
            "maxAngle",st.maxAngle,"maxRate",st.maxRate,"saturated",sat,
            "maxError",Math.toDegrees(st.maxError),"rmsError",st.activeTime>0?Math.toDegrees(Math.sqrt(st.sumError2/st.activeTime)):null,
            "errorAtBurnout",Engine.finite(Math.toDegrees(st.errorAtBurnout)),"coastError",Math.toDegrees(st.afterBurnout),
            "minMargin",Double.isFinite(st.minMargin)?st.minMargin:null,"minMarginTime",Engine.finite(st.minMarginTime),"shortfall",st.shortfall,"lossTime",Engine.finite(st.lossTime),
            "control",fixed!=null?"Fixed test angle":ctl.control==TvcMount.Control.AUTOMATIC?String.format(Locale.ROOT,"Automatic, ωn %.1f rad/s, ζ %.2f",ctl.bandwidth,ctl.damping):String.format(Locale.ROOT,"Manual PID, Kp %.2f, Ki %.2f, Kd %.2f",ctl.kp,ctl.ki,ctl.kd),
            "rate",ctl.rate,"limit",hw.maxAngle,"maxRateLimit",hw.maxRate,"warnings",warnings,"initial",st.initial,
            "assumptions",List.of("Ideal attitude and rate sensing (no noise, bias or drift).","Controller sampled at its update rate; the gimbal angle is held over each integration step (step ≤ a quarter of the controller period until the gimbal's motors burn out; the run's own step afterwards).",
                "Thrust acts through the pivot along the nozzle axis; OpenRocket's own thrust curve and mass model.",
                "Automatic control: gains scheduled from the current inertia, thrust and moment arm, with feed-forward of the aerodynamic moment of the previous integration step (an idealised disturbance observer). Manual PID has no feed-forward.","Gimbal held at 0° on the launch guide.","With a gimbal in several stages, each steers while its own motor burns; automatic ones that burn together share the correction by thrust times lever arm."),
            "unsupported",List.of("Jet damping","Aerodynamic and plume hinge moments on the nozzle","Lateral CG shift of the deflected motor","Sensor noise, bias and drift","Roll control (a single gimbal cannot control roll)","Structural flex and propellant slosh"));
    }
}
