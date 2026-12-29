import info.openrocket.core.aerodynamics.*;
import info.openrocket.core.logging.WarningSet;
import info.openrocket.core.models.atmosphere.AtmosphericConditions;
import info.openrocket.core.rocketcomponent.*;
/** OpenRocket's own drag for the NACA RM-10 body, at the Mach and Reynolds numbers of the tunnel tests. */
public class Rm10OpenRocket {
    public static void main(String[] a) throws Exception {
        java.util.Locale.setDefault(java.util.Locale.US);Engine.init();
        double len=1.27,L=len/0.8133,R=L/30,cut=0.8133*L;
        var rocket=new Rocket();var stage=new AxialStage();rocket.addChild(stage);
        var nose=new NoseCone(Transition.Shape.PARABOLIC,L/2,R);nose.setShapeParameter(1);stage.addChild(nose);
        double rb=cut/7.5*(1-cut/L);
        var tail=new Transition();tail.setShapeType(Transition.Shape.PARABOLIC);tail.setShapeParameter(1);tail.setClipped(false);
        tail.setForeRadiusAutomatic(false);tail.setAftRadiusAutomatic(false);tail.setLength(cut-L/2);tail.setForeRadius(R);tail.setAftRadius(rb);stage.addChild(tail);
        for(ExternalComponent c:new ExternalComponent[]{nose,tail})c.setFinish(ExternalComponent.Finish.FINISHPOLISHED);
        rocket.setPerfectFinish(false);rocket.enableEvents();
        double worst=0;
        for(int i=1;i<100;i++){double x=cut*i/100,want=x/7.5*(1-x/L),have=x<L/2?nose.getRadius(x):tail.getRadius(x-L/2);worst=Math.max(worst,Math.abs(have-want)/R);}
        System.out.printf("shape differs from the RM-10 by at most %.4f%% of the radius%n",worst*100);
        var config=rocket.getSelectedConfiguration();
        double[][] P={{1.6,10.4e6},{1.6,24e6},{1.93,9e6},{2.41,9e6}};
        for(double[] p:P){
            var c=new FlightConditions(config);double T=316/(1+0.2*p[0]*p[0]);
            double pressure=1e5;
            for(int i=0;i<50;i++){var at=new AtmosphericConditions(T,pressure);c.setAtmosphericConditions(at);c.setMach(p[0]);pressure*=p[1]/(c.getVelocity()*len/at.getKinematicViscosity());}
            c.setAOA(0);
            var f=new BarrowmanCalculator().getAerodynamicForces(config,c,new WarningSet());
            double k=c.getRefArea()/(Math.PI*R*R);
            System.out.printf("M %.2f Re %.1f million: total %.3f  base %.3f  pressure %.3f  friction %.3f%n",p[0],c.getVelocity()*len/c.getAtmosphericConditions().getKinematicViscosity()/1e6,f.getCD()*k,f.getBaseCD()*k,f.getPressureCD()*k,f.getFrictionCD()*k);
        }
        System.exit(0);
    }
}
