"""Apogee 1 checks through the Qt for Python host: live edits, gesture undo, tree drag, clipboard, shortcuts, themes.
Usage: desktop/python.exe tests/apogee1.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,Qt
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtTest import QTest
app=QGuiApplication([])
app.setApplicationName('AerionApogeeTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/apogee-recovery.aerion'
b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('initialFile',QUrl())
e.warnings.connect(lambda ws:[print('QML',x.toString()) for x in ws])
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
assert e.rootObjects(),'QML failed to load'
w=e.rootObjects()[0]
def capture(name):assert w.grabWindow().save(str(root/'build'/(name+'.png')))
def parts():return b.model['components']
def key(kind,n=0):return [p['key'] for p in parts() if p['kind']==kind][n]
def part(k):return next(p for p in parts() if p['key']==k)
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def spec(k,field):return next(s for s in part(k)['spec'] if s['key']==field)['value']
expect_problem=[False]
def check():
    w.setTheme(0)
    w.tree('add','NoseCone');yield
    w.tree('add','BodyTube');yield
    w.tree('add','TrapezoidFinSet');yield
    nose,tube,fins=key('NoseCone'),key('BodyTube'),key('TrapezoidFinSet')
    assert part(fins)['parent']==tube
    # Live edit: a choice applies at once, no Apply button.
    w.selectKey(nose)
    w.beginGesture(nose+'/shape');w.setField(nose,'shape','POWER',0);yield
    assert spec(nose,'shape')=='POWER' and any(s['key']=='shapeParam' for s in part(nose)['spec'])
    # One slider drag = one undo step, however many values it sends.
    before=len(b.backward);original=spec(nose,'length')
    w.beginGesture(nose+'/length')
    for v in (150,175,200):
        w.setField(nose,'length',v,0);yield
    assert abs(spec(nose,'length')-200)<1e-6 and len(b.backward)==before+1,(len(b.backward),before)
    w.setProperty('adding',False)
    yield 'timer'
    capture('apogee-dark-inspector')
    b.undo();yield
    assert abs(spec(nose,'length')-original)<1e-6,'one undo restores the whole drag'
    b.redo();yield
    # Override switch stores the calculated value and enables the field.
    w.beginGesture(tube+'/massOn');w.setField(tube,'massOn',True,0);yield
    assert spec(tube,'massOn') and b.edits[tube].get('mass') is not None
    # Engine rejection is shown in the panel, not as a dialog.
    expect_problem[0]=True
    w.beginGesture(nose+'/length');w.setField(nose,'length',-5,0);yield
    assert 'Length must be within' in w.property('liveError'),w.property('liveError')
    expect_problem[0]=False
    # Drag the fins from the first tube into a second tube.
    w.selectKey(key('AxialStage'))
    w.tree('add','BodyTube');yield
    tube2=key('BodyTube',1)
    yield 'timer'
    rows=[p['key'] for p in parts()]
    w.beginDrag(fins)
    target=js(w.computeDrop(rows.index(tube2)*31+15))
    w.setProperty('drop',target)
    assert target['ok'] and target['inside'] and target['parent']==tube2,target
    bad=js(w.computeDrop(rows.index(nose)*31+15))
    assert not bad['ok'] and 'cannot hold' in bad['reason'],bad
    w.setProperty('drop',target)
    w.finishDrag();yield
    assert part(fins)['parent']==tube2 and w.property('selKey')==fins
    b.undo();yield
    assert part(fins)['parent']==tube
    b.redo();yield
    # Keyboard: Ctrl+C / Ctrl+V / Delete / Ctrl+Z act on the tree selection.
    w.selectKey(tube2)
    w.requestActivate();QTest.qWait(200)
    count=len(parts())
    QTest.keyClick(w,Qt.Key_C,Qt.ControlModifier)
    assert w.property('board') is not None
    QTest.keyClick(w,Qt.Key_V,Qt.ControlModifier);yield
    assert len(parts())==count+2,'tube and its fins pasted'
    pasted=w.property('selKey')
    QTest.keyClick(w,Qt.Key_Delete);yield
    assert len(parts())==count and all(p['key']!=pasted for p in parts())
    QTest.keyClick(w,Qt.Key_Z,Qt.ControlModifier);yield
    assert len(parts())==count+2
    w.selectKey(pasted)
    QTest.keyClick(w,Qt.Key_D,Qt.ControlModifier);yield
    assert len(parts())==count+4
    w.selectKey(nose);w.setProperty('adding',False)
    yield 'timer'
    capture('apogee-dark-design')
    w.setTheme(1)
    yield 'timer'
    capture('apogee-light-design')
    w.setProperty('adding',True)
    yield 'timer'
    capture('apogee-light-parts')
    w.setTheme(0)
    yield 'timer'
    capture('apogee-dark-parts')
    assert b.save(str(root/'build/apogee.aerion'))
    saved=b.edits
    b.open(QUrl.fromLocalFile(str(root/'build/apogee.aerion')));yield
    assert b.edits==saved and spec(nose,'shape')=='POWER'
    print('Apogee 1 checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(700,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(250,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(250,advance))
def problem(msg):
    if expect_problem[0]:QTimer.singleShot(250,advance)
    else:print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(90000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
