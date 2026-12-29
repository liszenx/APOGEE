"""A project with many long flights (12 flights, about 70 MB) must open from the welcome window, edit, save and fly without
freezing the window, and nothing in the file may change. The project is made here from a real flight of an example.
Usage: python tests/bigproject.py [bundle folder, default dist/APOGEE]"""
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
QQuickStyle.setStyle('Basic')
from PySide6.QtQuick import QQuickWindow,QSGRendererInterface
QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Direct3D11)
app.setApplicationName('AerionBigProjectTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/bigproject-recovery.apogee'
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

import json,time,copy,hashlib,csv
big=root/'build/bigproject.apogee';saved=root/'build/bigproject-saved.apogee';broken=root/'build/bigproject-broken.apogee'
beat=[time.perf_counter()];stuck={};phase=['start'];problems=[]
hb=QTimer();hb.setInterval(5)
def tick():
    n=time.perf_counter();stuck[phase[0]]=max(stuck.get(phase[0],0),(n-beat[0])*1e3);beat[0]=n
hb.timeout.connect(tick);hb.start()
def begin(name):beat[0]=time.perf_counter();phase[0]=name
def quiet():return not b.busy and not js(w.property('pending'))
def until(c,what,tries=700):
    for _ in range(tries):
        if c():return
        yield
    raise AssertionError((what,problems))
def names():return [r['name'] for r in js(w.property('records'))]
def shown():return js(w.property('flight'))
def check():
    # Make the project: one real flight, repeated with its rows stretched to the length of a long controlled flight.
    yield from until(lambda:'Rocket' in kinds() and quiet(),'start')
    b.example('Two stage high power rocket.ork');yield from until(lambda:len(kinds())>20 and quiet(),'example')
    b.run(0,{'wind':2,'deviation':0,'direction':90,'rodAngle':0});yield from until(lambda:len(names())==1 and quiet(),'flight')
    one=b.project['runs'][0].data();runs=[]
    def stretch(rows,n):
        out=[]
        for i in range(n):
            x=i*(len(rows)-1)/(n-1);k=min(len(rows)-2,int(x));f=x-k
            out.append([p if not isinstance(p,(int,float)) or not isinstance(q,(int,float)) else p+(q-p)*f for p,q in zip(rows[k],rows[k+1])]+[0.1234567890123+i]*(24-len(rows[k])))
        return out
    for i in range(12):
        r=copy.deepcopy(one);r['name']='Flight %d'%(i+1);r['rows']=stretch(one['rows'],6000+500*i)
        for s in r.get('stages') or []:s['rows']=stretch(s['rows'],4000)
        for q in r.get('motorThrust') or []:q['thrust']=[0.0]*len(r['rows'])
        runs.append(r)
    whole=dict({k:v for k,v in b.project.items() if k!='runs'},runs=runs)
    big.write_text(json.dumps(whole,separators=(',',':')),encoding='utf-8');size=big.stat().st_size/1e6;assert size>50,size
    b.modified=False;b.settleWriter();b.example('__blank');yield from until(lambda:len(kinds())<5 and quiet(),'blank')
    # Click it in the welcome window.
    w.setProperty('welcomeOpen',True);yield
    begin('open');t0=time.perf_counter();w.openRecent({'path':str(big),'exists':True})
    said=set()
    for _ in range(900):
        said.add(b.property('opening'))
        if len(names())==12 and quiet():break
        yield
    took=time.perf_counter()-t0
    assert names()==['Flight %d'%(i+1) for i in range(12)] and w.property('runId')==11 and not w.property('welcomeOpen'),(names(),problems)
    assert any('flight 7' in x for x in said),said
    for _ in range(50):yield
    begin('results');w.go(2)
    for _ in range(30):yield
    for i in (3,8):
        begin('select');w.selectRun(i)
        for _ in range(15):yield
        assert len(shown()['rows'])==6000+500*i and shown()['name']=='Flight %d'%(i+1)
    begin('replay');w.go(3)
    for _ in range(30):yield
    begin('check');assert json.loads(b.flight(3))==runs[3];b.csv(QUrl.fromLocalFile(str(root/'build/bigproject.csv')),3)
    assert len(list(csv.reader(open(root/'build/bigproject.csv'))))==len(runs[3]['rows'])+1
    # An edit writes the recovery copy in the background, complete.
    b.recovery.unlink(missing_ok=True)
    w.go(0);tube=[p for p in b.model['components'] if p['kind']=='BodyTube'][0];L=[x for x in tube['spec'] if x['key']=='length'][0]['value']
    for _ in range(10):yield
    begin('edit');w.selectKey(tube['key']);w.setField(tube['key'],'length',L+5,0)
    yield from until(lambda:b.recovery.exists() and not b.writer and quiet(),'recovery copy')
    begin('compare');r=json.loads(b.recovery.read_bytes());assert r['runs']==runs and r['edits'][tube['key']]['length']==L+5 and r['source']==whole['source'];del r
    begin('save');assert b.save(str(saved));
    for _ in range(10):yield
    begin('compare');s=json.loads(saved.read_bytes());assert s['runs']==runs and s['sha256']==whole['sha256'];del s
    assert not b.recovery.exists() and not b.modified
    # Broken files are refused with a message and the open project stays.
    text=big.read_text(encoding='utf-8');n=len(names())
    for bad in (text[:len(text)//2],text+'x',text.replace('"rows":[[','"rows":[[NaN,',1),'{"schema":1}','[1]',''):
        broken.write_text(bad,encoding='utf-8');k=len(problems);b.open(QUrl.fromLocalFile(str(broken)))
        yield from until(lambda:len(problems)>k and quiet(),'refusal');assert len(names())==n and not b.busy
    # Cancel while opening leaves the open project alone.
    b.open(QUrl.fromLocalFile(str(big)));yield;yield;b.cancel()
    for _ in range(20):yield
    assert not b.busy and len(names())==n
    del stuck['check'],stuck['compare'];stuck.pop('start')
    print('%.0f MB opened in %.1f s; longest freeze (ms): '%(size,took)+', '.join('%s %.0f'%(k,v) for k,v in stuck.items()))
    slow={k:v for k,v in stuck.items() if v>700}
    assert not slow,('window frozen',slow)
    assert not warnings,warnings
    print('Big project checks passed');app.exit(0)
steps=check()
def advance():
    try:next(steps);QTimer.singleShot(20,advance)
    except StopIteration:pass
    except Exception:traceback.print_exc();app.exit(3)
b.problem.connect(lambda s:problems.append(s))
QTimer.singleShot(0,advance)
import faulthandler;faulthandler.dump_traceback_later(100,exit=True)
r=app.exec();hb.stop();b.cancel();b.settleWriter()
for f in (b.recovery,big,saved,broken,root/'build/bigproject.csv'):f.unlink(missing_ok=True)
sys.stdout.flush();del e
sys.exit(r)
