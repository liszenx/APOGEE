"""Saving in the background: a project of 80 MB is written without freezing the window, edits made meanwhile are kept, a second
save waits its turn, a failed one keeps the recovery copy, and after a crash at any moment the file is the old or the new one
with a recovery copy beside it. Everything is written to a private folder.
Usage: python tests/background_save.py [bundle folder, default dist/APOGEE]"""
import sys,runpy,json,time,os,threading,subprocess,tempfile,random,shutil
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QEventLoop
app=QGuiApplication([])
app.setApplicationName('AerionSaveTest');app.setOrganizationName('Aerion')
G=m['atomicChunks'].__globals__;write=G['atomicChunks'];chunks=G['chunks'];Bridge=m['Bridge']
def pause(ms=5):
    loop=QEventLoop();QTimer.singleShot(ms,loop.quit);loop.exec()
def wait(test,what='',seconds=40):
    end=time.monotonic()+seconds
    while not test():
        pause();assert time.monotonic()<end,(what,b.operation,said)
said=[]
def host(folder):
    global b
    b=Bridge(folder);said.clear()
    b.problem.connect(lambda s:said.append(('problem',s)));b.saved.connect(lambda ok,p:said.append((ok,p)))
    wait(lambda:not b.busy);return b
def example(name='A simple model rocket.ork'):
    b.example(name);wait(lambda:b.model.get('components') and not b.busy,name)
def length(mm):b.revise({'3':dict(length=mm)});wait(lambda:not b.busy and b.edits.get('3',{}).get('length')==mm,'edit')
def saved_length(p):return json.loads(Path(p).read_bytes())['edits'].get('3',{}).get('length')
def ends():return [x for x in said if x[0]!='problem']
def copies(folder):return sorted(p for p in Path(folder).glob('recovery-*.apogee'))
def settled():return not b.writer and not b.saving
def add(name,n):
    random.seed(n);r=[[i*0.01]+[random.uniform(-1e3,1e3) for _ in range(16)] for i in range(n)]
    f=dict(name=name,rows=r,events=[],inputs=dict(edits=b.edits));b.project['runs'].append(m['Flight'](json.dumps(f,separators=(',',':')),f))

if len(sys.argv)>3:
    # The child of the crash test: saves over a good file and dies at the point asked for, or closes as the app does.
    folder=Path(sys.argv[2]);when=sys.argv[3];b=host(folder/'recovery');example();target=folder/'design.apogee'
    length(301);b.saveRecovery();wait(settled);assert b.save(str(target)) and not copies(folder/'recovery')
    length(302);b.saveRecovery();wait(settled);assert copies(folder/'recovery')
    calls=[0]
    def dying(path,data):
        calls[0]+=1;kind='bak' if str(path).endswith('.bak') else 'file'
        def pieces():
            for i,c in enumerate(data):
                if when==kind+' started' and i==1:os._exit(9)
                yield c
            if when==kind+' written':os._exit(9)
        write(path,pieces())
        if when==kind+' in place':os._exit(9)
    G['atomicChunks']=dying;G['MIB']=20000   # several pieces
    assert b.saveFile(str(target))
    if when=='close':
        QTimer.singleShot(0,lambda:app.exit(0));app.exec();b.cancel();b.settleWriter();assert ends()[-1][0] and not b.modified;sys.exit(0)
    wait(lambda:False,'the crash')

with tempfile.TemporaryDirectory(dir=root/'build',ignore_cleanup_errors=True) as tmp:
    folder=Path(tmp);store=folder/'recovery';store.mkdir();b=host(store)
    # An export that fails (a file another program holds) while a flight runs: it is reported, the flight and the design stay.
    example();add('Earlier',50);parts=len(b.model['components']);(folder/'held.csv').mkdir();said.clear()
    b.run(0,{});assert b.busy;b.csv(QUrl.fromLocalFile(str(folder/'held.csv')),0)
    assert said and said[-1][0]=='problem' and b.busy,('the failed export ended the flight',said)
    wait(lambda:not b.busy,'flight');assert len(b.project['runs'])==2 and not b.buf
    length(333);assert len(b.model['components'])==parts
    b.cancel();b.settleWriter();b.modified=False;b.discardRecovery();assert not copies(store);b=host(store)
    a,c=(folder/'one.apogee').as_posix(),(folder/'two.apogee').as_posix()   # as QML gives them
    assert not b.saveFile(a) and not b.saving,'nothing to save yet'
    example();assert not b.saveFile(str(folder/'one.txt')) and not b.saveFileAs(QUrl.fromLocalFile(str(folder/'x.ork'))) and not said
    length(300);b.saveRecovery();wait(settled);assert len(copies(store))==1
    # The path, the dirty mark and the recovery copy change when the file is complete, not before.
    gate=threading.Event();fail=[];order=[]
    def gated(path,data):
        assert gate.wait(30);order.append(Path(path).name)
        def pieces():
            yield from data
            if fail:raise OSError(fail.pop())
        write(path,pieces())
    G['atomicChunks']=gated
    assert b.saveFileAs(QUrl.fromLocalFile(a)) and b.saving and b.modified and not b.filename and not Path(a).exists();pause(60);assert not said and len(copies(store))==1
    gate.set();wait(lambda:not b.saving);assert said==[(True,a)] and b.filename==a and not b.modified and not copies(store) and not list(store.glob('*.lock')) and saved_length(a)==300
    assert 'one' in b.recovery.name
    # Edited while it is written: the file has the design as it was, the project stays unsaved and the edit gets its recovery copy.
    said.clear();gate.clear();length(310);assert b.saveFile(a);length(320);assert b.saving and not ends()
    b.saveRecovery();gate.set();wait(settled);assert said==[(True,a)] and b.modified and saved_length(a)==310 and saved_length(a+'.bak')==300
    wait(lambda:copies(store) and settled());assert saved_length(copies(store)[0])==320
    b.undo();wait(lambda:not b.busy);b.redo();wait(lambda:not b.busy);assert b.edits['3']['length']==320
    # Saves asked for while one runs: each is written, in order, and the last one counts.
    said.clear();order.clear();gate.clear();length(331);assert b.saveFile(a);length(332);assert b.saveFile(a);length(333);assert b.saveFileAs(QUrl.fromLocalFile(c))
    length(334);assert b.saveFile(a)       # Ctrl+S after Save As means the new file, whose path is not known to the window yet
    gate.set();wait(lambda:not b.saving);assert said==[(True,a),(True,a),(True,c),(True,c)],said
    assert saved_length(a)==332 and saved_length(a+'.bak')==331 and saved_length(c)==334 and saved_length(c+'.bak')==333 and b.filename==c and not b.modified and not copies(store)
    assert order==['one.apogee.bak','one.apogee']*2+['two.apogee','two.apogee.bak','two.apogee'],order
    # A save that fails, before or in the middle of the file: the message, then saved(false); file, path and recovery copy stay.
    length(340);b.saveRecovery();wait(settled);good=Path(c).read_bytes();said.clear()
    lost=str(folder/'missing'/'x.apogee');assert b.saveFile(lost);wait(lambda:not b.saving);assert said[0][0]=='problem' and said[1:]==[(False,lost)],said
    said.clear();fail.append('disk full');Path(c+'.bak').unlink();G['atomicChunks']=lambda p,d:write(p,d) if str(p).endswith('.bak') else gated(p,d)
    assert b.saveFile(c);wait(lambda:not b.saving);G['atomicChunks']=gated;assert said==[('problem','disk full'),(False,c)],said
    assert b.modified and b.filename==c and Path(c).read_bytes()==good and saved_length(copies(store)[0])==340 and not [p for p in folder.iterdir() if p.name.count('.')>1 and p.suffix!='.bak'],list(folder.iterdir())
    # A failure does not end the work of the engine.
    said.clear();gate.clear();got=[];b.auxiliary.connect(lambda kind,data:got.append(kind));assert b.saveFile(lost);b.catalog();assert b.busy
    gate.set();b.writer.thread.join();b.writeDone();assert len(said)==2 and b.busy;wait(lambda:got==['catalog'] and not b.busy)
    said.clear();gate.clear();assert b.saveFile(lost);example('Two stage high power rocket.ork');assert len(b.model['components'])>20 and not b.modified and not b.filename and not said
    gate.set();wait(lambda:len(said)==2);assert not b.modified and not b.filename
    # That design was dropped for another one while its save failed: the copy stays, free for the next start.
    left=copies(store);assert len(left)==1 and saved_length(left[0])==340 and b.tryLock(left[0]);left[0].unlink()
    # The same, but the save works: the copy goes and the new design is not touched.
    said.clear();length(350);b.saveRecovery();wait(settled);gate.clear();assert b.saveFile(a);example();assert not b.modified and b.saving and len(copies(store))==1
    gate.set();wait(lambda:not b.saving);assert said==[(True,a)] and saved_length(a)==350 and not b.filename and not copies(store)
    # Recovery storage is not a place to save to. save() waits, and answers for its own file.
    said.clear();length(360);b.saveRecovery();assert not b.save(str(b.recovery)) and said[0][1].startswith('Choose a file outside');said.clear()
    assert b.save(a) and said==[(True,a)] and not b.modified and not copies(store);assert not b.save(lost) and b.filename==a and not b.modified
    # Opening the file being written gives what was saved, not what was there before.
    said.clear();length(370);gate.clear();assert b.saveFile(a);b.open(QUrl.fromLocalFile(a));QTimer.singleShot(150,gate.set);wait(lambda:not b.busy);assert b.edits['3']['length']==370 and not b.modified and said==[(True,a)]
    # A crash at any point of a save, and closing the app during one.
    b.cancel();b.settleWriter();G['atomicChunks']=write
    for when in ('bak started','bak written','bak in place','file started','file written','file in place','close'):
        d=folder/when.replace(' ','-');(d/'recovery').mkdir(parents=True)
        r=subprocess.run([sys.executable,__file__,str(bundle),str(d),when],capture_output=True,timeout=60)
        assert r.returncode==(0 if when=='close' else 9),(when,r.returncode,r.stderr[-1500:])
        left=copies(d/'recovery')
        if when=='close':assert saved_length(d/'design.apogee')==302 and not left;continue
        assert saved_length(d/'design.apogee')==(302 if when=='file in place' else 301),when
        assert len(left)==1 and saved_length(left[0])==302 and Bridge(d/'recovery').copies==left,when
    # 80 MB: how long the window stands still.
    b=host(store);example();base=len(b.project['runs'])
    for k in range(3):add('Flight %d'%k,22000)
    b.project['runs']+=[m['Flight'](f.text,f.data()) for f in b.project['runs'] for _ in range(3)]
    b.modified=True;beat=[time.perf_counter()];longest=[0]
    def tick():
        n=time.perf_counter();longest[0]=max(longest[0],(n-beat[0])*1e3);beat[0]=n
    timer=QTimer();timer.setInterval(2);timer.timeout.connect(tick);timer.start();pause(200)
    for name in ('first save','over the file'):
        b.modified=True;said.clear();beat[0]=time.perf_counter();longest[0]=0;t=time.perf_counter()
        assert b.saveFile(a);called=(time.perf_counter()-t)*1e3;wait(lambda:not b.saving);pause(30)
        print('%s, %.0f MB: %.2f s in the background, saveFile took %.0f ms, longest freeze %.0f ms'%(name,Path(a).stat().st_size/1e6,time.perf_counter()-t,called,longest[0]));assert said==[(True,a)] and longest[0]<50
    timer.stop();s=json.loads(Path(a).read_bytes());assert len(s['runs'])==12 and s['runs']==[f.data() for f in b.project['runs']]
    b.cancel();b.settleWriter()
print('Background save checks passed')
