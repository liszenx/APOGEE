"""Exercise menus, configuration removal, Undo and saved titles after --smoke."""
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
app.setQuitOnLastWindowClosed(False)
app.setApplicationName('APOGEEDocumentTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/document-test-recovery.apogee'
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
import tempfile,time
from PySide6.QtCore import QEventLoop,QPoint,QPointF
from PySide6.QtQuick import QQuickItem
def pause(ms=100):
    loop=QEventLoop();QTimer.singleShot(ms,loop.quit);loop.exec()
def wait(test):
    deadline=time.monotonic()+25
    while not test():
        pause(35)
        assert not errors,errors
        assert time.monotonic()<deadline,(warnings,b.operation)
    pause(80)
def ready():wait(lambda:bool(b.model) and not b.busy)
def title(expected):
    pause()
    assert w.property('projectName')==expected and expected in w.title() and find('projectLabel').property('text')==expected,(w.title(),w.property('projectName'),expected)
def click(item):
    pos=item.mapToScene(item.boundingRect().center()).toPoint()
    QTest.mouseClick(w,Qt.LeftButton,Qt.NoModifier,pos)
    pause()
errors=[]
b.problem.connect(errors.append)
try:
    with tempfile.TemporaryDirectory(dir=root/'build') as tmp:
        folder=Path(tmp)
        ready();w.setTheme(3);title('Untitled')
        path=folder/'Project.01.apogee'
        path.write_bytes((root/'build/smoke.apogee').read_bytes())
        b.open(QUrl.fromLocalFile(str(path)));ready();closeReport()
        title('Project.01')
        renamed=folder/'New name.apogee'
        assert b.save(str(renamed));title('New name')
        for width in (960,1280):
            w.resize(width,720);pause(340)
            for label in ('File','Edit','View','Insert','Simulation','Help'):
                assert not find('menuLabel'+label).property('truncated'),label
        pos=qml('mainMenu.itemAt(0).mapToItem(null,12,14)')
        QTest.mouseClick(w,Qt.LeftButton,Qt.NoModifier,pos.toPoint())
        pause(500)
        assert find('fileMenu').property('visible')
        capture('file-menu')
        key(Qt.Key_Escape);pause()
        w.go(1);pause(500)
        names=lambda:[c['name'] for c in b.model['configs']]
        original=names()
        assert len(original)>2
        runs=len(b.project['runs'])
        w.setProperty('configId',1);w.saveSetup(True);ready()
        w.setProperty('configId',2);w.saveSetup(True);ready()
        assert [s['base'] for s in b.edits['_sims']]==[1,2]
        w.chooseSetup(0);pause(850)
        capture('config-controls')
        dialog=find('removeSimulationDialog')
        click(find('deleteConfiguration'));wait(lambda:dialog.property('visible'))
        pause(350);capture('delete-config')
        dialog.reject();pause()
        assert names()==original
        click(find('deleteConfiguration'));wait(lambda:dialog.property('visible'))
        click(find('confirmRemoval'));ready()
        assert names()==original[:1]+original[2:],names()
        assert find('configPicker').property('displayText')==names()[w.property('configId')],'the list shows another configuration than the selected one'
        assert [s['base'] for s in b.edits['_sims']]==[1]
        b.undo();ready();assert names()==original and len(b.edits['_sims'])==2
        b.redo();ready();assert names()==original[:1]+original[2:]
        assert b.save(str(renamed))
        w.newDesign();ready();title('Untitled')
        b.open(QUrl.fromLocalFile(str(renamed)));ready();closeReport()
        title('New name');assert names()==original[:1]+original[2:]
        assert len(b.project['runs'])==runs and w.property('configId')==1
        w.go(1);pause(450)
        click(find('deleteSetup'));wait(lambda:dialog.property('visible'))
        click(find('confirmRemoval'));ready();assert b.edits['_sims']==[]
        while w.property('canRemoveConfig'):
            last=names();i=len(last)-1
            w.deleteConfiguration(i);ready()
            if i:assert names()==last[:-1]
        assert len(names())==1 and names()[0].startswith('Default'),names()
        assert not find('deleteConfiguration').property('enabled')
        assert len(b.project['runs'])==runs
        b.undo();ready();assert names()==original[:1]
        # A trash icon in each row of the open lists deletes that row. What is selected and typed stays, whichever row goes.
        b.modified=False;b.open(QUrl.fromLocalFile(str(path)));ready();closeReport();w.go(1);pause(450);assert names()==original
        w.setProperty('configId',0);w.saveSetup(True);ready();w.setProperty('configId',3);w.saveSetup(True);ready()
        configs,setups=find('configPicker'),find('setupPicker');shown=lambda:(configs.property('displayText'),setups.property('displayText'))
        def on(box,expr):
            x=QQmlExpression(QQmlEngine.contextForObject(box),box,expr);v=x.evaluate();assert not x.hasError(),x.error().toString()
            return v[0] if isinstance(v,tuple) else v
        def trash(box,row):
            click(box);wait(lambda:on(box,'popup.opened'));pause(150)
            item=on(box,'popup.contentItem.itemAtIndex(%d)'%row)
            icon=item.findChild(QQuickItem,'rowDelete');return item,icon
        def drop(box,row,sure=True):
            item,icon=trash(box,row);assert icon and icon.isVisible(),row
            if len(shots)<1:shots.append(capture('delete-row'))
            click(icon);wait(lambda:dialog.property('visible'));assert not on(box,'popup.visible')
            label=dialog.property('label')
            if sure:click(find('confirmRemoval'));ready();pause(200)
            else:dialog.reject();pause()
            return label
        shots=[];count=len(b.edits['_sims']);last=count-1
        w.chooseSetup(-1);w.setProperty('configId',2);typed=qml('settingsFields.itemAt(0).value');typed.setProperty('text','7.5');qml('delay').setProperty('text','4');pause(200)
        was=shown();assert was[0]==original[2]
        assert drop(configs,4,False)==original[4] and names()==original and shown()==was   # Cancel changes nothing
        assert drop(configs,4)==original[4];assert names()==original[:4] and shown()==was and w.property('configId')==2
        assert drop(configs,0)==original[0];assert names()==original[1:4] and shown()==was and w.property('configId')==1
        assert typed.property('text')=='7.5' and qml('delay').property('text')=='4','the form was cleared'
        assert all(0<=s['base']<3 for s in b.edits['_sims']) and len(b.edits['_sims'])<count   # those that used it went too
        form=lambda:(shown(),typed.property('text'),qml('delay').property('text'))
        filled=form();assert filled==(was,'7.5','4')
        # Undo and Redo keep the selected configuration and the form as well, whatever comes back above it.
        b.undo();ready();pause(200);assert names()==original[:4] and form()==filled and w.property('configId')==2
        b.undo();ready();pause(200);assert names()==original and form()==filled and w.property('configId')==2
        b.redo();ready();b.redo();ready();pause(200);assert names()==original[1:4] and form()==filled and w.property('configId')==1
        b.undo();ready();b.undo();ready();pause(200);assert names()==original and form()==filled
        # Setups: one before and one after the chosen one, then the chosen one itself. "New setup" cannot be deleted.
        while len(b.edits['_sims'])<4:w.setProperty('configId',1);w.saveSetup(True);ready()
        w.chooseSetup(1);pause(200);was=shown();keep=b.edits['_sims'][1];assert trash(setups,0)[1] is None;on(setups,'popup.close()');pause(200)
        typed.setProperty('text','6.5');n=len(b.edits['_sims'])
        drop(setups,n);assert b.edits['_sims'][1]==keep and w.property('setupIndex')==1 and shown()==was
        drop(setups,1);assert b.edits['_sims'][0]==keep and w.property('setupIndex')==0 and shown()==was and typed.property('text')=='6.5'
        drop(setups,1);assert keep not in b.edits['_sims'] and w.property('setupIndex')==-1 and setups.property('displayText')=='New setup'
        # Undo and Redo around a chosen setup: the list and the form stay on the same one, so "Update setup" changes no other.
        b.undo();ready();pause(200);assert w.property('setupIndex')==-1 and keep in b.edits['_sims']
        while len(b.edits['_sims'])<3:b.undo();ready()
        pause(200);all3=list(b.edits['_sims']);k=all3.index(keep)
        def chosen():pause(200);i=w.property('setupIndex');return i>=0 and b.edits['_sims'][i]==keep and setups.property('displayText')==keep['name'] and qml('simName').property('text')==keep['name'] and w.property('configId')==keep['base']
        w.chooseSetup(k);assert k>0 and chosen()
        drop(setups,1);assert chosen() and w.property('setupIndex')==k-1
        b.undo();ready();assert chosen() and w.property('setupIndex')==k and b.edits['_sims']==all3
        b.redo();ready();assert chosen();b.undo();ready();assert chosen()
        w.saveSetup(False);ready();pause(200);assert [s['name'] for s in b.edits['_sims']]==[s['name'] for s in all3],'another setup was overwritten'
        if b.edits['_sims']!=all3:b.undo();ready();assert chosen()
        # "Update setup" without a change does nothing, also not later: another setup chosen after it stays chosen.
        w.saveSetup(False);ready();w.saveSetup(False);ready();w.chooseSetup(-1);b.revise(dict(b.edits,**{'3':dict(b.edits.get('3',{}),name='After an empty update')}));ready();pause(200)
        assert w.property('setupIndex')==-1,'an empty update came back later'
        b.undo();ready();w.chooseSetup(k);assert chosen()
        # A configuration goes together with the chosen setup that uses it; another one, picked meanwhile, stays selected.
        other=next(i for i in range(len(names())-1,0,-1) if i!=keep['base'] and i>keep['base']);w.setProperty('configId',other);pause(200);name=names()[other]
        drop(configs,keep['base']);assert names()[w.property('configId')]==name==configs.property('displayText') and w.property('setupIndex')==-1
        b.undo();ready();pause(200);assert names()==original and names()[w.property('configId')]==name==configs.property('displayText')
        # The selected configuration from its row: as with the icon beside the list.
        w.setProperty('configId',1);pause(200);drop(configs,1);assert names()==original[:1]+original[2:] and w.property('setupIndex')==-1
        w.resize(960,640);pause(300);item,icon=trash(configs,1);assert icon.mapToScene(QPointF(icon.width(),0)).x()<=item.mapToScene(QPointF(item.width(),0)).x();on(configs,'popup.close()');pause(200)
        assert not warnings and not errors,(warnings,errors)
        print('PASS: titles, menus, delete and cancel, remapping, undo and redo, save and reopen, retained flights, default configuration')
finally:
    b.cancel();b.settleWriter();b.discardRecovery()
    del e
