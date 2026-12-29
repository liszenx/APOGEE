import com.google.gson.*;
import com.itextpdf.text.*;
import com.itextpdf.text.Font;
import com.itextpdf.text.Image;
import com.itextpdf.text.Rectangle;
import com.itextpdf.text.pdf.*;
import info.openrocket.core.document.OpenRocketDocument;
import info.openrocket.core.document.Simulation;
import info.openrocket.core.motor.Motor;
import info.openrocket.core.motor.ThrustCurveMotor;
import info.openrocket.core.rocketcomponent.*;
import info.openrocket.core.util.Coordinate;
import java.io.*;
import java.nio.file.*;
import java.time.LocalDate;
import java.util.*;
import java.util.List;
import java.util.function.Consumer;

/**
 * Printable design export, with the sections of OpenRocket's "Print / Export PDF": design report (drawing, key figures,
 * motors and simulated flights), parts detail, 1:1 cutting templates (fins, centering rings and bulkheads, transition
 * wraps, nose cone profiles) and a fin marking guide. Written with iText directly: OpenRocket's own print classes need
 * its desktop preferences and would also read and write the user's OpenRocket settings.
 */
final class Printout {
    static final float MM=72f/25.4f;
    static final BaseColor INK=new BaseColor(0x18,0x21,0x3d),SUB=new BaseColor(0x5a,0x64,0x78),ACCENT=new BaseColor(0x4a,0x63,0xf0),
        LIGHT=new BaseColor(0xee,0xf1,0xf7),RULE=new BaseColor(0xc9,0xd0,0xdc),MOTOR=new BaseColor(0xe8,0x7a,0x2e),RED=new BaseColor(0xc0,0x29,0x29);
    static Font font(float size,int style,BaseColor c){return FontFactory.getFont(FontFactory.HELVETICA,size,style,c);}
    static final Font H1=font(20,Font.BOLD,INK),H2=font(13,Font.BOLD,INK),BODY=font(9,Font.NORMAL,INK),SMALL=font(7.5f,Font.NORMAL,SUB),
        HEAD=font(7.5f,Font.BOLD,SUB),CELL=font(8,Font.NORMAL,INK),BOLD=font(8,Font.BOLD,INK);
    static String f(double v,int d){return Double.isFinite(v)?String.format(Locale.ROOT,"%."+d+"f",v):"-";}
    static String mm(double m){return f(m*1000,m*1000>=100?0:1);}

    static Object pdf(OpenRocketDocument doc,JsonObject o) throws Exception {
        String path=o.get("path").getAsString();
        if(!path.toLowerCase(Locale.ROOT).endsWith(".pdf"))throw new IOException("Use a .pdf filename.");
        var sections=new HashSet<String>();
        if(o.has("sections"))for(var e:o.getAsJsonArray("sections"))sections.add(e.getAsString());
        else sections.addAll(List.of("report","parts","templates","guide"));
        if(sections.isEmpty())throw new IOException("Choose at least one section to print.");
        boolean letter=o.has("paper")&&o.get("paper").getAsString().equalsIgnoreCase("letter");
        var rocket=doc.getRocket();
        if(o.has("index")){int i=o.get("index").getAsInt();if(i>=0&&i<doc.getSimulationCount())rocket.setSelectedConfiguration(doc.getSimulation(i).getFlightConfigurationId());}
        var tmp=Paths.get(path+".part");
        int pages;
        try(var out=Files.newOutputStream(tmp)){
            var d=new Document(letter?PageSize.LETTER:PageSize.A4,36,36,36,44);
            var w=PdfWriter.getInstance(d,out);
            String name=rocket.getName()==null||rocket.getName().isBlank()?"Rocket":rocket.getName();
            w.setPageEvent(new PdfPageEventHelper(){
                @Override public void onEndPage(PdfWriter wr,Document dd){
                    var cb=wr.getDirectContent();
                    ColumnText.showTextAligned(cb,Element.ALIGN_LEFT,new Phrase("APOGEE  ·  "+name+"  ·  "+LocalDate.now(),SMALL),36,22,0);
                    ColumnText.showTextAligned(cb,Element.ALIGN_RIGHT,new Phrase("Page "+wr.getPageNumber(),SMALL),dd.getPageSize().getWidth()-36,22,0);
                }
            });
            d.addTitle(name);d.addCreator("APOGEE 0.5.0 (OpenRocket 24.12 engine)");
            d.open();
            boolean first=true;
            if(sections.contains("report")){report(d,w,doc,o);first=false;}
            if(sections.contains("parts")){if(!first)d.newPage();parts(d,rocket);first=false;}
            if(sections.contains("templates")){if(!first)d.newPage();templates(d,w,rocket);first=false;}
            if(sections.contains("guide")){if(!first)d.newPage();guide(d,w,rocket);}
            pages=w.getPageNumber();
            d.close();
        }
        Files.move(tmp,Paths.get(path),StandardCopyOption.REPLACE_EXISTING);
        return Engine.map("path",Paths.get(path).toAbsolutePath().toString(),"pages",pages,"bytes",Files.size(Paths.get(path)));
    }

    // ---------------- Design report ----------------
    static void report(Document d,PdfWriter w,OpenRocketDocument doc,JsonObject o) throws Exception {
        var rocket=doc.getRocket();
        var config=rocket.getSelectedConfiguration();
        var head=new PdfPTable(new float[]{1,5});head.setWidthPercentage(100);
        PdfPCell logo=new PdfPCell();logo.setBorder(0);
        if(o.has("logo")&&Files.exists(Paths.get(o.get("logo").getAsString()))){
            var img=Image.getInstance(Files.readAllBytes(Paths.get(o.get("logo").getAsString())));
            img.scaleToFit(64,56);logo.addElement(img);
        }
        head.addCell(logo);
        var title=new PdfPCell();title.setBorder(0);title.setVerticalAlignment(Element.ALIGN_MIDDLE);
        title.addElement(new Paragraph(rocket.getName(),H1));
        var by=new ArrayList<String>();
        if(rocket.getDesigner()!=null&&!rocket.getDesigner().isBlank())by.add("Designer: "+rocket.getDesigner());
        if(rocket.getRevision()!=null&&!rocket.getRevision().isBlank())by.add("Revision: "+rocket.getRevision());
        by.add("Design report, "+LocalDate.now());
        title.addElement(new Paragraph(String.join("   ·   ",by),SMALL));
        head.addCell(title);
        d.add(head);
        rule(d);
        float width=d.getPageSize().getWidth()-d.leftMargin()-d.rightMargin();
        d.add(drawing(w,rocket,config,width,190));
        var cap=new Paragraph("Side view to scale, configuration "+config.getName()+". Dashed: internal parts. Orange: motors.  CG with motors  ·  CP at Mach 0.3",SMALL);
        cap.setSpacingAfter(8);d.add(cap);

        @SuppressWarnings("unchecked") var s=(Map<String,Object>)Assembly.summary(rocket,new ArrayList<>());
        double length=0,radius=0;int nParts=0;
        for(var c:Assembly.walk(rocket)){
            if(c instanceof Rocket||c instanceof AxialStage)continue;
            nParts++;
            if(c instanceof SymmetricComponent sc&&!(c.getParent() instanceof BodyTube)){
                double x=c.toAbsolute(Coordinate.NUL)[0].x;length=Math.max(length,x+c.getLength());
                radius=Math.max(radius,Math.max(sc.getForeRadius(),sc.getAftRadius()));
            }
        }
        d.add(heading("Key figures"));
        var k=new PdfPTable(4);k.setWidthPercentage(100);k.setSpacingAfter(6);
        String[][] fig={
            {"Length",mm(length)+" mm"},{"Body diameter",mm(2*radius)+" mm"},
            {"Mass without motors",num(s,"mass",1)+" g"},{"Mass with motors",s.containsKey("launchMass")?num(s,"launchMass",1)+" g":num(s,"mass",1)+" g"},
            {"CG with motors",(s.containsKey("launchCg")?num(s,"launchCg",1):num(s,"cg",1))+" mm from the tip"},{"CP (Mach 0.3)",num(s,"cp",1)+" mm from the tip"},
            {"Stability with motors",num(s,"stability",2)+" cal"},{"Stages  ·  parts",rocket.getChildCount()+"  ·  "+nParts}};
        for(var row:fig){k.addCell(cell(row[0],HEAD,false));k.addCell(cell(row[1],CELL,false));}
        d.add(k);

        // Motors used in any configuration.
        var motors=new LinkedHashMap<String,ThrustCurveMotor>();
        for(var sim:doc.getSimulations())for(var mount:mounts(rocket)){
            var mc=mount.getMotorConfig(sim.getFlightConfigurationId());
            if(mc!=null&&mc.getMotor() instanceof ThrustCurveMotor m)motors.putIfAbsent(m.getManufacturer()+" "+m.getDesignation(),m);
        }
        if(!motors.isEmpty()){
            d.add(heading("Motors"));
            var t=table(new String[]{"Motor","Size (mm)","Total impulse (Ns)","Average thrust (N)","Peak thrust (N)","Burn (s)","Launch mass (g)","Propellant (g)"},new float[]{3,1.6f,1.6f,1.6f,1.4f,1,1.4f,1.4f});
            for(var e:motors.entrySet()){
                var m=e.getValue();
                row(t,e.getKey(),f(m.getDiameter()*1000,0)+" x "+f(m.getLength()*1000,0),f(m.getTotalImpulseEstimate(),1),f(m.getAverageThrustEstimate(),1),
                    f(m.getMaxThrustEstimate(),1),f(m.getBurnTimeEstimate(),2),f(m.getLaunchMass()*1000,1),f((m.getLaunchMass()-m.getBurnoutMass())*1000,1));
            }
            d.add(t);
        }

        // Simulations stored in the design, each run with its own stored conditions.
        boolean flights=!o.has("flights")||o.get("flights").getAsBoolean();
        if(flights&&doc.getSimulationCount()>0){
            d.add(heading("Simulated flights"));
            var t=table(new String[]{"Simulation","Motors","Apogee (m)","Max speed (m/s)","Max accel. (m/s²)","To apogee (s)","Flight (s)","Rod exit (m/s)","Landing (m/s)"},
                new float[]{2.4f,3,1.1f,1.2f,1.2f,1.1f,1,1.1f,1.1f});
            long start=System.nanoTime();
            int shown=0;
            for(var sim:doc.getSimulations()){
                if(shown++>=12)break;
                String motorsText=motorList(rocket,sim);
                if(System.nanoTime()-start>25e9){row(t,sim.getName(),motorsText,"not run (time limit)","","","","","","");continue;}
                try{
                    var copy=sim.copy();
                    copy.simulate();
                    var fd=copy.getSimulatedData();
                    row(t,sim.getName(),motorsText,f(fd.getMaxAltitude(),1),f(fd.getMaxVelocity(),1),f(fd.getMaxAcceleration(),1),f(fd.getTimeToApogee(),2),
                        f(fd.getFlightTime(),1),f(fd.getLaunchRodVelocity(),1),f(fd.getGroundHitVelocity(),1));
                }catch(Exception|Error x){
                    row(t,sim.getName(),motorsText,"failed: "+String.valueOf(x.getMessage()),"","","","","","");
                }
            }
            d.add(t);
            d.add(new Paragraph("Each simulation stored in the design was run by the OpenRocket 24.12 engine with its own stored launch conditions and staging. "
                +"These are model predictions, not measurements. Flight setups made in APOGEE (staging overrides, imported conditions) are not part of this table.",SMALL));
        }
    }
    static String num(Map<String,Object> s,String k,int d){Object v=s.get(k);return v instanceof Number n?f(n.doubleValue(),d):"-";}
    static List<MotorMount> mounts(Rocket r){
        var out=new ArrayList<MotorMount>();
        for(var c:Assembly.walk(r))if(c instanceof MotorMount m&&m.isMotorMount())out.add(m);
        return out;
    }
    static String motorList(Rocket r,Simulation sim){
        var parts=new ArrayList<String>();
        for(var m:mounts(r)){
            var mc=m.getMotorConfig(sim.getFlightConfigurationId());
            if(mc!=null&&mc.getMotor()!=null){
                Motor mo=mc.getMotor();double delay=mc.getEjectionDelay();
                parts.add(mo.getDesignation()+(Double.isFinite(delay)?"-"+f(delay,0):"-P"));
            }
        }
        return parts.isEmpty()?"none":String.join(", ",parts);
    }

    /** Side view to scale: external profile, fins projected onto the drawing plane, internal parts dashed, motors. */
    static Image drawing(PdfWriter w,Rocket rocket,FlightConfiguration config,float maxW,float maxH) throws Exception {
        double len=0,rmax=0;
        var all=Assembly.walk(rocket);
        for(var c:all){
            if(c instanceof Rocket||c instanceof ComponentAssembly)continue;
            double x=c.toAbsolute(Coordinate.NUL)[0].x;len=Math.max(len,x+c.getLength());
            if(c instanceof SymmetricComponent sc)rmax=Math.max(rmax,Math.max(sc.getForeRadius(),sc.getAftRadius()));
            if(c instanceof FinSet fs)for(var p:fs.getFinPoints()){rmax=Math.max(rmax,body(fs)+p.y);len=Math.max(len,x+p.x);}
            if(c instanceof MotorMount m&&m.isMotorMount())len=Math.max(len,x+c.getLength()+Math.max(0,m.getMotorOverhang()));
        }
        if(len<=0)len=0.1;if(rmax<=0)rmax=0.01;
        float k=(float)Math.min((maxW-20)/len,(maxH-24)/(2*rmax));
        float W=(float)(len*k)+20,H=(float)(2*rmax*k)+24;
        var t=w.getDirectContent().createTemplate(W,H);
        float ox=10,oy=H/2;
        t.setLineWidth(0.6f);
        for(var c:all){
            if(c instanceof Rocket||c instanceof ComponentAssembly)continue;
            if(!config.isComponentActive(c))continue;
            var a=c.toAbsolute(Coordinate.NUL)[0];
            float x0=ox+(float)(a.x*k),yc=oy+(float)(a.y*k);
            if(c instanceof SymmetricComponent sc&&!(c.getParent() instanceof BodyTube)&&!(c instanceof InnerTube)){
                int n=60;double L=c.getLength();
                t.setColorFill(LIGHT);t.setColorStroke(INK);
                t.moveTo(x0,yc);
                for(int i=0;i<=n;i++){double x=L*i/n;t.lineTo(x0+(float)(x*k),yc+(float)(sc.getRadius(x)*k));}
                t.lineTo(x0+(float)(L*k),yc);
                for(int i=n;i>=0;i--){double x=L*i/n;t.lineTo(x0+(float)(x*k),yc-(float)(sc.getRadius(x)*k));}
                t.closePathFillStroke();
            }else if(c instanceof FinSet fs){
                // Fin instances are placed at the body surface; draw them from the parent's axis instead.
                yc=oy+(float)(c.getParent().toAbsolute(Coordinate.NUL)[0].y*k);
                double rb=body(fs);
                var pts=fs.getFinPoints();
                for(int i=0;i<fs.getFinCount();i++){
                    double th=fs.getBaseRotation()+2*Math.PI*i/fs.getFinCount();
                    double cs=Math.cos(th);
                    if(Math.abs(cs)<0.03)continue;
                    t.setColorFill(LIGHT);t.setColorStroke(INK);
                    t.moveTo(x0+(float)(pts[0].x*k),yc+(float)((rb+pts[0].y)*cs*k));
                    for(var p:pts)t.lineTo(x0+(float)(p.x*k),yc+(float)((rb+p.y)*cs*k));
                    t.closePathFillStroke();
                }
            }else if(c instanceof InnerTube||c instanceof RingComponent||c instanceof MassObject){
                double r=c instanceof RingComponent rc?rc.getOuterRadius():((c instanceof MassObject mo)?mo.getRadius():0);
                if(r<=0)continue;
                t.setColorStroke(SUB);t.setLineDash(2.5f,1.8f,0);t.setLineWidth(0.4f);
                t.rectangle(x0,yc-(float)(r*k),(float)(c.getLength()*k),(float)(2*r*k));t.stroke();
                t.setLineDash(0);t.setLineWidth(0.6f);
            }
        }
        // Motors in the selected configuration.
        for(var m:mounts(rocket)){
            var c=(RocketComponent)m;
            if(!config.isComponentActive(c))continue;
            var mc=m.getMotorConfig(config.getId());
            if(mc==null||mc.getMotor()==null)continue;
            var a=c.toAbsolute(Coordinate.NUL)[0];
            double aft=a.x+c.getLength()+m.getMotorOverhang(),ml=mc.getMotor().getLength(),mr=mc.getMotor().getDiameter()/2;
            t.setColorFill(MOTOR);t.setColorStroke(new BaseColor(0x9a,0x43,0x00));
            t.rectangle(ox+(float)((aft-ml)*k),oy+(float)((a.y-mr)*k),(float)(ml*k),(float)(2*mr*k));t.fillStroke();
        }
        // CG and CP markers.
        @SuppressWarnings("unchecked") var s=(Map<String,Object>)Assembly.summary(rocket,new ArrayList<>());
        Object cg=s.containsKey("launchCg")?s.get("launchCg"):s.get("cg"),cp=s.get("cp");
        float my=oy+(float)(rmax*k)+6;
        if(cg instanceof Number n){float x=ox+(float)(n.doubleValue()/1000*k);
            t.setColorStroke(ACCENT);t.setColorFill(BaseColor.WHITE);t.circle(x,my,4);t.fillStroke();
            t.setColorFill(ACCENT);t.moveTo(x,my);t.arc(x-4,my-4,x+4,my+4,0,90);t.closePath();t.fill();t.moveTo(x,my);t.arc(x-4,my-4,x+4,my+4,180,90);t.closePath();t.fill();
            t.setColorStroke(ACCENT);t.moveTo(x,my-4);t.lineTo(x,oy-(float)(rmax*k));t.setLineDash(1,2,0);t.stroke();t.setLineDash(0);}
        if(cp instanceof Number n){float x=ox+(float)(n.doubleValue()/1000*k);
            t.setColorStroke(RED);t.setColorFill(BaseColor.WHITE);t.circle(x,my,4);t.fillStroke();t.setColorFill(RED);t.circle(x,my,1.6f);t.fill();
            t.moveTo(x,my-4);t.lineTo(x,oy-(float)(rmax*k));t.setLineDash(1,2,0);t.stroke();t.setLineDash(0);}
        if(cg instanceof Number n)ColumnText.showTextAligned(t,Element.ALIGN_RIGHT,new Phrase("CG",font(7,Font.BOLD,ACCENT)),ox+(float)(n.doubleValue()/1000*k)-6,my-2.5f,0);
        if(cp instanceof Number n)ColumnText.showTextAligned(t,Element.ALIGN_LEFT,new Phrase("CP",font(7,Font.BOLD,RED)),ox+(float)(n.doubleValue()/1000*k)+6,my-2.5f,0);
        var img=Image.getInstance(t);img.setAlignment(Element.ALIGN_CENTER);
        return img;
    }
    static double body(FinSet f){
        var p=f.getParent();
        if(p instanceof BodyTube bt)return bt.getOuterRadius();
        if(p instanceof SymmetricComponent sc)return (sc.getForeRadius()+sc.getAftRadius())/2;
        return 0;
    }

    // ---------------- Parts detail ----------------
    static void parts(Document d,Rocket rocket) throws Exception {
        d.add(new Paragraph(rocket.getName()+": parts detail",H1));
        d.add(new Paragraph("Every part with its type, material, size and mass (overrides applied). Sizes in millimetres.",SMALL));
        rule(d);
        var t=table(new String[]{"Part","Type","Material","Size","Mass (g)"},new float[]{3.2f,2,2.2f,5,1.1f});
        double total=0;
        for(var c:Assembly.walk(rocket)){
            if(c instanceof Rocket)continue;
            int depth=0;for(var p=c.getParent();p!=null&&!(p instanceof Rocket);p=p.getParent())depth++;
            boolean stage=c instanceof ComponentAssembly;
            String material=mat(c);
            double mass=c.getMass()*1000;
            if(!stage)total+=mass;
            var name=cell("    ".repeat(Math.max(0,depth-1))+c.getName(),stage?BOLD:CELL,stage);
            t.addCell(name);t.addCell(cell(c.getComponentName(),CELL,stage));t.addCell(cell(material,CELL,stage));
            t.addCell(cell(size(c),CELL,stage));t.addCell(cell(stage?"":f(mass,2),CELL,stage));
        }
        t.addCell(cell("Total, without motors",BOLD,true));t.addCell(cell("",CELL,true));t.addCell(cell("",CELL,true));t.addCell(cell("",CELL,true));t.addCell(cell(f(total,1),BOLD,true));
        d.add(t);
    }
    static String size(RocketComponent c){
        if(c instanceof NoseCone n)return n.getShapeType().getName()+", length "+mm(n.getLength())+", base "+mm(2*n.getAftRadius())+", wall "+mm(n.getThickness())
            +(n.getShoulderLength()>0?", shoulder "+mm(2*n.getShoulderRadius())+" x "+mm(n.getShoulderLength()):"");
        if(c instanceof Transition tr)return tr.getShapeType().getName()+", length "+mm(tr.getLength())+", "+mm(2*tr.getForeRadius())+" to "+mm(2*tr.getAftRadius())+", wall "+mm(tr.getThickness());
        if(c instanceof BodyTube b)return mm(2*b.getOuterRadius())+" OD x "+mm(b.getLength())+", wall "+mm(b.getThickness())+(b.isMotorMount()?", motor mount":"");
        if(c instanceof InnerTube b)return mm(2*b.getOuterRadius())+" OD x "+mm(b.getLength())+", wall "+mm(b.getThickness())+(b.isMotorMount()?", motor mount":"");
        if(c instanceof TrapezoidFinSet f)return f.getFinCount()+" fins, root "+mm(f.getRootChord())+", tip "+mm(f.getTipChord())+", span "+mm(f.getHeight())+", sweep "+mm(f.getSweep())+", thick "+mm(f.getThickness());
        if(c instanceof FinSet f)return f.getFinCount()+" fins, "+f.getFinPoints().length+"-point outline, length "+mm(f.getLength())+", thick "+mm(f.getThickness());
        if(c instanceof RingComponent r)return mm(2*r.getOuterRadius())+" OD"+(r.getInnerRadius()>0?" / "+mm(2*r.getInnerRadius())+" ID":"")+" x "+mm(r.getLength());
        if(c instanceof Parachute p)return "diameter "+mm(p.getDiameter())+", Cd "+f(p.getCD(),2)+", lines "+p.getLineCount()+" x "+mm(p.getLineLength());
        if(c instanceof Streamer s)return mm(s.getStripLength())+" x "+mm(s.getStripWidth());
        if(c instanceof ShockCord s)return "cord length "+mm(s.getCordLength());
        if(c instanceof MassObject m)return "packed "+mm(2*m.getRadius())+" x "+mm(m.getLength());
        if(c instanceof LaunchLug l)return mm(2*l.getOuterRadius())+" OD x "+mm(l.getLength());
        if(c instanceof RailButton r)return mm(r.getOuterDiameter())+" OD, height "+mm(r.getTotalHeight());
        return c.getLength()>0?"length "+mm(c.getLength()):"";
    }

    // ---------------- Templates (1:1) ----------------
    record Piece(String title,String note,double w,double h,Consumer<PdfContentByte> draw){}  // w, h in mm; draw in mm with origin bottom-left

    static void templates(Document d,PdfWriter w,Rocket rocket) throws Exception {
        var pieces=new ArrayList<Piece>();
        for(var c:Assembly.walk(rocket)){
            if(c instanceof FinSet fs)pieces.add(fin(fs));
            else if(c instanceof RingComponent r&&!(c instanceof InnerTube)&&!(c instanceof BodyTube)&&r.getOuterRadius()>0)pieces.add(ring(r));
            else if(c instanceof NoseCone n)pieces.add(nose(n));
            else if(c instanceof Transition tr&&Math.max(tr.getForeRadius(),tr.getAftRadius())>0)pieces.add(wrap(tr));
        }
        d.add(new Paragraph(rocket.getName()+": cutting templates",H1));
        d.add(new Paragraph("Print at 100 % (\"actual size\"), then check the 50 mm bar on each page. Solid lines: cut. Dashed: fold, glue or tab lines.",SMALL));
        if(pieces.isEmpty()){d.add(new Paragraph("This design has no fins, rings, nose cone or transitions to template.",BODY));return;}
        flow(d,w,pieces,d.getPageSize().getHeight()-d.topMargin()-70);
    }
    static Piece fin(FinSet f){
        var pts=f.getFinPoints();var tab=f.getTabHeight()>0?f.getTabPoints():new Coordinate[0];
        double x0=0,x1=0,y0=0,y1=0;
        for(var p:pts){x0=Math.min(x0,p.x);x1=Math.max(x1,p.x);y1=Math.max(y1,p.y);y0=Math.min(y0,p.y);}
        for(var p:tab){x0=Math.min(x0,p.x);x1=Math.max(x1,p.x);y0=Math.min(y0,p.y);}
        final double X0=x0,Y0=y0;
        return new Piece("Fin: "+f.getName()+"  (cut "+f.getFinCount()+")","thickness "+mm(f.getThickness())+" mm, "+mat(f)+(tab.length>0?"; tab below the dashed root line":""),
            (x1-x0)*1000,(y1-y0)*1000,cb->{
                cb.moveTo((float)((pts[0].x-X0)*1000),(float)((pts[0].y-Y0)*1000));
                for(var p:pts)cb.lineTo((float)((p.x-X0)*1000),(float)((p.y-Y0)*1000));
                if(tab.length>0){
                    cb.stroke();
                    cb.moveTo((float)((tab[0].x-X0)*1000),(float)((tab[0].y-Y0)*1000));
                    for(var p:tab)cb.lineTo((float)((p.x-X0)*1000),(float)((p.y-Y0)*1000));
                    cb.stroke();
                    cb.setLineDash(2,1.5f,0);cb.moveTo((float)((pts[0].x-X0)*1000),(float)(-Y0*1000));cb.lineTo((float)((pts[pts.length-1].x-X0)*1000),(float)(-Y0*1000));cb.stroke();cb.setLineDash(0);
                }else cb.closePathStroke();
            });
    }
    static Piece ring(RingComponent r){
        double R=r.getOuterRadius()*1000,ri=r.getInnerRadius()*1000;
        return new Piece(r.getComponentName()+": "+r.getName(),mm(2*r.getOuterRadius())+" OD"+(ri>0?" / "+mm(2*r.getInnerRadius())+" ID":"")+", "+mm(r.getLength())+" thick, "+mat(r),
            2*R,2*R,cb->{
                cb.circle((float)R,(float)R,(float)R);cb.stroke();
                if(ri>0){cb.circle((float)R,(float)R,(float)ri);cb.stroke();}
                cb.setLineWidth(0.15f);float c=(float)R;cb.moveTo(c-2,c);cb.lineTo(c+2,c);cb.moveTo(c,c-2);cb.lineTo(c,c+2);cb.stroke();cb.setLineWidth(0.25f);
            });
    }
    static Piece nose(NoseCone n){
        double L=n.getLength()*1000,R=n.getAftRadius()*1000,sl=n.getShoulderLength()*1000,sr=n.getShoulderRadius()*1000;
        boolean flip=n.isFlipped();
        return new Piece("Nose cone profile: "+n.getName(),n.getShapeType().getName()+", for shaping or checking; the dashed line is the axis"+(sl>0?", shoulder at the base":""),
            L+sl,Math.max(R,sr),cb->{
                int k=80;
                cb.moveTo(0,0);
                for(int i=0;i<=k;i++){double x=L*i/k;double r=n.getRadius(flip?L/1000-x/1000:x/1000)*1000;cb.lineTo((float)x,(float)r);}
                if(sl>0){cb.lineTo((float)L,(float)sr);cb.lineTo((float)(L+sl),(float)sr);cb.lineTo((float)(L+sl),0);}else cb.lineTo((float)L,0);
                cb.stroke();
                cb.setLineDash(2,1.5f,0);cb.moveTo(0,0);cb.lineTo((float)(L+sl),0);cb.stroke();cb.setLineDash(0);
            });
    }
    /** Flat pattern of the transition's conical shell, with a glue tab. Other shapes are approximated by the cone. */
    static Piece wrap(Transition t){
        double L=t.getLength()*1000,r1=Math.max(t.getForeRadius(),t.getAftRadius())*1000,r2=Math.min(t.getForeRadius(),t.getAftRadius())*1000;
        String shape=t.getShapeType()==Transition.Shape.CONICAL?"conical":"conical approximation of the "+t.getShapeType().getName().toLowerCase(Locale.ROOT)+" shape";
        if(r1-r2<0.2){
            double c=2*Math.PI*r1;
            return new Piece("Wrap: "+t.getName(),"straight tube wrap, "+shape+"; 8 mm glue tab dashed",c+8,L,cb->{
                cb.rectangle(0,0,(float)c,(float)L);cb.stroke();
                cb.setLineDash(2,1.5f,0);cb.moveTo((float)c,0);cb.lineTo((float)(c+8),2);cb.lineTo((float)(c+8),(float)L-2);cb.lineTo((float)c,(float)L);cb.stroke();cb.setLineDash(0);});
        }
        double s=Math.hypot(L,r1-r2),Ro=s*r1/(r1-r2),Ri=Ro-s,th=2*Math.PI*r1/Ro,tab=8/Ro;
        // Bounding box of the annular sector from -tab to th.
        double xmin=1e9,xmax=-1e9,ymin=1e9,ymax=-1e9;
        for(int i=0;i<=200;i++){double a=-tab+(th+tab)*i/200;for(double r:new double[]{Ri,Ro}){double x=r*Math.cos(a),y=r*Math.sin(a);xmin=Math.min(xmin,x);xmax=Math.max(xmax,x);ymin=Math.min(ymin,y);ymax=Math.max(ymax,y);}}
        final double X=xmin,Y=ymin;
        return new Piece("Shell wrap: "+t.getName(),shape+", "+mm(2*t.getForeRadius())+" to "+mm(2*t.getAftRadius())+" mm over "+mm(t.getLength())+" mm; glue tab dashed",
            xmax-xmin,ymax-ymin,cb->{
                int n=120;
                cb.moveTo((float)(Ro-X),(float)(-Y));
                for(int i=0;i<=n;i++){double a=th*i/n;cb.lineTo((float)(Ro*Math.cos(a)-X),(float)(Ro*Math.sin(a)-Y));}
                cb.lineTo((float)(Ri*Math.cos(th)-X),(float)(Ri*Math.sin(th)-Y));
                for(int i=n;i>=0;i--){double a=th*i/n;cb.lineTo((float)(Ri*Math.cos(a)-X),(float)(Ri*Math.sin(a)-Y));}
                cb.closePathStroke();
                cb.setLineDash(2,1.5f,0);
                cb.moveTo((float)(Ro-X),(float)(-Y));
                for(int i=0;i<=20;i++){double a=-tab*i/20;cb.lineTo((float)(Ro*Math.cos(a)-X),(float)(Ro*Math.sin(a)-Y));}
                cb.lineTo((float)(Ri*Math.cos(-tab)-X),(float)(Ri*Math.sin(-tab)-Y));
                cb.lineTo((float)(Ri-X),(float)(-Y));cb.stroke();cb.setLineDash(0);
            });
    }
    static String mat(RocketComponent c){
        if(c instanceof StructuralComponent s)return clean(s.getMaterial().getName());
        if(c instanceof ExternalComponent e)return clean(e.getMaterial().getName());
        if(c instanceof RecoveryDevice r)return clean(r.getMaterial().getName());
        return "";
    }
    /** Material names from some files arrive as untranslated keys, e.g. "[material:Aircraft plywood (LOC)]". */
    static String clean(String s){return s!=null&&s.startsWith("[material:")&&s.endsWith("]")?s.substring(10,s.length()-1):s;}

    /** Places pieces left to right, top to bottom; a piece larger than the page is scaled down and says so in red. */
    static void flow(Document d,PdfWriter w,List<Piece> pieces,float startTop) throws Exception {
        var page=d.getPageSize();
        float left=d.leftMargin(),right=page.getWidth()-d.rightMargin(),bottom=d.bottomMargin()+26,top=startTop;
        float x=left,y=top,rowH=0,gap=10;
        float pageTop=page.getHeight()-d.topMargin();
        var cb=w.getDirectContent();
        bar(cb,left,d.bottomMargin()+6);
        for(var p:pieces){
            float label=22;
            float availW=right-left,availH=pageTop-bottom-label;
            float scale=(float)Math.min(1,Math.min(availW/(p.w*MM),availH/(p.h*MM)));
            float pw=(float)(p.w*MM*scale),ph=(float)(p.h*MM*scale)+label;
            if(x+Math.max(pw,150)>right+0.1f){x=left;y-=rowH+gap;rowH=0;}
            if(y-ph<bottom){d.newPage();y=pageTop;x=left;rowH=0;bar(cb,left,d.bottomMargin()+6);}
            ColumnText.showTextAligned(cb,Element.ALIGN_LEFT,new Phrase(p.title,BOLD),x,y-8,0);
            ColumnText.showTextAligned(cb,Element.ALIGN_LEFT,new Phrase(scale<0.999f?"NOT 1:1: scaled to "+Math.round(scale*100)+" % to fit the page":p.note,scale<0.999f?font(7,Font.BOLD,RED):SMALL),x,y-17,0);
            cb.saveState();
            cb.concatCTM(MM*scale,0,0,MM*scale,x,y-ph);
            cb.setLineWidth(0.25f/scale);cb.setColorStroke(INK);
            p.draw.accept(cb);
            cb.restoreState();
            x+=Math.max(pw,150)+gap;rowH=Math.max(rowH,ph);
        }
    }
    static void bar(PdfContentByte cb,float x,float y){
        cb.saveState();cb.setColorStroke(INK);cb.setLineWidth(0.6f);
        float L=50*MM;cb.moveTo(x,y);cb.lineTo(x+L,y);for(int i=0;i<=5;i++){cb.moveTo(x+i*10*MM,y);cb.lineTo(x+i*10*MM,y+(i%5==0?5:3));}cb.stroke();cb.restoreState();
        ColumnText.showTextAligned(cb,Element.ALIGN_LEFT,new Phrase("50 mm: check this bar after printing",SMALL),x+L+6,y,0);
    }

    // ---------------- Fin marking guide ----------------
    static void guide(Document d,PdfWriter w,Rocket rocket) throws Exception {
        var pieces=new ArrayList<Piece>();
        for(var c:Assembly.walk(rocket)){
            if(!(c instanceof BodyTube tube))continue;
            var marks=new ArrayList<double[]>();var names=new ArrayList<String>();
            for(var ch:tube.getChildren()){
                long sets=tube.getChildren().stream().filter(x->x instanceof FinSet).count();
                if(ch instanceof FinSet fs)for(int i=0;i<fs.getFinCount();i++){marks.add(new double[]{fs.getBaseRotation()+2*Math.PI*i/fs.getFinCount()});names.add((sets>1?fs.getName()+", fin ":"Fin ")+(i+1));}
                else if(ch instanceof LaunchLug l){marks.add(new double[]{l.getAngleOffset()});names.add(l.getName());}
                else if(ch instanceof RailButton rb){marks.add(new double[]{rb.getAngleOffset()});names.add(rb.getName());}
            }
            if(marks.isEmpty())continue;
            double circ=2*Math.PI*tube.getOuterRadius()*1000,H=30;
            pieces.add(new Piece("Marking guide: "+tube.getName(),"wrap round the tube ("+f(circ,1)+" mm); ends meet at the left edge",circ,H,cb->{
                cb.rectangle(0,0,(float)circ,(float)H);cb.stroke();
                for(int i=0;i<marks.size();i++){
                    double a=((marks.get(i)[0]%(2*Math.PI))+2*Math.PI)%(2*Math.PI);
                    float x=(float)(a/(2*Math.PI)*circ);
                    cb.moveTo(x,0);cb.lineTo(x,(float)H);cb.stroke();
                    cb.saveState();cb.beginText();cb.setFontAndSize(fontBase(),2.6f);cb.setColorFill(INK);
                    cb.showTextAligned(PdfContentByte.ALIGN_LEFT,names.get(i),x+0.8f,(float)H-4-(i%3)*3.2f,0);cb.endText();cb.restoreState();
                }
            }));
        }
        d.add(new Paragraph(rocket.getName()+": fin marking guide",H1));
        d.add(new Paragraph("Cut out each strip, wrap it round its tube and mark the lines: fin roots, launch lugs and rail buttons at their angles.",SMALL));
        if(pieces.isEmpty()){d.add(new Paragraph("No body tube carries fins, launch lugs or rail buttons.",BODY));return;}
        flow(d,w,pieces,d.getPageSize().getHeight()-d.topMargin()-70);
    }
    static BaseFont base;
    static BaseFont fontBase(){
        try{if(base==null)base=BaseFont.createFont(BaseFont.HELVETICA,BaseFont.WINANSI,false);}catch(Exception e){throw new RuntimeException(e);}
        return base;
    }

    // ---------------- Table helpers ----------------
    static Paragraph heading(String s){var p=new Paragraph(s,H2);p.setSpacingBefore(8);p.setSpacingAfter(4);return p;}
    static void rule(Document d) throws DocumentException {
        var t=new PdfPTable(1);t.setWidthPercentage(100);t.setSpacingBefore(4);t.setSpacingAfter(6);
        var c=new PdfPCell();c.setBorder(Rectangle.BOTTOM);c.setBorderColor(ACCENT);c.setBorderWidth(1.2f);c.setFixedHeight(2);t.addCell(c);d.add(t);
    }
    static PdfPTable table(String[] heads,float[] widths) throws DocumentException {
        var t=new PdfPTable(widths);t.setWidthPercentage(100);t.setHeaderRows(1);t.setSpacingAfter(6);
        for(var h:heads){var c=cell(h,HEAD,false);c.setBorder(Rectangle.BOTTOM);c.setBorderColor(RULE);t.addCell(c);}
        return t;
    }
    static void row(PdfPTable t,String... v){for(var s:v)t.addCell(cell(s,CELL,false));}
    static PdfPCell cell(String s,Font f,boolean shade){
        var c=new PdfPCell(new Phrase(s==null?"":s,f));c.setBorder(Rectangle.BOTTOM);c.setBorderColor(LIGHT);c.setPadding(3);
        if(shade)c.setBackgroundColor(LIGHT);
        return c;
    }
}
