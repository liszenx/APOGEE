"""Monte Carlo study validation (engine level).

1. Reproducible: the same seed gives bit-identical samples and statistics with 1 thread and with 4 threads;
   a different seed gives different samples.
2. Zero spread reproduces the deterministic flight exactly (the study only perturbs inputs).
3. Per-stage factors: thrust per motor, ignition delay for upper stages only, separation delay per stage.
4. Interval methods reach their stated coverage on synthetic data with known answers.
5. Progress lines arrive before the reply, and cancel returns the finished samples, marked as cancelled.
Usage: python tests/montecarlo.py [bundle]
"""
import json, subprocess, os, sys, time
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
bundle = Path(sys.argv[1]) if len(sys.argv)>1 else None
cp = str(bundle/'worker'/'*') if bundle else r'build/classes;C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar;.tools\gson.jar'
java = str(bundle/'runtime/bin/java.exe') if bundle else 'java'
proc = subprocess.Popen([java,'-Xmx768m','-Djava.awt.headless=true','-cp',cp,'Engine'],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open('build/montecarlo.log','w'), text=True, encoding='utf-8')
def write(op,**kw):
    proc.stdin.write(json.dumps(dict(v=1,op=op,**kw))+'\n'); proc.stdin.flush()
def reply(progress=None,on_progress=None):
    while True:
        r=json.loads(proc.stdout.readline())
        if 'progress' in r:
            if progress is not None:progress.append(r['progress'])
            if on_progress:on_progress(r['progress'])
            continue
        assert 'data' in r,r.get('error','')[:400]
        return r['data']
def ask(op,**kw):write(op,**kw);return reply()
report=[]
def note(*a):
    s=' '.join(str(x) for x in a); report.append(s); print(s,flush=True)

two=ask('example',file='Two stage high power rocket.ork')
CALM={'wind':2,'deviation':0,'direction':90,'rodAngle':0}
spread={'runs':24,'seed':7,'windSd':1.5,'directionSd':20,'rodSd':1,'thrustSd':4,'massSd':2,'dragSd':5,'ignitionSd':0.3,'separationSd':0.2}
def study(sp,settings=CALM,progress=None):
    write('montecarlo',source=two,edits={},index=0,settings=settings,spread=sp)
    return reply(progress)

# 1. Reproducible for any thread count.
prog=[]
t0=time.time();one=study(dict(spread,threads=1),progress=prog);t1=time.time()
four=study(dict(spread,threads=4));t2=time.time()
assert one['n']==24 and one['threads']==1 and four['threads']==4,(one['n'],one['threads'],four['threads'])
for k in ('runs','metrics','branches','modes'):
    assert json.dumps(one[k],sort_keys=True)==json.dumps(four[k],sort_keys=True),k
again=study(dict(spread,threads=3))
assert json.dumps(again['runs'],sort_keys=True)==json.dumps(one['runs'],sort_keys=True)
other=study(dict(spread,seed=8,threads=4))
assert other['runs'][0]['wind']!=one['runs'][0]['wind']
assert prog and prog[-1]['done']==24 and all(p['op']=='montecarlo' for p in prog),prog[-1:]
note('Reproducible: seed 7 gives identical samples and statistics with 1, 3 and 4 threads (%.1f s vs %.1f s); seed 8 differs'%(t1-t0,t2-t1))

# 2. Zero spread = the deterministic flight (each sample only gets its own flight seed from the study stream).
zero=study({'runs':10,'seed':1})
for r in zero['runs'][:4]:
    det=ask('run',source=two,edits={},index=0,settings=dict(CALM,seed=r['seed']))
    assert r['apogee']==det['apogee'] and r['east']==det['rows'][-1][4],(r['apogee'],det['apogee'])
spreadZero=zero['metrics']['apogee']['sd']
note('Zero spread: samples equal the deterministic flight with the same flight seed exactly; seed-only scatter %.2f m (1 sigma)'%spreadZero)

# 3. Per-stage factors.
r0=one['runs'][0]
motors=r0['motors'];assert len(motors)==2 and motors[0]['thrust']!=motors[1]['thrust'],motors
st=ask('vehicle',source=two,edits={},index=0,settings={})['staging']
base={m['mount']:m['ignition']['delay'] for s in st for m in s['mounts']}
launchMount=[m['mount'] for s in st if s['launch'] for m in s['mounts']]
for r in one['runs']:
    for m in r['motors']:
        if m['mount'] in launchMount:assert m['ignitionDelay']==base[m['mount']],m
    assert len(r['separations'])==1
assert len({r['separations'][0]['delay'] for r in one['runs']})>1
assert len({m['ignitionDelay'] for r in one['runs'] for m in r['motors'] if m['mount'] not in launchMount})>1
assert len(one['branches'])==2 and one['branches'][1]['ellipse'] and one['branches'][0]['ellipse']
note('Per-stage factors: each motor has its own thrust factor; only the upper stage ignition and the separation delays vary; landing ellipse per stage')

# 4. Interval coverage on synthetic data (5000 trials each).
cov=ask('statcheck',seed=11,trials=5000)
assert 0.94<=cov['meanNormal']<=0.96,cov
assert 0.90<=cov['meanSkewed']<=0.96,cov
assert cov['median']>=0.945 and cov['p95']>=0.945 and 0.93<=cov['wilson']<=0.98,cov
m=one['metrics']['apogee']
assert m['meanCi'][0]<=m['mean']<=m['meanCi'][1] and m['p5']<=m['p50']<=m['p95']
for mode in one['modes']:assert 0<=mode['ci'][0]<=mode['rate']<=mode['ci'][1]<=1,mode
note('Coverage, nominal 95 %%: t mean %.3f (normal), %.3f (skewed, n=30); median %.3f; P95 %.3f; Wilson %.3f'%(cov['meanNormal'],cov['meanSkewed'],cov['median'],cov['p95'],cov['wilson']))

# 5. Cancel returns what finished.
def cancel_once(p,sent=[]):
    if not sent and p['done']>=4:
        sent.append(1);write('cancel')
write('montecarlo',source=two,edits={},index=0,settings=CALM,spread=dict(spread,runs=400,threads=2))
c=reply(on_progress=cancel_once)
assert c['cancelled'] and 4<=c['attempted']<400 and c['n']>0,(c['cancelled'],c['attempted'],c['n'])
assert ask('examples')  # the engine keeps working after a cancel
note('Cancel: stopped after %d of 400 flights and returned their statistics'%c['attempted'])
proc.stdin.close()
(root/'build'/'montecarlo-report.txt').write_text('\n'.join(report)+'\n',encoding='utf-8')
print('Monte Carlo checks passed')
