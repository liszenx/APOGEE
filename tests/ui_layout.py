"""Layout of the redesigned window: how much of it the drawing gets, every command reachable from the command search,
the layout shortcuts (ribbon, side panels, focus mode, workspaces) and both themes at two window sizes without QML warnings.
Usage: python tests/ui_layout.py [bundle folder, default dist/APOGEE]   (UI_QML=path measures another Main.qml)"""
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
app.setApplicationName('AerionLayoutTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/layout-recovery.aerion'
b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('initialFile',QUrl())
warnings=[]
e.warnings.connect(lambda ws:[warnings.append(x.toString()) or print('QML',x.toString()) for x in ws])
import os
qml=os.environ.get('UI_QML') or str(bundle/'ui/Main.qml')
e.load(QUrl.fromLocalFile(qml))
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
from PySide6.QtTest import QTest
from PySide6.QtQml import QQmlExpression,QQmlEngine
from PySide6.QtCore import Qt
def drawingShare():
    d=typed('Drawing')
    return d.property('width')*d.property('height')/(w.property('width')*w.property('height'))
def key(k,mod=Qt.NoModifier):QTest.keyClick(w,k,mod)
def qml(expr):
    """Evaluate a QML expression in the window's context (for Repeater items, which are not QObject children)."""
    v=QQmlExpression(QQmlEngine.contextForObject(w),w,expr).evaluate()
    return v[0] if isinstance(v,tuple) else v
report=[]
def check():
    b.example('Two stage high power rocket.ork');yield
    closeReport();yield 'timer'
    w.resize(1440,900);yield 'timer'
    share=drawingShare();report.append('drawing %.1f %% of a 1440 x 900 window'%(share*100))
    if os.environ.get('UI_QML'):
        print('\n'.join(report));app.exit(0);return
    # Camera tools leave project state and undo history alone.
    w.setTheme(3);w.setProperty('viewMode',2);yield 'timer'
    scene=find('designScene');preset=find('cameraPreset');lamp=find('studioLamp')
    assert find('cameraBar').property('visible') and scene.property('studioLight')
    state=(b.modified,b.edits,len(b.backward))
    for i in (1,2,3,4,0):
        preset.activated.emit(i)
        assert scene.property('cameraIndex')==i
        assert scene.property('zoom')==1
    scene.zoomAt(2,scene.property('width')/2+25,scene.property('height')/2-10)
    assert scene.property('zoom')==2 and scene.property('offsetX')==-25 and scene.property('offsetY')==10
    scene.zoomAt(100,0,0);assert scene.property('zoom')==12
    scene.zoomAt(0.001,0,0);assert abs(scene.property('zoom')-0.2)<0.0001
    scene.setProperty('yaw',23)
    assert preset.property('displayText')=='Custom'
    scene.reset();assert scene.property('offsetX')==0 and scene.property('cameraIndex')==0
    lamp.clicked.emit();assert not scene.property('studioLight')
    lamp.clicked.emit();assert scene.property('studioLight')
    assert state==(b.modified,b.edits,len(b.backward))
    w.resize(1280,720);yield 'timer';capture('camera-studio')
    assert not find('ribbonBody').property('interactive'), 'Model tools should fit at 1280 pixels'
    w.resize(1440,900);w.setProperty('viewMode',0);yield 'timer'
    assert not find('cameraBar').property('visible')
    report.append('Camera presets, cursor zoom, light switch and design state passed')
    # Every command is in the command search.
    listed={a.property('text') for a in js(w.property('allCommands'))}
    cmds=[o for o in w.findChildren(QObject) if o.metaObject().indexOfProperty('hint')>=0 and o.metaObject().indexOfProperty('keys')>=0 and o.metaObject().indexOfProperty('shortcut')>=0]
    missing=[o.property('text') for o in cmds if o.property('text') not in listed]
    assert len(cmds)>=50 and not missing,(len(cmds),missing)
    # Ribbon, panels and focus mode give the drawing more room, and come back.
    ribbon=find('ribbonBody');assert ribbon.property('visible')
    key(Qt.Key_F1,Qt.ControlModifier);yield 'timer'
    collapsed=drawingShare();assert not ribbon.property('visible') and collapsed>share
    key(Qt.Key_F1,Qt.ControlModifier);yield 'timer'
    assert ribbon.property('visible')
    key(Qt.Key_B,Qt.ControlModifier);yield 'timer'
    noTree=drawingShare();assert noTree>share and find('showBrowser').property('visible')
    key(Qt.Key_I,Qt.ControlModifier);yield 'timer'
    noPanels=drawingShare();assert noPanels>noTree
    key(Qt.Key_B,Qt.ControlModifier);key(Qt.Key_I,Qt.ControlModifier);yield 'timer'
    assert abs(drawingShare()-share)<0.01
    key(Qt.Key_F11);yield 'timer'
    focus=drawingShare();assert not find('ribbon').property('visible') and focus>=0.7,focus
    key(Qt.Key_F11);yield 'timer'
    assert abs(drawingShare()-share)<0.01
    report.append('collapsed ribbon / no assembly / no side panels / focus mode: %.1f / %.1f / %.1f / %.1f %%'%(collapsed*100,noTree*100,noPanels*100,focus*100))
    # Workspaces from the keyboard, and the Results tabs only when there is something to show.
    for i,k in enumerate([Qt.Key_1,Qt.Key_2,Qt.Key_3,Qt.Key_4,Qt.Key_5]):
        key(k,Qt.AltModifier);yield 'timer'
        assert w.property('page')==i,(i,w.property('page'))
    w.go(0);w.chooseRibbonTab(2);assert w.property('designTab')==2;w.chooseRibbonTab(0)
    w.go(1);yield 'timer'
    w.launch();yield
    w.go(2);yield 'timer'
    tabs=[qml('ribbonTabRepeater.itemAt(%d).enabled'%i) for i in range(4)]
    assert tabs==[True,False,False,False],tabs
    # Both themes at both sizes, every workspace.
    for size in ((1440,900),(1280,720)):
        w.resize(*size)
        for theme in (0,1,3):
            w.setTheme(theme)
            for pg in range(5):
                w.go(pg);yield 'timer'
                assert find('topBar').property('width')>0 and find('statusBar').property('visible')
                # Repeated window grabs of the Replay 3D view can stall in the test harness; apogee4 captures Replay.
                if pg!=3:capture('layout-%dx%d-%s-%d'%(size[0],size[1],{0:'dark',1:'light',3:'studio'}[theme],pg))
    w.setTheme(0);w.resize(1440,900);w.go(0)
    assert not warnings,warnings[:5]
    print('\n'.join(report))
    print('Layout checks passed')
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
