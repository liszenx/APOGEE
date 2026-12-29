import com.google.gson.*;
import info.openrocket.core.motor.ThrustCurveMotor;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.rocketcomponent.position.AxialMethod;
import java.util.*;

/**
 * Optional guided builder for a new lower stage. It only inserts: existing stages, their parts and their settings are
 * never changed. Every default comes from the neighbouring stage or from the chosen motor and can be overridden in the
 * spec, so stages are free to differ in diameter, fins and layout.
 *
 * Spec (lengths in mm): {index, name, motor (catalogue key or ""), diameter, length, transition (bool),
 * transitionLength, fins:"copy"|"trapezoid"|"none", recovery:"none"|"streamer"|"chute", descent (m/s, chute sizing)}.
 * The same plan() drives the dialog preview and build(), so what the user sees is what is built.
 */
final class StageBuilder {
    static final double CLEARANCE=0.2e-3, MOUNT_WALL=0.5e-3, RING=3e-3, MIN_RING=1.5e-3, CHUTE_CD=0.8, RHO=1.225, G=9.80665;

    record Plan(Map<String,Object> out,List<String> errors,AxialStage stage,int mountIndex){}

    static Map<String,Object> preview(Rocket rocket,JsonObject spec){
        try{return plan(rocket,spec).out;}
        catch(RuntimeException e){return Engine.map("errors",List.of(String.valueOf(e.getMessage())));}
    }

    static AxialStage build(Rocket rocket,JsonObject spec){
        var p=plan(rocket,spec);
        if(!p.errors.isEmpty())throw new IllegalArgumentException(String.join(" ",p.errors));
        return p.stage;
    }

    static double mm(JsonObject s,String k,double fallback){
        if(!s.has(k)||s.get(k).isJsonNull())return fallback;
        double v=s.get(k).getAsDouble();
        if(!Double.isFinite(v)||v<=0||v>100000)throw new IllegalArgumentException("Enter a positive "+k+".");
        return v/1000;
    }
    static String str(JsonObject s,String k,String fallback){return s.has(k)&&!s.get(k).isJsonNull()?s.get(k).getAsString():fallback;}
    static double round5(double m){return Math.ceil(m*200-1e-9)/200;}

    /** Outer body parts of a stage, fore to aft. */
    static List<SymmetricComponent> body(AxialStage s){
        var out=new ArrayList<SymmetricComponent>();
        for(var c:s.getChildren())if(c instanceof SymmetricComponent sc)out.add(sc);
        return out;
    }

    static Plan plan(Rocket rocket,JsonObject spec){
        int n=rocket.getChildCount();
        int index=spec.has("index")?spec.get("index").getAsInt():n;
        if(index<1)throw new IllegalArgumentException("A new stage cannot go above the sustainer: its nose cone would have to move.");
        if(index>n)index=n;
        var errors=new ArrayList<String>();
        var notes=new ArrayList<String>();
        var above=(AxialStage)rocket.getChild(index-1);
        var below=index<n?(AxialStage)rocket.getChild(index):null;
        var aboveBody=body(above);
        double aboveAft=aboveBody.isEmpty()?0:aboveBody.get(aboveBody.size()-1).getAftRadius();
        BodyTube aboveTube=null;
        for(var c:above)if(c instanceof BodyTube t&&t.getParent()==above)aboveTube=t;
        if(aboveAft<=0)errors.add(above.getName()+" has no outer body to attach to; give the diameter.");

        // Motor and body diameter.
        String key=str(spec,"motor","");
        ThrustCurveMotor motor=key.isEmpty()?null:Engine.motors.get(key);
        if(!key.isEmpty()&&motor==null)errors.add("The chosen motor is not in the catalogue.");
        double radius=mm(spec,"diameter",2*aboveAft)/2;
        double wall=aboveTube!=null?aboveTube.getThickness():Math.max(0.5e-3,radius*0.04);
        wall=Math.min(wall,radius*0.5);
        double inner=radius-wall;

        // Motor mount: an inner tube with two centering rings, or the body tube itself when the motor fills it.
        double mountLength=motor==null?Math.max(0.07,4*radius):motor.getLength();
        String mountKind="inner";
        double mountInner=motor==null?Math.max(radius*0.45,9e-3):motor.getDiameter()/2+CLEARANCE/2;
        double mountOuter=mountInner+MOUNT_WALL;
        if(motor!=null&&motor.getDiameter()/2>inner+1e-6)
            errors.add(String.format("The %s is %.1f mm wide but the body is %.1f mm inside. Choose a larger diameter or a smaller motor.",motor.getDesignation(),motor.getDiameter()*1000,inner*2000));
        else if(motor!=null&&inner-mountOuter<MIN_RING){mountKind="body";mountInner=inner;mountOuter=radius;}
        String recovery=str(spec,"recovery","none");
        double packed=Math.max(0.03,2*inner);
        double room=recovery.equals("none")?0:packed+0.005;
        double length=mm(spec,"length",round5(Math.max(mountLength+0.01+room,2.5*radius*2)));
        if(mountLength>length+1e-9)errors.add(String.format("The motor mount (%.0f mm) is longer than the body (%.0f mm).",mountLength*1000,length*1000));

        // The joint with the stage above: a conical transition when the diameters differ, unless declined.
        boolean step=aboveAft>0&&Math.abs(aboveAft-radius)>0.05e-3;
        boolean wantTransition=step&&(!spec.has("transition")||spec.get("transition").getAsBoolean());
        double transitionLength=mm(spec,"transitionLength",round5(Math.max(0.01,4*Math.abs(aboveAft-radius))));
        if(step&&!wantTransition)notes.add(String.format("The body steps from %.1f to %.1f mm with no transition; the flat face adds base and pressure drag.",aboveAft*2000,radius*2000));
        if(below!=null){
            var bb=body(below);
            double belowFore=bb.isEmpty()?0:bb.get(0).getForeRadius();
            if(belowFore>0&&Math.abs(belowFore-radius)>0.05e-3)
                notes.add(String.format("%s below starts at %.1f mm and this stage ends at %.1f mm. It is left as it is; add a transition there yourself if you want a smooth joint.",below.getName(),belowFore*2000,radius*2000));
        }

        // The new stage, built from scratch; nothing in the rocket is modified.
        var stage=new AxialStage();
        stage.setName(str(spec,"name","").isBlank()?"Booster":str(spec,"name","Booster"));
        Transition transition=null;
        if(wantTransition){
            transition=new Transition();
            transition.setName("Interstage transition");
            transition.setShapeType(Transition.Shape.CONICAL);
            transition.setForeRadiusAutomatic(false);transition.setAftRadiusAutomatic(false);
            transition.setForeRadius(aboveAft);transition.setAftRadius(radius);
            transition.setLength(transitionLength);
            transition.setThickness(Math.min(wall,Math.min(aboveAft,radius)*0.5));
            if(aboveTube!=null)transition.setMaterial(aboveTube.getMaterial());
            stage.addChild(transition);
        }
        var tube=new BodyTube();
        tube.setName("Booster body");
        tube.setOuterRadiusAutomatic(false);
        tube.setOuterRadius(radius);tube.setThickness(wall);tube.setLength(length);
        if(aboveTube!=null)tube.setMaterial(aboveTube.getMaterial());
        stage.addChild(tube);
        int mountIndex;
        if(mountKind.equals("body")){
            tube.setMotorMount(true);
            mountIndex=1+(transition!=null?1:0);
        }else{
            var mount=new InnerTube();
            mount.setName("Motor mount");
            mount.setOuterRadius(mountOuter);mount.setThickness(MOUNT_WALL);mount.setLength(mountLength);
            mount.setMotorMount(true);
            mount.setAxialMethod(AxialMethod.BOTTOM);mount.setAxialOffset(0);
            tube.addChild(mount);
            mountIndex=2+(transition!=null?1:0);
            for(int r=0;r<2;r++){
                var ring=new CenteringRing();
                ring.setName(r==0?"Aft centering ring":"Fore centering ring");
                ring.setOuterRadiusAutomatic(true);ring.setInnerRadiusAutomatic(true);
                ring.setLength(RING);
                ring.setAxialMethod(AxialMethod.BOTTOM);ring.setAxialOffset(r==0?0:-(mountLength-RING));
                tube.addChild(ring);
            }
        }

        // Fins: a copy of the stage above's, a trapezoid scaled to this body, or none.
        String fins=str(spec,"fins","copy");
        FinSet source=null;
        for(var c:above)if(c instanceof FinSet f)source=f;
        if(fins.equals("copy")&&source==null){fins="trapezoid";notes.add(above.getName()+" has no fins to copy, so a trapezoid set is used.");}
        FinSet finSet=null;
        if(fins.equals("copy")){
            finSet=(FinSet)source.copy();
            for(var c:new ArrayList<>(finSet.getChildren()))finSet.removeChild(c);
        }else if(fins.equals("trapezoid")){
            var t=new TrapezoidFinSet();
            double d=2*radius;
            t.setFinCount(source!=null?source.getFinCount():3);
            t.setRootChord(Math.min(1.6*d,0.9*length));t.setTipChord(0.8*d);t.setHeight(1.2*d);t.setSweep(0.8*d);
            t.setThickness(source!=null?source.getThickness():Math.max(1.5e-3,0.03*d));
            if(source!=null)t.setMaterial(source.getMaterial());
            finSet=t;
        }else if(!fins.equals("none"))throw new IllegalArgumentException("Fins must be copy, trapezoid or none.");
        if(finSet!=null){
            finSet.setName("Booster fins");
            finSet.setAxialMethod(AxialMethod.BOTTOM);finSet.setAxialOffset(0);
            tube.addChild(finSet);
        }

        // Recovery: none (the booster tumbles), a streamer, or a parachute sized for the chosen descent rate.
        double descent=spec.has("descent")?spec.get("descent").getAsDouble():5;
        if(!(descent>=1&&descent<=30))throw new IllegalArgumentException("Choose a descent rate from 1 to 30 m/s.");
        RecoveryDevice device=null;
        if(recovery.equals("chute")){
            var chute=new Parachute();chute.setName("Booster parachute");chute.setCD(CHUTE_CD);device=chute;
        }else if(recovery.equals("streamer")){
            var s=new Streamer();s.setName("Booster streamer");
            double w=Math.min(0.15,Math.max(0.025,3*radius));
            s.setStripWidth(w);s.setStripLength(10*w);device=s;
        }else if(!recovery.equals("none"))throw new IllegalArgumentException("Recovery must be none, streamer or chute.");
        if(device!=null){
            device.setRadiusAutomatic(true);
            device.setLength(packed);
            device.setAxialMethod(AxialMethod.TOP);device.setAxialOffset(0);
            device.getDeploymentConfigurations().getDefault().setDeployEvent(DeploymentConfiguration.DeployEvent.APOGEE);
            device.getDeploymentConfigurations().getDefault().setDeployDelay(0);
            tube.addChild(device);
            if(packed+mountLength>length+1e-9)notes.add("The recovery device and the motor mount overlap inside the body; lengthen the body to make room.");
        }
        // Masses are taken with the stage in place, because automatic sizes (centering rings, packed
        // recovery) depend on the parts around them. The rocket is restored before returning.
        rocket.addChild(stage,index);
        try{
        double dry=0;
        for(var c:stage)dry+=c.getMass();
        double spent=dry+(motor!=null?motor.getBurnoutMass():0);
        Map<String,Object> chuteInfo=null;
        if(device instanceof Parachute chute){
            for(int k=0;k<3;k++){
                double area=2*spent*G/(RHO*CHUTE_CD*descent*descent);
                chute.setDiameter(Math.ceil(Math.sqrt(4*area/Math.PI)*100)/100);
                dry=0;for(var c:stage)dry+=c.getMass();
                spent=dry+(motor!=null?motor.getBurnoutMass():0);
            }
            double v=Math.sqrt(2*spent*G/(RHO*CHUTE_CD*Math.PI*Math.pow(chute.getDiameter()/2,2)));
            chuteInfo=Engine.map("diameter",chute.getDiameter()*1000,"descent",Engine.finite(v),"cd",CHUTE_CD);
        }

        var out=Engine.map(
            "index",index,"name",stage.getName(),"above",above.getName(),"below",below==null?null:below.getName(),
            "aboveDiameter",Engine.finite(aboveAft*2000),"diameter",radius*2000,"wall",wall*1000,"length",length*1000,
            "mount",Engine.map("kind",mountKind,"inner",mountInner*2000,"outer",mountOuter*2000,"length",mountLength*1000),
            "motor",motor==null?null:Engine.map("key",key,"code",motor.getDesignation(),"diameter",motor.getDiameter()*1000,
                "length",motor.getLength()*1000,"launchMass",motor.getLaunchMass()*1000,"burnoutMass",motor.getBurnoutMass()*1000),
            "transition",transition==null?null:Engine.map("fore",aboveAft*2000,"aft",radius*2000,"length",transitionLength*1000),
            "fins",finSet==null?Engine.map("kind","none"):Engine.map("kind",fins,"count",finSet.getFinCount(),
                "root",finSet instanceof TrapezoidFinSet t?t.getRootChord()*1000:null,"span",finSet instanceof TrapezoidFinSet t2?t2.getHeight()*1000:null),
            "recovery",Engine.map("kind",recovery,"chute",chuteInfo),
            "dryMass",Engine.finite(dry*1000),"loadedMass",Engine.finite((dry+(motor!=null?motor.getLaunchMass():0))*1000),
            "mountIndex",mountIndex,"parts",count(stage),
            "lights",below==null?(above.getName()+" will light from this stage's ejection charge while its ignition is Automatic. The new motor gets a 0 s delay in the flight setup, so that happens at burnout."):null,
            "errors",errors,"notes",notes);
        return new Plan(out,errors,stage,mountIndex);
        }finally{rocket.removeChild(stage);}
    }
    static int count(RocketComponent c){int k=0;for(var ignored:c)k++;return k;}
}
