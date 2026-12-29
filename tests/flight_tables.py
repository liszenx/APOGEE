"""flightInfo and flightTable: the numbers of every branch arrive as columns of doubles that equal the JSON bit for bit, the
rest as JSON text; long flights are unpacked without freezing the window. The flights are made here; one is really flown.
Usage: python tests/flight_tables.py [bundle folder, default dist/APOGEE]"""
import sys,runpy,json,struct,time,math,copy,random,gc
from array import array
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QEventLoop
from PySide6.QtQml import QQmlApplicationEngine
app=QGuiApplication([])
app.setApplicationName('AerionTablesTest');app.setOrganizationName('Aerion')
b=m['Bridge']();b.recovery=root/'build/tables-recovery.apogee';b.recovery.unlink(missing_ok=True)
problems=[];b.problem.connect(problems.append)
def pause(ms=10):
    loop=QEventLoop();QTimer.singleShot(ms,loop.quit);loop.exec()
def wait(test,seconds=30):
    end=time.monotonic()+seconds
    while not test():
        pause();assert time.monotonic()<end,(b.operation,problems)
beat=[time.perf_counter()];longest=[0]
def tick():
    n=time.perf_counter();longest[0]=max(longest[0],(n-beat[0])*1e3);beat[0]=n
timer=QTimer();timer.setInterval(2);timer.timeout.connect(tick);timer.start()
def begin():beat[0]=time.perf_counter();longest[0]=0

random.seed(7)
odd=[0,-0.0,5e-324,-1.7976931348623157e308,0.1+0.2,1e-300,12345678901234567890,None,1e22,-3]
def number():
    x=random.random()
    return random.choice(odd) if x<0.05 else None if x<0.08 else random.uniform(-1e3,1e3)
def rows(n,cols):
    out=[[i*0.0125]+[number() for _ in range(cols-1)] for i in range(n)]
    for r in out:r[11]=None                       # a column without any value
    return out
def series(n):return [number() for _ in range(n)]
def flight(name,n,cols,stages=0,gimbals=0,**more):
    f=dict(engine='test',name=name,rows=rows(n,cols),warnings=[],events=[dict(time=0.5,name='Lift "rows":[[1,2]] } off',detail='null')],
        apogee=12.5,tvc=dict(enabled=True,gimbals=[dict(part=3)]) if gimbals else None,
        gimbals=[dict(part=k,mount=k+1,e=series(n),n=series(n),u=series(n)) for k in range(gimbals)] or None,
        motorThrust=[dict(mount=4,motor='A8 «ü»',thrust=series(n)),dict(mount=5,motor='wrong length',thrust=series(n+3)),dict(mount=6,motor='none',thrust=[None]*n)],
        inputs=dict(index=0,settings={},edits={'3':dict(length=n)}))
    if stages:
        f['stages']=[dict({k:copy.deepcopy(f[k]) for k in ('rows','events','motorThrust','gimbals')},name='Sustainer',index=0,stage=None)]
        for k in range(1,stages):
            q=n//(k+1);f['stages'].append(dict(name='Booster %d'%k,index=k,rows=rows(q,cols),gimbals=None if k>1 else [dict(part=9,e=series(q),n=series(q-1),u=series(q))],motorThrust=[dict(mount=8,thrust=series(q))]))
    return dict(f,**more)
measured=dict(name='Logged',measured=True,rows=rows(40,12),events=[],apogee=3)          # none of the newer keys
flights=[flight('Everything',2600,24,stages=3,gimbals=2),
         measured,
         flight('Old',300,17),
         flight('Two rows',2,17),
         flight('Edits that look like samples',900,17,inputs=dict(edits={'9':dict(e=[k+0.5 for k in range(400)],rows=[[k]*3 for k in range(300)])})),
         flight('Uneven rows',50,17)]
flights[-1]['rows'][7]=flights[-1]['rows'][7][:14];flights[-1]['rows'][9]+=[1.5,2.5]
flights[3]['stages']=[dict(name='empty',index=0,rows=[]),dict(name='no rows',index=1)]

NAN=float('nan')
def bits(values):return struct.pack('<%dd'%len(values),*(NAN if v is None else v for v in values))
def check(i,f):
    """flightInfo and flightTable of flight i against the flight f as json.loads gives it."""
    info=json.loads(b.flightInfo(i))
    branches=[(f,info,-1)]+[(s,info['stages'][k],k) for k,s in enumerate(f.get('stages') or [])]
    assert len(info.get('stages') or [])==len(f.get('stages') or [])
    for full,short,k in branches:
        raw=bytes(b.flightTable(i,k));t=short['table'];R=full.get('rows') or [];n=len(R);cols=max(map(len,R),default=0)
        assert (t['n'],t['cols'])==(n,cols) and len(raw)==n*t['width']*8,(f['name'],k,t,len(raw))
        column=lambda c:raw[c*n*8:(c+1)*n*8]
        for c in range(cols):assert column(c)==bits([r[c] if c<len(r) else None for r in R]),(f['name'],k,'column',c)
        extra=cols
        def recorded(at,values):
            """The column number `at` of a series; it must hold the same numbers, or be -1 when the length differs."""
            nonlocal extra
            if not n or len(values)!=n:assert at==-1,(f['name'],k,at);return
            assert at==extra and column(at)==bits(values),(f['name'],k,at,extra);extra+=1
        for x,y in zip(full.get('motorThrust') or [],short.get('motorThrust') or [],strict=True):
            recorded(y['col'],x['thrust']);assert y['peak']==max([0]+[v for v in x['thrust'] if v is not None])
            assert {q:v for q,v in x.items() if q!='thrust'}=={q:v for q,v in y.items() if q not in('col','peak')}
        for x,y in zip(full.get('gimbals') or [],short.get('gimbals') or [],strict=True):
            for axis in 'enu':recorded(y[axis],x[axis])
            assert {q:v for q,v in x.items() if q not in 'enu'}=={q:v for q,v in y.items() if q not in 'enu'}
        assert t['width']==extra
        rest=lambda d:{q:v for q,v in d.items() if q not in('rows','table','motorThrust','gimbals','stages')}
        assert rest(full)==rest(short) and set(full)-{'rows'}==set(short)-{'table'},(f['name'],k)
        for q in ('motorThrust','gimbals'):assert (full.get(q) is None)==(short.get(q) is None)
    assert json.loads(b.flight(i))==f

path=root/'build/tables.apogee'
try:
    wait(lambda:not b.busy);b.example('A simple model rocket.ork');wait(lambda:b.model.get('components') and not b.busy)
    assert b.flightInfo(0)=='' and bytes(b.flightTable(0,-1))==b''       # no flights yet
    base={k:v for k,v in b.project.items() if k!='runs'}
    # As the app writes a project, as older versions wrote it, and written by hand with spaces and line ends.
    for name,text in (('compact',json.dumps(dict(base,runs=flights),separators=(',',':'))),('sorted, not ASCII',json.dumps(dict(base,runs=flights),separators=(',',':'),sort_keys=True,ensure_ascii=False)),('spaced',json.dumps(dict(base,runs=flights),indent=1))):
        path.write_text(text,encoding='utf-8');b.open(QUrl.fromLocalFile(str(path)));wait(lambda:not b.busy);assert not problems,(name,problems)
        assert [r['name'] for r in b.runList]==[f['name'] for f in flights]
        for i in (5,0,1,2,3,4,0):check(i,flights[i])
        # The first stage repeats the flight's own rows: one buffer for both.
        t=b.project['runs'][0].view[1];assert t[0] is t[1] and t[2] is not t[0],name
    print('Every column of',len(flights),'flights in three spellings equals the JSON')
    for i,k in ((-1,-1),(6,-1),(99,0),(0,3),(0,-2),(1,0)):assert bytes(b.flightTable(i,k))==b'',(i,k)
    assert b.flightInfo(-1)==b.flightInfo(6)==''
    # Only the tables of the flights used last are kept when room is short; the others are built again, the same.
    Flight=m['Flight'];Flight.room,room=1,Flight.room
    for i in (0,2,4,5,0):check(i,flights[i]);assert [bool(f.view) for f in b.project['runs']]==[k==i for k in range(6)]
    Flight.room=room
    # A flight built from text and data, as the tests and older callers do.
    f=Flight(json.dumps(flights[0]),flights[0]);assert f.data()==flights[0] and f.name=='Everything' and f.edits=={'3':dict(length=2600)} and f.id>b.project['runs'][-1].id
    b.project['runs'].append(f);b.results.emit();check(6,flights[0]);b.project['runs'].pop();del f
    # In QML the table is an ArrayBuffer, and a Float64Array over it has every number of JSON.parse(core.flight(i)).
    e=QQmlApplicationEngine();e.rootContext().setContextProperty('core',b)
    e.loadData(b'''import QtQml
QtObject{property string said:{
    let buf=core.flightTable(0,-1);if(!(buf instanceof ArrayBuffer))return "not an ArrayBuffer: "+buf
    let info=JSON.parse(core.flightInfo(0)),d=new Float64Array(buf),t=info.table,rows=JSON.parse(core.flight(0)).rows
    if(d.length!==t.n*t.width||rows.length!==t.n)return "size "+d.length
    for(let r=0;r<t.n;r++)for(let c=0;c<t.cols;c++){let v=d[c*t.n+r],w=rows[r][c];if(w===null?v===v:!(v===w))return "row "+r+" column "+c+": "+v+" "+w}
    return core.flightInfo(-1)===""&&new Float64Array(core.flightTable(0,9)).length===0?"same":"invalid index"
}}''')
    said=e.rootObjects()[0].property('said');assert said=='same',said
    # A flight that was really flown, and the file with it is written as before.
    b.run(0,{'wind':2});wait(lambda:len(b.project['runs'])==7 and not b.busy);last=b.project['runs'][-1];data=last.data()
    assert list(data)[-2:]==['inputs','utc'] and data['inputs']['config']==b.model['configs'][0] and last.text==json.dumps(data,separators=(',',':'),allow_nan=False)
    assert len(data['rows'])>100 and data['motorThrust'];check(6,data);assert b.matches(6) and b.modified;del last
    # Numbers that JSON does not know, short rows and samples without a time are refused with the message they always had.
    good=json.dumps(dict(base,runs=flights[2:3]),separators=(',',':'));bad=copy.deepcopy(flights[2]);bad['rows'][5]=bad['rows'][5][:11];late=copy.deepcopy(flights[2]);late['rows'][5][0]=None
    one=dict(flights[2],rows=flights[2]['rows'][:1]);tail=good.rindex('"thrust":[')+10
    for text,message in ((good.replace('"rows":[[','"rows":[[NaN,',1),'Invalid number in the file: NaN'),(good.replace('"rows":[[','"rows":[[-Infinity,',1),'Invalid number in the file: -Infinity'),
                         (good[:tail]+'Infinity,'+good[tail:],'Invalid number in the file: Infinity'),
                         *((json.dumps(dict(base,runs=[x]),separators=(',',':')),'Invalid flight samples') for x in (bad,late,one)),
                         (good+'x','Invalid project file'),(good.replace('"runs":[{','"runs":[{]',1),None),(good[:len(good)//2],None),('{"schema":1}',"'source'"),('[1]','Invalid project file'),('',None)):
        problems.clear();path.write_text(text,encoding='utf-8');b.open(QUrl.fromLocalFile(str(path)));wait(lambda:problems and not b.busy)
        assert len(b.project['runs'])==7 and (message is None or problems==[message]),(message,problems)
    problems.clear()
    # A flight of 40,000 rows with every kind of series, beside a window that must stay alive.
    big=flight('Long',40000,24,gimbals=2);big['stages']=[dict({k:big[k] for k in ('rows','events','motorThrust','gimbals')},name='Sustainer',index=0),dict(name='Booster',index=1,rows=rows(20000,24),motorThrust=[],gimbals=None)]
    path.write_text(json.dumps(dict(base,runs=[big]),separators=(',',':')),encoding='utf-8');pause(300);begin();t0=time.perf_counter()
    b.open(QUrl.fromLocalFile(str(path)));wait(lambda:not b.busy);took=time.perf_counter()-t0;frozen=longest[0]
    t0=time.perf_counter();info=json.loads(b.flightInfo(0));size=sum(b.flightTable(0,k).size() for k in (-1,0,1));first=(time.perf_counter()-t0)*1e3
    check(0,big);print('%.0f MB flight opened in %.2f s, longest freeze %.0f ms; its tables (%.0f MB) then take %.1f ms'%(path.stat().st_size/1e6,took,frozen,size/1e6,first))
    assert frozen<60,('window frozen',frozen);assert first<20,first
    # Nothing of a project stays in memory once another one is open.
    b.example('__blank');wait(lambda:not b.busy);pause(50);gc.collect();assert not [o for o in gc.get_objects() if isinstance(o,Flight)]
    print('Flight table checks passed')
finally:
    timer.stop();b.cancel();b.settleWriter();b.modified=False
    for f in (path,b.recovery):f.unlink(missing_ok=True)
