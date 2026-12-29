"""Every stage's motor can be chosen, is drawn and flies, and a blank ejection delay never blocks a flight.
With a gimbal in each stage both steer, and the replay and the results show each one.
Usage: python tests/stage_motors.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionStageMotorsTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/stagemotors-recovery.aerion'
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
def settle():
    for _ in range(20):
        if prop('vehicleCurrent') and not b.busy:return
        yield 'timer'
    raise AssertionError('vehicle physics never arrived: '+str(prop('vehicleInfo'))[:300])

import json,math
said=[];small=root/'build/stagemotors.apogee'
def quiet():return not b.busy and not js(w.property('pending'))
def until(c,what,tries=400):
    for _ in range(tries):
        if c():return
        yield
    raise AssertionError((what,said,refusals()))
def drawn():return {p['owner']:p['label'] for p in js(w.property('drawParts')) if p.get('motor')}
def refusals():return [str(c.property('text')) for c in w.findChildren(QObject) if 'is not an ejection delay' in str(c.property('text'))]
def engine():return {m['mount']:(m['motor'] or {}).get('code') for s in js(w.property('stagingView')) for m in s['mounts']}
def fresh():return w.property('vehicleCurrent') and quiet()
def runs():return len(js(b.property('runList')))
def fly(what):
    n=runs();w.launch()
    for _ in range(3):yield
    yield from until(lambda:runs()==n+1 and quiet(),what)
def last():return b.project['runs'][-1].data()
def check():
    w.setTheme(3)
    yield from until(lambda:b.model.get('components') and quiet(),'start')
    # Two stages, both with a mount and a gimbal, no parachute: high-power motors here have no ejection charge.
    add=lambda kind,to:dict(action='add',kind=kind,target=to)
    e={'_tree':[add('BodyTube','1'),add('NoseCone','1'),add('TrapezoidFinSet','n0.0'),add('TvcMount','n0.0'),add('AxialStage','0'),
        add('BodyTube','n4.0'),add('TrapezoidFinSet','n5.0'),add('TvcMount','n5.0')],
        'n0.0':dict(diameter=80,diameterAuto=False,length=1200,mount=True),'n5.0':dict(length=1200,mount=True),
        'n2.0':dict(root=120,height=80),'n6.0':dict(root=250,height=110),'n3.0':dict(tvcOn=True),'n7.0':dict(tvcOn=True)}
    b.revise(e);yield from until(lambda:len(parts())>8 and quiet(),'build')
    top,low=[p['key'] for p in parts() if p['mount']];it,il=[i for i,p in enumerate(parts()) if p['mount']]
    w.go(4);yield from until(lambda:len(js(w.property('library')) or [])>100 and quiet(),'library')
    lib=js(w.property('library'));pick=lambda c:next(m for m in lib if m['code']==c)
    A,B,C=pick('M1882-LW'),pick('M3464LB'),pick('L480-LR');assert '0.0, Inf' in A['delays'] and B['delays']=='[Infinity]'
    # The library says which stage it chooses for, and lets that be changed.
    combo=find('targetCombo');assert combo.property('visible') and combo.property('count')==2 and combo.property('currentIndex')==0
    w.useMotor(A);yield from until(fresh,'first motor');assert w.property('page')==1 and drawn()=={it:'M1882-LW'}==({k:v for k,v in engine().items() if v}),(drawn(),engine())
    assert find('stageMotors').property('visible')
    w.chooseForMount(low);yield;assert combo.property('currentIndex')==1 and w.property('mountPart').toVariant()['key']==low
    w.useMotor(B);yield from until(fresh,'second motor')
    assert drawn()=={it:'M1882-LW',il:'M3464LB'}==engine(),(drawn(),engine())
    assert [g['motor'] and g['motor']['label'] for g in js(w.property('gimbalGeometry'))]==['M1882-LW','M3464LB']
    # Plugged booster: the upper motor lights at its burnout. Its gimbal is checked against the upper stage alone, not the whole stack.
    w.setDraft('motors',top,['ignition','event'],'BURNOUT');yield from until(fresh,'ignition')
    assert not any(c['code'].startswith('tvcOne') for c in js(w.property('vehicleInfo'))['checks'])
    w.go(1);yield;yield;capture('stagemotors-setup')
    w.setProperty('extras',{'wind':8.0,'deviation':0.0});yield   # something for the gimbals to correct
    # Blank delay: the motor is plugged, and the flight runs with both motors.
    assert find('ejectionDelay').property('text')==''
    yield from fly('flight with a blank delay')
    f=last();assert f['inputs']['settings']['delay']==-1 and len(f['motorThrust'])==2 and all(max(x or 0 for x in m['thrust'])>100 for m in f['motorThrust'])
    w.go(3);yield;yield;assert drawn()=={it:'M1882-LW',il:'M3464LB'}
    # Both gimbals steer, each in its own burn; the replay turns each nozzle as recorded and the card shows either one.
    gs=f['tvc']['gimbals'];assert [g['active'] for g in gs]==[True,True] and gs[0]['part']>gs[1]['part'] and gs[0]['end']<=gs[1]['start']+0.3,gs
    turned={}
    for g in gs:
        rows=[r for r in f['rows'] if g['start']+0.05<r[0]<g['end']-0.05];r=max(rows,key=lambda r:abs(r[17])+abs(r[18]))
        w.setProperty('clock',r[0]);yield
        R=js(w.property('replayGimbals'));turned[g['part']]={x['owner']:math.degrees(math.hypot(x['dir'][0],x['dir'][2])) for x in R}
        want=math.degrees(math.hypot(math.sin(r[17]),math.sin(r[18])))
        assert abs(turned[g['part']][g['part']]-want)<0.02 and want>0.05,(g['stage'],turned,want)
        assert all(v<0.02 for k,v in turned[g['part']].items() if k!=g['part']),turned
        assert w.property('steeringNow')==g['stage'],(w.property('steeringNow'),g['stage'])
    capture('stagemotors-replay')
    # A flight recorded with one steering gimbal of two: only that one turns, the other stays straight.
    old=dict(f,gimbals=None,tvc={k:v for k,v in gs[1].items() if k not in('part','mount','stage')},stages=[dict(x,gimbals=None) for x in f['stages']])
    Flight=type(b.project['runs'][0]);b.project['runs'].append(Flight(json.dumps(old),old));b.results.emit();yield
    w.selectRun(1);w.go(3);yield;r=next(r for r in f['rows'] if r[0]>1);w.setProperty('clock',r[0]);yield
    R={x['owner']:math.hypot(x['dir'][0],x['dir'][2]) for x in js(w.property('replayGimbals'))};assert R[gs[0]['part']]==0,R
    b.project['runs'].pop();b.results.emit();w.selectRun(0);yield
    w.go(2);yield;yield;card=find('tvcCard');assert card.property('visible') and find('tvcPick').property('visible') and js(card.property('tv'))['part']==gs[0]['part']
    card.setProperty('pick',1);yield;assert js(card.property('tv'))['part']==gs[1]['part'];capture('stagemotors-card')
    # Every way to write it; nonsense is refused by name and does not fly.
    w.go(1);d=find('ejectionDelay')
    for text,want in (('7',7),('1,5',1.5),('2 s',2),('plugged',-1),('p',-1),('0',0)):
        d.setProperty('text',text);assert w.delayValue()==want,(text,w.delayValue())
    n=runs();d.setProperty('text','soon');w.launch();yield;yield;yield;assert refusals() and 'soon' in refusals()[0] and runs()==n and not b.busy
    for x in w.findChildren(QObject):
        if x.metaObject().className().startswith('Modal') and x.property('visible'):x.setProperty('visible',False)
    d.setProperty('text','7');yield from fly('flight with a delay');assert last()['inputs']['settings']['delay']==7
    # Changing one stage leaves the other; the saved setup brings both back.
    w.go(1);w.chooseForMount(top);yield;w.useMotor(C);yield from until(fresh,'change top');assert drawn()=={it:'L480-LR',il:'M3464LB'}==engine(),(drawn(),engine())
    d.setProperty('text','plugged');w.saveSetup(True);yield from until(lambda:len(js(w.property('setups')))==1 and quiet(),'save setup')
    w.chooseSetup(-1);yield from until(fresh,'new setup');assert drawn()=={},drawn()
    w.chooseSetup(0);yield from until(fresh,'saved setup');assert drawn()=={it:'L480-LR',il:'M3464LB'} and w.delayValue()==-1 and d.property('text')=='plugged'
    # Motors chosen only stage by stage, with no main choice, fly as well.
    w.chooseSetup(-1);yield;w.setDraft('motors',top,['ignition','event'],'BURNOUT');yield
    w.chooseForMount(low);w.useMotor(B);yield;w.chooseForMount(top);w.useMotor(C);yield from until(fresh,'by stage')
    assert w.property('overrideMotor') is None or js(w.property('overrideMotor')) is None
    assert drawn()=={it:'L480-LR',il:'M3464LB'}==engine();yield from fly('flight chosen stage by stage');assert len(last()['motorThrust'])==2
    # A motor longer than its tube is pointed out, for every stage.
    w.go(1);long=pick('M1491-BM');w.chooseForMount(low);w.useMotor(long);yield from until(fresh,'long motor')
    assert any('M1491-BM is longer' in c['title'] for c in js(w.property('preflight'))),js(w.property('preflight'))
    w.setProperty('simTab',1);yield;yield;capture('stagemotors-staging')
    assert not said and not warnings,(said,warnings)
    print('Stage motor checks passed');app.exit(0)

steps=check()
def advance():
    try:next(steps);QTimer.singleShot(60,advance)
    except StopIteration:pass
    except Exception:traceback.print_exc();print(said);app.exit(3)
b.problem.connect(lambda s:said.append(s))
QTimer.singleShot(0,advance)
import faulthandler;faulthandler.dump_traceback_later(100,exit=True)
r=app.exec();b.cancel()
for f in (b.recovery,small):f.unlink(missing_ok=True)
sys.stdout.flush();del e
sys.exit(r)
