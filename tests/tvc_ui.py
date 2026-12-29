"""Thrust vector control in the app: add a TVC mount from the palette into the motor-mount tube, set and enable it,
preview the gimbal, save and reopen (kept), remove and undo, fly; TVC graph channels, Results card, replay nozzle
following the recorded thrust direction at seeks, frame steps and speeds, the plume on during the burn and off after,
attached to the nozzle; CSV with 24 named columns.
Usage: python tests/tvc_ui.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback, math, csv
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QObject
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionTvcTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/tvcui-recovery.aerion'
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
def parts():return b.model['components']
def tvcPart():return next((p for p in parts() if p['kind']=='TvcMount'),None)
def closeReport():
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
def change(edits):
    # revise() takes the whole edit set: merge into the current one.
    ed=js(b.edits);ed=dict(ed)
    for k,v in edits.items():
        if k=='_tree':ed['_tree']=list(ed.get('_tree',[]))+v
        else:ed[k]=dict(ed.get(k,{}),**v)
    b.revise(ed)
def named(name):return [o for o in w.findChildren(QObject) if o.objectName()==name]
def ancestors(o):
    out=[]
    while o is not None:
        o=o.property('parent');
        if o is not None:out.append(o.objectName())
    return out
def interp(rows,t,i):
    k=max(j for j in range(len(rows)) if rows[j][0]<=t+1e-12)
    if k+1>=len(rows) or rows[k+1][0]<=rows[k][0]:return rows[k][i]
    u=(t-rows[k][0])/(rows[k+1][0]-rows[k][0]);return rows[k][i]+(rows[k+1][i]-rows[k][i])*u
saved=root/'build/tvc-ui.apogee'
csvPath=root/'build/tvc-ui.csv'
def check():
    b.example('A simple model rocket.ork');yield
    closeReport();yield 'timer'
    # The gimbal needs a motor-mount tube: the body tube becomes the mount (inner tube removed).
    b.revise({'_tree':[dict(target='11',action='delete')],'3':{'mount':True}});yield
    yield 'timer'
    w.selectKey('3');w.tree('add','TvcMount');yield
    yield 'timer'
    t=tvcPart();assert t and t['parent']=='3',t
    assert not t['tvc']['enabled'],'TVC must start disabled'
    groups={f.get('group') for f in t['spec']}
    assert {'TVC · Basic','TVC · Actuator (advanced)','TVC · Flight controller'}<=groups,groups
    untipped=[f['key'] for f in t['spec'] if str(f.get('key','')).startswith('tvc') and not f.get('tip')]
    assert not untipped,('TVC properties without a tooltip',untipped)
    assert w.tvcPresetName(t)=='Fast response','a new mount starts with the Fast response preset'
    change({t['key']:{'tvcOn':True,'tvcMaxAngle':6,'tvcTau':9}});yield
    yield 'timer'
    t=tvcPart();assert t['tvc']['enabled'] and t['tvc']['maxAngle']==6
    # Gimbal preview: moves the nozzle in the design views only.
    w.selectKey(t['key']);w.setProperty('gimbalPitch',4.0);yield 'timer'
    g=prop('designGimbals');assert len(g)==1 and abs(math.degrees(math.asin(g[0]['dir'][0]))-4)<1e-6,g
    assert named('gimbalSection')[0].property('visible')
    w.setProperty('gimbalPitch',0)
    # Presets: one click sets the hardware and the flight computer together, as one undo step.
    assert named('tvcPresetSection')[0].property('visible')
    presets=prop('tvcPresets');assert [p['name'] for p in presets][:3]==['Hobby servo','Fast response','High torque']
    assert w.tvcPresetName(t)=='', 'a 9 ms lag matches no preset'
    w.applyTvcPreset(presets[1]);yield
    yield 'timer'
    t=tvcPart();spec={s['key']:s['value'] for s in t['spec']}
    assert w.tvcPresetName(t)=='Fast response' and spec['tvcRate']==400 and spec['tvcTau']==6 and t['tvc']['enabled'],spec
    w.grabWindow().save(str(root/'build'/'tvc-presets.png'))
    b.undo();yield
    yield 'timer'
    t=tvcPart();assert t['tvc']['maxAngle']==6 and w.tvcPresetName(t)=='', 'preset was not one undo step'
    # Save and reopen keeps the gimbal and its settings.
    assert b.save(str(saved))
    b.open(QUrl.fromLocalFile(str(saved)));yield
    closeReport();yield 'timer'
    t=tvcPart();assert t and t['tvc']['enabled'] and t['tvc']['maxAngle']==6,'TVC lost on reopen'
    # Remove and undo.
    change({'_tree':[dict(target=t['key'],action='delete')]});yield
    yield 'timer'
    assert tvcPart() is None
    b.undo();yield
    yield 'timer'
    assert tvcPart() and tvcPart()['tvc']['enabled'],'undo did not restore the gimbal'
    # Fly with the C6 in the gimballed tube.
    b.catalog();yield
    c6=next(x['key'] for x in prop('library') if x['code']=='C6' and 'Estes' in x['maker'])
    w.runSetup(0,{'seed':5,'deviation':0,'wind':1,'motor':c6,'mountKey':'3','delay':5});yield
    f=prop('flight');rows=f['rows']
    assert len(rows[0])==24 and f['tvc'] and f['tvc']['active'],(len(rows[0]),f.get('tvc'))
    burnout=next(x['time'] for x in f['events'] if x['name']=='Motor burnout')
    # Graph channels exist only on TVC flights.
    w.go(2);yield 'timer'
    w.togglePlot(17);w.togglePlot(20)
    names=[s['name'] for s in prop('plotSeries')]
    assert 'Gimbal pitch' in names and 'Attitude error' in names,names
    card=named('tvcCard')[0];assert card.property('visible')
    # Replay: the nozzle follows the recorded thrust direction; the plume burns from ignition to burnout.
    w.go(3);yield 'timer'
    swing=[o for o in named('gimbalSwing') if o.property('visible')]
    assert swing,'no gimbal in the replay scene'
    swing=swing[-1]
    def nozzleAngle():
        q=swing.property('rotation');s=q.scalar();v=(q.x(),q.y(),q.z())
        # Angle between the rotated forward axis and the rocket axis is 2·acos(scalar) for this quaternion form.
        return math.degrees(2*math.acos(max(-1,min(1,s))))
    def recordedAngle(t):
        d=[interp(rows,t,i) for i in (21,22,23)];n=math.sqrt(sum(x*x for x in d));d=[x/n for x in d]
        th=interp(rows,t,6);ph=rows[max(j for j in range(len(rows)) if rows[j][0]<=t)][7]
        axis=(math.sin(ph)*math.cos(th),math.cos(ph)*math.cos(th),math.sin(th))
        return math.degrees(math.acos(max(-1,min(1,sum(a*b_ for a,b_ in zip(d,axis))))))
    dial=w.findChild(QObject,'tvcReplayDial')
    assert dial and dial.property('visible')
    checked=0
    for tm in (0.3,0.55,0.9,1.4):
        w.setProperty('clock',tm);yield 'short'
        a,r=nozzleAngle(),recordedAngle(prop('clock'))
        assert abs(a-r)<0.05,(tm,a,r);checked+=1
    for n in (1,1,10,-1):
        w.stepSample(n);yield 'short'
        c=prop('clock');assert any(abs(r[0]-c)<1e-12 for r in rows),'step landed between samples'
        assert abs(nozzleAngle()-recordedAngle(c))<0.05;checked+=1
    w.setProperty('clock',0.5);yield 'short'
    assert dial.property('pitchRad') is not None and dial.property('yawRad') is not None
    plumes=[o for o in named('plume') if o.property('visible')]
    assert len(plumes)==1,len(plumes)
    assert 'gimbalSwing' in ancestors(plumes[0]),'plume is not attached to the nozzle'
    # Speeds: play at 4× and at 0.25×; the nozzle stays on the recorded direction.
    rate=[o for o in w.findChildren(QObject) if o.property('model')==['0.25×','0.5×','1×','2×','4×']][0]
    for idx in (4,0):
        rate.setProperty('currentIndex',idx);w.setProperty('clock',0.2);w.setProperty('playing',True);yield 'short'
        w.setProperty('playing',False);c=prop('clock')
        assert c>0.2 and abs(nozzleAngle()-recordedAngle(c))<0.05,(idx,c);checked+=1
    w.setProperty('clock',burnout+1.0);yield 'short'
    assert not [o for o in named('plume') if o.property('visible')],'plume still on after burnout'
    # CSV keeps every column with its name.
    b.csv(QUrl.fromLocalFile(str(csvPath)),prop('runId'));yield 'timer'
    head=next(csv.reader(open(csvPath,encoding='utf-8')))
    assert len(head)==24 and head[17:]==['gimbal_pitch_rad','gimbal_yaw_rad','tvc_moment_nm','attitude_error_rad','thrust_dir_e','thrust_dir_n','thrust_dir_u'],head
    # A project with a TVC flight (24 columns per sample) saves as .apogee and opens again with the flight.
    flown=root/'build/tvc-ui-flown.apogee';flown.unlink(missing_ok=True)
    assert b.save(str(flown)) and flown.exists()
    b.open(QUrl.fromLocalFile(str(flown)));yield
    yield 'timer'
    assert b.property('path').endswith('tvc-ui-flown.apogee') and len(js(b.property('runs')) or [])>=1,('reopened',b.property('path'))
    assert not warnings,warnings[:5]
    print('TVC desktop checks passed (%d replay positions matched the recorded nozzle direction)'%checked)
    app.exit(0)
steps=check()
def advance():
    try:
        r=next(steps)
        if r=='timer':QTimer.singleShot(700,advance)
        elif r=='short':QTimer.singleShot(250,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(250,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(250,advance))
b.finished.connect(lambda *_:QTimer.singleShot(250,advance))
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(240000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
