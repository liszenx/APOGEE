"""Stage builder in the app: the dialog previews the engine's plan, adds a complete lower stage without touching the
existing one, gives its motor to the flight setup, flies as two stages, and undo removes it in one step.
Usage: python tests/builder.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionBuilderTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/builder-recovery.aerion'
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
    raise AssertionError('vehicle physics never arrived')
def planned(sb):
    for _ in range(20):
        if sb.property('current'):return
        yield 'timer'
    raise AssertionError('no plan: '+str(js(sb.property('plan')))[:300])
def check():
    b.example('A simple model rocket.ork');yield
    w.go(4);yield
    c6=next(m for m in prop('library') if m['code']=='C6' and m['maker']=='Estes')
    w.go(0);yield 'timer'
    before={p['key']:(p['name'],p.get('spec')) for p in parts()}
    sb=find('stageBuilder')
    sb.begin()
    yield from planned(sb)
    plan=js(sb.property('plan'));assert not plan['errors'] and plan['motor'] is None,plan
    assert plan['diameter']==plan['aboveDiameter'] and not plan['transition'],plan
    # The motor comes from the library, as for any mount.
    w.setProperty('stagingTarget','__builder');w.useMotor(c6)
    assert sb.property('visible') and js(sb.property('motor'))['key']==c6['key']
    yield from planned(sb)
    # A wider booster: a transition is planned; with a parachute sized for 5 m/s.
    find('builderDiameter').setProperty('text','30');sb.ask()
    rec=find('builderRecovery');rec.setProperty('currentIndex',2);sb.ask()
    yield from planned(sb)
    plan=js(sb.property('plan'))
    assert plan['transition'] and plan['recovery']['chute'] and abs(plan['recovery']['chute']['descent']-5)<0.6,plan
    assert find('builderAdd').property('enabled')
    capture('builder-dialog')
    sb.add();yield
    yield from settle()
    ps=parts();stages=[p for p in ps if p['kind']=='AxialStage']
    assert len(stages)==2 and stages[1]['name']=='Booster',[s['name'] for s in stages]
    for k,(name,spec) in before.items():assert k in {p['key'] for p in ps},name
    d=prop('stagingDraft')['motors'];mk=next(iter(d));assert d[mk]=={'motor':c6['key'],'ejectionDelay':0} and part(mk)['mount'],d
    assert prop('multiStage') and len(prop('vehiclePhases'))==2
    assert not [c for c in prop('vehicleInfo')['checks'] if c['severity']=='error'],prop('vehicleInfo')['checks']
    w.go(1);yield 'timer'
    capture('builder-setup')
    w.launch();yield
    f=prop('flight');assert len(f['stages'])==2 and f['stages'][1]['recovered'],[(s['name'],s['recovered']) for s in f['stages']]
    capture('builder-results')
    # Undo removes the whole stage in one step.
    w.go(0);yield 'timer'
    b.undo();yield
    assert len([p for p in parts() if p['kind']=='AxialStage'])==1
    assert not warnings,warnings[:5]
    print('Builder checks passed')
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
