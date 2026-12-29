"""Design optimizer validation (engine level).

1. Target apogee: from a reference design the optimizer, started elsewhere, reaches that apogee within 1 %;
   identical results (best, history, every candidate) with 1 and 4 threads.
2. A stability limit binds: maximising apogee with smaller fins is held at the limit, and the result honours it.
3. Every candidate lies inside the variable ranges; an impossible limit is reported as infeasible, not hidden.
4. Motor shortlist: one search per motor, ranked, and each motor's best agrees with its own plain flight.
5. Honesty: re-flying the reported best design with the ordinary run operation reproduces its numbers exactly.
6. Progress arrives before the reply; cancel returns the best design so far, marked as cancelled.
Usage: python tests/optimizer.py [bundle]
"""
import json, subprocess, os, sys, time
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
bundle = Path(sys.argv[1]) if len(sys.argv)>1 else None
cp = str(bundle/'worker'/'*') if bundle else r'build/classes;C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar;.tools\gson.jar'
java = str(bundle/'runtime/bin/java.exe') if bundle else 'java'
proc = subprocess.Popen([java,'-Xmx768m','-Djava.awt.headless=true','-cp',cp,'Engine'],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open('build/optimizer.log','w'), text=True, encoding='utf-8')
def write(op,**kw):
    proc.stdin.write(json.dumps(dict(v=1,op=op,**kw))+'\n'); proc.stdin.flush()
def reply(progress=None,on_progress=None,error=False):
    while True:
        r=json.loads(proc.stdout.readline())
        if 'progress' in r:
            if progress is not None:progress.append(r['progress'])
            if on_progress:on_progress(r['progress'])
            continue
        if error:return r.get('error')
        assert 'data' in r,r.get('error','')[:400]
        return r['data']
def ask(op,**kw):write(op,**kw);return reply()
def note(*a):print(' '.join(str(x) for x in a),flush=True)

src=ask('example',file='A simple model rocket.ork')
CALM={'wind':2,'deviation':0,'direction':90,'rodAngle':0}
WAD,FINS,MOUNT='6','8',11          # wadding (mass component), fin set, inner tube motor mount
def fly(edits,seed=None):return ask('run',source=src,edits=edits,index=0,settings=dict(CALM,**({'seed':seed} if seed is not None else {})))
def optimize(problem,progress=None,edits=None):
    write('optimize',source=src,edits=edits or {},index=0,settings=CALM,problem=problem)
    return reply(progress)
def same(a,b,keys=('apogee','minStability','rodSpeed','groundSpeed','drift')):
    return all(a.get(k)==b.get(k) for k in keys)

# 1. Target apogee from a known reference design, both thread counts identical.
ref=fly({WAD:{'itemMass':12}})
target=ref['apogee']
problem={'variables':[{'part':WAD,'prop':'itemMass','min':0,'max':30,'value':2,'label':'Wadding mass','unit':'g'}],
    'goal':{'kind':'targetApogee','target':target},'constraints':{},'budget':40,'seed':3}
prog=[]
t0=time.time();one=optimize(dict(problem,threads=1),progress=prog);t1=time.time()
four=optimize(dict(problem,threads=4));t2=time.time()
best=one['best']
assert one['feasible'] and abs(best['metrics']['apogee']-target)/target<0.01,(best['metrics']['apogee'],target)
for k in ('best','history','top','edits'):
    assert json.dumps(one[k],sort_keys=True)==json.dumps(four[k],sort_keys=True),k
assert prog and all(p['op']=='optimize' for p in prog) and prog[-1]['done']==one['evaluations']<=40
assert one['baseline']['values']==[2.0]
note('Target apogee %.2f m: reached %.2f m (wadding %.2f g, reference 12 g) in %d flights; identical with 1 and 4 threads (%.1f s vs %.1f s)'
    %(target,best['metrics']['apogee'],best['values'][0],one['evaluations'],t1-t0,t2-t1))

# 5. Honesty: the reported best, flown again as an ordinary run, gives the same numbers.
again=fly(one['edits'],one['flightSeed'])
assert one['edits']=={WAD:{'itemMass':best['values'][0]}},one['edits']
assert again['apogee']==best['metrics']['apogee'] and again['analysis']['minStability']==best['metrics']['minStability']
note('Honesty: re-flying the best design reproduces apogee %.4f m and stability %.4f cal exactly'%(again['apogee'],again['analysis']['minStability']))

# 5b. With gusts in the setup the search flies the steady average wind (OpenRocket turbulence does not repeat from its
#     seed), so results still repeat exactly and an ordinary steady run with the reported flight seed matches.
GUSTY={'wind':4,'deviation':2,'direction':90,'rodAngle':0}
gp=dict(problem,budget=30,threads=4)
write('optimize',source=src,edits={},index=0,settings=GUSTY,problem=gp);g1=reply()
write('optimize',source=src,edits={},index=0,settings=GUSTY,problem=dict(gp,threads=1));g2=reply()
assert json.dumps(g1['best'],sort_keys=True)==json.dumps(g2['best'],sort_keys=True)
steady=ask('run',source=src,edits=g1['edits'],index=0,settings=dict(GUSTY,deviation=0,seed=g1['flightSeed']))
assert steady['apogee']==g1['best']['metrics']['apogee']
note('Gusty setup: searched with steady wind; repeats exactly and matches an ordinary steady run (%.3f m)'%steady['apogee'])

# 2. A binding stability limit: highest apogee from fin height, at least 3 cal.
base=fly({})
stab={'variables':[{'part':FINS,'prop':'height','min':10,'max':80,'value':30,'label':'Fin height','unit':'mm'}],
    'goal':{'kind':'maxApogee'},'constraints':{'minStability':3.0},'budget':40,'seed':5,'threads':4}
s=optimize(stab)
m=s['best']['metrics']
assert s['feasible'] and m['minStability']>=3.0 and s['constraints'][0]['ok'],m
assert s['constraints'][0]['active'] and m['minStability']<3.1,(m['minStability'],s['constraints'])
free=optimize(dict(stab,constraints={}))
assert free['best']['metrics']['apogee']>=m['apogee'] and free['best']['metrics']['minStability']<3.0
note('Stability limit 3 cal binds: fins %.2f mm, stability %.3f cal, apogee %.2f m (without the limit %.2f m at %.2f mm, %.2f cal; current design %.2f cal)'
    %(s['best']['values'][0],m['minStability'],m['apogee'],free['best']['metrics']['apogee'],free['best']['values'][0],free['best']['metrics']['minStability'],base['analysis']['minStability']))

# 3. Ranges respected; an impossible limit is reported, not hidden.
for r in (one,s,free):
    for d in r['top']:
        for v,var in zip(d['values'],r['variables']):assert var['min']<=v<=var['max'],(v,var)
bad=optimize(dict(stab,variables=[dict(stab['variables'][0],max=40)],constraints={'minStability':20},budget=20))
assert not bad['feasible'] and bad['message'] and 'minStability' in bad['best']['violations']
note('Ranges respected by every candidate; an impossible 20 cal limit is reported as infeasible:',bad['message'][:60])

# 4. Motor shortlist, ranked; each motor's best equals its own flight.
cat=ask('catalog')
pick=[]
for code in ('A8','B6','C6'):
    m=next(x for x in cat if x['code'].startswith(code) and x['maker'].startswith('Estes') and abs(x['diameter']-18)<0.5)
    pick.append(m['key'])
mot={'variables':[{'part':WAD,'prop':'itemMass','min':0,'max':10,'value':2}],'motors':pick,'mount':MOUNT,
    'goal':{'kind':'maxApogee'},'constraints':{},'budget':60,'seed':2,'threads':4}
mr=optimize(mot)
assert len(mr['motors'])==3 and mr['evaluations']<=60
for row in mr['motors']:
    b=row['best'];assert b['values']==[0.0],b['values']
    own=ask('run',source=src,edits={WAD:{'itemMass':0.0}},index=0,settings=dict(CALM,motor=row['motor'],mount=MOUNT,seed=mr['flightSeed']))
    assert own['apogee']==b['metrics']['apogee'],(row['code'],own['apogee'],b['metrics']['apogee'])
aps=[r['best']['metrics']['apogee'] for r in mr['motors']]
assert aps==sorted(aps) and mr['best']['motor']==pick[-1]
note('Motor shortlist:',', '.join('%s %.1f m'%(r['code'],r['best']['metrics']['apogee']) for r in mr['motors']),'- best',mr['best']['code'])

# 6. Cancel returns the best so far.
prog=[]
def stop(p):
    if p['done']>=4 and not prog:
        prog.append(1);proc.stdin.write('{"v":1,"op":"cancel"}\n');proc.stdin.flush()
write('optimize',source=src,edits={},index=0,settings=CALM,problem=dict(stab,budget=600,threads=2))
c=reply(on_progress=stop)
assert c['cancelled'] and c['evaluations']<600 and c['best'],c['evaluations']
assert ask('run',source=src,edits={},index=0,settings=CALM)['apogee']==base['apogee']
note('Cancel: stopped after %d of 600 flights with the best so far; the engine continues'%c['evaluations'])

# Bad requests are refused plainly.
write('optimize',source=src,edits={},index=0,settings=CALM,problem={'variables':[],'goal':{'kind':'maxApogee'},'budget':30})
assert 'variables' in reply(error=True)
write('optimize',source=src,edits={},index=0,settings=CALM,problem=dict(problem,goal={'kind':'targetApogee'}))
assert 'target' in reply(error=True)
proc.stdin.close();proc.wait(timeout=30)
print('Optimizer checks passed')
