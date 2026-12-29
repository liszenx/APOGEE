"""Monte Carlo study in the app: two-stage study with progress, per-stage landing ellipses, confidence intervals and
failure modes; the same seed gives the same study with one thread; stopping keeps the finished flights.
Usage: python tests/montecarlo_ui.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionMonteCarloTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/montecarlo-recovery.aerion'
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
progress=[]
stopAt=[None]
def onProgress(kind,data):
    if kind!='progress':return
    d=js(data);progress.append(d)
    if stopAt[0] is not None and d['done']>=stopAt[0]:
        stopAt[0]=None;w.stopStudy()
b.auxiliary.connect(onProgress)
def check():
    b.example('Two stage high power rocket.ork');yield
    w.go(1);yield 'timer'
    find('studyRuns').setProperty('text','40')
    find('studySeed').setProperty('text','5')
    w.runStudy()
    assert w.property('studyRunning') and find('studyButton').property('text').startswith('Stop')
    yield
    st=prop('study')
    assert st['n']+st['failed']==40 and not st['cancelled'],(st['n'],st['failed'])
    assert progress and progress[-1]['done']==40 and progress[-1]['threads']>=1,progress[-1:]
    assert len(st['branches'])==2 and len(st['sets'])==2 and all(s['points'] and s['ellipse'] for s in st['sets']),[len(s['points']) for s in st['sets']]
    m=st['metrics']['apogee'];assert m['meanCi'][0]<m['mean']<m['meanCi'][1] and m['p5']<=m['p50']<=m['p95'],m
    assert {x['code'] for x in st['modes']}>={'aborted','unstable','rod','hard','ballistic'},st['modes']
    assert len(st['assumptionList'])>=7 and len(st['limitations'])>=4
    assert w.property('resultView')==1 and w.property('page')==2
    assert find('studyMetrics').property('count')==7 and find('studyModes').property('count')==len(st['modes'])
    first=[r['apogee'] for r in st['runs']]
    sb=max(b['speed'] for r in st['runs'] if not r.get('error') for b in r['branches'])
    assert abs(st['highHit']-max(sb,max(r['groundSpeed'] for r in st['runs'] if not r.get('error'))))<1e-9
    closeReport();yield 'timer'
    capture('montecarlo-results')
    # Same seed again with 1 thread: the same study.
    w.go(1);yield 'timer'
    find('studyThreads').setProperty('text','1')
    w.runStudy();yield
    again=prop('study')
    assert again['threads']==1 and [r['apogee'] for r in again['runs']]==first
    # Stop a long study partway: the finished flights are kept and the engine keeps running.
    w.go(1);yield 'timer'
    find('studyThreads').setProperty('text','0')
    find('studyRuns').setProperty('text','1500')
    stopAt[0]=12
    w.runStudy();yield
    st=prop('study')
    assert st['cancelled'] and 12<=st['attempted']<1500 and st['n']>0,(st['cancelled'],st['attempted'])
    assert not w.property('studyRunning') and not w.property('studyStopping')
    w.go(1);yield 'timer'
    w.launch();yield
    assert len(prop('flight')['stages'])==2
    assert not warnings,warnings[:5]
    print('Monte Carlo desktop checks passed (stopped after %d of 1500)'%st['attempted'])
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
