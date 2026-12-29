"""Design optimizer in the app: add a design value from the Optimize tab, run to a target apogee with progress, read
Results > Optimize, apply the best design as one undo step and undo it again; Ctrl+Shift+O opens the tab.
Usage: python tests/optimizer_ui.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionOptimizerTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/optimizer-recovery.aerion'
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
from PySide6.QtCore import QMetaObject,Qt
from PySide6.QtTest import QTest
progress=[]
b.auxiliary.connect(lambda kind,data:kind=='progress' and progress.append(js(data)))
def click(name):assert QMetaObject.invokeMethod(find(name),'click')
def check():
    b.example('A simple model rocket.ork');yield
    closeReport();yield 'timer'
    QTest.keyClick(w,Qt.Key_O,Qt.ControlModifier|Qt.ShiftModifier);yield 'timer'
    assert w.property('page')==1 and w.property('simTab')==4 and find('simOptimize').property('visible')
    # Add the wadding mass as a design value through the part and property pickers.
    names=[p['name'] for p in prop('optParts')]
    find('optPart').setProperty('currentIndex',names.index('Wadding'));yield 'timer'
    spec=[f for f in part(key('MassComponent'))['spec'] if f['type'] in ('num','int') and isinstance(f.get('value'),(int,float))]
    find('optProp').setProperty('currentIndex',[f['key'] for f in spec].index('itemMass'))
    click('optAdd');yield 'timer'
    v=prop('optVars');assert len(v)==1 and v[0]['prop']=='itemMass' and v[0]['part']==key('MassComponent'),v
    assert abs(v[0]['min']-1.4)<1e-9 and abs(v[0]['max']-2.6)<1e-9,v   # +-30 % of 2 g
    w.setOptVar(0,'min',0);w.setOptVar(0,'max',12)
    w.setOptLimit('rodSpeed','on',False)
    find('optTarget').setProperty('text','45')
    find('optBudget').setProperty('text','40')
    before=dict(b.edits)
    w.runOptimize()
    assert w.property('optRunning') and find('optimizeButton').property('text').startswith('Stop')
    yield
    o=prop('optimum')
    assert o['feasible'] and abs(o['best']['metrics']['apogee']-45)/45<0.01,(o['best']['metrics'],o.get('message'))
    assert o['best']['metrics']['minStability']>=1.5 and o['constraints'][0]['name']=='minStability' and o['constraints'][0]['ok']
    assert progress and all(p['op']=='optimize' for p in progress) and progress[-1]['done']==o['evaluations']<=40
    assert w.property('page')==2 and w.property('resultView')==3 and find('optResults').property('visible')
    assert not w.property('optRunning')
    yield 'timer'
    capture('optimizer-results')
    # Apply: one undo step that writes the optimized value; undo restores the design.
    best=o['best']['values'][0]
    w.applyDesign(o['best'],None);yield 'timer';yield 'timer'
    assert b.edits.get(key('MassComponent'),{}).get('itemMass')==best,(b.edits,best)
    # Flown again as an ordinary run in the optimizer's conditions (steady wind, its flight seed) it gives exactly the reported numbers.
    assert isinstance(o['flightSeed'],int)
    w.runSetup(0,{'seed':o['flightSeed'],'deviation':0});yield
    assert prop('flight')['apogee']==o['best']['metrics']['apogee'],(prop('flight')['apogee'],o['best']['metrics']['apogee'])
    b.undo();yield 'timer';yield 'timer'
    assert dict(b.edits)==before,(b.edits,before)
    w.go(1);w.setProperty('simTab',4);yield 'timer'
    capture('optimizer-panel')
    assert not warnings,warnings[:5]
    print('Optimizer desktop checks passed (wadding %.2f g for 45 m, %d flights)'%(best,o['evaluations']))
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
