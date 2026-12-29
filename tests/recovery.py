"""Run with the bundled Python after --smoke. Private copies only, no user projects."""
from pathlib import Path
import json, runpy, sys, tempfile, time, shutil
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtCore import QUrl, QObject, QMetaObject, QEventLoop, QTimer, QLockFile
from PySide6.QtGui import QGuiApplication
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtQml import QQmlApplicationEngine,qmlRegisterType
app=QGuiApplication([])
app.setApplicationName('APOGEERecoveryTest')
app.setOrganizationName('APOGEETests')
app.setQuitOnLastWindowClosed(False)
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
def wait(predicate):
    deadline=time.monotonic()+25
    while not predicate():
        loop=QEventLoop();QTimer.singleShot(25,loop.quit);loop.exec()
        assert time.monotonic()<deadline,(problems,warnings)
def invoke(obj,method):
    assert QMetaObject.invokeMethod(obj,method)
def visible(obj):return obj.property('visible')
problems=[];warnings=[]
with tempfile.TemporaryDirectory(dir=root/'build') as tmp:
    folder=Path(tmp)
    original=(root/'build/smoke.apogee').read_bytes()
    legacy=folder/'recovery.aerion'
    other=folder/('recovery-'+'a'*36+'-Other.apogee')
    active=folder/('recovery-'+'b'*36+'-Busy.apogee')
    for f in [legacy,other,active]:f.write_bytes(original)
    lock=QLockFile(str(active)+'.lock');assert lock.tryLock(0)
    b=m['Bridge'](folder)
    assert set(b.copies)=={legacy,other} and any('Other' in s for s in b.labels),b.labels
    b.problem.connect(problems.append)
    e=QQmlApplicationEngine()
    e.warnings.connect(lambda ws:warnings.extend(x.toString() for x in ws))
    ctx=e.rootContext()
    for k,v in dict(core=b,smoke=False,welcomeOnStart=True,initialFile=QUrl()).items():ctx.setContextProperty(k,v)
    e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
    assert e.rootObjects(),warnings
    w=e.rootObjects()[0]
    def child(name):return w.findChild(QObject,name)
    recovery=child('recoveryDialog');dialog=child('unsavedDialog')
    wait(lambda:visible(recovery))
    child('recoveryChoice').setProperty('currentIndex',b.copies.index(legacy))
    invoke(recovery,'accept')
    wait(lambda:b.modified and not b.busy)
    assert b.recovery==legacy and not b.filename and not w.property('welcomeOpen')
    b.saveRecovery();wait(lambda:not b.writer)
    assert legacy.exists() and not b.tryLock(legacy)
    w.newDesign();wait(lambda:visible(dialog))
    invoke(dialog,'reject');wait(lambda:not visible(dialog))
    assert legacy.exists() and b.modified
    bad=folder/'broken.apogee';bad.write_text('{}')
    b.open(QUrl.fromLocalFile(str(bad)));wait(lambda:len(problems)==1)
    assert legacy.exists() and b.modified
    problems.clear()
    target=folder/'copied.apogee'
    assert b.save(str(target)) and not legacy.exists()
    b.modified=True;b.saveRecovery();wait(lambda:not b.writer)
    first=b.recovery;assert first.exists() and 'copied' in first.name
    b.filename=str(folder/'missing'/'fail.apogee')
    w.newDesign();wait(lambda:visible(dialog));invoke(dialog,'accept')
    wait(lambda:len(problems)>0)
    assert first.exists() and b.modified
    problems.clear()
    b.filename=str(target)
    w.newDesign();wait(lambda:visible(dialog));invoke(dialog,'accept')
    wait(lambda:not b.busy and not b.modified and not b.filename)
    assert not first.exists() and target.with_suffix('.apogee.bak').exists()
    b.modified=True;b.saveRecovery();second=b.recovery
    assert second!=first
    w.close();wait(lambda:visible(dialog));invoke(dialog,'discarded')
    wait(lambda:not visible(w))
    assert not second.exists() and other.read_bytes()==active.read_bytes()==original
    assert not problems and not warnings,(problems,warnings)
    lock.unlock();b.cancel();b.settleWriter()
    del e
    print('PASS: legacy recovery, active lock, Cancel, rejected open/save, Save, backup, Discard and separate copies')
