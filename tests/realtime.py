"""Realtime editing: dragging a slider fast must update the display all the time, and what it shows while dragging must be
exactly what the full update shows afterwards. Real mouse events on a real slider; the drag is one undo step; the 3D meshes
of revolved parts must have the exact outline of the part and normals that point outwards.
Usage: python tests/realtime.py [bundle folder, default dist/APOGEE]"""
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
QQuickStyle.setStyle('Basic')
from PySide6.QtQuick import QQuickWindow,QSGRendererInterface
QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Direct3D11)
app.setApplicationName('AerionRealtimeTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/realtime-recovery.apogee'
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
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def prop(name):return js(w.property(name))
def kinds():return [p['kind'] for p in b.model.get('components',[])]
opened=[]

import json,math,time,struct,os
from PySide6.QtCore import QPoint,QPointF,Qt
from PySide6.QtGui import QMouseEvent
from PySide6.QtCore import QEvent
from PySide6.QtQml import QQmlEngine
w.show()
frames=[];w.frameSwapped.connect(lambda:frames.append(time.perf_counter()),Qt.DirectConnection)
lives=[];b.liveReady.connect(lambda s:lives.append((time.perf_counter(),s)))
loads=[];b.loaded.connect(lambda:loads.append(time.perf_counter()))
FIELDS=js(w.property('livePartFields'))
def wait(c,what,tries=150):
    for _ in range(tries):
        if c():return
        yield 'timer'
    raise AssertionError(what)
def mouse(kind,at):
    # Posted, not sent with QTest: that blocks the render thread's frame counter above.
    down=Qt.NoButton if kind==QEvent.MouseButtonRelease else Qt.LeftButton
    app.postEvent(w,QMouseEvent(kind,QPointF(at),QPointF(w.mapToGlobal(at)),Qt.NoButton if kind==QEvent.MouseMove else Qt.LeftButton,down,Qt.NoModifier))
def quiet():return not b.busy and not w.property('liveBusy') and not js(w.property('pending'))
def asked():return [d for d in w.findChildren(QObject) if d.property('title')=='Save changes before continuing?' and d.property('visible')]
def drawn(name):return [{k:p.get(k) for k in FIELDS} for p in js(w.property(name))]
def same(a,c):return json.dumps(a,sort_keys=True)==json.dumps(c,sort_keys=True)
from PySide6.QtQml import QQmlExpression
def slider(key):
    """Handle position (0-1), and the slider's rectangle in the window."""
    x=QQmlExpression(QQmlEngine.contextForObject(w),w,"""(()=>{let find=(i,row)=>{
        if(i.partKey!==undefined&&i.rerange)row=i
        if(i.visualPosition!==undefined&&i.visible&&row&&row.key===%s&&row.partKey===selKey)return i
        for(let c of i.children||[]){let f=find(c,row);if(f)return f}
        return null}
        let s=find(contentItem,null);if(!s)return []
        let p=s.mapToItem(null,0,0);return [s.visualPosition,p.x,p.y,s.width,s.height]})()"""%json.dumps(key))
    v=x.evaluate();assert not x.hasError(),x.error().toString()
    return js(v[0] if isinstance(v,tuple) else v)
def check():
    # Mesh of a revolved nose against its profile.
    mesh=m['mesh'];prof=[[0,0]]+[[i/100,0.02*math.sqrt(i/20)] for i in range(1,21)]+[[0.2,0.01],[0.23,0.01]]
    buf,idx,lo,hi=mesh(json.dumps({'instances':[[0.1,0,0,0],[0.1,0.05,0,0]],'profile':prof}))
    v=struct.unpack('%df'%(len(buf)//4),buf);ix=struct.unpack('%dI'%(len(idx)//4),idx)
    assert max(ix)<len(v)//6 and len(ix)==2*48*6*(len(prof)-1),len(ix)
    assert abs(lo.y()+330)<1e-3 and abs(hi.y()+100)<1e-3 and abs(hi.x()-70)<1e-3 and abs(lo.x()+20)<1e-3,(lo,hi)
    for t in range(0,len(ix),3):
        P=[v[6*i:6*i+3] for i in ix[t:t+3]];N=[v[6*i+3:6*i+6] for i in ix[t:t+3]]
        a=[P[1][k]-P[0][k] for k in range(3)];c=[P[2][k]-P[0][k] for k in range(3)]
        n=(a[1]*c[2]-a[2]*c[1],a[2]*c[0]-a[0]*c[2],a[0]*c[1]-a[1]*c[0]);l=math.sqrt(sum(x*x for x in n))
        if l<1e-9:continue
        for q in N:
            assert abs(sum(x*x for x in q)-1)<1e-4
            assert sum(x*y for x,y in zip(n,q))/l>0.8,'normal disagrees with its triangle'
    print('mesh ok')
    yield from wait(lambda:'Rocket' in kinds() and quiet(),'start')
    w.setProperty('preloadMotors',True)
    for example,view in (('A simple model rocket.ork','2D'),('Two stage high power rocket.ork','3D')):
        before=len(loads);w.openExample(example)
        # The second example replaces a design changed above: answer the "Save changes" prompt with Discard.
        yield from wait(lambda:len(loads)>before or asked(),'example or prompt')
        if asked():
            w.resolveChanges('discard')
            for d in asked():QMetaObject.invokeMethod(d,'close')
        yield from wait(lambda:len(loads)>before and quiet(),'example')
        yield from wait(lambda:w.property('vehicleCurrent'),'vehicle')
        for n in w.findChildren(QObject):
            if n.metaObject().className().startswith('Modal') and n.property('visible'):QMetaObject.invokeMethod(n,'close')
        w.setProperty('page',0)
        # Every kind of part: preview, then the full update with the same value.
        tried=0
        for p in list(b.model['components']):
            for f in ('length','thickness','height','mass','outer','count','sweep','diameter'):
                s=[x for x in p.get('spec',[]) if x['key']==f and x.get('type') in ('num','int') and isinstance(x.get('value'),(int,float)) and x['value']>0]
                if not s:continue
                s=s[0];val=s['value']*1.13 if s['type']=='num' else s['value']+1
                if not s['min']<=val<=s['max']:continue
                if s.get('enable') and not [x for x in p['spec'] if x['key']==s['enable']][0]['value']:continue
                w.selectKey(p['key']);w.beginGesture('t');n=len(lives);lo_=len(loads)
                w.setProperty('sliding',True);w.setField(p['key'],f,val,60000)
                yield from wait(lambda:len(lives)>n and not w.property('liveBusy'),'live reply')
                r=json.loads(lives[-1][1])['live'];assert len(loads)==lo_,'a preview must not commit'
                if 'error' in r:w.setProperty('sliding',False);w.setField(p['key'],f,s['value'],0);yield from wait(quiet,'revert');continue
                shown,fig,fly=drawn('shown'),js(w.property('figures')),w.property('flyStability')
                assert not same(shown,drawn('parts')) or f in('count',),(p['kind'],f,'nothing changed')
                w.setProperty('sliding',False);w.flushEdits()
                yield from wait(lambda:len(loads)>lo_ and quiet(),'commit')
                assert same(shown,drawn('parts')),(p['kind'],f,'preview differs from the full update')
                assert same(fig,b.model['summary']),(p['kind'],f,fig,b.model['summary'])
                assert abs(w.property('flyStability')-fly)<1e-12,('stability jumps after release',p['kind'],f)
                yield from wait(lambda:w.property('vehicleCurrent') and quiet(),'vehicle')
                v0=js(w.property('vehicleInfo'))['vehicle']['phases'][0]['start']['margin'] if js(w.property('vehicleInfo')).get('vehicle') else None
                assert v0 is None or abs(v0-w.property('flyStability'))<1e-9,('preview stability is not the vehicle report',v0,w.property('flyStability'))
                lo_=len(loads);b.undo();yield from wait(lambda:len(loads)>lo_ and quiet(),'undo')
                assert js(w.property('live')) is None,'undo must drop the preview'
                tried+=1
                if tried>=(9 if view=='2D' else 7):break
            if tried>=(9 if view=='2D' else 7):break
        # A fast drag with the mouse.
        tube=[p for p in b.model['components'] if p['kind']=='BodyTube'][0];w.selectKey(tube['key'])
        a=[o for o in w.findChildren(QObject) if o.property('text')==('Side view' if view=='2D' else '3D view') and o.metaObject().indexOfProperty('hint')>=0]
        QMetaObject.invokeMethod(a[0],'trigger')
        for _ in range(12):yield 'timer'
        sl=slider('length');assert sl,'length slider'
        f0,sx,sy,wd,ht=sl
        at=lambda f:QPoint(int(sx+10+f*(wd-20)),int(sy+ht/2))
        undo0=len(b.backward);start=[x for x in tube['spec'] if x['key']=='length'][0]['value']
        mouse(QEvent.MouseButtonPress,at(f0));app.processEvents()
        t0=time.perf_counter();n=len(lives);lo_=len(loads);k=0
        while time.perf_counter()-t0<1.8:
            k+=1;mouse(QEvent.MouseMove,at(.5+(f0-.5)*math.exp(-k/6)+.3*math.sin(k/18)));end=time.perf_counter()+.007
            while time.perf_counter()<end:app.processEvents()
        t1=time.perf_counter();got=[t for t,_ in lives[n:] if t<=t1];fr=[t for t in frames if t0<=t<=t1]
        gaps=sorted(y-x for x,y in zip(fr,fr[1:]))
        mouse(QEvent.MouseButtonRelease,at(.6))
        for _ in range(10):yield 'timer'
        yield from wait(quiet,'release')
        rate=len(got)/(t1-t0);p95=gaps[int(len(gaps)*.95)]*1e3
        worst=max(y-x for x,y in zip([t0]+got,got+[t1]))*1e3
        print('%s %s: %d mouse moves, %.0f updates/s, frames every %.1f ms (95%% under %.1f), longest wait for an update %.0f ms, full updates while moving %d; %d previews equal their full updates'%(example,view,k,rate,gaps[len(gaps)//2]*1e3,p95,worst,len([x for x in loads[lo_:] if x<t1]),tried))
        assert rate>30 and p95<45 and worst<150,'not realtime'
        now=[x for x in [p for p in b.model['components'] if p['key']==tube['key']][0]['spec'] if x['key']=='length'][0]['value']
        assert abs(now-start)>1 and len(b.backward)==undo0+1,('one drag is one undo step',now,start,len(b.backward)-undo0)
        lo_=len(loads);b.undo();yield from wait(lambda:len(loads)>lo_ and quiet(),'undo')
        assert abs([x for x in [p for p in b.model['components'] if p['key']==tube['key']][0]['spec'] if x['key']=='length'][0]['value']-start)<1e-9
    # The motor list was fetched in the background, without opening the Motors page.
    yield from wait(lambda:len(js(w.property('library')))>1000,'motor list preloaded',300)
    assert w.property('page')==0
    # A thrust vector mount added in the app starts with the Fast response actuator, off, as one undo step.
    host=[p for p in b.model['components'] if 'TvcMount' in (p.get('allowed') or []) and p.get('mount')][0]
    yield from wait(quiet,'idle');w.selectKey(host['key']);undo0=len(b.backward);n=len(loads);w.tree('add','TvcMount')
    yield from wait(lambda:len(loads)>n and quiet(),'add')
    t=[p for p in b.model['components'] if p['kind']=='TvcMount'][0];v={s['key']:s['value'] for s in t['spec']}
    assert (v['tvcMaxRate'],v['tvcTau'],v['tvcRate'],v['tvcOn'])==(600,6,400,False),v
    assert w.tvcPresetName(js(w.property('sel')))=='Fast response' and len(b.backward)==undo0+1
    # Studio theme: near-neutral greys (since 0.4.1 slightly cool, never a strong colour), readable everywhere.
    w.setTheme(3)
    for name in ('bg','pane','raised','edge','field','ink','chrome'):
        c=w.property(name);assert max(c.red(),c.green(),c.blue())-min(c.red(),c.green(),c.blue())<=24,(name,c.name())
    def lum(c):
        f=lambda x:x/12.92 if x<=.03928 else ((x+.055)/1.055)**2.4
        return .2126*f(c.redF())+.7152*f(c.greenF())+.0722*f(c.blueF())
    for fg,bg in (('ink','pane'),('sub','pane'),('blue','pane'),('ink','selBg'),('accentInk','accent'),('danger','pane'),('good','pane'),('caution','pane'),('ink','field'),('ink','raised')):
        a,c=sorted((lum(w.property(fg)),lum(w.property(bg))));assert (c+.05)/(a+.05)>=4.5,('contrast',fg,bg,round((c+.05)/(a+.05),2))
    assert w.property('dark') and w.property('studio')
    print('motor list preloaded, TVC default and Studio theme ok')
    assert not warnings,warnings
    print('Realtime checks passed');app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(20,advance)
    except StopIteration:pass
    except Exception:traceback.print_exc();app.exit(3)
b.problem.connect(lambda s:print('PROBLEM',s))
QTimer.singleShot(1200,advance);import faulthandler;faulthandler.dump_traceback_later(75,exit=True)   # a blocked test says where
QTimer.singleShot(70000,lambda:(print('timeout'),app.exit(4)))
r=app.exec();b.cancel();b.recovery.unlink(missing_ok=True);sys.stdout.flush()
del e
sys.exit(r)
