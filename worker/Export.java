import com.google.gson.*;
import java.io.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/**
 * 3D model export (op "export3d"): the parts as the app draws them, one named object per part with its colour.
 * The host sends each part's triangles in scene millimetres (Y up); this writes binary FBX 7.4 (which Blender,
 * Unity, Unreal, Maya and 3ds Max read) or OBJ with an MTL file. Vertices are merged per part and given smooth
 * normals within 35 degrees, so revolved surfaces look round and sharp edges stay sharp.
 */
final class Export {
    record Mesh(String name,double[] colour,double opacity,double[] points,int[] index,double[] normals){}

    static Object run(JsonObject q) throws Exception {
        String path=q.get("path").getAsString(),format=q.get("format").getAsString();
        var meshes=new ArrayList<Mesh>();
        var names=new HashMap<String,Integer>();
        int triangles=0;
        for(var e:q.getAsJsonArray("parts")){
            var p=e.getAsJsonObject();
            var t=p.getAsJsonArray("tris");
            if(t.size()<9)continue;
            double[] raw=new double[t.size()];
            for(int i=0;i<raw.length;i++)raw[i]=t.get(i).getAsDouble();
            String base=clean(p.has("name")?p.get("name").getAsString():"Part");
            int n=names.merge(base,1,Integer::sum);
            double[] c={0.85,0.88,0.94};
            if(p.has("colour")){var a=p.getAsJsonArray("colour");for(int i=0;i<3;i++)c[i]=a.get(i).getAsDouble();}
            double op=p.has("opacity")?p.get("opacity").getAsDouble():1;
            var mesh=weld(n>1?base+" "+n:base,c,op,raw);
            if(mesh.index.length==0)continue;
            meshes.add(mesh);triangles+=mesh.index.length/3;
        }
        if(meshes.isEmpty())throw new IOException("Nothing to export: add parts to the design first.");
        var files=new ArrayList<String>();
        if(format.equals("fbx")){write(path,fbx(meshes));files.add(path);}
        else if(format.equals("obj")){
            String mtl=path.replaceAll("(?i)\\.obj$","")+".mtl";
            var o=obj(meshes,Paths.get(mtl).getFileName().toString());
            write(path,o[0]);write(mtl,o[1]);files.add(path);files.add(mtl);
        }else throw new IOException("Use an .fbx or .obj filename.");
        return Engine.map("files",files,"objects",meshes.size(),"triangles",triangles,"format",format);
    }

    static String clean(String s){s=s.replaceAll("[\\x00-\\x1f]","").trim();return s.isEmpty()?"Part":s;}
    static void write(String path,byte[] data) throws IOException {
        var target=Paths.get(path);var tmp=target.resolveSibling(target.getFileName()+".tmp");
        Files.write(tmp,data);Files.move(tmp,target,StandardCopyOption.REPLACE_EXISTING,StandardCopyOption.ATOMIC_MOVE);
    }

    /** Merges equal points (to 1 µm) and gives each corner the average normal of the faces around it within 35°. */
    static Mesh weld(String name,double[] colour,double opacity,double[] t){
        int corners=t.length/3;
        var key=new HashMap<String,Integer>();
        var pts=new ArrayList<double[]>();
        int[] index=new int[corners];
        for(int i=0;i<corners;i++){
            double x=t[3*i],y=t[3*i+1],z=t[3*i+2];
            String k=Math.round(x*1000)+","+Math.round(y*1000)+","+Math.round(z*1000);
            Integer at=key.get(k);
            if(at==null){at=pts.size();key.put(k,at);pts.add(new double[]{x,y,z});}
            index[i]=at;
        }
        // Drop triangles that collapse once points are merged (a ring shrinking to a tip or a closed end).
        int kept=0;
        for(int f=0;f<corners/3;f++){
            int a=index[3*f],b=index[3*f+1],c=index[3*f+2];
            if(a==b||b==c||a==c)continue;
            index[3*kept]=a;index[3*kept+1]=b;index[3*kept+2]=c;kept++;
        }
        index=Arrays.copyOf(index,3*kept);corners=3*kept;
        int faces=kept;
        double[] fn=new double[faces*3];
        var around=new ArrayList<List<Integer>>();for(int i=0;i<pts.size();i++)around.add(new ArrayList<>());
        for(int f=0;f<faces;f++){
            double[] a=pts.get(index[3*f]),b=pts.get(index[3*f+1]),c=pts.get(index[3*f+2]);
            double ux=b[0]-a[0],uy=b[1]-a[1],uz=b[2]-a[2],vx=c[0]-a[0],vy=c[1]-a[1],vz=c[2]-a[2];
            double nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx,l=Math.sqrt(nx*nx+ny*ny+nz*nz);
            if(l>0){fn[3*f]=nx/l;fn[3*f+1]=ny/l;fn[3*f+2]=nz/l;}
            for(int k=0;k<3;k++)around.get(index[3*f+k]).add(f);
        }
        double cos=Math.cos(Math.toRadians(35));
        double[] normals=new double[corners*3];
        for(int i=0;i<corners;i++){
            int f=i/3;double sx=0,sy=0,sz=0;
            for(int g:around.get(index[i])){
                double d=fn[3*f]*fn[3*g]+fn[3*f+1]*fn[3*g+1]+fn[3*f+2]*fn[3*g+2];
                if(d>=cos){sx+=fn[3*g];sy+=fn[3*g+1];sz+=fn[3*g+2];}
            }
            double l=Math.sqrt(sx*sx+sy*sy+sz*sz);
            if(l==0){sx=fn[3*f];sy=fn[3*f+1];sz=fn[3*f+2];l=1;}
            normals[3*i]=sx/l;normals[3*i+1]=sy/l;normals[3*i+2]=sz/l;
        }
        double[] points=new double[pts.size()*3];
        for(int i=0;i<pts.size();i++)System.arraycopy(pts.get(i),0,points,3*i,3);
        return new Mesh(name,colour,opacity,points,index,normals);
    }

    // ---------------- OBJ + MTL (metres) ----------------
    static byte[][] obj(List<Mesh> meshes,String mtlName){
        var o=new StringBuilder("# APOGEE 3D model, metres, Y up\nmtllib ").append(mtlName).append('\n');
        var m=new StringBuilder("# APOGEE materials\n");
        int v0=1,n0=1;
        for(int k=0;k<meshes.size();k++){
            var g=meshes.get(k);String mat="m"+k;
            m.append("newmtl ").append(mat).append(String.format(Locale.ROOT,"\nKd %.4f %.4f %.4f\nKa 0 0 0\nKs 0.1 0.1 0.1\nNs 30\nd %.3f\n",g.colour[0],g.colour[1],g.colour[2],g.opacity));
            o.append("o ").append(g.name).append("\nusemtl ").append(mat).append('\n');
            for(int i=0;i<g.points.length;i+=3)o.append(String.format(Locale.ROOT,"v %.6f %.6f %.6f\n",g.points[i]/1000,g.points[i+1]/1000,g.points[i+2]/1000));
            for(int i=0;i<g.normals.length;i+=3)o.append(String.format(Locale.ROOT,"vn %.5f %.5f %.5f\n",g.normals[i],g.normals[i+1],g.normals[i+2]));
            for(int i=0;i<g.index.length;i+=3){
                o.append('f');
                for(int c=0;c<3;c++)o.append(' ').append(v0+g.index[i+c]).append("//").append(n0+i+c);
                o.append('\n');
            }
            v0+=g.points.length/3;n0+=g.index.length;
        }
        return new byte[][]{o.toString().getBytes(StandardCharsets.UTF_8),m.toString().getBytes(StandardCharsets.UTF_8)};
    }

    // ---------------- Binary FBX 7.4 (centimetres, Y up) ----------------
    /** One FBX node: name, properties, children. */
    static final class N {
        final String name;final List<Object> props=new ArrayList<>();final List<N> kids=new ArrayList<>();
        N(String name,Object... p){this.name=name;props.addAll(Arrays.asList(p));}
        N add(N n){kids.add(n);return this;}
        N kid(String name,Object... p){var n=new N(name,p);kids.add(n);return n;}
    }
    record P70(String name,String type,String label,String flags,Object... values){}
    static N props70(P70... list){
        var n=new N("Properties70");
        for(var p:list){var all=new ArrayList<Object>(List.of(p.name,p.type,p.label,p.flags));all.addAll(Arrays.asList(p.values));n.add(new N("P",all.toArray()));}
        return n;
    }

    static byte[] fbx(List<Mesh> meshes) throws IOException {
        var top=new ArrayList<N>();
        var header=new N("FBXHeaderExtension");
        header.kid("FBXHeaderVersion",1003);header.kid("FBXVersion",7400);header.kid("EncryptionType",0);
        var stamp=header.kid("CreationTimeStamp");
        stamp.kid("Version",1000);for(String f:new String[]{"Year","Month","Day","Hour","Minute","Second","Millisecond"})stamp.kid(f,f.equals("Year")?1970:f.equals("Month")||f.equals("Day")?1:f.equals("Hour")?10:0);
        header.kid("Creator","APOGEE (FBX SDK/FBX Plugins version 2013.3)");
        top.add(header);
        // FileId, CreationTime and the footer ID are a matched set that Autodesk readers check.
        top.add(new N("FileId",(Object)new byte[]{0x28,(byte)0xb3,0x2a,(byte)0xeb,(byte)0xb6,0x24,(byte)0xcc,(byte)0xc2,(byte)0xbf,(byte)0xc8,(byte)0xb0,0x2a,(byte)0xa9,0x2b,(byte)0xfc,(byte)0xf1}));
        top.add(new N("CreationTime","1970-01-01 10:00:00:000"));
        top.add(new N("Creator","APOGEE (FBX SDK/FBX Plugins version 2013.3)"));
        var global=new N("GlobalSettings");global.kid("Version",1000);
        global.add(props70(new P70("UpAxis","int","Integer","",1),new P70("UpAxisSign","int","Integer","",1),new P70("FrontAxis","int","Integer","",2),
            new P70("FrontAxisSign","int","Integer","",1),new P70("CoordAxis","int","Integer","",0),new P70("CoordAxisSign","int","Integer","",1),
            new P70("OriginalUpAxis","int","Integer","",1),new P70("OriginalUpAxisSign","int","Integer","",1),
            new P70("UnitScaleFactor","double","Number","",1.0),new P70("OriginalUnitScaleFactor","double","Number","",1.0)));
        top.add(global);
        var docs=new N("Documents");docs.kid("Count",1);
        var doc=docs.kid("Document",1000000000L,"","Scene");doc.add(props70(new P70("SourceObject","object","","")));doc.kid("RootNode",0L);
        top.add(docs);top.add(new N("References"));
        var defs=new N("Definitions");defs.kid("Version",100);defs.kid("Count",1+3*meshes.size());
        defs.kid("ObjectType","GlobalSettings").kid("Count",1);
        defs.kid("ObjectType","Model").kid("Count",meshes.size());
        defs.kid("ObjectType","Geometry").kid("Count",meshes.size());
        defs.kid("ObjectType","Material").kid("Count",meshes.size());
        top.add(defs);
        var objects=new N("Objects");var links=new N("Connections");
        long id=2000000000L;
        for(var g:meshes){
            long geo=id++,model=id++,mat=id++;
            var geom=objects.kid("Geometry",geo,g.name+"\u0000\u0001Geometry","Mesh");
            double[] v=new double[g.points.length];for(int i=0;i<v.length;i++)v[i]=g.points[i]/10;   // mm to cm
            int[] poly=g.index.clone();for(int i=2;i<poly.length;i+=3)poly[i]=-poly[i]-1;
            geom.kid("Vertices",(Object)v);geom.kid("PolygonVertexIndex",(Object)poly);geom.kid("GeometryVersion",124);
            var ln=geom.kid("LayerElementNormal",0);ln.kid("Version",101);ln.kid("Name","");
            ln.kid("MappingInformationType","ByPolygonVertex");ln.kid("ReferenceInformationType","Direct");ln.kid("Normals",(Object)g.normals.clone());
            var lm=geom.kid("LayerElementMaterial",0);lm.kid("Version",101);lm.kid("Name","");
            lm.kid("MappingInformationType","AllSame");lm.kid("ReferenceInformationType","IndexToDirect");lm.kid("Materials",(Object)new int[]{0});
            var layer=geom.kid("Layer",0);layer.kid("Version",100);
            var e1=layer.kid("LayerElement");e1.kid("Type","LayerElementNormal");e1.kid("TypedIndex",0);
            var e2=layer.kid("LayerElement");e2.kid("Type","LayerElementMaterial");e2.kid("TypedIndex",0);
            var m=objects.kid("Model",model,g.name+"\u0000\u0001Model","Mesh");m.kid("Version",232);
            m.add(props70(new P70("DefaultAttributeIndex","int","Integer","",0)));m.kid("Shading",true);m.kid("Culling","CullingOff");
            var ma=objects.kid("Material",mat,g.name+"\u0000\u0001Material","");ma.kid("Version",102);ma.kid("ShadingModel","phong");ma.kid("MultiLayer",0);
            double[] c=g.colour;
            ma.add(props70(new P70("DiffuseColor","Color","","A",c[0],c[1],c[2]),new P70("DiffuseFactor","Number","","A",1.0),
                new P70("SpecularColor","Color","","A",0.2,0.2,0.2),new P70("Shininess","Number","","A",20.0),
                new P70("Opacity","Number","","A",g.opacity),new P70("TransparencyFactor","Number","","A",1-g.opacity)));
            links.kid("C","OO",model,0L);links.kid("C","OO",geo,model);links.kid("C","OO",mat,model);
        }
        top.add(objects);top.add(links);
        var out=new Out();
        out.write("Kaydara FBX Binary  ".getBytes(StandardCharsets.US_ASCII));out.write(new byte[]{0,0x1a,0});
        out.write(le(7400));
        for(var n:top)node(out,n);
        out.write(new byte[13]);   // end of the top-level list
        out.write(new byte[]{(byte)0xfa,(byte)0xbc,(byte)0xab,0x09,(byte)0xd0,(byte)0xc8,(byte)0xd4,0x66,(byte)0xb1,0x76,(byte)0xfb,(byte)0x83,0x1c,(byte)0xf7,0x26,0x7e});
        int pad=(16-(out.size()%16))%16;if(pad==0)pad=16;out.write(new byte[pad]);
        out.write(new byte[4]);out.write(le(7400));out.write(new byte[120]);
        out.write(new byte[]{(byte)0xf8,0x5a,(byte)0x8c,0x6a,(byte)0xde,(byte)0xf5,(byte)0xd9,0x7e,(byte)0xec,(byte)0xe9,0x0c,(byte)0xe3,0x75,(byte)0x8f,0x29,0x0b});
        return out.toByteArray();
    }
    static byte[] le(int v){return ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(v).array();}
    static void node(ByteArrayOutputStream out,N n) throws IOException {
        var props=new ByteArrayOutputStream();
        for(var p:n.props)prop(props,p);
        byte[] name=n.name.getBytes(StandardCharsets.US_ASCII);
        int start=out.size();
        out.write(new byte[12]);out.write(name.length);out.write(name);
        props.writeTo(out);
        if(!n.kids.isEmpty()){for(var k:n.kids)node(out,k);out.write(new byte[13]);}
        ((Out)out).patch(start,ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putInt(out.size()).putInt(n.props.size()).putInt(props.size()).array());
    }
    /** A byte buffer whose node headers are filled in once the node's length is known. */
    static final class Out extends ByteArrayOutputStream {void patch(int at,byte[] b){System.arraycopy(b,0,buf,at,b.length);}}
    static void prop(ByteArrayOutputStream o,Object p) throws IOException {
        var b=ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN);
        if(p instanceof Boolean v){o.write('C');o.write(v?1:0);}
        else if(p instanceof Integer v){o.write('I');o.write(b.putInt(v).array(),0,4);}
        else if(p instanceof Long v){o.write('L');o.write(b.putLong(v).array(),0,8);}
        else if(p instanceof Double v){o.write('D');o.write(b.putDouble(v).array(),0,8);}
        else if(p instanceof String v){byte[] s=v.getBytes(StandardCharsets.UTF_8);o.write('S');o.write(le(s.length));o.write(s);}
        else if(p instanceof byte[] v){o.write('R');o.write(le(v.length));o.write(v);}
        else if(p instanceof double[] v){
            var a=ByteBuffer.allocate(v.length*8).order(ByteOrder.LITTLE_ENDIAN);for(double d:v)a.putDouble(d);
            o.write('d');o.write(le(v.length));o.write(le(0));o.write(le(v.length*8));o.write(a.array());
        }else if(p instanceof int[] v){
            var a=ByteBuffer.allocate(v.length*4).order(ByteOrder.LITTLE_ENDIAN);for(int d:v)a.putInt(d);
            o.write('i');o.write(le(v.length));o.write(le(0));o.write(le(v.length*4));o.write(a.array());
        }else throw new IOException("FBX property type "+p.getClass());
    }
}
