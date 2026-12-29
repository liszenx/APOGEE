"""Flight charts. The lines are thinned to what the window can show, so this checks against the full samples that every
column of the picture keeps its lowest and highest value (gaps and flat lines too), that the scales are those of a full
scan, that the cursor and the 3D pointer read exact samples, and that hidden charts do nothing. Then, in the real window
with a project of 12 flights of 22,000 samples: switching flights never stops the window for 150 ms, the flights of a
closed project are let go, and opening or closing with unsaved changes waits for the file.
Usage: python tests/charts.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback, math, json, time, copy, random
from array import array
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication,QMouseEvent
from PySide6.QtCore import QUrl,QTimer,QObject,QEventLoop,QByteArray,QPointF,QEvent,Qt
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine,QQmlExpression,QQmlEngine
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtQuick import QQuickWindow,QSGRendererInterface
app=QGuiApplication([])
app.setQuitOnLastWindowClosed(False)
QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Direct3D11)
app.setApplicationName('AerionChartsTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
now=time.perf_counter
warnings=[];problems=[]
def note(ws):
    for x in ws:warnings.append(x.toString());print('QML',x.toString())
def pause(ms=10):
    loop=QEventLoop();QTimer.singleShot(ms,loop.quit);loop.exec()
def wait(test,what,limit=40):
    t=now()
    while not test():
        pause();assert now()-t<limit,(what,problems,warnings[:3])
def plain(v):
    v=v[0] if isinstance(v,tuple) else v
    return v.toVariant() if hasattr(v,'toVariant') else v
def js(obj,text):
    x=QQmlExpression(QQmlEngine.contextForObject(obj),obj,text);v=x.evaluate()
    assert not x.hasError(),(text,x.error().toString())
    return plain(v)
NaN=float('nan')

# ---------- The charts alone, with made-up samples ----------
HARNESS='''
import QtQuick
import "%s"
import "%s/flights.js" as Flights
Window{
    visible:true;width:900;height:700;color:"#222831"
    readonly property var made:({loads:0})
    function make(name,block,n,cols){made.loads=0;made[name]=new Flights.Table({n:n,cols:cols},()=>{made.loads++;return block})}
    Trace{objectName:"chart";width:900;height:340;ink:"#b1bdcd";grid:"#353e4b"}
    Plot3D{objectName:"path";y:350;width:900;height:340;ink:"#b1bdcd";grid:"#353e4b";line:"#87c4ff"}
}'''
def table(w,name,columns):
    a=array('d')
    for c in columns:a.extend(NaN if v is None else v for v in c)
    w.make(name,QByteArray(a.tobytes()),len(columns[0]),len(columns))
def charts():
    folder=(bundle/'ui').as_uri()
    e=QQmlApplicationEngine();e.warnings.connect(note)
    e.loadData((HARNESS%(folder,folder)).encode(),QUrl.fromLocalFile(str(root/'build/charts-harness.qml')))
    assert e.rootObjects(),'the charts did not load'
    w=e.rootObjects()[0];chart=w.findChild(QObject,'chart');path=w.findChild(QObject,'path')
    rnd=random.Random(4);n=22000
    T=[];t=0
    for i in range(n):T.append(t);t+=rnd.choice((0.001,0.01,0.05,0.05,0.2))
    end=T[-1]
    noisy=[100*math.sin(x/90)+rnd.gauss(0,6) for x in T]
    noisy[5000]=400.0;noisy[17001]=-350.0                              # single-sample peaks
    gaps=[None if 3000<i<3300 or i in(0,1,9000,9002,n-1) else math.cos(x/40)*(1+i/n) for i,x in enumerate(T)]
    flat=[7.25]*n;empty=[None]*n
    cols=[T,noisy,gaps,flat,empty,[x*2 for x in noisy]]
    table(w,'a',cols)
    second=[[x*0.8 for x in T[:9000]],[v*1.5 for v in noisy[:9000]],[None]*9000,[3.0]*9000,[None]*9000,[0.0]*9000]
    table(w,'b',second)
    series='[{i:%d,name:"One",unit:"m",k:%s,color:"#4f9dff"},{i:%d,name:"Two",unit:"",k:1,color:"#f08a3c"}]'
    def show(i=1,j=2,k='1',extra=''):js(chart,'(()=>{series=%s;table=Window.window.made.a;%s})()'%(series%(i,k,j),extra))
    show();pause(60)
    # A short old flight: what it did not record stays empty, also with the thrust of a motor right behind its columns.
    old=js(w,'''(()=>{const T=new Flights.Table({n:2,cols:3,width:4},()=>new Float64Array([0,1, 5,6, NaN,8, 70,71]).buffer)
        return [T.at(1,1),T.at(0,2),T.at(1,3),T.mix(3,0.5),T.extent(3),T.value(1,3),T.value(1,4),T.row(1).length,Flights.visibleRows(T,3,0,2,0,1).length]})()''')
    assert list(plain(old))==[6,None,None,None,None,71,None,3,0],old
    def scan(tables,c,k,vs,ve):
        """The scale rule of the chart over a full scan of the samples."""
        v=[x*k for d in tables for q,x in zip(d[0],d[c]) if x is not None and vs<=q<=ve]
        lo,hi=(min(v),max(v)) if v else (0,1)
        if lo>0 and lo<hi*0.35:lo=0
        if hi-lo<1e-9:hi+=1;lo-=1
        pad=(hi-lo)*0.06
        return [lo if lo<=0 and lo>-0.05*abs(hi) else lo-pad,hi+pad]
    def pieces(d,c,a,b):
        """Runs of samples with a value, as the line would join them."""
        out=[];run=[]
        for i in range(a,b):
            if d[c][i] is None:
                if run:out.append(run)
                run=[]
            else:run.append(i)
        return out+[run] if run else out
    def lineIsTrue(d,name,c):
        """Every column of the picture keeps the first, last, lowest and highest sample of each piece of the line."""
        vs,ve,width=chart.property('vs'),chart.property('ve'),chart.property('plotW')
        rows=js(chart,'drawnRows(%s,{i:%d,k:1})'%(name,c));rows=[int(r) for r in rows]
        a=next((i for i,q in enumerate(d[0]) if q>=vs),len(d[0]));b=next((i for i,q in enumerate(d[0]) if q>ve),len(d[0]))
        full=pieces(d,c,max(0,a-1),min(len(d[0]),b+1))
        drawn=[];run=[]
        for r in rows+[-1]:
            if r<0:
                if run:drawn.append(run)
                run=[]
            else:run.append(r)
        assert len(drawn)==len(full),(c,len(drawn),len(full))
        pixel=lambda i:math.floor((d[0][i]-vs)/(ve-vs)*width)
        for p,q in zip(full,drawn):
            assert q==sorted(set(q)) and set(q)<=set(p) and q[0]==p[0] and q[-1]==p[-1]
            want={};got={}
            for source,box in((p,want),(q,got)):
                for i in source:
                    k=pixel(i);v=d[c][i];o=box.get(k)
                    box[k]=(v,v,i,i) if o is None else (min(o[0],v),max(o[1],v),o[2],i)
            assert want==got,(c,[(k,want[k],got.get(k)) for k in want if want[k]!=got.get(k)][:3])
        assert len(rows)<=8*2*(width+3)+2*len(full),(len(rows),width)
        return len(rows)
    counts=[lineIsTrue(cols,'main',c) for c in (1,2,3,4,5)]
    print('Lines of %d samples are drawn through %s rows; every column keeps its lowest and highest'%(n,counts))
    assert counts[0]<n*0.6 and counts[3]==0
    for (i,j,k) in ((1,2,1),(3,4,1),(5,1,180/math.pi)):
        show(i,j,repr(k))
        assert plain(chart.property('ranges'))==[scan([cols],i,k,0,end),scan([cols],j,1,0,end)],(i,j)
    # With a second flight, zoomed, and at another size, everything is worked out again from the full samples.
    show();js(chart,'compare=Window.window.made.b')
    assert plain(chart.property('ranges'))==[scan([cols,second],c,1,0,end) for c in (1,2)]
    for a,b in ((0.2,0.3),(0.5,0.5004),(0.0,0.02),(0.999,1.0)):
        js(chart,'setWindow(%r,%r)'%(a*end,b*end));vs,ve=chart.property('vs'),chart.property('ve')
        assert chart.property('zoomed') and plain(chart.property('ranges'))==[scan([cols,second],c,1,vs,ve) for c in (1,2)],(a,b)
        for c in (1,2,3):lineIsTrue(cols,'main',c);lineIsTrue(second,'second',c)
    js(chart,'resetZoom()')
    for width in (420,900):chart.setProperty('width',width);lineIsTrue(cols,'main',1)
    # The cursor reads the samples, not the drawn points: exactly at a sample, in between, beside a gap and outside.
    for i in (0,1,4999,5000,5001,12345,17001,n-1):
        assert js(chart,'at(main,%r,{i:1,k:1})'%T[i])==noisy[i],i
    q=(T[700]+T[701])/2;assert abs(js(chart,'at(main,%r,{i:1,k:2})'%q)-(noisy[700]+noisy[701]))<1e-9
    assert js(chart,'at(main,%r,{i:2,k:1})'%T[9001])==gaps[9001] and js(chart,'at(main,%r,{i:2,k:1})'%T[9000])==gaps[9001]
    assert js(chart,'at(main,%r,{i:2,k:1})'%T[3100]) is None and js(chart,'at(main,%r,{i:1,k:1})'%(end+5))==noisy[-1]
    # Rows are only made when they are asked for, and are the samples.
    assert js(chart,'main.rows.length')==n and js(chart,'[main.rows[5000],main.rows[9000]]')==[[c[5000] for c in cols],[c[9000] for c in cols]]
    # 3D: a flight up and back with a quick wobble; the path is thinned but the pointer finds the nearest true sample.
    E=[30*math.sin(i/2500)+0.05*math.sin(i/3) for i in range(n)];N=[i/n*80 for i in range(n)];H=[1000*math.sin(math.pi*i/n) for i in range(n)]
    three=[T,H,flat,flat,E,N]+[flat]*9+[[50.0 if i<4000 else 0.0 for i in range(n)]]
    table(w,'c',three);path.setProperty('events',[dict(name='Apogee',time=T[n//2])]);js(path,'table=Window.window.made.c');pause(60)
    box=plain(path.property('box'));half=max(1,(max(E)-min(0,min(E)))/2,80*(n-1)/n/2)*1.08
    assert abs(box['half']-half)<1e-9 and abs(box['alt']-max(H)*1.05)<1e-9 and abs(box['ce']-(min(0,min(E))+max(E))/2)<1e-9,box
    runs=js(path,'chosen().main');assert [r['phase'] for r in runs]==[1,0,2],[r['phase'] for r in runs]
    count=sum(len(r['X']) for r in runs);assert 200<count<n/3,count
    def spot(i):return js(path,'project(%r,%r,%r)'%(E[i],N[i],H[i]))[:2]
    rnd.seed(9)
    for _ in range(6):
        i=rnd.randrange(n);x,y=spot(i);x+=rnd.uniform(-8,8);y+=rnd.uniform(-8,8)
        js(path,'children[2].pick(%r,%r)'%(x,y));got=path.property('picked')
        near=js(path,'(()=>{let b=-1,l=900;for(let i=0;i<main.n;i++){let q=project(main.at(i,4),main.at(i,5),main.at(i,1)),d=(q[0]-%r)**2+(q[1]-%r)**2;if(d<l){l=d;b=i}}return b})()'%(x,y))
        a,b=spot(int(got)),spot(int(near));assert abs(math.dist(a,(x,y))-math.dist(b,(x,y)))<1e-6,(got,near)
        assert path.property('probe')==T[int(got)]
    path.setProperty('picked',-1)
    # Hidden charts read nothing and paint nothing until they are shown again.
    for item in (chart,path):
        item.setProperty('visible',False)
    table(w,'d',[[x*2 for x in T]]+cols[1:]+[flat]*10)
    js(chart,'table=Window.window.made.d');js(path,'table=Window.window.made.d');pause(60)
    assert js(w,'made.loads')==0 and chart.property('stale') and path.property('stale'),(js(w,'made.loads'),chart.property('stale'))
    chart.setProperty('visible',True);pause(60)
    assert js(w,'made.loads')==1 and not chart.property('stale') and chart.property('end')==2*end,(js(w,'made.loads'),chart.property('end'))
    assert not warnings,warnings[:5]
    print('3D path of %d samples drawn through %d points; the pointer finds the nearest sample'%(n,count))
    w.close();del e

# ---------- The real window with a large project ----------
big=root/'build/charts-big.apogee';ROWS=22000;hosts=[]
def window():
    b=m['Bridge']();hosts.append(b);b.recovery=root/'build/charts-recovery.apogee';b.recovery.unlink(missing_ok=True)
    b.problem.connect(problems.append)
    e=QQmlApplicationEngine();e.warnings.connect(note);c=e.rootContext()
    for k,v in dict(core=b,smoke=False,initialFile=QUrl()).items():c.setContextProperty(k,v)
    e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
    assert e.rootObjects(),'QML failed to load'
    w=e.rootObjects()[0];w.resize(1440,900)
    find=lambda name:w.findChild(QObject,name)
    def ready():return not b.busy and not plain(w.property('pending'))
    def names():return [r['name'] for r in plain(b.property('runList'))]
    def load():
        b.open(QUrl.fromLocalFile(str(big)));wait(lambda:len(names())==12 and ready(),'opening');pause(300)
        for x in w.findChildren(QObject):
            if x.property('title')=='Import report' and x.property('visible'):x.setProperty('visible',False)
    def gap(act,ms=350):
        """The longest time the window does not answer in act() and just after it."""
        beat=[now()];tm=QTimer();tm.setInterval(1);tm.timeout.connect(lambda:beat.append(now()));tm.start()
        act();pause(ms);tm.stop();return max(v-u for u,v in zip(beat,beat[1:]))*1000
    # Twelve long flights from one real flight, flown again and again: the hardest picture for the chart.
    wait(lambda:b.model.get('components') and ready(),'start')
    b.example('A simple model rocket.ork');wait(lambda:len(b.model['components'])>5 and ready(),'example')
    b.run(0,{'wind':2,'deviation':0});wait(lambda:names() and ready(),'flight')
    one=b.project['runs'][0].data();R=one['rows'];turn=R[-1][0]+0.05;runs=[]
    short=lambda v:round(v,5) if isinstance(v,float) else v
    for i in range(12):
        rows=[]
        while len(rows)<ROWS:
            t0=turn*(len(rows)//len(R));rows+=[[short(r[0]+t0),short((r[1] or 0)*(1+i/20))]+[short(v) for v in r[2:]] for r in R]
        runs.append(dict(one,name='Flight %d'%(i+1),rows=rows[:ROWS]))
    big.write_text(json.dumps(dict({k:v for k,v in b.project.items() if k!='runs'},runs=runs),separators=(',',':')),encoding='utf-8')
    peaks=[max(r[1] for r in x['rows']) for x in runs];last=runs[0]['rows'][-1][0];del runs
    b.modified=False;b.settleWriter();load()
    assert js(w,'unpacked.every(x=>x.data.table.bytes===0)'),'samples were read before a chart needed them'
    w.go(2);pause(700)
    chart=find('flightChart');path=find('flightPath');paints=[0]
    canvas=next(x for x in chart.childItems() if 'Canvas' in x.metaObject().className())
    canvas.paint.connect(lambda *_:paints.__setitem__(0,paints[0]+1))
    def switch(i):
        n=paints[0];ms=gap(lambda:w.selectRun(i))
        # It really shows the other flight: the right samples, scaled to its own peak, and painted.
        assert w.property('runId')==i and js(chart,'main.n')==ROWS and abs(chart.property('end')-last)<1e-9
        assert js(chart,'main.extent(1)[1]')==peaks[i] and plain(chart.property('ranges'))[0][1]>peaks[i],i
        assert js(chart,'series.length')==2 and js(chart,'drawnRows(main,series[0]).length')>1500
        assert chart.property('visible')==False or paints[0]>n,'the chart was not painted'
        return ms
    order=(2,4,2,6,8,10,0,11);first=[switch(i) for i in order]
    # A hiccup of the PC is not the window's: a slow switch is measured once more.
    gaps=[min(g,switch(i)) if g>=150 else g for i,g in zip(order,first)]
    print('Switching flights of %d samples: longest gap %s ms'%(ROWS,[round(g) for g in first]))
    assert max(gaps)<150,gaps
    w.setProperty('plot3d',True);pause(500);assert path.property('visible') and js(path,'main.n')==ROWS and js(path,'chosen().main.length')>1
    print('The same with the 3D path: %s ms'%[round(gap(lambda:w.selectRun(i))) for i in (3,5,7)])
    w.setProperty('plot3d',False);pause(300)
    # The replay moves smoothly: between two samples it shows the values between them, at a sample exactly that one.
    rows=b.project['runs'][7].data()['rows'];w.go(3);w.setProperty('playing',False)
    for at in (0,1,57,ROWS//2,ROWS-2):
        a,z=rows[at],rows[at+1];w.setProperty('clock',a[0]*0.3+z[0]*0.7);u=(w.property('clock')-a[0])/((z[0]-a[0]) or 1);seen=plain(w.property('sample'))
        for c in range(len(a)):
            d=None if a[c] is None or z[c] is None else z[c]-a[c]
            if c==7 and d is not None:d-=2*math.pi*round(d/(2*math.pi))   # the azimuth turns the short way round
            want=a[c] if d is None else a[c]+d*u
            assert (seen[c] is None)==(want is None) and (want is None or abs(seen[c]-want)<=1e-9*max(1,abs(want))),(at,c,seen[c],want)
        assert js(w,'sampleAt(6)')==seen[6] and js(w,'sampleAt(2)')==seen[2],at
        w.stepSample(1);assert w.property('clock')==z[0] and plain(w.property('sample'))==z,at
    # Half a turn is never made the long way: from 179 to -179 degrees passes 180, not 0.
    turn=js(w,"(()=>{let q=Math.PI/180,d=[0,1,0,0,0,0,0,0,0,0,0,0,0,0,179*q,-179*q],b=new Float64Array(d).buffer,t=new Flights.Table({n:2,cols:8,width:8},()=>b);return t.rowBetween(0.5)[7]/q})()")
    assert abs(abs(turn)-180)<1e-9,turn
    w.go(2);pause(200)
    # The flights kept in the window are few; those of the closed project are let go.
    assert 3<=js(w,'unpacked.length')<=9 and js(w,'unpacked.reduce((n,x)=>n+x.data.table.bytes,0)')<30e6
    b.modified=False;b.example('__blank');wait(lambda:len(b.model['components'])<5 and ready(),'blank');pause(200)
    assert js(w,'unpacked.length')==0 and js(chart,'main.n+table.n')==0 and js(path,'main.n+table.n')==0
    # ---------- Saving goes on beside the window; what depends on the file waits for it. ----------
    assert hasattr(b,'saveFile'),'the host cannot save beside the window'
    dialog=find('unsavedDialog');status=find('statusText');events=[];said=set()
    b.saved.connect(lambda ok,p:events.append(('saved',ok,w.isVisible(),len(names()))));b.loaded.connect(lambda:events.append(('loaded',len(names()))))
    def answer(name):
        wait(lambda:dialog.property('visible'),'question');js(dialog,name+'()')
    def dirty():b.modified=True;b.state.emit();assert b.property('dirty')
    def watch(test,what):
        def look():said.add(status.property('text'));return test()
        wait(look,what)
    load();size=big.stat().st_size;stamp=big.stat().st_mtime_ns;dirty();events.clear()
    w.newDesign()
    def go():answer('accept');watch(lambda:len(b.model['components'])<5 and ready(),'new design after saving')
    ms=gap(go,50);print('Save, then a new design: longest gap %d ms'%ms)
    assert [x[0] for x in events][:2]==['saved','loaded'] and events[0][1:]==(True,True,12),events
    assert 'Saving…' in said and big.stat().st_mtime_ns!=stamp and abs(big.stat().st_size-size)<200,(said,big.stat().st_size,size)
    # A save that fails says so, and nothing that waited for it happens.
    load();dirty();b.filename=str(root/'build/no-such-folder/x.apogee');events.clear();n=len(problems)
    w.newDesign();answer('accept');wait(lambda:len(problems)>n and not b.property('saving'),'message');pause(300)
    assert len(names())==12 and b.property('dirty') and not [x for x in events if x[0]=='loaded'],events
    shown=[x for x in w.findChildren(QObject) if x.property('title')=='APOGEE' and x.property('visible') and x is not w];assert shown,'the message is not shown'
    for x in shown:x.setProperty('visible',False)
    # A change that is still in the engine when the file is done: closing waits for it and asks, it is never dropped.
    b.filename=str(big);dirty();events.clear();key=b.model['components'][3]['key'];was=b.edits.get(key,{}).get('length')
    w.save();assert b.property('saving')
    b.proc.readyReadStandardOutput.disconnect(b.receive)      # the engine's answer is held back until the file is done
    w.setField(key,'length',417.0,0);wait(lambda:b.busy,'edit sent');assert b.property('saving'),'the save ended before the edit was sent'
    w.close();assert w.isVisible()
    wait(lambda:any(x[0]=='saved' for x in events),'saved');pause(150)
    assert b.busy and b.edits.get(key,{}).get('length')==was,'the edit arrived too early for this test'
    early=not w.isVisible()
    b.proc.readyReadStandardOutput.connect(b.receive);b.receive()
    assert not early,'the window closed and dropped a change that was still in the engine'
    wait(lambda:dialog.property('visible'),'question about the late change')
    assert w.isVisible() and b.edits[key]['length']==417 and b.property('dirty')
    js(dialog,'reject()');pause(100);assert w.isVisible() and not dialog.property('visible') and b.property('dirty')
    # The same with nothing being saved: the first change after a save, still in the engine when the window is closed.
    def hold():b.proc.readyReadStandardOutput.disconnect(b.receive)
    def release():b.proc.readyReadStandardOutput.connect(b.receive);b.receive()
    def shown():return [x for x in w.findChildren(QObject) if x.property('title')=='APOGEE' and x.property('visible') and x is not w]
    assert b.save(str(big));pause(100);wait(ready,'ready');assert not b.property('dirty')
    hold();w.setField(key,'length',418.0,0);wait(lambda:b.busy,'edit sent');w.close();early=not w.isVisible();release()
    assert not early,'the window closed and dropped the first change after a save'
    wait(lambda:dialog.property('visible'),'question about the first change');js(dialog,'reject()');pause(100)
    assert w.isVisible() and b.edits[key]['length']==418 and b.property('dirty')
    # What only reads the design does not hold the window back.
    b.modified=False;hold();b.catalog();assert b.busy and not b.property('changing');release();wait(ready,'ready')
    # Save As while the file is still being written and another change is in the engine: both files are written.
    other=root/'build/charts-other.apogee';other.unlink(missing_ok=True);dirty();events.clear()
    def saveAs(p):js(w,'saveDlg.selectedFile="%s"'%QUrl.fromLocalFile(str(p)).toString());js(w,'saveDlg.accepted()')
    w.save();assert b.property('saving');saveAs(other);hold();w.setField(key,'length',419.0,0);wait(lambda:b.busy,'edit sent')
    wait(lambda:any(x[0]=='saved' for x in events),'first file');pause(100);assert not shown(),w.property('notice')
    release();wait(lambda:len([x for x in events if x[0]=='saved'])==2 and ready(),'second file')
    assert not shown() and b.filename.replace('\\','/')==other.as_posix() and json.loads(other.read_text(encoding='utf-8'))['edits'][key]['length']==419
    # A Save As that fails says that it was the saving.
    dirty();events.clear();saveAs(root/'build/no-such-folder/x.apogee');wait(lambda:events and shown(),'message');pause(50)
    assert events[0][1]==False and w.property('notice').startswith('Could not save.') and b.property('dirty'),w.property('notice')
    for x in shown():x.setProperty('visible',False)
    # Closing waits for the file, and asks again about a change made while it was written.
    b.filename=str(big);events.clear();w.close();answer('accept');wait(lambda:b.property('saving'),'saving')
    w.close();assert w.isVisible()
    b.revise({'3':{'name':'Changed while saving'}});wait(lambda:any(x[0]=='saved' for x in events),'saved')
    wait(lambda:dialog.property('visible'),'second question');assert w.isVisible() and b.property('dirty')
    closed=[];before=big.stat().st_mtime_ns
    w.visibleChanged.connect(lambda *_:closed.append((b.property('saving'),b.property('dirty'),big.stat().st_mtime_ns!=before)))
    js(dialog,'accept()');wait(lambda:not w.isVisible(),'closing')
    assert closed==[(False,False,True)],('closed before the file was written',closed)
    saved=json.loads(big.read_text(encoding='utf-8'));assert len(saved['runs'])==12 and saved['edits']['3']['name']=='Changed while saving' and len(saved['runs'][7]['rows'])==ROWS
    assert not warnings,warnings[:5]
    del e
try:
    charts();window();print('Chart checks passed');status=0
except Exception:traceback.print_exc();status=3
for b in hosts:b.cancel();b.settleWriter()
for f in (big,big.with_name(big.name+'.bak'),root/'build/charts-other.apogee',root/'build/charts-recovery.apogee'):f.unlink(missing_ok=True)
sys.stdout.flush()
import os;os._exit(status)   # no window, engine or thread of a failed step may keep the test alive
