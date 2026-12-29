"""Replay performance with the exhaust plume: frames per second while playing a TVC flight through its burn at each
effects level (Off, Low, Medium, High), meshes rebuilt during playback (must be none), and the adaptive drop when frames
are held below 50 per second for 2 s. Medium must reach median >= 58 and 5th percentile >= 45 frames per second.
Usage: python tests/replay_perf.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback, time, statistics
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QObject
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionReplayPerfTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
PartMesh=m['PartMesh']
b=m['Bridge']()
b.recovery=root/'build/replayperf-recovery.aerion'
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
def settings():return next(o for o in w.findChildren(QObject) if o.property('plumeAdaptive') is not None)
def closeReport():
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
stamps=[];slow=[False]
def swapped():
    stamps.append(time.perf_counter())
    # Holds the frame rate near 28 per second to exercise the adaptive drop. Every other frame stalls 60 ms,
    # so frames arrive in uneven short/long pairs, as seen on this laptop when it presents at 60 Hz.
    if slow[0]:
        slow.append(0)
        if len(slow)%2:time.sleep(0.06)
w.frameSwapped.connect(swapped)
results={}
def check():
    b.example('A simple model rocket.ork');yield
    closeReport();yield 'timer'
    # The finned rocket with its motor in a gimbal in the body tube (the inner tube removed).
    b.revise({'_tree':[dict(target='11',action='delete'),dict(target='3',kind='TvcMount',action='add')],'3':{'mount':True},'n1.0':{'tvcOn':True}});yield
    yield 'timer'
    b.catalog();yield
    c6=next(x['key'] for x in prop('library') if x['code']=='C6' and 'Estes' in x['maker'])
    w.runSetup(0,{'seed':5,'deviation':0,'wind':1,'motor':c6,'mountKey':'3','delay':5});yield
    assert len(prop('flight')['rows'][0])==24
    w.go(3);yield 'timer'
    s=settings();s.setProperty('plumeAdaptive',False)
    rate=[o for o in w.findChildren(QObject) if o.property('model')==['0.25×','0.5×','1×','2×','4×']][0]
    rate.setProperty('currentIndex',0)   # quarter speed keeps the 1.8 s burn on screen for the measurement
    for level,name in enumerate(['Off','Low','Medium','High']):
        s.setProperty('plume',level);w.setProperty('clock',0.15);yield 'timer'
        builds=PartMesh.builds
        del stamps[:]
        w.setProperty('playing',True)
        yield 'measure'
        w.setProperty('playing',False)
        gaps=[b_-a for a,b_ in zip(stamps,stamps[1:])]
        fps=sorted(1/g for g in gaps if g>0)
        median=statistics.median(fps);p5=fps[int(len(fps)*0.05)]
        rebuilt=PartMesh.builds-builds
        results[name]=(median,p5,len(stamps),rebuilt)
        print('%-6s median %5.1f fps   p5 %5.1f fps   frames %4d   meshes rebuilt %d   (clock %.2f s)'%(name,median,p5,len(stamps),rebuilt,prop('clock')))
        assert rebuilt==0,'meshes were rebuilt during playback'
        assert prop('clock')<1.86,'measurement left the burn'
    med,p5,_,_=results['Medium']
    assert med>=58 and p5>=45,results['Medium']
    # Adaptive: frames held near 25 per second for over 2 s lower the effects level one step.
    s.setProperty('plume',3);s.setProperty('plumeAdaptive',True);w.setProperty('clock',0.15);yield 'timer'
    assert prop('effects')==3
    w.setProperty('playing',True)
    yield 'measure'
    w.setProperty('playing',False)
    assert prop('effects')==3,'adaptive lowered effects at a normal frame rate'
    w.setProperty('clock',0.15);yield 'timer'
    slow[0]=True;w.setProperty('playing',True)
    yield 'measure'
    slow[0]=False;w.setProperty('playing',False)
    assert prop('effects')==2,prop('effects')
    print('Adaptive drop: High to Medium after frames stayed below 50 per second')
    s.setProperty('plume',2);s.setProperty('plumeAdaptive',True)
    assert not warnings,warnings[:5]
    print('Replay performance checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        r=next(steps)
        if r=='timer':QTimer.singleShot(700,advance)
        elif r=='measure':QTimer.singleShot(3200,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(250,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(250,advance))
b.finished.connect(lambda *_:QTimer.singleShot(250,advance))
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(240000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
