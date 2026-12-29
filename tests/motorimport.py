"""Motor file import: a user .zip/.eng thrust curve joins the library, is remembered, travels inside the project
and still flies after the project is reopened and the engine restarts.
Usage: python tests/motorimport.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionMotorImportTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/motorimport-recovery.aerion'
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
work=root/'build'/'motorimport'
zipfile_path=work/'DTI_CANSAT2026.zip'
def check():
    assert zipfile_path.exists(),'Copy a sample motor zip to build/motorimport first'
    w.setProperty('rememberImport',False);w.forgetUserMotors()
    b.example('Two stage high power rocket.ork');yield
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
    w.go(4);yield
    n0=len([m for m in prop('library') if not m.get('imported')]);assert n0>1000
    w.importMotorFile(QUrl.fromLocalFile(str(zipfile_path)));yield
    lib=prop('library');mine=[m for m in lib if m.get('imported')]
    assert len(lib)==n0+1 and len(mine)==1 and mine[0]['code']=='H190' and mine[0]['class']=='H',mine
    m=mine[0];assert abs(m['impulse']-237.8)<1 and m['diameter']==76 and m['length']==300
    saved=js(w.userMotorFiles());assert any(f['name']=='DTI_CANSAT2026.zip' for f in saved),saved
    assert prop('pickedMotor')['key']==m['key']
    yield 'timer'
    capture('motorimport-library')
    # Using it puts a copy of the file in the project, then the flight runs on it.
    w.useMotor(m);yield
    assert any(f['name']=='DTI_CANSAT2026.zip' for f in b.edits.get('_motors',[])),list(b.edits)
    # The 76 mm motor cannot fly in the 38.6 mm sustainer mount: the engine refuses with the reason.
    expected['text']='does not fit';find('ejectionDelay').setProperty('text','12');w.launch();yield
    assert 'H190' in expected['seen'] and '38.6 mm inside' in expected['seen'],expected
    # Open the mount up to fit the motor, then it flies.
    mk=prop('mountPart')['key'];w.setField(mk,'diameter',80,0);w.setField(mk,'bore',77,0);yield 'timer'
    yield 'timer'
    find('ejectionDelay').setProperty('text','12');w.launch();yield
    for _ in range(40):   # the first signal can be the re-inspect after the edit; wait for the flight itself
        if not b.busy and not prop('settleQueue') and 'apogee' in (prop('flight') or {}):break
        yield 'timer'
    f=prop('flight');assert f['apogee']>50 and any(e.get('detail')=='H190' for e in f['events']),(f['apogee'],f['events'][:3])
    apogee=f['apogee']
    out=work/'with-imported-motor.aerion';out.unlink(missing_ok=True)
    assert b.save(str(out))
    # Restart the engine and reopen: the motor comes back from the project file alone.
    b.cancel();b.open(QUrl.fromLocalFile(str(out)));yield
    yield 'timer'
    w.go(4);yield 'timer'
    assert any(x['key']==m['key'] for x in prop('library'))
    w.useMotor(m);yield 'timer'
    find('ejectionDelay').setProperty('text','12');w.launch();yield
    for _ in range(40):   # the first signal can be the re-inspect after the edit; wait for the flight itself
        if not b.busy and not prop('settleQueue') and 'apogee' in (prop('flight') or {}):break
        yield 'timer'
    f=prop('flight');assert abs(f['apogee']-apogee)<apogee*0.1,(f['apogee'],apogee)
    assert not warnings,warnings[:5]
    print('Motor import checks passed')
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
expected={'text':None,'seen':''}
def problem(msg):
    if expected['text'] and expected['text'] in msg:
        expected['text']=None;expected['seen']=msg;QTimer.singleShot(250,advance);return
    print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(300000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
