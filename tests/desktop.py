"""Run via the bundled desktop/python.exe. Exercise the QML commands against a fresh project."""
import sys, runpy, traceback, json
from pathlib import Path
root=Path.cwd()
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
desktop=bundle/'desktop'
m=runpy.run_path(str(desktop/'APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionWorkspaceTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/test-recovery.aerion'
b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('initialFile',QUrl())
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
w=e.rootObjects()[0]
def capture(name):
    assert w.grabWindow().save(str(root/'build'/(name+'.png')))
out=root/'build/assembly.aerion'
def check():
    assert len(b.model['components'])==2 and w.property('active')==1
    capture('blank')
    print("start",w.property('active'),b.busy,w.property('sel'),flush=True)
    w.tree('add','NoseCone')
    print("sent",b.busy,b.pending.get('edits'),flush=True)
    yield
    w.tree('add','BodyTube')
    yield
    assert w.property('active')==3
    w.showPresets()
    yield
    capture('presets')
    assert len(w.property('presets'))>500
    w.applyPreset(w.property('presets')[0])
    yield
    b.undo()
    yield
    w.tree('add','TrapezoidFinSet')
    yield
    assert w.property('active')==4
    capture('side')
    w.setProperty('roll',47)
    yield 'timer'
    capture('rolled')
    assert (root/'build/side.png').read_bytes()!=(root/'build/rolled.png').read_bytes()
    w.setProperty('viewMode',1)
    yield 'timer'
    capture('rear')
    w.setProperty('viewMode',2)
    yield 'timer'
    capture('assembled')
    w.select(3)
    w.tree('copy','')
    yield
    assert len(b.model['components'])==7
    w.tree('up','')
    yield
    assert w.property('active')==3
    w.tree('delete','')
    yield
    assert len(b.model['components'])==5
    b.undo()
    yield
    assert len(b.model['components'])==7
    b.redo()
    yield
    assert len(b.model['components'])==5
    w.go(1)
    yield 'timer'
    capture('simulation')
    w.showConditions()
    yield 'timer'
    capture('conditions')
    w.acceptConditions()
    yield 'timer'
    w.saveSetup(True)
    yield
    assert len(b.edits['_sims'])==1 and b.edits['_sims'][0]['options']['isa']
    assert b.save(str(out))
    before=b.edits
    b.open(QUrl.fromLocalFile(str(out)))
    yield
    assert b.edits==before and b.model['components'][4]['kind']=='TrapezoidFinSet'
    assert w.property('setupIndex')==0
    w.removeSetup()
    yield
    assert not b.edits['_sims']
    print('Workspace checks passed')
    app.exit(0)
steps=check()
def advance():
    print('step',len(b.model.get('components',[])),w.property('active'),flush=True)
    try:
        if next(steps)=='timer':QTimer.singleShot(650,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(600,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(600,advance))
b.problem.connect(lambda msg:(print(msg),app.exit(2)))
QTimer.singleShot(55000,lambda:app.exit(4))
status=app.exec()
b.cancel()
del e
sys.exit(status)
