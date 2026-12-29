"""Simulation-phase checks through the Qt for Python host: flight check from the engine's flight analysis,
the dispersion study with thrust, mass and drag variation and its sensitivity ranking, and the motor comparison.
Usage: python tests/apogee2.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionApogee3Test')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/apogee3-recovery.aerion'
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
def check():
    b.example('A simple model rocket.ork');yield
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
    # Pre-flight stability with the configuration motor loaded matches the engine's launch stability.
    assert abs(w.property('flyStability')-b.model['summary']['stability'])<1e-6,(w.property('flyStability'),b.model['summary'])
    # One flight: the engine measures rod speed, stability, deployment and descent.
    w.go(1);w.launch();yield
    w.go(2);yield 'timer'
    f=prop('flight');a=f['analysis']
    assert a['rodSpeed']>5 and a['minStability']>0.5 and a['deployTime']>a['apogeeTime']-5 and a['descentRate']>0,a
    assert abs(a['bestDelay']-(a['apogeeTime']-a['burnout']))<1e-6,a
    checks=js(w.flightChecks(f['analysis']))
    assert len(checks)==4 and all(c['level'] in (0,1,2) for c in checks),checks
    capture('apogee3-flight-check')
    # Dispersion study with thrust, mass and drag: thrust should rank above wind for a calm small rocket.
    w.go(1)
    find('studyRuns').setProperty('text','16')
    w.runStudy();yield
    st=prop('study')
    assert st['n']==16 and st['factors']['thrust']==4 and st['factors']['mass']==2 and st['factors']['drag']==5,st['factors']
    names=[x['name'] for x in st['sensitivity']]
    assert {'Thrust','Rocket mass','Drag','Wind speed'}<=set(names),names
    thrust=next(x for x in st['sensitivity'] if x['name']=='Thrust');mass=next(x for x in st['sensitivity'] if x['name']=='Rocket mass')
    assert thrust['effect']>0 and mass['effect']<0,(thrust,mass)
    assert st['lowRod']>0 and st['lowStability']>0,st
    yield 'timer'
    capture('apogee3-dispersion')
    # Motor comparison: loads the catalogue on first use, then flies the picks.
    w.go(1)
    w.setProperty('resultView',0)
    typed('QQmlSettings').setProperty('closedGroups','')
    find('compareCount').setProperty('text','5')
    w.runCompare();yield
    if not prop('comparison'):yield
    cmp=prop('comparison');rows=prop('compareRows')
    assert cmp and 1<=len(rows)<=5,(cmp and len(cmp['runs']))
    ok=[r for r in rows if not r.get('error')]
    assert ok and all(r['apogee']>0 and r['delayUsed']>=0 for r in ok),rows
    ap=[r['apogee'] for r in ok];assert ap==sorted(ap,reverse=True),ap
    assert w.property('resultView')==2 and w.property('shownResult')==2 and w.property('page')==2
    w.setProperty('compareSort','code');w.setProperty('compareDesc',False);yield 'timer'
    codes=[r['code'] for r in prop('compareRows')];assert codes==sorted(codes),codes
    w.setProperty('compareSort','apogee');w.setProperty('compareDesc',True);yield 'timer'
    capture('apogee3-compare')
    best=prop('compareRows')[0]
    w.useCompared(best);yield 'timer'
    assert prop('overrideMotor')['key']==best['key'] and w.property('page')==1,prop('overrideMotor')
    lm=prop('loaded');pf=prop('preflight')[0]
    assert lm and lm['code']==best['code'] and abs(w.property('flyStability')-lm['stability'])<1e-9 and 'with '+best['code'] in pf['title'],(lm,pf)
    capture('apogee3-simulation')
    assert not warnings,warnings[:5]
    print('Apogee 3 checks passed')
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
