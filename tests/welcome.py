"""Welcome window at startup: recent projects (name, time, size, kind; missing files flagged), opening one, and File > Open recent.
Usage: python tests/welcome.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionWelcomeTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/welcome-recovery.aerion'
b.recovery.unlink(missing_ok=True)
import json,time,os
from PySide6.QtCore import QSettings
real=root/'build/smoke.apogee';missing=root/'build/no-such-project.apogee'
QSettings().setValue('recent',json.dumps([{'path':str(missing),'opened':time.time()*1000-90*86400e3},{'path':str(real),'opened':time.time()*1000-3*3600e3}]))
QSettings().setValue('welcome',True);QSettings().sync()
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('welcomeOnStart',True)
ctx.setContextProperty('initialFile',QUrl())
warnings=[]
e.warnings.connect(lambda ws:[warnings.append(x.toString()) or print('QML',x.toString()) for x in ws])
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
assert e.rootObjects(),'QML failed to load'
w=e.rootObjects()[0]
w.resize(1440,900)
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def prop(name):return js(w.property(name))
def wait(cond,what,tries=40):
    for _ in range(tries):
        if cond():return
        yield 'timer'
    raise AssertionError('timed out: '+what)
def items(root=None):
    out=[];stack=[root or w.contentItem()]
    while stack:
        it=stack.pop()
        if not hasattr(it,'property') or not hasattr(it,'childItems'):continue
        out.append(it);stack.extend(it.childItems())
    return out
def check():
    yield from wait(lambda:not b.busy and b.model.get('components'),'start')
    assert prop('welcomeOpen'),'welcome window open at startup'
    rows=prop('recentRows')
    assert [r['exists'] for r in rows]==[False,True],rows
    assert rows[1]['kind']=='APOGEE' and rows[1]['size']>1000 and rows[1]['name']=='smoke',rows[1]
    assert w.ago(time.time()*1000-100*86400e3)=='3 months ago' and w.ago(time.time()*1000-3.5*3600e3)=='3 hours ago'
    yield 'timer'
    w.grabWindow().save(str(root/'build/welcome.png'))
    # The missing file is reported and dropped; the real one opens and goes to the top of the list.
    w.openRecent(rows[0]);yield 'timer'
    assert len(prop('recentRows'))==1
    w.openRecent(prop('recentRows')[0])
    yield from wait(lambda:not prop('welcomeOpen') and str(b.property('path')).endswith('smoke.apogee') and not b.busy,'recent project opened')
    assert prop('recentRows')[0]['path'].endswith('smoke.apogee')
    # Saving under a new name adds it to the list; Home reopens the window.
    out=root/'build/welcome-saved.apogee';out.unlink(missing_ok=True)
    assert b.save(str(out));yield 'timer'
    assert prop('recentRows')[0]['name']=='welcome-saved',prop('recentRows')[:2]
    w.setProperty('welcomeOpen',True);yield 'timer'
    w.grabWindow().save(str(root/'build/welcome-2.png'))
    w.setProperty('welcomeOpen',False)
    assert not warnings,warnings[:5]
    print('Welcome checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(400,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc();app.exit(3)
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
w.resize(1440,900)
QTimer.singleShot(1500,advance)
QTimer.singleShot(120000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
