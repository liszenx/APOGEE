import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.rocketcomponent.position.AxialMethod;

/**
 * Thrust vector control mount: a gimbal housing fitted at the aft end of a motor-mount tube.
 *
 * It is a real OpenRocket internal component (a mass component), so its housing mass, CG and inertia are part of the
 * rocket's own mass model and it moves, copies, saves (through the design edits) and undoes like any other part.
 * Hardware (geometry, mass, actuator) and flight-controller settings are kept in two separate holders; the simulation
 * reads both through worker/Tvc.java. All values are SI units except angles, which are degrees.
 */
public class TvcMount extends MassComponent {
    public enum Control{AUTOMATIC,MANUAL}
    public enum Target{VERTICAL,LAUNCH,TILT}

    /** The physical gimbal: housing, pivot, moving assembly, nozzle and actuator. */
    public static final class Hardware implements Cloneable {
        public boolean enabled=false;
        public double pivot=0.030;          // m, pivot above the housing's aft end
        public double maxAngle=5;           // deg
        public double maxRate=200;          // deg/s
        public double movingMass=0.010;     // kg, gimbal ring and nozzle hardware (the motor is added from the motor itself)
        public double movingOffset=0.005;   // m, CG of that hardware from the pivot
        public double nozzleLength=0.015;   // m, drawing and plume origin only
        public double nozzleExit=0.012;     // m, drawing and plume only
        public double bore=0;               // m, largest motor diameter the gimbal takes; 0 = the mount's inner diameter
        public double tau=0.02;             // s, actuator response time (first-order lag)
        public double latency=0.010;        // s, command delay
        public double torque=0.18;          // N·m, actuator torque limit
        public double deadband=0.1;         // deg
        public double backlash=0.2;         // deg
        public double resolution=0.1;       // deg
        @Override public Hardware clone(){try{return (Hardware)super.clone();}catch(CloneNotSupportedException e){throw new AssertionError(e);}}
    }
    /** The flight computer's control law. */
    public static final class Controller implements Cloneable {
        public Control control=Control.AUTOMATIC;
        public Target target=Target.VERTICAL;
        public double tilt=0,azimuth=0;     // deg, for Target.TILT
        public double rate=100;             // Hz
        public double bandwidth=10;         // rad/s, automatic
        public double damping=0.7;          // automatic
        public double kp=1.2,ki=0.2,kd=0.15;// manual: deg per deg, deg per deg·s, deg per deg/s
        @Override public Controller clone(){try{return (Controller)super.clone();}catch(CloneNotSupportedException e){throw new AssertionError(e);}}
    }
    public Hardware hw=new Hardware();
    public Controller ctl=new Controller();

    public TvcMount(){
        super(0.045,0,0.040);   // housing length 45 mm, radius automatic (filled in by the parent), 40 g
        setLength(0.045);
        setComponentMass(0.040);
        setName("TVC mount");
        setRadiusAutomatic(true);
        setAxialMethod(AxialMethod.BOTTOM);
        setAxialOffset(0);
    }
    @Override public String getComponentName(){return "TVC mount";}
    /** A rigid housing keeps its length when its diameter fits the tube (OpenRocket's packed items would stretch instead). */
    private double housing=0.045;
    @Override public double getLength(){return housing;}
    @Override public void setLength(double length){
        length=Math.max(0,length);
        if(length==housing)return;
        housing=length;
        super.setLength(length);
        fireComponentChangeEvent(ComponentChangeEvent.MASS_CHANGE);
    }
    @Override protected RocketComponent copyWithOriginalID(){
        var c=(TvcMount)super.copyWithOriginalID();
        c.hw=hw.clone();c.ctl=ctl.clone();
        return c;
    }
    /** The motor-mount tube that carries this gimbal, or null when it sits elsewhere. */
    public MotorMount mount(){return getParent() instanceof MotorMount m&&m.isMotorMount()?m:null;}
    public double boreDiameter(){
        if(hw.bore>0)return hw.bore;
        return getParent() instanceof InnerTube t?2*t.getInnerRadius():getParent() instanceof BodyTube b?2*b.getInnerRadius():0;
    }
    public void changed(){fireComponentChangeEvent(ComponentChangeEvent.NONFUNCTIONAL_CHANGE);}
}
