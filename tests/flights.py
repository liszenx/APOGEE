"""Deletes finished flights in Results: from the open list, beside it and all others, with Undo, Compare, saving and recovery."""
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
app.setApplicationName('APOGEEFlightsTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/flights-test-recovery.apogee'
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
from PySide6.QtQml import QQmlComponent
HANDS=[]
def hands(call,item=None):
    """Clicks and keys sent from the window's event loop, made and delivered in one step. QTest.mouseClick and keyClick keep
    Python's lock while they draw, and the drawing thread needs it for the 3D parts: they can wait for ever (the app cannot).
    Posted events share their position with the real pointer: a frame in between moves the click to where that rests."""
    if not HANDS:
        c=QQmlComponent(e);c.setData(b'''import QtQuick
import QtTest
Item{property var item;property var next
TestEvent{id:t}
Timer{id:go;interval:10;onTriggered:parent.next()}
function key(k,m){next=()=>t.keyClick(k,m,-1);go.start()}
function click(){next=()=>{t.mouseMove(item,item.width/2,item.height/2,-1,Qt.NoButton,Qt.NoModifier);t.mouseClick(item,item.width/2,item.height/2,Qt.LeftButton,Qt.NoModifier,-1)};go.start()}
}''',QUrl());o=c.create();assert o,c.errorString();o.setParentItem(w.contentItem());HANDS.extend((c,o))
    o=HANDS[1]
    if item is not None:o.setProperty('item',item)
    x=QQmlExpression(QQmlEngine.contextForObject(o),o,call);x.evaluate();assert not x.hasError(),x.error().toString();pause(100)
def click(item):hands('click()',item)
def key(k,mod=Qt.NoModifier):hands('key(%d,%d)'%(k.value,mod.value))
def undo():
    a=qml('aUndo');assert a.property('keys')=='Ctrl+Z' and a.property('enabled');a.trigger(None);pause(50);ready()
errors=[]
b.problem.connect(errors.append)
import json
try:
    with tempfile.TemporaryDirectory(dir=root/'build') as tmp:
        folder=Path(tmp);ready();w.setTheme(3)
        # Seven flights with the same name, as after pressing Run seven times; each has its own apogee.
        d=json.loads((root/'build/smoke.apogee').read_bytes());one=d['runs'][0]
        # The simulation can produce a different row count for each wind realization.
        expected_rows=len(one['rows'])
        assert expected_rows>107
        d['runs']=[dict(one,name='Configuration 1',apogee=100.0+i) for i in range(7)]
        path=folder/'Flights.apogee';path.write_text(json.dumps(d,separators=(',',':')),encoding='utf-8')
        b.open(QUrl.fromLocalFile(str(path)));ready();closeReport()
        w.go(2);pause(700)
        box,dialog,compare=find('flightPicker'),find('removeFlightDialog'),find('flightCompare')
        have=lambda:[round(r['apogee']-100) for r in b.runs]
        def on(o,expr):
            x=QQmlExpression(QQmlEngine.contextForObject(o),o,expr);v=x.evaluate();assert not x.hasError(),x.error().toString()
            return v[0] if isinstance(v,tuple) else v
        def shown():
            """The flight on show, after checking that list, data and charts agree on it."""
            pause(150);i=w.property('runId');n=round(qml('flight.apogee')-100)
            assert have()[i]==n and box.property('currentIndex')==i and box.property('displayText')=='#%d   Configuration 1'%(i+1),(i,n,have(),box.property('displayText'))
            assert qml('table.n')>0 and qml('records.length')==len(have())==box.property('count')
            return n
        def compared():
            i=compare.property('currentIndex')
            return None if i<1 else have()[i-1]
        def trash(row):
            click(box);wait(lambda:on(box,'popup.opened'));pause(150)
            on(box,'popup.contentItem.positionViewAtIndex(%d,ListView.Contain)'%row);pause(80)
            item=on(box,'popup.contentItem.itemAtIndex(%d)'%row);return item,item.findChild(QQuickItem,'rowDelete')   # the icon lives as long as its row
        def drop(row,sure=True,shot=None):
            item,icon=trash(row);assert icon and icon.isVisible(),row
            if shot:capture(shot)
            click(icon);wait(lambda:dialog.property('visible'));assert not on(box,'popup.visible')
            if shot:pause(300);capture(shot+'-dialog')
            label=dialog.property('label')
            if sure:click(find('confirmFlightRemoval'))
            else:dialog.reject()
            wait(lambda:not dialog.property('visible'));return label
        if not sys.argv[2:]:
            assert have()==list(range(7)) and shown()==6
            b.modified=False;w.selectRun(3);assert shown()==3
            # Cancel changes nothing.
            assert drop(5,False,'delete-flight')=='#6   Configuration 1';assert have()==list(range(7)) and shown()==3 and not b.modified and not b.canUndo
            # A row below and a row above the one on show: that one stays, with Compare on the same flight.
            compare.setProperty('currentIndex',7);pause(200);assert compared()==6 and qml('compared.n')>0
            drop(5);assert have()==[0,1,2,3,4,6] and shown()==3 and compared()==6 and b.modified and b.canUndo
            drop(0);assert have()==[1,2,3,4,6] and shown()==3 and w.property('runId')==2 and compared()==6
            # Ctrl+Z brings back the one deleted last; the design's own Undo list is not touched.
            undo();assert have()==[0,1,2,3,4,6] and shown()==3 and compared()==6
            assert not b.canUndo and not b.canRestoreRuns
            # The compared flight itself goes: None.
            drop(5);assert have()==[0,1,2,3,4] and shown()==3 and compared() is None
            # The flight on show, with the icon beside the list: the next one is shown, and after Undo the deleted one again.
            click(find('deleteFlight'));wait(lambda:dialog.property('visible'));click(find('confirmFlightRemoval'));assert have()==[0,1,2,4] and shown()==4
            undo();assert have()==[0,1,2,3,4] and shown()==3
            # Undo after another flight was picked: that one stays on show, unless the one on show had been deleted.
            drop(1);w.selectRun(0);assert shown()==0;undo();assert have()==[0,1,2,3,4] and shown()==0
            w.selectRun(4);drop(4);assert have()==[0,1,2,3] and shown()==3   # the last one: the one before it
            # An edit of the design after a deletion: Ctrl+Z undoes the edit, and the flight stays deleted.
            before=dict(b.edits);b.revise(dict(b.edits,**{'3':dict(b.edits.get('3',{}),name='Renamed')}));ready();assert not b.canRestoreRuns and b.canUndo
            undo();assert b.edits==before and have()==[0,1,2,3] and not b.canUndo and shown()==3
            # Replay at a moment in the flight keeps its place when another flight is deleted.
            w.go(3);pause(500);w.setProperty('clock',2.0);pause(100);drop(0);assert have()==[1,2,3] and shown()==3 and abs(w.property('clock')-2)<1e-9
            w.go(2);pause(400)
            # Saved and opened again: the deleted ones are not in the file.
            out=folder/'After.apogee';assert b.save(str(out));ready();b.settleWriter();pause(200)
            assert [round(r['apogee']-100) for r in json.loads(out.read_bytes())['runs']]==[1,2,3] and not b.modified
            drop(1);assert b.modified;b.saveRecovery();b.settleWriter();pause(200)
            assert [round(r['apogee']-100) for r in json.loads(b.recovery.read_bytes())['runs']]==[1,3]
            b.modified=False;b.open(QUrl.fromLocalFile(str(out)));ready();closeReport();w.go(2);pause(500);assert have()==[1,2,3] and shown()==3 and not b.canUndo
            # All others.
            w.selectRun(1);pause(150);qml('aRemoveOthers').trigger(None);wait(lambda:dialog.property('visible'));pause(300);capture('delete-others')
            assert dialog.property('label')=='2 flights' and dialog.property('keeps')=='#2   Configuration 1'
            click(find('confirmFlightRemoval'));wait(lambda:not dialog.property('visible'));assert have()==[2] and shown()==2 and not qml('aRemoveOthers.enabled')
            undo();assert have()==[1,2,3] and shown()==2
            # The very last flight: the page says there is none, and a new run is number 1.
            qml('aRemoveOthers').trigger(None);wait(lambda:dialog.property('visible'));click(find('confirmFlightRemoval'));wait(lambda:not dialog.property('visible'))
            click(find('deleteFlight'));wait(lambda:dialog.property('visible'));click(find('confirmFlightRemoval'));pause(300)
            assert have()==[] and w.property('runId')==-1 and not qml('aRemoveFlight.enabled') and not qml('aCsv.enabled');capture('no-flights')
            undo();assert have()==[2] and shown()==2
            click(find('deleteFlight'));wait(lambda:dialog.property('visible'));click(find('confirmFlightRemoval'));pause(300);assert have()==[]
            w.go(1);pause(300);qml('aRun').trigger(None);ready();pause(500);assert len(b.runs)==1 and w.property('runId')==0 and w.property('page')==2 and qml('flight.apogee')>0 and b.canRestoreRuns   # the deleted one could still come back
            # While a flight is being computed nothing can be deleted.
            w.go(1);pause(200);qml('aRun').trigger(None);assert b.busy and not w.property('canRemoveRows') and not qml('aRemoveFlight.enabled');b.removeRuns([0]);ready();pause(300);assert len(b.runs)==2 and w.property('runId')==1
        # ---- Found by the review. Each check starts from the seven flights, now with a second stage.
        only=sys.argv[2:]   # names of single checks
        booster=dict(name='Booster',index=1,apogee=50.0,rows=one['rows'][:107],events=[],motorThrust=[],gimbals=None)
        main=dict(booster,name='Sustainer',index=0,rows=one['rows'])
        d['runs']=[dict(r,stages=[main,booster]) for r in d['runs']];staged=folder/'Staged.apogee';staged.write_text(json.dumps(d,separators=(',',':')),encoding='utf-8')
        def fresh(page):
            b.modified=False;b.open(QUrl.fromLocalFile(str(staged)));ready();closeReport();w.go(page);pause(450)
        def yes():wait(lambda:dialog.property('visible'));pause(120);click(find('confirmFlightRemoval'));wait(lambda:not dialog.property('visible'));pause(150)
        def rename(to):b.revise(dict(b.edits,**{'3':dict(b.edits.get('3',{}),name=to)}));ready();pause(100)
        others=lambda:qml('aRemoveOthers').trigger(None)
        def unread():   # samples that are first read after a deletion, when the flight has another place
            fresh(0);assert w.property('runId')==6;others();yes();w.go(2);pause(400);assert have()==[6] and shown()==6 and qml('table.n')==expected_rows and qml('last')>1,'the kept flight is empty'
            undo();w.selectRun(4);assert shown()==4 and qml('table.n')==expected_rows
            fresh(2);drop(0);w.setProperty('branchView',1);pause(200);assert qml('table.n')==107,'the stage is empty'
        def queued():   # pressed while the engine prints: the dialog comes later, for the flights meant at the press
            fresh(2);w.selectRun(2);pause(200);b.catalog();assert b.busy and not b.running;others();w.selectRun(4);yes();assert have()==[2],('kept another flight than the one on show at the press',have())
            fresh(2);w.selectRun(1);pause(200);drop(0);assert have()==[1,2,3,4,5,6] and shown()==1
            b.catalog();assert b.busy;undo_=qml('aUndo');undo_.trigger(None);qml('askFlights(1,false)');wait(lambda:dialog.property('visible'));assert dialog.property('label').startswith('#3 ') and '102' in dialog.property('detail'),(dialog.property('label'),dialog.property('detail'))
            dialog.reject();pause(150);assert have()==list(range(7))
            drop(0);b.catalog();qml('aUndo').trigger(None);others();wait(lambda:dialog.property('visible'));assert dialog.property('label')=='6 flights' and dialog.property('keeps').startswith('#2 '),(dialog.property('label'),dialog.property('keeps'))
            yes();assert have()==[1] and shown()==1
        def running():   # a new flight does not end the chance to bring deleted ones back; an edit of the design does
            fresh(2);rename('Kept edit');edits=dict(b.edits);drop(0);w.selectRun(0);qml('aRun').trigger(None);assert b.running and b.canRestoreRuns
            qml('aUndo').trigger(None);ready();pause(500);ready();assert b.edits==edits,'the edit was undone instead'
            assert have()[:7]==list(range(7)) and len(have())==8 and w.property('runId')==7 and qml('table.n')>0 and b.matches(7)
            drop(2);qml('aRun').trigger(None);ready();pause(500);assert len(have())==8 and b.canRestoreRuns;undo();pause(200);assert have()[:7]==list(range(7)) and len(have())==9 and w.property('runId')==8 and b.edits==edits
            undo();assert b.edits!=edits and len(have())==9
        def itself():   # the compared flight moves into view: no comparison with itself
            fresh(2);w.selectRun(5);compare.setProperty('currentIndex',7);pause(200);assert compared()==6
            click(find('deleteFlight'));yes();assert shown()==6 and compared() is None,'compared with itself'
        wind=lambda:qml('settingsFields.itemAt(0).value')
        def back(where):
            n=len(have());key(Qt.Key_Z,Qt.ControlModifier);ready();pause(200);assert len(have())==n+1 and '3' in wind().property('text'),(where,n,len(have()),wind().property('text'))
        def typed():   # "Ctrl+Z brings it back": not for a text field that had the keyboard before, in view or not
            def field():
                fresh(1);w.setProperty('simTab',0);pause(300);w.requestActivate();pause(200);wind().setProperty('text','');wind().forceActiveFocus();pause(100);key(Qt.Key_3);assert '3' in wind().property('text')
            menu=lambda:qml('aRemoveFlight').trigger(None)
            field();w.go(2);pause(400);click(find('deleteFlight'));yes();pause(300);back('other page')
            field();menu();yes();pause(300);back('field in view')
            field();w.setProperty('simTab',1);pause(300);menu();yes();pause(300);back('other tab')
            field();menu();wait(lambda:dialog.property('visible'));dialog.accept();pause(20);wait(lambda:not dialog.property('visible'));pause(300);back('accepted by key')
            field();menu();wait(lambda:dialog.property('visible'));dialog.reject();wait(lambda:not dialog.property('visible'));pause(300);assert wind().hasActiveFocus(),'Cancel took the keyboard from the field'
            field();qml('aRun').trigger(None);assert b.busy;qml('aSearch').trigger(None);ready();pause(700);key(Qt.Key_Escape);pause(400);assert w.property('page')==2;click(find('deleteFlight'));yes();pause(300);back('search open at the page change')
        def pages():   # changing the page leaves the keyboard alone: typing, Run all, the parts tree and renaming work as before
            fresh(1);sims=[dict(name='S%d'%k,base=0,options=dict(title='S%d'%k)) for k in range(3)];b.revise(dict(b.edits,_sims=sims));ready();pause(300);w.go(0);w.requestActivate();pause(400)
            box_=next(c for c in w.findChildren(QQuickItem) if c.metaObject().className().startswith('Field') and c.isVisible() and c.isEnabled() and c.property('text'));box_.forceActiveFocus();pause(100)
            n=len(have());qml('aRunAll').trigger(None);wait(lambda:b.running);key(Qt.Key_5);wait(lambda:qml('batchNext')<0 and not b.busy);pause(400);ready()
            assert [r['name'] for r in b.runList][n:]==['S0','S1','S2'] and w.property('canRemoveRows'),[r['name'] for r in b.runList]
            fresh(0);tree=find('assemblyTree') or qml('treeList');tree.forceActiveFocus();pause(150);key(Qt.Key_Down);a=qml('sel.key');w.go(2);pause(400);w.go(0);pause(400);key(Qt.Key_Down);assert qml('sel.key')!=a,'the arrow keys left the parts tree'
        def delete():   # Del and Ctrl+X remove a part only where the parts are on screen
            fresh(0);assert qml('aDelete.enabled')==qml('free&&canDelete');n=len(parts());fresh(2);w.requestActivate();pause(200)
            assert not qml('aDelete.enabled') and not qml('aCut.enabled');key(Qt.Key_Delete);pause(200);ready();assert len(parts())==n and have()==list(range(7))
        failed=[]
        for check in (unread,queued,running,itself,typed,pages,delete):
            if only and check.__name__ not in only:continue
            try:check()
            except AssertionError as x:
                if not only:raise
                import traceback;failed.append(check.__name__);print('FAILED',check.__name__,'line',traceback.extract_tb(x.__traceback__)[-1].lineno,str(x)[:200],flush=True);dialog.reject();pause(200);ready()
            else:print('ok',check.__name__,flush=True)
        assert not failed,failed
        assert not warnings and not errors,(warnings,errors)
        print('PASS: delete from the list, beside it and all others; Undo, Compare, replay, saving, recovery, the last flight, a new run')
finally:
    b.cancel();b.settleWriter();b.discardRecovery()
    del e
