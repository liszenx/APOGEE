"""Results graph and replay checks: multi-channel graph with event labels and hold-to-read, 3D flight path,
replay attitude from the engine (nose-down without a parachute) and the illustrated hang under a parachute.
Usage: python tests/apogee4.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QObject
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionApogee4Test')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/apogee4-recovery.aerion'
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
def capture(name):assert w.grabWindow().save(str(root/'build'/(name+'.png')))
def parts():return b.model['components']
def key(kind,n=0):return [p['key'] for p in parts() if p['kind']==kind][n]
def part(k):return next(p for p in parts() if p['key']==k)
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def prop(name):return js(w.property(name))
def find(name):return w.findChild(QObject,name)
def typed(name):return next(c for c in w.findChildren(QObject) if c.metaObject().className().startswith(name))
from PySide6.QtGui import QMouseEvent
from PySide6.QtCore import QPointF,QEvent,Qt
def press(item,fx,fy,kind=QEvent.MouseButtonPress):
    p=item.mapToScene(QPointF(item.width()*fx,item.height()*fy))
    btn=Qt.LeftButton
    QGuiApplication.sendEvent(w,QMouseEvent(kind,p,p,btn,btn if kind!=QEvent.MouseButtonRelease else Qt.NoButton,Qt.NoModifier))
def check():
    b.example('A simple model rocket.ork');yield
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
    w.go(1);w.launch();yield
    w.go(2);yield 'timer'
    rows=prop('samples');assert len(rows[0])==17,len(rows[0])
    assert [s['name'] for s in prop('plotSeries')]==['Altitude','Speed']
    w.togglePlot(13);w.togglePlot(14);yield 'timer'
    assert len(prop('plotSeries'))==4
    chart=find('flightChart');assert chart and chart.property('visible')
    labels=[e['name'] for e in js(chart.property('keyEvents'))]
    assert {'Burnout','Apogee','Deploy','Landing'}<=set(labels),labels
    # Press and hold: a readout appears and the page stays on Results.
    press(chart,0.12,0.5);yield 'timer'
    assert chart.property('probe')>0 and w.property('page')==2,(chart.property('probe'),w.property('page'))
    capture('apogee4-graph-hold')
    press(chart,0.12,0.5,QEvent.MouseButtonRelease);yield 'timer'
    assert chart.property('probe')<0
    # Event list pins a readout without leaving Results.
    w.setProperty('pinTime',[e for e in prop('flight')['events'] if e['name']=='Apogee'][0]['time']);yield 'timer'
    assert chart.property('probe')>0 and w.property('page')==2
    capture('apogee4-graph-pin')
    w.setProperty('plot3d',True);yield 'timer'
    path=find('flightPath');assert path.property('visible')
    capture('apogee4-path3d')
    # Graph zoom and pan: wheel zooms time around the pointer, right-drag pans, double-click resets.
    from PySide6.QtGui import QWheelEvent
    from PySide6.QtCore import QPoint
    w.setProperty('plot3d',False);yield 'timer'
    end=chart.property('end')
    p=chart.mapToScene(QPointF(chart.property('l')+chart.property('plotW')*0.25,chart.height()*0.5))
    for i in range(4):
        QGuiApplication.sendEvent(w,QWheelEvent(p,p,QPoint(),QPoint(0,120),Qt.NoButton,Qt.NoModifier,Qt.NoScrollPhase,False))
    yield 'timer'
    vs,ve=chart.property('vs'),chart.property('ve')
    assert chart.property('zoomed') and ve-vs<end*0.7 and vs>=0,(vs,ve,end)
    capture('apogee4-graph-zoom')
    def rdrag(dx):
        a=chart.mapToScene(QPointF(chart.width()*0.5,chart.height()*0.5));b2=chart.mapToScene(QPointF(chart.width()*0.5+dx,chart.height()*0.5))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseButtonPress,a,a,Qt.RightButton,Qt.RightButton,Qt.NoModifier))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseMove,b2,b2,Qt.NoButton,Qt.RightButton,Qt.NoModifier))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseButtonRelease,b2,b2,Qt.RightButton,Qt.NoButton,Qt.NoModifier))
    rdrag(-120);yield 'timer'
    assert chart.property('vs')>vs+1e-6 and abs((chart.property('ve')-chart.property('vs'))-(ve-vs))<1e-6,(vs,chart.property('vs'))
    assert w.property('page')==2
    chart.resetZoom();yield 'timer'
    assert not chart.property('zoomed')
    # Replay under the parachute: illustrated hang with the canopy.
    w.setProperty('plot3d',False);w.go(3);yield 'timer'
    dep=w.property('deployTime');assert dep>0
    w.setProperty('clock',dep+4);yield 'timer'
    att=prop('attitude');assert att['illustrated'] and att['chute']==1 and abs(att['tilt']-90)<8,att
    # Replay divider: dragging it up makes the graph taller.
    h0=w.property('prefs').property('replayGraph') if hasattr(w.property('prefs'),'property') else None
    split=find('replaySplit');assert split and split.property('visible')
    def drag_split(dy):
        a=split.mapToScene(QPointF(split.width()/2,6));b2=split.mapToScene(QPointF(split.width()/2,6+dy))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseButtonPress,a,a,Qt.LeftButton,Qt.LeftButton,Qt.NoModifier))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseMove,b2,b2,Qt.NoButton,Qt.LeftButton,Qt.NoModifier))
        QGuiApplication.sendEvent(w,QMouseEvent(QEvent.MouseButtonRelease,b2,b2,Qt.LeftButton,Qt.NoButton,Qt.NoModifier))
    drag_split(400);yield 'timer'
    before=find('flightChart').height()
    drag_split(-120);yield 'timer'
    assert find('flightChart').height()>before+100,(before,find('flightChart').height())
    capture('apogee4-replay-chute')
    # No deployment before landing: the engine's own attitude turns the nose down after apogee.
    w.go(4);yield
    code=[p for p in prop('parts') if p.get('motor')][0]['motor']['code']
    m=next(x for x in prop('library') if x['code']==code)
    w.useMotor(m);find('ejectionDelay').setProperty('text','60');w.go(1);yield 'timer'
    w.launch();yield
    w.go(3);yield 'timer'
    assert w.property('deployTime')<0 or w.property('deployTime')>w.property('landTime'),(w.property('deployTime'),w.property('landTime'))
    land=w.property('landTime');w.setProperty('clock',land-0.5);yield 'timer'
    att=prop('attitude');assert not att['illustrated'] and att['tilt']>150,att
    capture('apogee4-replay-nosedown')
    a=prop('flight')['analysis'];checks=w.flightChecks(a)
    checks=js(checks)
    assert a['lateDeploy'] and a['groundSpeed']>20 and any(c['title']=='Recovery opens only after landing' and c['level']==2 for c in checks),(a,checks)
    assert prop('samples')[-1][0]<=w.property('landTime')+1e-6
    # Launch conditions dialog: turbulence follows deviation; Earth model and limits reach the engine.
    w.go(1);yield 'timer'
    w.showConditions();yield 'timer'
    capture('apogee4-conditions')
    w.acceptConditions();yield 'timer'
    ex=prop('extras');assert ex.get('geodetic')=='FLAT' and ex.get('maxTime',0)>0 and 'turbulence' not in ex,ex
    w.setProperty('extras',dict(ex,geodetic='WGS84',maxTime=2));w.launch();yield
    f=prop('flight');assert f['duration']<=2.5 and (f['inputs'].get('settings') or f['inputs']).get('geodetic')=='WGS84',(f['duration'],f['events'])
    w.setProperty('extras',dict(ex,maxTime=1200));w.launch();yield
    f=prop('flight');land=[e['time'] for e in f['events'] if e['name']=='Ground hit']
    assert land and abs(f['duration']-land[0])<1e-6,(f['duration'],land)
    # Parachute deployment: a set time after launch, chosen in the part's Deployment section.
    chute=key('Parachute');w.setProperty('selKey',chute);w.go(0);yield 'timer'
    spec={s['key']:s for s in part(chute)['spec']} if isinstance(part(chute)['spec'],list) else part(chute)['spec']
    assert spec['deployEvent']['group']=='Deployment' and any(c[0]=='LAUNCH' for c in spec['deployEvent']['choices'])
    capture('apogee4-deploy-before')
    w.beginGesture(chute+'/deployEvent');w.setField(chute,'deployEvent','LAUNCH',0);yield
    w.beginGesture(chute+'/deployDelay');w.setField(chute,'deployDelay',4,0);yield
    capture('apogee4-deploy-fields')
    w.clearMotor() if hasattr(w,'clearMotor') else None
    w.setProperty('overrideMotor',None);w.go(1);yield 'timer'
    w.launch();yield
    ev={e['name']:e['time'] for e in prop('flight')['events']}
    assert abs(ev['Recovery device deployment']-4)<0.02,ev
    assert not warnings,warnings[:5]
    print('Apogee 4 checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(800,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(250,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(250,advance))
b.finished.connect(lambda *_:QTimer.singleShot(250,advance))
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(300000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
