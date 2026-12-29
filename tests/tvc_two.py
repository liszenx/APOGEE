"""A gimbal in each stage (engine level).

1. One gimbal flies as before several were possible. Small rocket: rows, summary and checks equal the saved engine
   bit for bit without fins, and to one part in a million with them.
   Large two-stage rocket: OpenRocket sums drag in an order that changes from run to run, so not even the saved engine repeats
   itself there (about 0.4 m in 6 km); the flights agree within a few times that.
2. Two gimbals: each steers during its own burn only, holds the attitude there, and leaves with its stage; the flight's
   gimbal columns and the per-gimbal directions agree with the summaries. The lower one alone does what it did before.
3. Open loop: a constant angle on the lower gimbal turns the whole stack as its lever, thrust and inertia say (10 %).
4. Two gimbals burning at once share the correction by authority: the attitude is held as well as with the lower one alone.
5. Findings name the stage; Monte Carlo agrees with 1 and 4 threads and counts either gimbal's loss of control.
Usage: python tests/tvc_two.py [bundle]
"""
import json, subprocess, os, sys, math, time
sys.stdout.reconfigure(encoding='utf-8')
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
bundle = Path(sys.argv[1]) if len(sys.argv)>1 else None
OR = r'C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar'
cp = str(bundle/'worker'/'*') if bundle else rf'build/classes;{OR};.tools\gson.jar'
java = str(bundle/'runtime/bin/java.exe') if bundle else 'java'
def engine(classpath,log):
    proc = subprocess.Popen([java,'-Xmx768m','-Djava.awt.headless=true','-cp',classpath,'Engine'],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(log,'w'), text=True, encoding='utf-8')
    def ask(op,**kw):
        proc.stdin.write(json.dumps(dict(v=1,op=op,**kw))+'\n'); proc.stdin.flush()
        while True:
            r = json.loads(proc.stdout.readline())
            if 'progress' in r: continue
            return r
    return ask, proc
ask, proc = engine(cp,'build/tvc_two.log')
def data(r):
    assert 'data' in r, r.get('error','')[:500]
    return r['data']
def note(*a): print(' '.join(str(x) for x in a), flush=True)


D=180/math.pi
blank=data(ask('example',file='__blank'));cat=data(ask('catalog'))
key=lambda c:next(m['key'] for m in cat if m['code']==c)
UP,LOW=key('M1882-LW'),key('M3464LB')
add=lambda k,to:dict(action='add',kind=k,target=to)
FAST=dict(tvcOn=True,tvcTau=9,tvcLatency=4,tvcMaxRate=350,tvcTorque=6,tvcMaxAngle=10,tvcBandwidth=10,tvcDamping=0.8,tvcRate=100)
def design(top=None,low=None,nose=2500):
    e={'_tree':[add('BodyTube','1'),add('NoseCone','1'),add('TrapezoidFinSet','n0.0'),add('TvcMount','n0.0'),add('AxialStage','0'),
        add('BodyTube','n4.0'),add('TrapezoidFinSet','n5.0'),add('TvcMount','n5.0'),add('MassComponent','n0.0')],
        'n0.0':dict(diameter=80,diameterAuto=False,length=1200,mount=True),'n5.0':dict(length=1200,mount=True),
        'n2.0':dict(root=120,height=70),'n6.0':dict(root=250,height=90),'n8.0':dict(itemMass=nose,length=100,diameter=70,diameterAuto=False)}
    e['n3.0']=dict(top) if top else dict(tvcOn=False)
    e['n7.0']=dict(low) if low else dict(tvcOn=False)
    return e
CALM=dict(wind=4,deviation=0,direction=90,rodAngle=0,seed=5,rodLength=3)
def parts(e):return data(ask('inspect',source=blank,edits=e))['components']
P=parts(design(FAST,FAST));mt,ml=[i for i,p in enumerate(P) if p['mount']];gt,gl=[i for i,p in enumerate(P) if p['kind']=='TvcMount'];stage=[i for i,p in enumerate(P) if p['kind']=='AxialStage'][1]
def settings(up='BURNOUT',**kw):
    s=dict(CALM,staging={'motors':[{'mount':mt,'motor':UP,'ejectionDelay':-1,'ignition':{'event':up,'delay':0}},
        {'mount':ml,'motor':LOW,'ejectionDelay':-1,'ignition':{'event':'LAUNCH','delay':0}}],
        'stages':[{'stage':stage,'separation':{'event':'BURNOUT','delay':0.2}}]});s.update(kw);return s
def run(e,who=ask,**kw):return who('run',source=blank,edits=e,index=0,settings=settings(**kw))

# 1. One gimbal: as before ------------------------------------------------------------------------------------------
old,oldproc=engine(str(root/'build/pre-twogimbal/engine.jar')+f';{OR};.tools\\gson.jar','build/tvc_two_old.log')
data(old('example',file='__blank'))
PID=dict(FAST,tvcControl='MANUAL',tvcKp=1.2,tvcKi=0.2,tvcKd=0.3)
simple=data(ask('example',file='A simple model rocket.ork'));assert data(old('example',file='A simple model rocket.ork'))
C6=next(m['key'] for m in cat if m['code']=='C6' and 'Estes' in m['maker'])
FINLESS=[dict(target='8',action='delete'),dict(target='11',action='delete'),dict(target='3',kind='TvcMount',action='add')]
small=dict(wind=2,deviation=0,direction=90,rodAngle=0,seed=5,mount=3,motor=C6,delay=5)
for name,tree,tv in [('finless, automatic',FINLESS,dict(tvcOn=True)),('finless, manual PID',FINLESS,dict(tvcOn=True,tvcControl='MANUAL',tvcKp=1.5,tvcKi=0.3,tvcKd=0.25)),
        ('with fins, tilted 10 degrees',FINLESS[1:],dict(tvcOn=True,tvcTarget='TILT',tvcTilt=10,tvcAzimuth=60))]:
    e={'_tree':tree,'3':{'mount':True},'n%d.0'%(len(tree)-1):tv}
    a,b=[who('run',source=simple,edits=e,index=0,settings=small) for who in (ask,old)];a,b=data(a),data(b)
    if tree is FINLESS:same=lambda x,y:x==y
    else:   # with fins OpenRocket's own last digit depends on a summing order that changes from start to start
        def same(x,y):
            if isinstance(x,float) and isinstance(y,float):return abs(x-y)<=1e-6*max(1,abs(y))
            if isinstance(x,dict):return isinstance(y,dict) and x.keys()==y.keys() and all(same(x[k],y[k]) for k in x)
            if isinstance(x,list):return isinstance(y,list) and len(x)==len(y) and all(map(same,x,y))
            return x==y
    assert same(a['rows'],b['rows']) and same(a['checks'],b['checks']) and [q['name'] for q in a['events']]==[q['name'] for q in b['events']],name
    for k,v in b['tvc'].items():
        if k!='assumptions':assert same(a['tvc'][k],v),(name,k,a['tvc'][k],v)
    assert a['gimbals'] is None and 'gimbals' not in a['tvc']
    note(f"1. small rocket, {name}: {'identical to' if tree is FINLESS else 'the same as'} before ({len(a['rows'])} rows, largest error {a['tvc']['maxError']:.2f} deg)")
only={}
def near(x,y,rel,floor):return abs(x-y)<=max(floor,rel*abs(y))
for name,e in [('upper',design(FAST)),('lower',design(None,FAST)),('lower, manual PID',design(None,PID))]:
    a,b=run(e),run(e,old);assert ('error' in a)==('error' in b),(name,a.get('error'),b.get('error'))
    if 'error' in b:note('1.',name,'refused by both:',b['error'][:120]);continue
    a,b=data(a),data(b);only[name]=a;x,y=a['tvc'],b['tvc'];p,q=a['stages'][1],b['stages'][1]
    assert len(p['rows'])<6000 and near(p['apogee'],q['apogee'],2e-3,0) and near(p['landing']['time'],q['landing']['time'],0.02,0) and near(p['landing']['speed'],q['landing']['speed'],0.03,0),('dropped stage',name,p['landing'],q['landing'],len(p['rows']))
    assert near(a['apogee'],b['apogee'],3e-4,0) and near(a['duration'],b['duration'],2e-3,0),(name,a['apogee'],b['apogee'])
    assert near(x['start'],y['start'],0,2e-3) and near(x['end'],y['end'],0,2e-2),(name,x['end'],y['end'])
    for k in ('maxAngle','maxError','rmsError'):assert near(x[k],y[k],0.05,0.1),(name,k,x[k],y[k])
    assert [c['code'] for c in a['checks']]==[c['code'] for c in b['checks']] and a['gimbals'] is None
    note(f"1. large rocket, {name} gimbal alone: apogee {a['apogee']:.2f} m, before {b['apogee']:.2f}; largest error {x['maxError']:.3f} deg, before {y['maxError']:.3f}; dropped stage {len(b['stages'][1]['rows'])} -> {len(a['stages'][1]['rows'])} rows")
oldproc.kill()

# 2. Two gimbals ----------------------------------------------------------------------------------------------------
t0=time.time();f=data(run(design(FAST,FAST)));took=time.time()-t0
g=f['tvc']['gimbals'];assert [x['part'] for x in g]==[gl,gt] and [x['mount'] for x in g]==[ml,mt] and all(x['active'] for x in g),[(x['stage'],x['active']) for x in g]
low,top=g;burn={m['mount']:[r[0] for r,T in zip(f['rows'],m['thrust']) if T] for m in f['motorThrust']}
assert low['end']<=top['start']+0.3 and abs(low['end']-burn[ml][-1])<0.05 and abs(top['end']-burn[mt][-1])<0.05,(low['start'],low['end'],top['start'],top['end'],burn[ml][-1],burn[mt][-1])
sep=next(e['time'] for e in f['events'] if e['name']=='Stage separation')
G={x['part']:x for x in f['gimbals']};assert set(G)=={gt,gl} and all(len(x['e'])==len(f['rows']) for x in G.values())
angle=lambda r:math.degrees(max(abs(r[17] or 0),abs(r[18] or 0)))   # the limit is per axis
for x in g:
    seen=max(angle(r) for r in f['rows'] if x['start']<=r[0]<=x['end'] and r[17] is not None)
    assert 0.05<seen<=x['limit']+1e-6 and x['lossTime'] is None and x['maxError']<10,(x['stage'],seen,x['maxError'],x['lossTime'])
for i,r in enumerate(f['rows']):
    if r[21] is None:continue
    if r[0]<low['end']-0.01:assert [G[gl][k][i] for k in 'enu']==r[21:24]
    if r[0]>sep+0.05:assert G[gl]['e'][i] is None and [G[gt][k][i] for k in 'enu']==r[21:24]
# While the lower one steers, the upper nozzle stays on the rocket's axis.
i=next(i for i,r in enumerate(f['rows']) if r[0]>1);th,ph=f['rows'][i][6],f['rows'][i][7]
axis=[math.cos(th)*math.sin(ph),math.cos(th)*math.cos(ph),math.sin(th)]
assert math.dist(axis,[G[gt][k][i] for k in 'enu'])<1e-3,(axis,[G[gt][k][i] for k in 'enu'])
alone=only['lower'];n=next(i for i,r in enumerate(alone['rows']) if r[0]>=low['end']-0.05)
for c,tol in ((1,0.5),(6,0.002),(17,0.005),(18,0.005)):assert near(f['rows'][n-1][c],alone['rows'][n-1][c],0.001,tol),('the lower gimbal flies the first burn as it does alone',c,f['rows'][n-1][c],alone['rows'][n-1][c])
tilt=lambda d,t:next(90-r[6]*D for r in d['rows'] if r[0]>=t)
free=only['upper'];note(f"2. lower {low['start']:.2f}-{low['end']:.2f} s (max {low['maxAngle']:.2f} deg, error {low['maxError']:.2f}), upper {top['start']:.2f}-{top['end']:.2f} s (max {top['maxAngle']:.2f}, error {top['maxError']:.2f}); "
  f"tilt when the first burn ends {tilt(f,low['end']):.2f} deg, without the lower gimbal {tilt(free,low['end']):.2f}; {len(f['rows'])} rows in {took:.1f} s")
assert tilt(f,low['end'])<tilt(free,low['end'])

# 3. Open loop on the stack -----------------------------------------------------------------------------------------
IDEAL=dict(tvcOn=True,tvcTau=0,tvcLatency=0,tvcMaxRate=1000,tvcTorque=100,tvcDeadband=0,tvcBacklash=0,tvcResolution=0,tvcRate=250)
two=data(run(design(IDEAL,IDEAL),wind=0,_tvcFixed=[1,0]));zero=data(run(design(IDEAL,IDEAL),wind=0,_tvcFixed=[0,0]))
q=next(x for x in two['tvc']['gimbals'] if x['part']==gl);ini=q['initial'];R=two['rows'];k0=next(i for i,r in enumerate(R) if (r[17] or 0)>1e-9)
w=th=0;j=k0
while R[j+1][0]-R[k0][0]<0.1:
    dt=R[j+1][0]-R[j][0];w+=R[j][15]*math.sin(R[j][17])*ini['lever']/ini['inertia']*dt;th+=w*dt;j+=1
got=(90-R[j][6]*D)-tilt(zero,R[j][0]);want=th*D+ini['moving']/ini['inertia']
assert abs(got/want-1)<0.1,(got,want);note(f'3. 1 deg on the lower gimbal for 0.1 s tilts the stack {got:.4f} deg, {want:.4f} expected')

# 4. Both at once ---------------------------------------------------------------------------------------------------
HEAVY=9000   # forward enough that both pivots are behind the centre of gravity with everything loaded
both=data(run(design(FAST,FAST,HEAVY),up='LAUNCH',wind=8));bg={x['part']:x for x in both['tvc']['gimbals']}
solo=data(run(design(None,FAST,HEAVY),up='LAUNCH',wind=8))['tvc'];x,y=bg[gl],bg[gt]
assert x['active'] and y['active'] and y['start']<x['end'] and x['lossTime'] is None and x['maxError']<=solo['maxError']*1.2+0.2,(x['maxError'],solo['maxError'])
# Each nozzle's angle to the rocket's axis against its authority, thrust x lever, from the recorded thrust and centre of gravity.
B={q['part']:q for q in both['gimbals']};T={m['mount']:m['thrust'] for m in both['motorThrust']}
def swing(part,i):
    r=both['rows'][i];ax=[math.cos(r[6])*math.sin(r[7]),math.cos(r[6])*math.cos(r[7]),math.sin(r[6])]
    return math.degrees(math.dist(ax,[B[part][c][i] for c in 'enu']))
idx=[i for i,r in enumerate(both['rows']) if x['start']+0.05<r[0]<x['end']-0.2]
power=lambda g,m,i:T[m][i]*(g['initial']['pivot']-both['rows'][i][10])
lowSwing=sum(swing(gl,i) for i in idx)/len(idx);topSwing=sum(swing(gt,i) for i in idx)/len(idx)
due=sum(swing(gl,i)*power(y,mt,i)/power(x,ml,i) for i in idx)/len(idx)
print('   share: upper swings %.3f deg, %.3f due for its authority (%.2f to %.2f of the lower one)'%(topSwing,due,power(y,mt,idx[0])/power(x,ml,idx[0]),power(y,mt,idx[-1])/power(x,ml,idx[-1])))
assert abs(topSwing/due-1)<0.3,(topSwing,due)
note(f"4. both lit at launch: largest error {x['maxError']:.2f} deg with both, {solo['maxError']:.2f} with the lower alone; mean angle lower {lowSwing:.2f}, upper {topSwing:.2f} deg")

# 5. Findings and Monte Carlo ---------------------------------------------------------------------------------------
weak=data(run(design(FAST,dict(FAST,tvcMaxAngle=0.5)),wind=14))
c=[(x['code'],x['stage']) for x in weak['checks'] if x['code'] in ('tvcSaturated','tvcAuthority','tvcLoss')]
assert c and all(s for _,s in c) and c[0][1]==next(y['stage'] for y in weak['tvc']['gimbals'] if y['part']==gl),c
assert not any(x['code']=='tvcOne' for x in f['checks'])
spread=dict(runs=10,seed=7,windSd=1,directionSd=20,rodSd=0.5,thrustSd=3,massSd=2,dragSd=5)
one,four=[data(ask('dispersion',source=blank,edits=design(FAST,FAST),index=0,settings=settings(),spread=dict(spread,threads=k))) for k in (1,4)]
for x,y in zip(one['runs'],four['runs']):assert near(x['apogee'],y['apogee'],3e-3,0) and x['tvcLoss']==y['tvcLoss'] and near(x['tvcMaxError'],y['tvcMaxError'],0.05,0.1),(x,y)
assert all(r.get('tvc') for r in one['runs'])
note('5. findings name the stage',c,'; Monte Carlo agrees with 1 and 4 threads, largest errors',[round(r['tvcMaxError'],1) for r in one['runs']][:4])
proc.kill();print('Two gimbal checks passed')
