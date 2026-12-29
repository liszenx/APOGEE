import info.openrocket.core.rocketcomponent.RocketComponent;
import info.openrocket.core.simulation.*;
import info.openrocket.core.simulation.listeners.AbstractSimulationListener;
import info.openrocket.core.unit.UnitGroup;
import java.util.*;

/**
 * Records each motor mount's thrust at every stored flight sample (pure observer: it changes nothing in the flight).
 * The replay uses it to draw one exhaust plume per burning mount, timed and scaled by the recorded thrust.
 */
final class MotorLog extends AbstractSimulationListener {
    static final String PREFIX="AERION thrust ";
    final Map<String,String> motors=new HashMap<>();   // mount UUID → motor designation
    final Map<FlightDataBranch,Map<String,Double>> stash=new IdentityHashMap<>();

    @Override public boolean preStep(SimulationStatus s){
        double t=s.getSimulationTime();
        var now=new LinkedHashMap<String,Double>();
        for(var m:s.getActiveMotors()){
            if(!(m.getMount() instanceof RocketComponent rc))continue;
            String id=rc.getID().toString();
            now.merge(id,m.getThrust(t),Double::sum);
            motors.putIfAbsent(id,m.getMotor().getDesignation());
        }
        stash.put(s.getFlightDataBranch(),now);
        return true;
    }
    @Override public void postStep(SimulationStatus s){
        var b=s.getFlightDataBranch();
        var now=stash.get(b);
        if(now==null)return;
        for(var e:now.entrySet())b.setValue(type(e.getKey()),e.getValue());
    }
    static FlightDataType type(String id){return FlightDataType.getType(PREFIX+id,"T"+id.substring(0,4),UnitGroup.UNITS_FORCE);}
}
