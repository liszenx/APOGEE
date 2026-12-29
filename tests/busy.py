"""Choosing a file or an example while the engine is briefly busy (a background vehicle update, the motor list) must not be ignored.
Usage: python tests/busy.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionBusyTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/busy-recovery.aerion'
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
b.opened.connect(lambda *_:opened.append(b.model.get('name') or len(kinds())))
def wait(cond,what,tries=40):
    for _ in range(tries):
        if cond():return
        yield 'timer'
    raise AssertionError('timed out: '+what)
def check():
    yield from wait(lambda:'Rocket' in kinds() and not b.busy,'startup design')
    # 1. Example chosen while the engine is busy: it opens once the engine is free.
    b.catalog();assert b.busy
    w.openExample('A simple model rocket.ork')
    yield from wait(lambda:'NoseCone' in kinds() and not b.busy,'example opened after the busy request')
    n=len(kinds())
    # 2. File chosen in the Open dialog while busy: it opens once the engine is free.
    dlg=next(o for o in w.findChildren(QObject) if o.property('nameFilters') and 'Designs' in str(js(o.property('nameFilters'))))
    dlg.setProperty('selectedFile',QUrl.fromLocalFile(str(root/'build/smoke.apogee')))
    b.example('__blank')
    yield from wait(lambda:'NoseCone' not in kinds() and not b.busy,'blank design')
    b.catalog();assert b.busy
    QMetaObject.invokeMethod(dlg,'accepted')
    yield from wait(lambda:'NoseCone' in kinds() and not b.busy,'file opened after the busy request')
    assert core_path().endswith('smoke.apogee'),core_path()
    assert not warnings,warnings[:5]
    print('Busy-engine checks passed')
    app.exit(0)
def core_path():return str(js(b.property('path')) or '')
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(250,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(1500,advance)
QTimer.singleShot(120000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
