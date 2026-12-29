"""Dragging in the 3D view must keep up with the screen: a slider dragged with the mouse on a real two-stage rocket reaches 60
updates a second, the parts that only move keep their mesh, nothing in the window is destroyed and rebuilt, and the 2D drawing
behind it does not paint. What it shows afterwards must be exactly what a full update and a fresh view show.
The rate counts the best of three drags: another program can hold this PC up for a moment, the app cannot be faster than it is.
Usage: python tests/drag_speed.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback, json, math, time
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication,QMouseEvent,QImage
from PySide6.QtCore import QUrl,QTimer,QObject,QMetaObject,QPoint,QPointF,QEvent,QRect,Qt
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine,QQmlExpression,QQmlEngine
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtQuick import QQuickWindow,QSGRendererInterface
app=QGuiApplication([]);QQuickStyle.setStyle('Basic');QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Direct3D11)
app.setApplicationName('AerionDragSpeedTest');app.setOrganizationName('Aerion')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
PartMesh=m['PartMesh'];sent=[];build=PartMesh.build
def counted(self,key):sent.append(key);return build(self,key)
PartMesh.build=counted   # every geometry that reaches the host, changed or not
b=m['Bridge']();b.recovery=root/'build/dragspeed-recovery.apogee';b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine();ctx=e.rootContext()
for k,v in dict(core=b,smoke=False,initialFile=QUrl()).items():ctx.setContextProperty(k,v)
warnings=[];e.warnings.connect(lambda ws:[warnings.append(x.toString()) or print('QML',x.toString()) for x in ws])
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')));assert e.rootObjects(),'QML failed to load'
w=e.rootObjects()[0];w.resize(1440,900);w.show()
frames=[]
def swapped():frames.append(time.perf_counter())
w.frameSwapped.connect(swapped,Qt.DirectConnection)
lives=[];b.liveReady.connect(lambda s:lives.append(time.perf_counter()))
loads=[];b.loaded.connect(lambda:loads.append(time.perf_counter()))
def js(src):
    x=QQmlExpression(QQmlEngine.contextForObject(w),w,src);v=x.evaluate();assert not x.hasError(),x.error().toString()
    v=v[0] if isinstance(v,tuple) else v
    return v.toVariant() if hasattr(v,'toVariant') else v
def quiet():return not b.busy and not w.property('liveBusy') and not js('hasPending()')
def wait(c,what,tries=250):
    for _ in range(tries):
        if c():return
        yield 20
    raise AssertionError('waited too long: '+what)
def closeAll():
    for n in w.findChildren(QObject):
        if n.metaObject().className().startswith('Modal') and n.property('visible'):QMetaObject.invokeMethod(n,'close')
def mouse(kind,at):
    down=Qt.NoButton if kind==QEvent.MouseButtonRelease else Qt.LeftButton
    app.postEvent(w,QMouseEvent(kind,QPointF(at),QPointF(w.mapToGlobal(at)),Qt.NoButton if kind==QEvent.MouseMove else Qt.LeftButton,down,Qt.NoModifier))
def slider(key):
    return js("""(()=>{let find=(i,row)=>{
        if(i.partKey!==undefined&&i.rerange)row=i
        if(i.visualPosition!==undefined&&i.visible&&row&&row.key===%s&&row.partKey===selKey)return i
        for(let c of i.children||[]){let f=find(c,row);if(f)return f}
        return null}
        let s=find(contentItem,null);if(!s)return []
        let p=s.mapToItem(null,0,0);return [s.visualPosition,p.x,p.y,s.width,s.height]})()"""%json.dumps(key))
def items(root):
    out=[root]
    for x in out:out.extend(x.childItems())
    return out
def item(test):return next(x for x in items(w.contentItem()) if test(x))
def picture(area):
    """The window's pixels inside an item."""
    p=area.mapToScene(QPointF(0,0));r=w.devicePixelRatio()
    img=w.grabWindow().copy(QRect(int(p.x()*r),int(p.y()*r),int(area.width()*r),int(area.height()*r)))
    return img.convertToFormat(QImage.Format.Format_RGB32)
def differ(a,c):
    """Pixels that are clearly different (counted only in the lines that are not the same)."""
    assert a.size()==c.size(),(a.size(),c.size())
    p,q,n=bytes(a.constBits()),bytes(c.constBits()),a.bytesPerLine();out=0
    for at in range(0,len(p),n):
        r,s=p[at:at+n],q[at:at+n]
        if r!=s:out+=sum(1 for i in range(0,n,4) if max(abs(r[i]-s[i]),abs(r[i+1]-s[i+1]),abs(r[i+2]-s[i+2]))>8)
    return out
def length(tube):return [x for x in [p for p in b.model['components'] if p['key']==tube][0]['spec'] if x['key']=='length'][0]['value']
def check():
    yield from wait(lambda:b.model and quiet(),'start')
    n=len(loads);w.openExample('Two stage high power rocket.ork')
    yield from wait(lambda:len(loads)>n and quiet(),'example');yield from wait(lambda:w.property('vehicleCurrent') and quiet(),'vehicle');closeAll()
    tube=[p for p in b.model['components'] if p['kind']=='BodyTube'][0]['key'];w.selectKey(tube);w.setProperty('viewMode',0);yield 400
    sheet=item(lambda x:x.property('shapes') is not None and x.metaObject().className().startswith('QQuickCanvas'))
    drawing=sheet.parentItem();scene=w.findChild(QObject,'designScene');card=w.findChild(QObject,'viewCard')
    painted=[];sheet.painted.connect(lambda:painted.append(1))
    flat0=picture(drawing)
    w.setProperty('viewMode',2);yield 700
    meshes=len(js('drawParts'))
    # 1. The mouse on the slider, as fast as a mouse reports.
    best=0
    for attempt in range(3):
        f0,sx,sy,wd,ht=slider('length');at=lambda f:QPoint(int(sx+10+f*(wd-20)),int(sy+ht/2));start=length(tube)
        old=items(w.contentItem())
        for x in old:x.setProperty('beforeDrag',True)
        mouse(QEvent.MouseButtonPress,at(f0));app.processEvents()
        n=len(lives);s0=len(sent);p0=len(painted);t0=time.perf_counter();k=0
        while time.perf_counter()-t0<2.5:
            k+=1;mouse(QEvent.MouseMove,at(.5+(f0-.5)*math.exp(-k/6)+.3*math.sin(k/18)));end=time.perf_counter()+.004
            while time.perf_counter()<end:app.processEvents()
        t1=time.perf_counter();got=len([t for t in lives[n:] if t<=t1]);shown=[t for t in frames if t0<=t<=t1];gaps=sorted(y-x for x,y in zip(shown,shown[1:]))
        rate=got/(t1-t0);fps=len(shown)/(t1-t0);geo=(len(sent)-s0)/max(1,got);paints=len(painted)-p0
        new=[x for x in items(w.contentItem()) if not x.property('beforeDrag')]
        print('drag %d: %.0f updates/s, %.0f frames/s (95%% within %.0f ms), %d parts drawn, %.1f geometries sent per update, %d paints of the hidden drawing, %d items rebuilt'%(attempt+1,rate,fps,gaps[int(len(gaps)*.95)]*1e3,meshes,geo,paints,len(new)))
        assert got>20,'the drag did not reach the engine'
        assert geo<3,'parts that only moved sent their geometry again: %.1f of %d per update'%(geo,meshes)
        assert paints==0,'the hidden drawing was painted %d times'%paints
        assert not new,'rebuilt while dragging: '+', '.join(sorted({x.metaObject().className().split('_QML')[0]+' "'+str(x.property('text') or '')[:30]+'"' for x in new}))[:400]
        mouse(QEvent.MouseButtonRelease,at(.6));yield 200
        yield from wait(quiet,'release')
        assert abs(length(tube)-start)>1,'the drag changed nothing'
        best=max(best,min(rate,fps))
        n=len(loads);b.undo();yield from wait(lambda:len(loads)>n and quiet(),'undo');yield 200
        if best>=60:break
    assert best>=60,'only %.0f updates a second reach the screen'%best
    w.frameSwapped.disconnect(swapped)   # called on the render thread, which grabWindow waits for
    # 2. The last preview, the full update of the same value and a view built from nothing look the same.
    for kind,field,factor in (('BodyTube','length',1.21),('TrapezoidFinSet','height',1.3),('NoseCone','length',.8)):
        part=[p for p in b.model['components'] if p['kind']==kind][0];v=[x for x in part['spec'] if x['key']==field][0]['value']
        w.selectKey(part['key']);yield 150
        before=picture(scene);w.beginGesture('t');w.setProperty('sliding',True)
        for step in (.3,.7,1):
            n=len(lives);w.setField(part['key'],field,v*(1+(factor-1)*step),60000)   # waits its turn when the engine is busy
            yield from wait(lambda:len(lives)>n and not w.property('liveBusy'),'preview')
        w.setProperty('sliding',False);yield 250   # framing as after the drag, parts still the preview
        assert js('live')is not None;a=picture(scene);n=len(loads);w.flushEdits()
        yield from wait(lambda:len(loads)>n and quiet(),'full update');yield from wait(lambda:w.property('vehicleCurrent') and quiet(),'vehicle');yield 250
        c=picture(scene);w.setProperty('viewMode',0);yield 100;w.setProperty('viewMode',2);yield 40   # its first frames (a picture before them would block: new meshes need Python)
        shown=picture(scene);yield 500;d=picture(scene)
        late,first,fresh=differ(a,c),differ(c,shown),differ(c,d);print('%s %s: preview and full update differ in %d pixels, a new view in %d, its first frames in %d'%(kind,field,late,fresh,first))
        assert before!=a,'the edit does not show';assert late==0 and fresh==0 and first==0,'the picture depends on how it was reached'
    # 3. The drawing was out of date all along: the first frame that shows it must be right, whatever changed behind it.
    def shows(why):
        p0=len(painted);w.setProperty('viewMode',0);first=picture(drawing);assert len(painted)>p0,why+': not painted when shown'
        yield 300
        QMetaObject.invokeMethod(drawing,'repaint');yield 200
        settled=picture(drawing);wrong=differ(first,settled);print('drawing shown again after %s: %d pixels wrong'%(why,wrong))
        if wrong:first.save(str(root/'build/dragspeed-first.png'));settled.save(str(root/'build/dragspeed-settled.png'))
        assert wrong==0,why+': the drawing was out of date';assert settled!=flat0,why+': nothing changed'
        w.setProperty('viewMode',2);yield 300
    w.selectKey(tube);yield 200;p0=len(painted)
    yield from shows('three edits')
    theme=js('prefs.theme');unit=js('prefs.lengthUnit');p0=len(painted)
    js('setTheme(%d)'%(1 if theme!=1 else 0));js('prefs.lengthUnit="cm"');js('drawing.angle=40');w.resize(1300,840);yield 400
    assert len(painted)==p0,'painted while hidden'
    yield from shows('a new theme, unit, roll and window size')
    js('setTheme(%d)'%theme);js('prefs.lengthUnit="%s"'%unit);w.resize(1440,900);yield 300
    assert not warnings,warnings[:5]
    print('Drag speed checks passed: %.0f updates a second'%best);app.exit(0)
steps=check()
def advance():
    try:QTimer.singleShot(next(steps),advance)
    except StopIteration:pass
    except Exception:traceback.print_exc();app.exit(3)
b.problem.connect(lambda s:(print('PROBLEM',s),app.exit(2)))
QTimer.singleShot(1200,advance);QTimer.singleShot(100000,lambda:(print('timeout'),app.exit(4)))
import faulthandler;faulthandler.dump_traceback_later(115,exit=True)   # a blocked test says where
status=app.exec();b.cancel();b.recovery.unlink(missing_ok=True);sys.stdout.flush()
del e
sys.exit(status)
