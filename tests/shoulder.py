"""Nose-cone shoulder sliders, dragged with the mouse from a blank design: values stay in range, other sliders still move, the part is drawn and its mass stays plausible.
Usage: python tests/shoulder.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionShoulderTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/shoulder-recovery.aerion'
b.recovery.unlink(missing_ok=True)
from PySide6.QtCore import QSettings
UNIT=sys.argv[2] if len(sys.argv)>2 and sys.argv[2] in ('mm','cm','m','in') else 'cm'   # the reported case was in cm
QSettings().setValue('lengthUnit',UNIT);QSettings().sync()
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
from PySide6.QtTest import QTest
from PySide6.QtCore import Qt,QPoint,QPointF
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def prop(name):return js(w.property(name))
def comps():return b.model.get('components',[])
def nose():return next((c for c in comps() if c['kind']=='NoseCone'),None)
def items(root=None):
    out=[];stack=[root or w.contentItem()]
    while stack:
        it=stack.pop()
        if not hasattr(it,'property') or not hasattr(it,'childItems'):continue
        out.append(it);stack.extend(it.childItems())
    return out
def rows():return [o for o in items() if o.property('partKey') is not None and o.property('numeric') is not None]
def row(k):return next(r for r in rows() if r.property('key')==k and r.property('visible'))
def slider(k):
    r=row(k);return next(o for o in items(r) if o.metaObject().className().startswith('Slide') or (o.property('from') is not None and o.property('to') is not None and o.property('pressed') is not None))
def wait(cond,what,tries=40):
    for _ in range(tries):
        if cond():return
        yield 'timer'
    raise AssertionError('timed out: '+what)
def reveal(item):
    f=item.parentItem()
    while f is not None and f.property('contentY') is None:f=f.parentItem()
    if f is None:return
    y=item.mapToItem(f.property('contentItem'),QPointF(0,0)).y()
    f.setProperty('contentY',max(0,y-80))
def drag(k,fracs):
    s=slider(k);reveal(row(k));yield 'timer'
    width=s.property('width');h=s.property('height')
    def pt(f):
        p=s.mapToScene(QPointF(8+(width-16)*f,h/2));return QPoint(int(p.x()),int(p.y()))
    pos=(js(s.property('value'))-js(s.property('from')))/max(1e-9,js(s.property('to'))-js(s.property('from')))
    QTest.mousePress(w,Qt.LeftButton,Qt.NoModifier,pt(pos));yield 'timer'
    for f in fracs:
        QTest.mouseMove(w,pt(f));yield 'short'
    QTest.mouseRelease(w,Qt.LeftButton,Qt.NoModifier,pt(fracs[-1]));yield 'timer'
    yield from wait(lambda:not b.busy and not prop('settleQueue') and not js(w.property('sliding')),'settle')
    yield 'timer'
def state(label):
    n=nose();f=n['fields']
    print('%-28s shDia %8.2f shLen %8.2f shWall %7.2f  mass %9.2f g  profile pts %d'%(label,f['shDia'],f['shLen'],f['shWall'],n['mass']*1000 if n['mass']<10 else n['mass'],len(n.get('profile') or [])),flush=True)
    return f
def check():
    yield from wait(lambda:'Rocket' in [c['kind'] for c in comps()] and not b.busy,'start')
    print('unit',UNIT,flush=True)
    if 'notube' not in sys.argv:
        w.tree('add','BodyTube');yield from wait(lambda:any(c['kind']=='BodyTube' for c in comps()) and not b.busy,'tube added')
        tk=next(c['key'] for c in comps() if c['kind']=='BodyTube')
        w.setField(tk,'diameter',80,0);yield from wait(lambda:not b.busy and abs(next(c for c in comps() if c['key']==tk)['fields']['diameter']-80)<1e-6,'tube 80 mm')
        w.selectKey(next(c['key'] for c in comps() if c['kind']=='AxialStage'));yield 'timer'
    w.tree('add','NoseCone')
    yield from wait(lambda:nose() is not None and not b.busy,'nose added')
    w.setProperty('adding',False);w.selectKey(nose()['key']);yield 'timer'
    if 'notube' not in sys.argv:
        # As in the reported design: the nose takes its base diameter from the tube behind it.
        w.setField(nose()['key'],'baseAuto',True,0);yield from wait(lambda:not b.busy and not prop('settleQueue'),'automatic base');print('nose fields',{k:nose()['fields'].get(k) for k in ('baseAuto','base')},'pos',[c['kind'] for c in comps()],flush=True)
        print('nose base',nose()['fields']['base'],flush=True)
    print('mass units sample',nose()['mass'])
    for sct in items():
        if sct.property('title') in ('Shoulder',):sct.setProperty('open',True)
    yield 'timer';state('start')
    yield from drag('shDia',[0.1,0.3,0.5,0.7,0.6]);f=state('after diameter drag')
    yield from drag('shLen',[0.2,0.4,0.6]);f=state('after length drag')
    yield from drag('shWall',[0.1,0.2,0.3]);f=state('after wall drag')
    yield from drag('shDia',[0.2,0.4]);f=state('after 2nd diameter drag')
    n=nose();f=n['fields'];base=f['base']
    assert 0<f['shDia']<=base+1e-6 and 0<=f['shWall']<=f['shDia']/2+1e-6 and f['shLen']>0,f
    assert n['partMass']<1000,('nose mass g',n['partMass'])
    assert n.get('shoulders') and all(x>=0 for sh in n['shoulders'] for x in sh),n.get('shoulders')
    assert any(p.get('kind')=='Shoulder' for p in prop('drawParts')),'shoulder drawn'
    assert not warnings,warnings[:5]
    print('Shoulder checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        r=next(steps)
        QTimer.singleShot(60 if r=='short' else 400,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc();app.exit(3)
def problem(msg):print('PROBLEM',msg)
b.problem.connect(problem)
w.resize(1440,900);w.show() if hasattr(w,'show') else None
QTimer.singleShot(1500,advance)
QTimer.singleShot(120000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
