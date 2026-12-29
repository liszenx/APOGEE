"""3D export: FBX (binary 7.4) and OBJ+MTL of the parts as drawn, one named, coloured object per part. Checked by a strict reader here and, when Blender is installed, by importing both into Blender.
Usage: python tests/export3d.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QObject,QMetaObject
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionExportTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/export-recovery.aerion'
b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('initialFile',QUrl())
warnings=[]
e.warnings.connect(lambda ws:[warnings.append(x.toString()) or print('QML',x.toString()) for x in ws])
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
assert e.rootObjects(),'QML failed to load'
w=e.rootObjects()[0]
w.resize(1440,900)
import struct,subprocess,glob,json
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
replies=[]
b.auxiliary.connect(lambda kind,data:kind=='export3d' and replies.append(js(data)))
def wait(cond,what,tries=60):
    for _ in range(tries):
        if cond():return
        yield 'timer'
    raise AssertionError('timed out: '+what)
def read_fbx(path):
    data=open(path,'rb').read()
    assert data[:23]==b'Kaydara FBX Binary  \x00\x1a\x00' and struct.unpack('<I',data[23:27])[0]==7400
    def props(o,n):
        out=[]
        for _ in range(n):
            t=chr(data[o]);o+=1
            if t=='C':out.append(bool(data[o]));o+=1
            elif t=='I':out.append(struct.unpack_from('<i',data,o)[0]);o+=4
            elif t=='L':out.append(struct.unpack_from('<q',data,o)[0]);o+=8
            elif t=='D':out.append(struct.unpack_from('<d',data,o)[0]);o+=8
            elif t in 'SR':l=struct.unpack_from('<I',data,o)[0];o+=4;out.append(data[o:o+l]);o+=l
            elif t in 'di':
                n_,enc,cl=struct.unpack_from('<III',data,o);o+=12;assert enc==0 and cl==n_*(8 if t=='d' else 4)
                out.append(list(struct.unpack_from('<%d%s'%(n_,'d' if t=='d' else 'i'),data,o)));o+=cl
            else:raise AssertionError('type '+t)
        return out,o
    def node(o):
        end,n,plen,nl=struct.unpack_from('<IIIB',data,o)
        if end==0:return None,o+13
        name=data[o+13:o+13+nl].decode();p,po=props(o+13+nl,n);assert po==o+13+nl+plen,name
        kids=[];c=po
        while c<end:
            k,c=node(c)
            if k is None:break
            kids.append(k)
        assert c==end,(name,c,end)
        return dict(name=name,props=p,kids=kids),end
    o=27;top=[]
    while True:
        n,o=node(o)
        if n is None:break
        top.append(n)
    assert data[-16:]==bytes.fromhex('f85a8c6adef5d97eece90ce3758f290b')
    return {n['name']:n for n in top}
def kids(n,name):return [k for k in n['kids'] if k['name']==name]
root_dir=root
def check():
    yield from wait(lambda:not b.busy and b.model.get('components'),'start')
    b.example('Two stage high power rocket.ork')
    yield from wait(lambda:not b.busy and len(b.model.get('components',[]))>5,'example')
    yield 'timer'
    parts=js(w.exportParts())
    assert len(parts)>=8 and all(p['name'] for p in parts),[p['name'] for p in parts]
    fbx=root_dir/'build/export-test.fbx';obj=root_dir/'build/export-test.obj'
    for f in (fbx,obj,obj.with_suffix('.mtl')):f.unlink(missing_ok=True)
    b.exportModel(QUrl.fromLocalFile(str(fbx)),parts)
    yield from wait(lambda:len(replies)==1 and not b.busy,'fbx written')
    r=replies[0];assert r['format']=='fbx' and r['objects']>=8 and r['triangles']>1000,r
    doc=read_fbx(fbx)
    geoms=kids(doc['Objects'],'Geometry');models=kids(doc['Objects'],'Model');mats=kids(doc['Objects'],'Material')
    assert len(geoms)==len(models)==len(mats)==r['objects'],(len(geoms),len(models),len(mats))
    tri=0
    for g in geoms:
        v=kids(g,'Vertices')[0]['props'][0];idx=kids(g,'PolygonVertexIndex')[0]['props'][0]
        nv=len(v)//3;assert len(idx)%3==0 and all(i<0 for i in idx[2::3]) and max(max(i,-i-1) for i in idx)<nv
        normals=kids(kids(g,'LayerElementNormal')[0],'Normals')[0]['props'][0];assert len(normals)==3*len(idx)
        tri+=len(idx)//3
    assert tri==r['triangles'],(tri,r['triangles'])
    assert len(kids(doc['Connections'],'C'))==3*r['objects']
    b.exportModel(QUrl.fromLocalFile(str(obj)),parts)
    yield from wait(lambda:len(replies)==2 and not b.busy,'obj written')
    text=obj.read_text();mtl=obj.with_suffix('.mtl').read_text()
    nv=text.count('\nv ');faces=[l for l in text.splitlines() if l.startswith('f ')]
    assert len(faces)==r['triangles'] and text.count('\no ')==r['objects'] and mtl.count('newmtl')==r['objects']
    assert max(int(x.split('//')[0]) for l in faces for x in l.split()[1:])<=nv
    blender=sorted(glob.glob(r'C:/Program Files/Blender Foundation/Blender */blender.exe'))
    if blender:
        script="import bpy,sys\nfor p,op in ((sys.argv[-2],bpy.ops.import_scene.fbx),(sys.argv[-1],bpy.ops.wm.obj_import)):\n    bpy.ops.wm.read_factory_settings(use_empty=True);op(filepath=p)\n    ms=[o for o in bpy.data.objects if o.type=='MESH']\n    print('BLENDER',p[-3:],len(ms),sum(len(o.data.polygons) for o in ms),round(max(max(abs(c) for c in o.dimensions) for o in ms),4),flush=True)\n"
        out=subprocess.run([blender[-1],'-b','--factory-startup','--python-expr',script,'--',str(fbx),str(obj)],capture_output=True,text=True,timeout=300).stdout
        lines=[l.split() for l in out.splitlines() if l.startswith('BLENDER')]
        print('Blender import:',lines)
        assert len(lines)==2,out[-2000:]
        print('engine',r['objects'],r['triangles'])
        for l in lines:assert int(l[2])==r['objects'] and int(l[3])==r['triangles'],l
    assert not warnings,warnings[:5]
    print('3D export checks passed (%d parts, %d triangles%s)'%(r['objects'],r['triangles'],', Blender imports both' if blender else ''))
    app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(400,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc();app.exit(3)
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(1500,advance)
QTimer.singleShot(600000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
