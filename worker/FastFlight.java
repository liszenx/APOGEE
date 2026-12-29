import java.util.*;
import info.openrocket.core.aerodynamics.BarrowmanCalculator;
import info.openrocket.core.logging.*;
import info.openrocket.core.masscalc.*;
import info.openrocket.core.motor.ThrustCurveMotor;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.simulation.SimulationStatus;
import info.openrocket.core.simulation.exception.SimulationException;
import info.openrocket.core.simulation.listeners.*;

/**
 * Makes flights faster without changing them. OpenRocket works out some things again at every integration step although
 * they cannot have changed: the empty rocket's mass and inertia, the mass of motors that have not lit or have burnt out,
 * and the warnings about the rocket's shape. Those results are kept and handed back until anything they depend on
 * changes (the stages flying, any part, a motor lighting or burning out). The numbers are OpenRocket's own, bit for bit;
 * run the engine with -Daerion.checkfast=true to compute both ways at every step and stop at any difference.
 */
final class FastFlight extends AbstractSimulationListener {
    static final boolean CHECK=Boolean.getBoolean("aerion.checkfast"),OFF=Boolean.getBoolean("aerion.nofast");
    private static final StackWalker STACK=StackWalker.getInstance();
    /**
     * What a result depends on: this configuration, its parts (OpenRocket's change stamps, by identity) and which stages
     * are flying. The stages are read directly, because OpenRocket can switch one without renewing the change stamp.
     */
    private record Key(FlightConfiguration config,Object stamp,Object parts,BitSet stages,String motors){
        static Key of(FlightConfiguration c,String motors){return new Key(c,c.getModID(),c.getRocket().getModID(),flying(c),motors);}
        static BitSet flying(FlightConfiguration c){
            var on=new BitSet();
            for(int i=0,n=c.getStageCount();i<n;i++)if(c.isStageActive(i))on.set(i);
            return on;
        }
        boolean same(FlightConfiguration c,String m){return config==c&&stamp==c.getModID()&&parts==c.getRocket().getModID()&&motors.equals(m)&&stages.equals(flying(c));}
    }
    private Key structureKey,motorKey;
    private RigidBody structure,motor;

    /** OpenRocket warns "Listeners modified the flight simulation" for any other listener that answers; these answers are its own. */
    @Override public boolean isSystemListener(){return true;}
    @Override public void startSimulation(SimulationStatus s){
        var conditions=s.getSimulationConditions();
        // Only the stock calculator is replaced, by one that differs in checkGeometry alone.
        if(!OFF&&conditions.getAerodynamicCalculator().getClass()==BarrowmanCalculator.class)conditions.setAerodynamicCalculator(new Barrowman());
    }
    @Override public RigidBody preMassCalculation(SimulationStatus s) throws SimulationException {
        if(OFF)return null;
        // The stepper asks for structure and motors through the same hook; its method name tells which.
        String who=STACK.walk(f->f.skip(1).limit(6).map(StackWalker.StackFrame::getMethodName).filter(n->n.equals("calculateStructureMass")||n.equals("calculateMotorMass")).findFirst()).orElse("");
        var config=s.getConfiguration();
        RigidBody body;
        if(who.equals("calculateStructureMass")){
            if(structureKey==null||!structureKey.same(config,"")){structure=MassCalculator.calculateStructure(config);structureKey=Key.of(config,"");}
            else if(CHECK)verify(structure,MassCalculator.calculateStructure(config),"structure",s);
            body=structure;
        }else if(who.equals("calculateMotorMass")){
            String steady=steady(s);
            if(steady==null)return null;   // a motor is burning: its mass changes with time
            if(motorKey==null||!motorKey.same(config,steady)){motor=MassCalculator.calculateMotor(s);motorKey=Key.of(config,steady);}
            else if(CHECK)verify(motor,MassCalculator.calculateMotor(s),"motors",s);
            body=motor;
        }else return null;
        // Answering here skips OpenRocket's post hook, which other listeners (mass spread, thrust log) rely on.
        return SimulationListenerHelper.firePostMassCalculation(s,body);
    }
    /** One letter per motor, u(nlit) or b(urnt out), when all have constant mass; null while any is burning. */
    private static String steady(SimulationStatus s){
        var out=new StringBuilder();
        for(var m:s.getActiveMotors()){
            double t=m.getMotorTime(s.getSimulationTime());
            if(!(m.getMotor() instanceof ThrustCurveMotor curve))return null;
            double[] points=curve.getTimePoints();
            if(t==0)out.append('u');
            else if(t>points[points.length-1])out.append('b');
            else return null;
            out.append(System.identityHashCode(m)).append(' ');
        }
        return out.toString();
    }
    private static void verify(RigidBody a,RigidBody b,String what,SimulationStatus s){
        if(!a.getCM().toString().equals(b.getCM().toString())||a.getMass()!=b.getMass()||a.getCM().x!=b.getCM().x||a.getCM().y!=b.getCM().y||a.getCM().z!=b.getCM().z
            ||a.getIxx()!=b.getIxx()||a.getIyy()!=b.getIyy()||a.getIzz()!=b.getIzz())
            throw new IllegalStateException("Kept "+what+" mass differs at "+s.getSimulationTime()+" s: "+a+" / "+b);
    }

    /** OpenRocket's Barrowman calculator; the shape is checked once per arrangement and its warnings repeated. */
    static final class Barrowman extends BarrowmanCalculator {
        private Key key;private RocketComponent root;private List<Warning> found;private boolean inside;
        @Override public Barrowman newInstance(){return new Barrowman();}
        @Override public void checkGeometry(FlightConfiguration config,RocketComponent part,WarningSet warnings){
            if(inside){super.checkGeometry(config,part,warnings);return;}   // it calls itself for pods; only the whole answer is kept
            boolean known=key!=null&&root==part&&key.same(config,"");
            if(!known||CHECK){
                var fresh=new WarningSet();
                inside=true;
                try{super.checkGeometry(config,part,fresh);}finally{inside=false;}
                var list=new ArrayList<Warning>();for(var w:fresh)list.add(w);
                if(known&&!list.toString().equals(found.toString()))throw new IllegalStateException("Kept shape warnings differ: "+found+" / "+list);
                found=list;root=part;key=Key.of(config,"");
            }
            for(var w:found)warnings.add(w);
        }
    }
}
