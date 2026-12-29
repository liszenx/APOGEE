"""Portable Qt host for the preview. Uses the same v1 worker and QML as the C++ host."""
import sys, os, re, math, json, base64, hashlib, csv, io, struct, functools, time,gc,threading,zlib,itertools
from array import array
from pathlib import Path
from datetime import datetime, timezone
from types import SimpleNamespace
# Keep the MSVC Qt plugins isolated from the sibling MinGW Qt distribution.
START_DIR=Path.cwd()
if __name__=='__main__':
    os.chdir(Path(__file__).resolve().parent)
from PySide6.QtCore import (QObject, Property, Signal, Slot, QProcess, QUrl, QTimer,
                            QStandardPaths, QSaveFile, QIODevice, QLockFile, QUuid, QByteArray)
from PySide6.QtGui import QGuiApplication, QIcon, QVector3D as V
from PySide6.QtQuick import QQuickWindow, QSGRendererInterface
from PySide6.QtQuick3D import QQuick3DGeometry
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtQml import QQmlApplicationEngine, qmlRegisterType

ROOT=Path(__file__).resolve().parents[1]
# Class archive (written by cds.py; ignored by Java if stale) and idle memory returned to Windows after 15 s; JVM warnings go to stderr, never into the JSON channel.
# APOGEE projects; .aerion is the name used before 0.3.1 and still opens and saves.
PROJECT_SUFFIXES=('.apogee','.aerion')
ENGINE_FLAGS=['-Xmx768m','-XX:SharedArchiveFile=worker/aerion.jsa','-XX:G1PeriodicGCInterval=15000','-Xlog:disable','-Xlog:all=warning:stderr','-Djava.awt.headless=true']
TEST='--smoke' in sys.argv
WORK=START_DIR/'build'
MIB=1024**2
sys.setswitchinterval(.001)   # a thread at work hands over to the window after 1 ms, not 5

def triangles(part):
    """Triangles of a part as plain float triples (scene millimetres): revolved profiles and extruded outlines."""
    ring=[(math.cos(i*math.tau/48),math.sin(i*math.tau/48)) for i in range(49)]
    for x,y,z,angle in part.get('instances',[]):
        ca,sa=math.cos(angle),math.sin(angle)
        def point(pair,c,s):
            u,r=pair
            return (1000*(y+r*c),-1000*(x+u),1000*(z+r*s))
        def flat(pair,d):
            u,r=pair
            return (1000*(y+r*ca-d*sa),-1000*(x+u),1000*(z+r*sa+d*ca))
        profile=part.get('profile',[])
        for a,b in zip(profile,profile[1:]):
            pa=[point(a,c,s) for c,s in ring]
            pb=[point(b,c,s) for c,s in ring]
            for i in range(48):
                yield pa[i],pa[i+1],pb[i+1]
                yield pa[i],pb[i+1],pb[i]
        p=part.get('outline',[])
        w=part.get('width',0)/2
        for i,a in enumerate(p):
            b=p[(i+1)%len(p)]
            a1,b1,b2,a2=flat(a,w),flat(b,w),flat(b,-w),flat(a,-w)
            yield a1,b1,b2
            yield a1,b2,a2
            if 0<i<len(p)-1:
                yield flat(p[0],w),a1,b1
                yield flat(p[0],-w),b2,a2

GEOMETRY=('profile','outline','width','instances')
RING=[(math.cos(i*math.tau/48),math.sin(i*math.tau/48)) for i in range(49)]
def revolve(profile,x,y,z,out,index):
    """Rings of a revolved profile with smooth normals (src/mesh.h does the same). Edges sharper than about 30° stay sharp."""
    normals=[]
    for (u0,r0),(u1,r1) in zip(profile,profile[1:]):
        du,dr=u1-u0,r1-r0;n=math.hypot(du,dr)
        normals.append((du/n,dr/n) if n>1e-12 else None)
    rings=[];last=None   # (point, normal) per ring, then which rings each segment joins
    for k,normal in enumerate(normals):
        if normal is None:continue
        a=normal
        if last is not None and last[0]*normal[0]+last[1]*normal[1]>0.87:
            m=(last[0]+normal[0],last[1]+normal[1]);n=math.hypot(*m);m=(m[0]/n,m[1]/n)
            rings[-1]=(rings[-1][0],m)
            start=len(rings)-1
        else:
            rings.append((profile[k],a));start=len(rings)-1
        rings.append((profile[k+1],normal));last=normal
        base=len(out)//6+start*49
        for i in range(base,base+48):index.extend((i,i+1,i+50,i,i+50,i+49))
    for (u,r),(nr,na) in rings:
        h=-1000*(x+u);r*=1000;cy=1000*y;cz=1000*z
        for c,s in RING:out.extend((cy+r*c,h,cz+r*s,nr*c,na,nr*s))
@functools.lru_cache(maxsize=256)
def mesh(key):
    part=json.loads(key);out=array('f');index=array('I')
    profile=part.get('profile') or []
    for x,y,z,angle in part.get('instances',[]):
        if len(profile)>1:revolve(profile,x,y,z,out,index)
    if part.get('outline'):
        for a,b,c in triangles(dict(part,profile=[])):
            ux,uy,uz=b[0]-a[0],b[1]-a[1],b[2]-a[2]
            vx,vy,vz=c[0]-a[0],c[1]-a[1],c[2]-a[2]
            nx,ny,nz=uy*vz-uz*vy,uz*vx-ux*vz,ux*vy-uy*vx
            n=math.sqrt(nx*nx+ny*ny+nz*nz)
            if n<1e-12:continue
            nx/=n;ny/=n;nz/=n
            i=len(out)//6;index.extend((i,i+1,i+2))
            out.extend((*a,nx,ny,nz,*b,nx,ny,nz,*c,nx,ny,nz))
    if not index:return b'',b'',V(),V()
    xs,ys,zs=out[0::6],out[1::6],out[2::6]
    return out.tobytes(),index.tobytes(),V(min(xs),min(ys),min(zs)),V(max(xs),max(ys),max(zs))

class PartMesh(QQuick3DGeometry):
    changed=Signal()
    def __init__(self,parent=None):
        super().__init__(parent)
        self.item={}
    @Property('QVariantMap',notify=changed)
    def part(self):return self.item
    builds=0   # meshes actually rebuilt (the replay performance test expects none while playing)
    @part.setter
    def part(self,value):
        self.item=value
        self.build(json.dumps({k:value[k] for k in GEOMETRY if k in value},separators=(',',':')) if value else '')
    # The same geometry as JSON text. The 3D view uses this: text that did not change never leaves the interface.
    @Property(str,notify=changed)
    def shape(self):return self.key or ''
    @shape.setter
    def shape(self,text):self.build(text)
    key=None
    def build(self,key):
        if key==self.key:return   # same geometry (e.g. a gimbal that only turned): keep the mesh
        self.key=key
        self.clear()
        if key and json.loads(key).get('instances'):
            PartMesh.builds+=1
            buf,index,low,high=mesh(key)
            if buf:
                self.setStride(24)
                self.setVertexData(buf)
                self.setIndexData(index)
                self.setPrimitiveType(self.PrimitiveType.Triangles)
                typ=self.Attribute
                self.addAttribute(typ.Semantic.PositionSemantic,0,typ.ComponentType.F32Type)
                self.addAttribute(typ.Semantic.NormalSemantic,12,typ.ComponentType.F32Type)
                self.addAttribute(typ.Semantic.IndexSemantic,0,typ.ComponentType.U32Type)
                self.setBounds(low,high)
        self.update()
        self.changed.emit()

def atomic(path,data):
    atomicChunks(path,(data,))

def atomicChunks(path,chunks):
    out=QSaveFile(str(path))
    if not out.open(QIODevice.OpenModeFlag.WriteOnly):raise IOError(out.errorString())
    try:
        for chunk in chunks:
            if out.write(chunk)!=len(chunk):raise IOError(out.errorString())
        # Onto the disk now: commit() would do it too, but holding up every thread, the window's as well.
        out.flush()
        try:os.fsync(out.handle())
        except OSError:pass
    except Exception:
        out.cancelWriting()
        raise
    if not out.commit():raise IOError(out.errorString())

def chunks(pieces):
    """The text of a project a megabyte at a time: no copy is long enough to hold the window up."""
    for p in pieces:
        if isinstance(p,Flight):p=p.bytes()
        for i in range(0,len(p),MIB):yield p[i:i+MIB]

def writeProject(filename,pieces):
    """The file as it was goes to .bak first."""
    path=Path(filename)
    if path.exists():
        with path.open('rb') as prior:
            atomicChunks(filename+'.bak',iter(lambda:prior.read(MIB),b''))
    atomicChunks(path,chunks(pieces))

def finite(text):raise ValueError('Invalid number in the file: '+text)
DECODER=json.JSONDecoder(parse_constant=finite)
def decode(text,at=0):
    """One JSON value from text. The collector is paused: it would scan the hundreds of thousands of new rows over and over."""
    on=gc.isenabled();gc.disable()
    try:return DECODER.raw_decode(text,at)
    finally:
        if on:gc.enable()

# A long flight is mostly lists of numbers: its rows, and the thrust and gimbal series beside them. They are decoded CHUNK
# characters at a time (about half a millisecond): one json.loads of it all in a thread would hold the window up to its end.
CHUNK=32768
NAN=float('nan')
TOKEN=re.compile(rb'"[^"\\]*(?:\\.[^"\\]*)*("?)|[{}]',re.S)
SERIES={b'"rows"':(b':[[',b']]'),**{k:(b':[',b']') for k in (b'"thrust"',b'"e"',b'"n"',b'"u"')}}
COMPACT=dict(separators=(',',':'),allow_nan=False)
class Cancelled(Exception):pass

class Scan:
    """JSON text, searched for the ends of its objects without decoding it. A file is read only as far as needed."""
    def __init__(self,data=b'',file=None):
        self.data=bytearray() if file else data
        self.file=file
    def more(self):
        piece=self.file.read(MIB) if self.file else b''
        self.data+=piece
        return bool(piece)
    def need(self):
        if not self.more():raise ValueError('Invalid project file')
    def follows(self,at,text):
        while len(self.data)<at+len(text):
            if not self.more():return False
        return self.data.startswith(text,at)
    def token(self,at):
        """The next string or brace, and the place after it."""
        while True:
            m=TOKEN.search(self.data,at)
            if m and m.group(1)!=b'':return m.group(),m.end()
            at=m.start() if m else len(self.data)   # nothing yet, or a string that goes on
            self.need()
    def object(self,at):
        """The end of the object that starts at `at`, and where its long lists of numbers are."""
        depth=0;lists=[]
        while True:
            t,at=self.token(at)
            if t==b'{':depth+=1
            elif t==b'}':
                depth-=1
                if not depth:return at,lists
            elif t in SERIES and self.follows(at,SERIES[t][0]):
                start=look=at+1;closing=SERIES[t][1]
                while (end:=self.data.find(closing,look))<0:look=max(start,len(self.data)-1);self.need()
                end+=len(closing)
                if end-start>200:lists.append((start,end));at=end

def numbers(raw,a,b,wide,text=None):
    """The JSON list raw[a:b] as arrays of doubles, null as NaN: one array per column of rows (wide), else one. Anything but
    numbers in rows of one length raises. `text` collects the list as json.dumps writes it."""
    out=None if wide else [array('d')];a+=1;b-=1;step=b'],[' if wide else b','
    while a<b:
        end=raw.find(step,a+CHUNK,b);end=b if end<0 else end+wide
        piece=raw[a:end].decode('ascii')
        if 'N' in piece or 'I' in piece:raise ValueError('Not a number')
        part=json.loads('['+piece.replace('null','NaN')+']')
        if wide:
            if out is None:out=[array('d') for _ in part[0]]
            if set(map(len,part))!={len(out)}:raise ValueError('Uneven rows')
            for column,values in zip(out,zip(*part)):column.extend(values)
        else:out[0].extend(part)
        if text is not None:text.append(json.dumps(part,separators=(',',':'))[1:-1].replace('NaN','null'))
        a=end+1
    return out

def parts(data):
    """Where a flight can hold samples: (the object, the key)."""
    items=lambda v:[x for x in v if isinstance(x,dict)] if isinstance(v,list) else []
    for d in [data,*items(data.get('stages'))]:
        yield d,'rows'
        for m in items(d.get('motorThrust')):yield m,'thrust'
        for g in items(d.get('gimbals')):
            for k in 'enu':yield g,k

def split(raw,lists,texts=None):
    """A flight's JSON as (data, columns): each of `lists` is only the mark '\\0k' in data, and its arrays are columns[k].
    A list that repeats an earlier one (the first stage has the rows of the flight) shares its arrays."""
    head=[];columns=[];at=0
    for k,(a,b) in enumerate(lists):
        same=next((j for j,(c,d) in enumerate(lists[:k]) if d-c==b-a and all(raw[a+i:min(b,a+i+MIB)]==raw[c+i:min(d,c+i+MIB)] for i in range(0,b-a,MIB))),None)
        text=None if texts is None else []
        columns.append(numbers(raw,a,b,raw.startswith(b'[[',a),text) if same is None else columns[same])
        if texts is not None:texts.append('['+','.join(text)+']' if same is None else texts[same])
        head+=[raw[at:a],b'"\\u0000%d"'%k];at=b
    text=b''.join([*head,raw[at:]]).decode()
    data,end=decode(text)
    if end!=len(text):raise ValueError('Invalid flight')
    found=[d.get(k) for d,k in parts(data)];used=[k for k in range(len(lists)) if '\0%d'%k in found]
    if len(used)<len(lists):   # the rest only looks like samples (design edits, say) and belongs in the data
        if texts is not None:texts.clear()
        return split(raw,[lists[k] for k in used],texts)
    return data,columns

def unpack(raw):
    """split() of a stored flight. Text the app would not write itself (spaces, uneven rows) is decoded whole."""
    try:return split(raw,Scan(raw).object(0)[1])
    except Exception:pass
    return decode(raw.decode())[0],[]

def number(x):
    try:return float(x) if isinstance(x,(int,float)) else NAN
    except OverflowError:return math.copysign(math.inf,x)
def tabulate(data,columns):
    """What the interface gets of a flight: (its JSON without samples, tables, their size). Table 0 is the flight, then its
    stages: doubles, column after column, first the recorded columns and then every series as long as the rows."""
    known=[]
    def arrays(v,wide):
        if columns and isinstance(v,str) and v[:1]=='\0':return columns[int(v[1:])]
        if not isinstance(v,list):return []
        for w,out in known:
            if w is v or w==v:return out
        if wide:
            v=[r if isinstance(r,list) else [] for r in v]
            out=[array('d',[number(r[c]) if c<len(r) else NAN for r in v]) for c in range(max(map(len,v),default=0))]
        else:out=[array('d',map(number,v))]
        known.append((v,out));return out
    made={};tables=[];stages=data.get('stages')
    for d in [data,*(stages if isinstance(stages,list) else [])]:
        if not isinstance(d,dict):tables.append(QByteArray(b''));continue
        table=list(arrays(d.pop('rows',None),True));cols=len(table);n=len(table[0]) if table else 0
        for item,k in list(parts({**d,'stages':None}))[1:]:
            values=arrays(item.pop(k,None) if k=='thrust' else item.get(k),False);at=-1
            if n and values and len(values[0])==n:at=len(table);table.append(values[0])
            item['col' if k=='thrust' else k]=at
            if k=='thrust':item['peak']=max([0,*filter(math.isfinite,values[0])]) if values else 0
        d['table']=dict(n=n,cols=cols,width=len(table))
        key=tuple(map(id,table))
        if key not in made:made[key]=QByteArray(b''.join(table))
        tables.append(made[key])
    return json.dumps(data,**COMPACT),tables,sum(q.size() for q in made.values())

class Flight:
    """A stored flight. It stays the JSON text it has in the project file, compressed (samples shrink to less than half), and is
    written back as it is. `view` has the tables of a flight in use."""
    __slots__=('id','name','edits','size','raw','packed','view')
    ids=itertools.count(1)
    room=48*MIB   # set by room() when a project is opened
    def __init__(self,text,data):
        self.raw=text if isinstance(text,bytes) else text.encode()
        self.id=next(Flight.ids);self.size=len(self.raw);self.packed=self.view=None
        self.name=data.get('name') or '';self.edits=(data.get('inputs') or {}).get('edits')
    def pack(self):
        """Compresses the text. In a thread it runs beside everything else."""
        if self.raw is not None:self.packed=zlib.compress(self.raw,1);self.raw=None
    def bytes(self):
        raw=self.raw
        return zlib.decompress(self.packed) if raw is None else raw
    text=property(lambda s:s.bytes().decode())
    def data(self):return decode(self.text)[0]
    @staticmethod
    def check(run):
        if len(run['rows'])<2 or any(not 12<=len(r)<=64 or not isinstance(r[0],(float,int)) for r in run['rows']):
            raise ValueError('Invalid flight samples')
    @staticmethod
    def checked(data,columns):
        """check() for a flight from split()."""
        rows=data['rows']
        if not isinstance(rows,str):return Flight.check(data)
        rows=columns[int(rows[1:])]
        if len(rows[0])<2 or not 12<=len(rows)<=64 or any(map(math.isnan,rows[0])):raise ValueError('Invalid flight samples')
    @classmethod
    def stored(cls,raw,lists):
        """A flight of a project file, with its tables ready."""
        try:data,columns=split(raw,lists);cls.checked(data,columns)
        except Exception:data=None
        if data is None:
            text=raw.decode();data,end=decode(text);columns=[]
            if end!=len(text):raise ValueError('Invalid project file')
            cls.check(data)
        f=cls(raw,data);f.view=tabulate(data,columns);return f
    @classmethod
    def flown(cls,reply,more):
        """The flight in a reply of the engine, together with `more`; stored as json.dumps would write it."""
        try:
            lead=b'{"v":1,"data":';end,lists=Scan(reply).object(len(lead))
            if not reply.startswith(lead+b'{') or reply[end:].strip()!=b'}':raise ValueError('Not a flight')
            raw=reply[len(lead):end];texts=[]
            data,columns=split(raw,[(a-len(lead),b-len(lead)) for a,b in lists],texts);cls.checked(data,columns)
            data.update(more);out=re.split(r'"\\u0000(\d+)"',json.dumps(data,**COMPACT))
            if len(out)!=2*len(texts)+1:raise ValueError('Not a flight')
            out[1::2]=[texts[int(k)] for k in out[1::2]];raw=b''.join(x.encode() for x in out)
        except Exception:data=None
        if data is None:
            answer,_=decode(reply.decode());columns=[]
            if answer.get('v')!=1:raise ValueError('Protocol version mismatch')
            if 'error' in answer:raise ValueError(answer['error'])
            data=answer['data'];cls.check(data);data.update(more);raw=json.dumps(data,**COMPACT).encode()
        f=cls(raw,data);f.view=tabulate(data,columns);f.pack();return f

def used(recent,flight):
    """`flight` is the one used last: the tables not used for longest go when all of them take more than Flight.room."""
    if flight in recent:recent.remove(flight)
    recent.append(flight);size=sum(f.view[2] for f in recent)
    while size>Flight.room and len(recent)>1:old=recent.pop(0);size-=old.view[2];old.view=None
def room():
    """Bytes of tables to keep ready: an eighth of the free memory, 48 MB (15 flights of 22,000 rows) to 128 MB (any project)."""
    import ctypes
    m=(ctypes.c_uint64*8)(64)   # MEMORYSTATUSEX: its size, then total and free memory
    return min(128*MIB,max(48*MIB,m[2]//8)) if ctypes.windll.kernel32.GlobalMemoryStatusEx(m) else 48*MIB

def readPieces(scan,told):
    """A project file as (project, its flights with tables). Each flight is packed as soon as it is read and its text let go, so
    the file is never in memory as a whole. Whatever the app would not write raises: readWhole() then judges the file."""
    odd=ValueError('Invalid project file')
    head=bytearray();runs=None;recent=[];packing=None;at=depth=0
    while True:
        t,at=scan.token(at)
        if t==b'{':depth+=1
        elif t==b'}':
            depth-=1
            if not depth:break
        elif depth==1 and t==b'"runs"' and scan.follows(at,b':['):
            if runs is not None:raise odd
            runs=[];head+=scan.data[:at+2];del scan.data[:at+2]
            while not scan.follows(0,b']'):
                if not scan.follows(0,b',{' if runs else b'{'):raise odd
                at=1 if runs else 0;end,lists=scan.object(at)
                f=Flight.stored(bytes(scan.data[at:end]),[(a-at,b-at) for a,b in lists]);del scan.data[:end]
                if packing:packing.join()
                packing=threading.Thread(target=f.pack);packing.start()   # beside the next flight
                runs.append(f);used(recent,f);told(len(runs))
            at=0
    while scan.more():pass
    text=(head+scan.data).decode();project,end=decode(text)
    if text[end:].strip(' \t\r\n') or runs is None or project['runs']!=[]:raise odd
    if packing:packing.join()
    project['runs']=runs
    return project,recent
def readWhole(p,told):
    """The same for a file written by something else, or damaged."""
    text=p.read_bytes().decode()
    space=re.compile(r'[ \t\r\n]*').match
    skip=lambda i:space(text,i).end()
    def expect(i,c):
        if text[i:i+1]!=c:raise ValueError('Invalid project file')
        return skip(i+1)
    project={};i=expect(skip(0),'{')
    while text[i:i+1]!='}':
        if project:i=expect(i,',')
        key,i=decode(text,i);i=expect(skip(i),':')
        if key!='runs' or text[i:i+1]!='[':
            project[key],i=decode(text,i);i=skip(i)
            continue
        runs=[];i=expect(i,'[')
        while text[i:i+1]!=']':
            if runs:i=expect(i,',')
            run,end=decode(text,i)
            Flight.check(run)
            f=Flight(text[i:end],run);f.pack();runs.append(f);i=skip(end)
            del run
            told(len(runs))
        project['runs']=runs;i=skip(i+1)
    if skip(i+1)!=len(text):raise ValueError('Invalid project file')
    return project,[]
def readProject(p,told):
    project=None;Flight.room=room()
    try:
        with open(p,'rb') as file:project,recent=readPieces(Scan(file=file),told)
    except Exception:pass
    if project is None:told(0);project,recent=readWhole(p,told)
    raw=base64.b64decode(project['source'],validate=True)
    if project['schema']!=1 or hashlib.sha256(raw).hexdigest()!=project['sha256']:
        raise ValueError('Unsupported schema or invalid source checksum')
    if not isinstance(project['edits'],dict) or not isinstance(project['runs'],list):
        raise ValueError('Invalid project')
    return project,recent

class Bridge(QObject):
    state=Signal()
    written=Signal()   # the file being written in the background is done
    saved=Signal(bool,str)   # a save has ended (worked, file); problem() came first if it failed
    loaded=Signal()
    results=Signal()
    opened=Signal(bool)
    finished=Signal()
    problem=Signal(str)
    auxiliary=Signal(str,'QVariant')
    # Staging, phase physics and checks for the setup being edited; separate so flight steps never wait on it.
    vehicleReady=Signal('QVariant')
    # Live preview reply as JSON text; empty when the preview was lost (engine stopped).
    liveReady=Signal(str)
    later=Signal(object)   # a function for the window's thread, from another one
    liveOut=False
    def __init__(self,recoveryFolder=None):
        super().__init__()
        self.project={}
        self.model={}
        self.recent=[]   # flights with tables ready, the one used last at the end
        self.backward=[]
        self.forward=[]
        self.filename=''
        self.dropped=[]   # the flights deleted last, as (place, flight): undo() brings them back until the design changes
        self.revision=0   # counts changes, so a save knows whether there were any while it was writing
        self.document=0   # counts projects opened
        self.saves=[]   # saves asked for and not finished, in order; the first one is running or next
        self.modified=False
        self.operation=''
        self.merge=self.lastMerge=''
        folder=WORK if TEST else Path(QStandardPaths.writableLocation(QStandardPaths.AppLocalDataLocation))
        self.recoveryFolder=recoveryFolder or folder
        self.recoveryLock=None
        self.copies=[]
        self.labels=[]
        self.newRecovery()
        if not TEST and (__name__=='__main__' or recoveryFolder is not None):self.findCopies()
        self.proc=QProcess(self)
        self.proc.setWorkingDirectory(str(ROOT))
        self.proc.readyReadStandardOutput.connect(self.receive)
        self.proc.readyReadStandardError.connect(self.log)
        self.proc.finished.connect(self.stopped)
        self.proc.errorOccurred.connect(self.error)
        self.warm()
        self.timer=QTimer(self,singleShot=True)
        self.timer.timeout.connect(self.timeout)
        # Design edits save the recovery copy once editing pauses; flights save it at once.
        self.saver=QTimer(self,singleShot=True,interval=1500)
        self.saver.timeout.connect(self.saveRecovery)
        self.writer=None;self.writeAgain=False
        self.written.connect(self.writeDone)
        self.later.connect(self.perform)
    busy=Property(bool,lambda s:bool(s.operation),notify=state)
    running=Property(bool,lambda s:s.operation in ('run','dispersion','sweep','measured','optimize'),notify=state)
    # A change to the open project is in the engine: it counts as unsaved once the answer is here.
    changing=Property(bool,lambda s:s.operation=='inspect' and s.action not in ('open','recover'),notify=state)
    dirty=Property(bool,lambda s:s.modified,notify=state)
    saving=Property(bool,lambda s:bool(s.saves),notify=state)
    path=Property(str,lambda s:s.filename,notify=state)
    canUndo=Property(bool,lambda s:bool(s.backward or s.dropped),notify=state)
    canRestoreRuns=Property(bool,lambda s:bool(s.dropped),notify=state)   # undo() means the deleted flights now
    canRedo=Property(bool,lambda s:bool(s.forward),notify=state)
    recoverable=Property(bool,lambda s:bool(s.copies),constant=True)
    recoveryLabels=Property('QStringList',lambda s:s.labels,constant=True)
    design=Property('QVariantMap',lambda s:s.model,notify=loaded)
    edits=Property('QVariantMap',lambda s:s.project.get('edits',{}),notify=loaded)
    # All flights unpacked: tests only. The interface lists runList and unpacks what it shows with flight(i).
    runs=Property('QVariantList',lambda s:[f.data() for f in s.project.get('runs',[])],notify=results)
    runList=Property('QVariantList',lambda s:[dict(id=f.id,name=f.name) for f in s.project.get('runs',[])],notify=results)
    opening=Property(str,lambda s:s.openingText if s.operation=='open' else '',notify=state)
    openingText=''
    @property
    def modified(self):return self.changed
    @modified.setter
    def modified(self,on):
        self.changed=on
        if on:self.revision+=1
    @Slot(int,result=str)
    def flight(self,i):
        """One flight as JSON text; the interface parses it itself, far quicker than a converted object."""
        runs=self.project.get('runs',[])
        return runs[i].text if 0<=i<len(runs) else ''
    # What the interface shows: a flight's JSON without samples, and the samples of it (k -1) or of a stage as columns of doubles.
    @Slot(int,result=str)
    def flightInfo(self,i):
        f=self.ready(i);return f.view[0] if f else ''
    @Slot(int,int,result='QByteArray')
    def flightTable(self,i,k):
        f=self.ready(i)
        return f.view[1][k+1] if f and 0<=k+1<len(f.view[1]) else QByteArray(b'')   # not QByteArray(): Float64Array refuses that
    def ready(self,i):
        runs=self.project.get('runs',[])
        if not 0<=i<len(runs):return None
        f=runs[i]
        if not f.view:f.view=tabulate(*unpack(f.bytes()))
        used(self.recent,f);return f
    @Slot(object)
    def perform(self,work):work()
    def load(self,work,then):
        """Runs work(told) in a thread, then then(result) in the window's. cancel() and fail() drop it; told() stops it there."""
        job=self.loading=object()
        def told(text=''):
            if self.loading is not job:raise Cancelled()
            if text:
                self.openingText=text
                if not self.telling:self.telling=True;self.later.emit(self.tell)
        def finish(result,error):
            if self.loading is not job:return
            self.loading=None
            try:
                if error:raise error
                then(result)
            except Exception as e:self.fail(e)
        def run():
            result=error=None
            try:result=work(told)
            except Exception as e:error=e.with_traceback(None)
            try:self.later.emit(lambda:finish(result,error))
            except RuntimeError:pass   # the app has closed meanwhile
        threading.Thread(target=run).start()
    loading=None;telling=False
    def tell(self):self.telling=False;self.state.emit()
    def fail(self,error):
        self.timer.stop()
        self.loading=None;self.pending={};self.nextRecent=[]
        self.operation=''
        self.state.emit()
        self.problem.emit(str(error)[:1500])
    def log(self):
        self.logs=(self.logs+bytes(self.proc.readAllStandardError()))[-1000:]
    def stopped(self,*args):
        self.dropLive()
        if self.busy:self.fail('Worker stopped. Retry the operation.\n'+self.logs.decode(errors='replace'))
    def error(self,code):
        if code==QProcess.FailedToStart and self.busy:self.fail(self.proc.errorString())
    def timeout(self):
        self.cancel()
        self.fail('Worker time limit exceeded.')
    @Slot()
    def cancel(self):
        self.timer.stop()
        self.loading=None;self.pending={};self.nextRecent=[]
        self.operation=''
        if self.proc.state()!=QProcess.NotRunning:
            self.proc.kill()
            self.proc.waitForFinished(1500)
        self.dropLive()
        self.state.emit()
    @Slot()
    def cancelStudy(self):
        """Stops a study but keeps the flights already done (the engine replies with them)."""
        if self.operation in ('dispersion','optimize') and self.proc.state()!=QProcess.NotRunning:
            self.proc.write(b'{"v":1,"op":"cancel"}\n')
        else:self.cancel()
    def dropLive(self):
        if self.liveOut:self.liveOut=False;self.liveReady.emit('')
    @Slot('QVariantMap',int,'QVariantMap',result=bool)
    def live(self,edits,i,settings):
        """Preview of a value being dragged. One at a time, never while an operation runs; it changes no state here."""
        if self.busy or self.liveOut or self.proc.state()!=QProcess.Running:return False
        self.liveOut=True
        self.proc.write(json.dumps({'v':1,'op':'live','index':i,'settings':settings,'edits':edits}).encode()+b'\n')
        return True
    def warm(self):
        """Starts the engine if it is not running. Called at startup too, so Java loads while the window does."""
        if self.proc.state()==QProcess.NotRunning:
            self.logs=b''
            self.buf=bytearray()
            self.liveOut=False
            self.proc.start(str(ROOT/'runtime/bin/java.exe'),[*ENGINE_FLAGS,'-cp','worker/*','Engine'])
    def send(self,op,**fields):
        if self.busy:return
        self.warm()
        self.operation=op
        self.timer.start(900000 if op in ('dispersion','sweep','optimize') else 180000 if op=='run' else 60000)
        self.proc.write(json.dumps(dict(v=1,op=op,**fields)).encode()+b'\n')
        self.state.emit()
    @Slot()
    def receive(self):
        self.buf.extend(bytes(self.proc.readAllStandardOutput()))
        # Long operations stream {"v":1,"progress":...} lines before their reply; live previews answer {"v":1,"live":...}
        # and always come before the reply of an operation sent after them.
        while b'\n' in self.buf:
            line,_,rest=bytes(self.buf).partition(b'\n')
            if b'"live"' in line[:16]:
                self.buf=bytearray(rest);self.liveOut=False
                self.liveReady.emit(line.decode())
                continue
            if not self.busy or b'"progress"' not in line[:24]:break
            self.buf=bytearray(rest)
            try:self.auxiliary.emit('progress',json.loads(line)['progress'])
            except Exception:pass
            self.timer.start(900000)
        if not self.busy or self.loading or not self.buf.endswith(b'\n'):return
        self.timer.stop()
        op=self.operation
        if op in ('run','measured'):
            # A long flight takes a while to unpack: the operation goes on until that is done, beside the window.
            reply=bytes(self.buf);self.buf.clear()
            more=dict(inputs=self.request,utc=datetime.now(timezone.utc).isoformat(timespec='seconds'))
            return self.load(lambda told:Flight.flown(reply,more),self.flown)
        self.operation=''
        try:
            text=self.buf.decode()
            self.buf.clear()
            answer,_=decode(text)
            if answer.get('v')!=1:raise ValueError('Protocol version mismatch')
            if 'error' in answer:raise ValueError(answer['error'])
            data=answer['data']
            if op=='example':
                return self.importFile(self.exampleName,base64.b64decode(data))
            if op=='inspect':
                reset=self.action in ('open','recover')
                if reset:
                    self.backward.clear()
                    self.forward.clear()
                    if self.action=='open':
                        if self.modified:self.discardRecovery()
                        self.newRecovery(self.nextfile or self.pending.get('filename',''))
                    self.filename=self.nextfile
                elif self.action=='undo':
                    self.forward.append(self.edits)
                    self.backward.pop()
                else:
                    # One slider drag or typing session (same merge tag) is one undo step.
                    if not (self.action=='edit' and self.merge and self.merge==self.lastMerge and self.backward):
                        self.backward=(self.backward+[self.edits])[-100:]
                    if self.action=='redo':self.forward.pop()
                    else:self.forward.clear()
                self.lastMerge=self.merge if self.action=='edit' else ''
                if reset:self.lastMerge=''
                self.project=self.pending;self.dropped=[]
                if reset:self.document+=1;self.recent=self.nextRecent   # nothing stays of the project before
                self.model=data
                self.modified=self.action!='open'
                self.loaded.emit()
                # Edits, undo and redo keep the same flights: only a new document changes them.
                if reset:self.results.emit()
                self.opened.emit(reset)
            elif op=='vehicle':self.vehicleReady.emit(data)
            else:self.auxiliary.emit(op,data)
            if self.modified and op=='inspect':self.saver.start()
            self.state.emit()
        except Exception as e:self.fail(e)
    def flown(self,flight):
        self.operation=''   # flights deleted before can still come back: a new one goes to the end
        self.project['runs'].append(flight);used(self.recent,flight)
        self.modified=True
        self.results.emit()
        self.finished.emit()
        self.saveRecovery()
        self.state.emit()
    # Files are written one at a time in a thread, so a project with many flights does not stop the window: first the saves in
    # the order they were asked for, then the recovery copy. A save therefore never meets a recovery copy being written.
    def write(self,work,then,recovery=False):
        job=self.writer=SimpleNamespace(then=then,recovery=recovery,error='',over=False)
        def run():
            try:work()
            except Exception as e:job.error=str(e) or type(e).__name__
            job.over=True
            try:self.written.emit()
            except RuntimeError:pass   # the app has closed meanwhile; the file is complete
        job.thread=threading.Thread(target=run)
        job.thread.start()
    @Slot()
    def writeDone(self):
        job=self.writer
        if not job or not job.over:return   # settled already, and another file is being written
        job.thread.join();self.writer=None
        job.then(job.error)
        self.nextWrite()
    def nextWrite(self):
        if self.writer:return
        if self.saves:
            job=self.saves[0]
            self.write(lambda:writeProject(job.path,job.pieces),lambda error:self.saveDone(job,error))
        elif self.writeAgain:self.saveRecovery()
    def saveRecovery(self):
        """Writes the recovery copy, after the files being written now."""
        self.saver.stop();self.writeAgain=False
        if not self.modified:return
        if self.writer or self.saves:self.writeAgain=True;return
        try:
            pieces=self.pieces()
            target=self.recovery
            if not self.recoveryLock:
                target.parent.mkdir(exist_ok=True,parents=True)
                self.claim(target)
        except Exception as e:
            self.problem.emit('Could not autosave: '+str(e))
            return
        def work():
            target.parent.mkdir(exist_ok=True,parents=True)
            part=target.with_name(target.name+'.part')
            with open(part,'wb') as f:
                for p in chunks(pieces):f.write(p)
                f.flush();os.fsync(f.fileno())
            os.replace(part,target)
        self.write(work,lambda error:self.problem.emit('The recovery copy could not be saved: '+error[:300]) if error else None,True)
    def settleWriter(self):
        """Waits for every file still to be written."""
        self.writeAgain=False
        while self.writer:self.writer.thread.join();self.writeDone()
    def pieces(self):
        """The project file as it is now: everything but the flights as text, then the flights as they are. None of it changes
        later, so a thread can write it."""
        head=json.dumps({k:v for k,v in self.project.items() if k!='runs'},**COMPACT)
        out=[(head[:-1]+(',' if len(head)>2 else '')+'"runs":[').encode()]
        for i,f in enumerate(self.project.get('runs',[])):out+=[b',',f] if i else [f]
        out.append(b']}')
        if sum(p.size if isinstance(p,Flight) else len(p) for p in out)>256*MIB:raise ValueError('Project exceeds 256 MiB')
        return out
    def serialize(self):return b''.join(chunks(self.pieces()))
    def inspect(self,project,action='open',path='',merge='',recent=()):
        if self.busy:return
        self.nextRecent=list(recent)
        self.action=action
        self.merge=merge
        self.nextfile=path
        self.pending=project
        self.send('inspect',source=project['source'],edits=project['edits'])
    def importFile(self,name,raw):
        self.inspect(dict(schema=1,filename=name,source=base64.b64encode(raw).decode(),
                          sha256=hashlib.sha256(raw).hexdigest(),edits={},runs=[]))
    @Slot(str)
    def presets(self,kind):self.send('presets',type=kind)
    @Slot('QVariantMap')
    @Slot('QVariantMap',str)
    def revise(self,values,merge=''):
        if not self.busy and values!=self.edits:self.inspect(dict(self.project,edits=values),'edit',merge=merge)
    @Slot()
    def catalog(self):self.send('catalog')
    @Slot()
    def examples(self):self.send('examples')
    @Slot(str)
    def example(self,name):
        if not self.busy:
            self.exampleName=name
            self.send('example',file=name)
    def newRecovery(self,name=''):
        self.recoveryLock=None
        if hasattr(self,'recovery') and self.recovery.parent!=self.recoveryFolder:
            # A host can supply its own fixed test file outside the normal recovery directory.
            return
        label=re.sub(r'[^\w .-]','_',Path(name).stem)[:56].strip(' .') or 'Untitled'
        uid=QUuid.createUuid().toString(QUuid.WithoutBraces)
        self.recovery=self.recoveryFolder/f'recovery-{uid}-{label}.apogee'
    def tryLock(self,path):
        lock=QLockFile(str(path)+'.lock')
        lock.setStaleLockTime(0)  # a working session can stay open for days
        return lock if lock.tryLock(0) else None
    def claim(self,path):
        lock=self.tryLock(path)
        if not lock:raise IOError('This recovery copy is in use or cannot be locked.')
        self.recoveryLock=lock
        self.recovery=path
    def findCopies(self):
        folder=self.recoveryFolder
        found=[]
        for p in [folder/'recovery.apogee',folder/'recovery.aerion',*folder.glob('recovery-*.apogee')]:
            try:
                if not p.is_file() or p.is_symlink():continue
                lock=self.tryLock(p)
                if not lock:continue
                lock.unlock()
                found.append((p.stat().st_mtime,p))
            except OSError:continue
        for stamp,p in sorted(found,reverse=True):
            self.copies.append(p)
            self.labels.append(datetime.fromtimestamp(stamp).strftime('%Y-%m-%d %H:%M:%S  ·  ')+(p.stem[46:] or 'Previous session'))
    @Slot(int)
    def recoverAt(self,i):
        if self.busy or self.project or not 0<=i<len(self.copies):return
        try:self.claim(self.copies[i])
        except OSError as e:return self.fail(e)
        self.open(QUrl.fromLocalFile(str(self.recovery)))
    @Slot(result=bool)
    def discardRecovery(self):
        self.saver.stop();self.writeAgain=False
        job=next((j for j in self.saves if j.document==self.document),None)
        if job and self.modified and self.recoveryLock and self.recovery.parent==self.recoveryFolder:
            # This design is still being saved: the copy goes when that has worked, and stays if it fails.
            job.copy=(self.recovery,self.recoveryLock)
            self.newRecovery(self.filename);return True
        if self.writer and self.writer.recovery:self.writer.thread.join()
        try:
            if self.recoveryLock:self.recovery.unlink(missing_ok=True)
        except OSError as e:
            self.problem.emit('Could not remove the recovery copy: '+str(e))
            return False
        self.recoveryLock=None
        return True
    @Slot(QUrl)
    def open(self,url):
        if self.busy:return
        try:
            p=Path(url.toLocalFile())
            native=p.suffix.lower() in PROJECT_SUFFIXES
            if p.stat().st_size>(256 if native else 32)*MIB:raise ValueError('File too large')
            if not native:return self.importFile(p.name,p.read_bytes())
        except Exception as e:return self.fail(e)
        # Read in a thread: the window stays alive and shows how far it is.
        self.settleWriter() if p==self.recovery else None
        self.operation='open';self.openingText='Opening '+(p.stem if p!=self.recovery else 'the autosave')+'…'
        def opened(result):
            self.operation='';project,recent=result
            if p==self.recovery:self.inspect(project,'recover',recent=recent)
            else:self.inspect(project,'open',str(p),recent=recent)
        saves=[j.over for j in self.saves]
        def work(told):
            for s in saves:   # this file may be one of them
                while not s.wait(.1):told()
            return readProject(p,lambda n:told('Opening '+p.stem+'…   flight %d'%n if n else ''))
        self.load(work,opened)
        self.state.emit()
    @Slot(str,result=bool)
    def saveFile(self,filename):
        """Starts saving the project as it is now; saved() tells the end. The project counts as unsaved until then."""
        if self.busy or not self.project or not filename.lower().endswith(PROJECT_SUFFIXES):return False
        # Saving again while Save As is still writing means the new file.
        if filename==self.filename:filename=next((j.path for j in reversed(self.saves) if j.document==self.document),filename)
        try:
            if Path(filename)==self.recovery:raise ValueError('Choose a file outside recovery storage.')
            pieces=self.pieces()
        except Exception as e:self.fail(e);return False
        self.saves.append(SimpleNamespace(path=filename,pieces=pieces,document=self.document,revision=self.revision,copy=None,ok=False,over=threading.Event()))
        self.nextWrite()
        self.state.emit()
        return True
    def saveDone(self,job,error):
        self.saves.remove(job)
        job.ok=not error
        if job.ok and job.document==self.document:
            self.filename=job.path
            if job.revision==self.revision:
                self.modified=False
                self.discardRecovery()
                self.newRecovery(job.path)
            else:self.saver.start()   # changed while it was written: still unsaved, and the recovery copy stays
        if job.copy:   # of a design that is no longer open
            path,lock=job.copy
            try:
                if job.ok:path.unlink(missing_ok=True)
            except OSError as e:self.problem.emit('Could not remove the recovery copy: '+str(e))
            lock.unlock()
        job.over.set()
        self.state.emit()
        if error:self.problem.emit(error[:1500])
        self.saved.emit(job.ok,job.path)
    @Slot(QUrl,result=bool)
    def saveFileAs(self,url):return self.saveFile(url.toLocalFile())
    @Slot(str,result=bool)
    def save(self,filename):
        """The same, but waits for the end."""
        if not self.saveFile(filename):return False
        job=self.saves[-1]
        while job in self.saves:self.writer.thread.join();self.writeDone()
        return job.ok
    @Slot(QUrl,result=bool)
    def saveAs(self,url):return self.save(url.toLocalFile())
    @Slot(int,'QVariantMap')
    def edit(self,i,fields):
        edits=dict(self.edits)
        if fields:edits[str(i)]=fields
        else:edits.pop(str(i),None)
        if edits!=self.edits:self.inspect(dict(self.project,edits=edits),'edit')
    @Slot('QVariantList')
    def removeRuns(self,rows):
        """Deletes the flights in these places."""
        if self.busy:return
        runs=self.project.get('runs',[]);rows={int(i) for i in rows if 0<=int(i)<len(runs)}
        if not rows:return
        self.dropped=[(i,runs[i]) for i in sorted(rows)]
        for _,f in self.dropped:
            if f in self.recent:self.recent.remove(f)
            f.view=None
        self.keepRuns([f for i,f in enumerate(runs) if i not in rows])
    def keepRuns(self,runs):
        self.project['runs']=runs;self.modified=True
        self.results.emit();self.saver.start();self.state.emit()
    @Slot()
    def undo(self):
        if self.busy:return
        if self.dropped:
            runs=list(self.project['runs'])
            for i,f in self.dropped:runs.insert(i,f)
            self.dropped=[];return self.keepRuns(runs)
        if self.backward:self.inspect(dict(self.project,edits=self.backward[-1]),'undo')
    @Slot()
    def redo(self):
        if self.forward:self.inspect(dict(self.project,edits=self.forward[-1]),'redo')
    @Slot(int,'QVariantMap')
    def run(self,i,settings):
        if self.busy or not 0<=i<len(self.model.get('configs',[])):return
        self.request=dict(index=i,settings=settings,edits=self.edits,config=self.model['configs'][i],sourceHash=self.project['sha256'])
        self.send('run',source=self.project['source'],**self.request)
    @Slot(int,'QVariantMap','QVariantMap')
    def study(self,i,settings,spread):
        if self.busy:return
        self.send('dispersion',index=i,settings=settings,spread=spread,edits=self.edits,source=self.project['source'])
    @Slot(int,'QVariantMap','QVariantMap')
    def optimize(self,i,settings,problem):
        """Searches design values for a goal; every candidate is a real flight (worker/Optimizer.java)."""
        if self.busy:return
        self.send('optimize',index=i,settings=settings,problem=problem,edits=self.edits,source=self.project['source'])
    @Slot('QVariantList',result='QVariantList')
    def fileInfo(self,paths):
        """Name, kind, size and date of each recent file, and whether it is still there (welcome window, Open recent)."""
        out=[]
        for x in paths:
            p=Path(str(x));row=dict(path=str(p),name=p.stem,kind=p.suffix[1:].upper(),size=0,modified=0,exists=False)
            try:
                st=p.stat();row.update(size=st.st_size,modified=st.st_mtime*1000,exists=p.is_file())
            except OSError:pass
            out.append(row)
        return out
    @Slot(QUrl,result='QVariantMap')
    def readFile(self,url):
        """Reads a small user file (a motor curve) so QML can import it and keep a copy."""
        try:
            p=Path(url.toLocalFile())
            if p.stat().st_size>4*MIB:raise ValueError(p.name+' is larger than 4 MiB')
            return dict(name=p.name,source=base64.b64encode(p.read_bytes()).decode())
        except Exception as e:
            self.problem.emit(str(e)[:500]);return {}
    @Slot(int,'QVariantMap')
    def vehicle(self,i,settings):
        if self.busy:return
        self.send('vehicle',index=i,settings=settings,edits=self.edits,source=self.project['source'])
    @Slot('QVariantList')
    def motorFiles(self,files):self.send('motorfile',files=files)
    @Slot(int,'QVariantMap','QVariantList')
    def compare(self,i,settings,motors):
        if self.busy:return
        self.send('sweep',index=i,settings=settings,motors=motors,edits=self.edits,source=self.project['source'])
    @Slot(QUrl,'QVariantMap')
    def telemetry(self,url,options):
        if self.busy:return
        try:
            path=Path(url.toLocalFile())
            if path.stat().st_size>8*MIB:raise ValueError("CSV exceeds 8 MiB")
            self.request=dict(options,name=path.name,source=base64.b64encode(path.read_bytes()).decode(),edits=self.edits)
            self.send('measured',**self.request)
        except Exception as e:self.fail(e)
    @Slot(int,result=bool)
    def matches(self,i):
        runs=self.project.get('runs',[])
        return 0<=i<len(runs) and runs[i].edits==self.edits
    @Slot(QUrl,'QVariantMap')
    def printPdf(self,url,options):
        """Printable design (report, parts, 1:1 templates, marking guide), written by the engine."""
        if self.busy:return
        try:
            p=Path(url.toLocalFile())
            if p.suffix.lower()!='.pdf':raise ValueError('Use a .pdf filename.')
            o=dict(options);o['path']=str(p);o['logo']=str(Path(__file__).resolve().parents[1]/'ui'/'logo.png')
            self.send('print',options=o,edits=self.edits,source=self.project['source'])
        except Exception as e:self.fail(e)
    @Slot(QUrl,int)
    def csv(self,url,index):
        try:
            p=Path(url.toLocalFile())
            if p.suffix.lower()!='.csv':raise ValueError('Choose a .csv file')
            run=self.project['runs'][index].data()
            # The file holds the sustainer; each separated stage of a staged flight goes in its own file beside it.
            files=[(p,run['rows'])]+[(p.with_name('%s-%d-%s.csv'%(p.stem,k+1,re.sub(r'[^A-Za-z0-9_-]+','_',b.get('name') or 'stage'))),b['rows']) for k,b in enumerate(run.get('stages') or []) if k>0]
            for path,rows in files:
                buf=io.StringIO()
                writer=csv.writer(buf)
                writer.writerow('time_s altitude_m speed_m_s acceleration_m_s2 east_m north_m theta_rad phi_rad mach mass_kg cg_m cp_m vertical_speed_m_s aoa_rad stability_cal thrust_n drag_n gimbal_pitch_rad gimbal_yaw_rad tvc_moment_nm attitude_error_rad thrust_dir_e thrust_dir_n thrust_dir_u'.split()[:len(rows[0])])
                writer.writerows(rows)
                atomic(path,buf.getvalue().encode())
        except Exception as e:self.problem.emit(str(e)[:1500])   # not fail(): the engine may be at work, and its answer counts
    @Slot(QUrl,'QVariantList')
    def exportModel(self,url,parts):
        """FBX or OBJ of the parts as drawn (named, coloured), written by the engine (worker/Export.java)."""
        if self.busy:return
        try:
            p=Path(url.toLocalFile());fmt=p.suffix.lower()[1:]
            if fmt not in ('fbx','obj'):raise ValueError('Use an .fbx or .obj filename.')
            out=[]
            for part in parts:
                tris=[r for tri in triangles(part) for v in tri for r in v]
                if tris:out.append(dict(name=part.get('name') or part.get('kind') or 'Part',colour=part.get('colour',[0.85,0.88,0.94]),opacity=part.get('opacity',1),tris=tris))
            self.send('export3d',path=str(p),format=fmt,parts=out)
        except Exception as e:self.fail(e)
    @Slot(QUrl)
    def obj(self,url):
        try:
            p=Path(url.toLocalFile())
            if p.suffix.lower()!='.obj':raise ValueError('Choose an .obj file')
            out=['# APOGEE exterior preview, metres, Y up']
            i=1
            for n,c in enumerate(self.model['components']):
                if c.get('inside') or not c.get('instances'):continue
                out.append(f"o {c['kind']}{n}")
                for tri in triangles(c):
                    out.extend('v '+' '.join(str(r/1000) for r in v) for v in tri)
                    out.append(f'f {i} {i+1} {i+2}')
                    i+=3
            atomic(p,('\n'.join(out)+'\n').encode())
        except Exception as e:self.problem.emit(str(e)[:1500])

def test(window):
    output=WORK/'smoke.apogee'
    steps=iter([lambda:bridge.edit(3,dict(name='Test tube',length=350)),bridge.undo,bridge.redo,
                lambda:bridge.run(0,{}),lambda:bridge.open(QUrl.fromLocalFile(str(output))),lambda:app.exit(0)])
    def advance(*args):
        def check():
            try:
                assert len(bridge.model['components'])==13
                if not bridge.runs:
                    assert window.grabWindow().save(str(WORK/'design.png'))
                elif bridge.modified:
                    assert window.grabWindow().save(str(WORK/'results.png'))
                    assert bridge.save(str(output))
                    for ext in ('csv','obj'):
                        url=QUrl.fromLocalFile(str(output.with_suffix('.'+ext)))
                        if ext=='csv':bridge.csv(url,0)
                        else:bridge.obj(url)
                else:
                    assert bridge.edits['3']['length']==350 and len(bridge.runs)==1
                    print('Round trip passed',len(bridge.runs[0]['rows']),'samples')
                next(steps)()
            except Exception:
                import traceback
                traceback.print_exc()
                app.exit(3)
        QTimer.singleShot(800,check)
    bridge.opened.connect(advance)
    bridge.finished.connect(advance)
    bridge.problem.connect(lambda s:(print(s),app.exit(2)))
    QTimer.singleShot(50000,lambda:app.exit(4))

if __name__=='__main__':
    app=QGuiApplication(sys.argv)
    app.setOrganizationName('Aerion')
    app.setApplicationName('AerionTest' if TEST else 'Aerion')
    app.setApplicationDisplayName('APOGEE')
    app.setWindowIcon(QIcon(str(Path(__file__).resolve().parents[1]/'ui'/'icon.png')))
    QQuickStyle.setStyle('Basic')
    QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Direct3D11)
    qmlRegisterType(PartMesh,'Aerion',1,0,'PartMesh')
    bridge=Bridge()
    engine=QQmlApplicationEngine()
    context=engine.rootContext()
    context.setContextProperty('core',bridge)
    context.setContextProperty('smoke',TEST)
    context.setContextProperty('welcomeOnStart',not TEST)
    context.setContextProperty('initialFile',QUrl.fromLocalFile(str((START_DIR/sys.argv[1]).resolve())) if len(sys.argv)>1 and not TEST else QUrl())
    engine.load(QUrl.fromLocalFile(str(ROOT/'ui/Main.qml')))
    if not engine.rootObjects(): sys.exit(1)
    if TEST:test(engine.rootObjects()[0])
    code=app.exec()
    bridge.cancel()
    bridge.settleWriter()   # a save still running is finished
    del engine
    sys.exit(code)
