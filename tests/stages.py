"""N-stage flights in the app: staging card, phase physics from the engine, live rule checks with suggested fixes,
per-stage motors, saved setups, every branch in Results, the 3D path and CSV, and replay dropping spent stages.
Usage: python tests/stages.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionStagesTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/stages-recovery.aerion'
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
def closeReport():
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
def settle():
    for _ in range(20):
        if prop('vehicleCurrent') and not b.busy:return
        yield 'timer'
    raise AssertionError('vehicle physics never arrived: '+str(prop('vehicleInfo'))[:300])
def check():
    w.setTheme(3)
    b.example('Three stage low power rocket.ork');yield
    closeReport();w.go(4);yield
    assert prop('library')
    w.go(1)
    yield from settle()
    # Staging card and phase physics come from the engine.
    w.setProperty('simTab',1)  # the Staging tab of the flight setup panel
    assert prop('multiStage') and find('stagingBox').property('visible')
    view=prop('stagingView');assert len(view)==3 and [s['launch'] for s in view]==[False,False,True],view
    phases=prop('vehiclePhases');assert len(phases)==3 and phases[0]['name']=='Lift-off',[p['name'] for p in phases]
    assert find('phaseBox').property('visible')
    lm=prop('loaded');assert lm['engine'] and abs(w.property('flyStability')-phases[0]['start']['margin'])<1e-9,(lm,phases[0])
    # A stage set never to separate is flagged, and the suggested fix is applied only on request.
    mid=view[1];midKey=parts()[mid['stage']]['key']
    w.setDraft('stages',midKey,['separation','event'],'NEVER')
    yield from settle()
    checks=js(w.engineChecks(prop('vehicleInfo')['checks'],True))
    flag=[c for c in checks if c['title'].startswith('Stage never separates')];assert flag and flag[0]['suggestion'],checks
    assert prop('stagingDraft')['stages'][midKey]['separation']['event']=='NEVER'
    w.applySuggestion(flag[0]['suggestion'])
    assert prop('stagingDraft')['stages'][midKey]['separation']['event']=='UPPER_IGNITION'
    yield from settle()
    w.go(1);yield 'timer'
    capture('stages-setup')
    # Per-stage motor: pick a different motor for the sustainer mount through the library.
    w.go(4);yield 'timer'
    top=view[0]['mounts'][0];topKey=parts()[top['mount']]['key']
    alt=next(m for m in prop('library') if m['code'].startswith('A3') and abs(m['diameter']-top['motor']['diameter'])<0.6)
    w.chooseForMount(topKey);assert prop('stagingTarget')==topKey and prop('page')==4
    w.useMotor(alt);assert prop('stagingDraft')['motors'][topKey]['motor']==alt['key'] and prop('page')==1
    yield from settle()
    assert prop('stagingView')[0]['mounts'][0]['motor']['code']==alt['code'],prop('stagingView')[0]
    # Saved setups keep the staging by part key and restore it.
    find('ejectionDelay').setProperty('text','')
    w.saveSetup(True);yield
    yield 'timer'
    w.setProperty('stagingDraft',{});w.chooseSetup(0)
    d=prop('stagingDraft');assert d['motors'][topKey]['motor']==alt['key'] and d['stages'][midKey]['separation']['event']=='UPPER_IGNITION',d
    # Fly: three branches, each with its own landing.
    w.launch();yield
    f=prop('flight');st=f['stages']
    assert len(st)==3 and st[0]['name']=='Sustainer' and all(b['landing']['landed'] for b in st),[(b['name'],b['landing']) for b in st]
    assert any(e['detail'].startswith('A3') for e in f['events'] if e['name']=='Motor ignition'),[e['detail'] for e in f['events']]
    assert find('stageChips').property('visible')
    w.setProperty('branchView',2);yield 'timer'
    assert prop('samples')==st[2]['rows'] and prop('shownEvents')==st[2]['events']
    assert len(js(find('flightPath').property('paths')))==2
    capture('stages-results')
    w.setProperty('plot3d',True);yield 'timer'
    capture('stages-path3d')
    w.setProperty('plot3d',False)
    # Replay: the model loses each stage when it separates.
    w.go(3);yield 'timer'
    n=len(prop('replayParts'));assert n==len(parts())
    seps=sorted(e['time'] for e in f['events'] if e['name']=='Stage separation');assert len(seps)==2,seps
    w.setProperty('clock',seps[0]+0.05);yield 'timer'
    n1=len(prop('replayParts'))
    w.setProperty('clock',seps[1]+0.05);yield 'timer'
    n2=len(prop('replayParts'))
    assert n>n1>n2>0,(n,n1,n2)
    rail=find('separatedStages')
    assert rail.property('count')==2 and rail.property('visible')
    assert all(v['parts'] for v in prop('separatedViews'))
    capture('stages-replay')
    w.setProperty('showSeparated',False);yield 'timer'
    assert not rail.property('visible')
    w.setProperty('showSeparated',True)
    w.setProperty('clock',seps[0]+0.05);yield 'timer'
    assert rail.property('count')==1
    w.setProperty('clock',0);yield 'timer'
    assert rail.property('count')==0
    # CSV: the sustainer file plus one per separated stage.
    out=root/'build'/'stages-export.csv'
    for old in out.parent.glob('stages-export*.csv'):old.unlink()
    b.csv(QUrl.fromLocalFile(str(out)),prop('runId'))
    files=sorted(x.name for x in out.parent.glob('stages-export*.csv'));assert len(files)==3,files
    assert not warnings,warnings[:5]
    print('Stage checks passed')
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
