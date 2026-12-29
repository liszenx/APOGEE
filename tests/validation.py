"""Validation of the deterministic solver and the vehicle physics.

1. Analytical: tube mass/CG/inertia closed forms, classic Barrowman CP, stage mass bookkeeping,
   and a drag-free constant-thrust flight against the rocket equation with gravity.
2. OpenRocket reference cases: the bundled multi-stage examples against the results stored in the files,
   and a staging spec that restates the file must reproduce the file's own flight exactly.
3. Rules: impossible configurations are refused, risky ones warned, tilt lockout really inhibits ignition.
4. Measured flights: compared when real logs are supplied in tests/flightlogs (none are invented).
Usage: python tests/validation.py [bundle]
"""
import json, subprocess, os, sys, math, base64, zipfile, io, re
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
bundle = Path(sys.argv[1]) if len(sys.argv)>1 else None
cp = str(bundle/'worker'/'*') if bundle else r'build/classes;C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar;.tools\gson.jar'
java = str(bundle/'runtime/bin/java.exe') if bundle else 'java'
proc = subprocess.Popen([java,'-Xmx1g','-Djava.awt.headless=true','-cp',cp,'Engine'],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open('build/validation.log','w'), text=True, encoding='utf-8')
def call(op, **kw):
    proc.stdin.write(json.dumps(dict(v=1,op=op,**kw))+'\n'); proc.stdin.flush()
    return json.loads(proc.stdout.readline())
def ask(op, **kw):
    r=call(op,**kw); assert 'data' in r,(op,r.get('error','')[:400]); return r['data']
CALM={'wind':0,'deviation':0}
JAR=r'C:/Program Files/OpenRocket/jar/OpenRocket-24.12.jar'
report=[]
def note(*a):
    s=' '.join(str(x) for x in a); report.append(s); print(s,flush=True)

def stored_apogees(name):
    """Max altitudes OpenRocket saved in the example file, in simulation order."""
    b=zipfile.ZipFile(JAR).read('datafiles/examples/'+name)
    try: x=zipfile.ZipFile(io.BytesIO(b)).read('rocket.ork').decode('utf-8','replace')
    except zipfile.BadZipFile: x=b.decode('utf-8','replace')
    out=[]
    for sim in re.findall(r'<simulation\b.*?</simulation>',x,re.S):
        m=re.search(r'maxaltitude="([0-9.eE+-]+)"',sim); out.append(float(m.group(1)) if m else None)
    return out

# ---------- 1a. Stage bookkeeping on every example and configuration ----------
names=ask('examples'); sources={n:ask('example',file=n) for n in names}
worst=0
for n in names:
    cfgs=ask('inspect',source=sources[n],edits={})['configs']
    for i in range(len(cfgs)):
        v=call('vehicle',source=sources[n],edits={},index=i,settings={})
        if 'error' in v: continue
        worst=max(worst,v['data']['vehicle']['consistency'])
assert worst<1e-9,worst
note('Stage masses add up to the stack on all examples: max relative error %.1e'%worst)

# ---------- 1b. Tubes against closed forms ----------
tubes=0
for n in names:
    for p in ask('parts',source=sources[n],edits={}):
        if p['kind']!='BodyTube' or p.get('filled') or not p.get('density'): continue
        R=p['foreRadius'];t=p['thickness'];L=p['length'];r=R-t
        mass=p['density']*math.pi*(R*R-r*r)*L
        assert abs(p['mass']-mass)<=1e-9+1e-6*mass,(n,p['name'],p['mass'],mass)
        assert abs(p['cg']-L/2)<1e-9,(n,p['name'],p['cg'])
        assert abs(p['unitRoll']-(R*R+r*r)/2)<=1e-6*(R*R),(n,p['name'],'roll')
        assert abs(p['unitPitch']-(3*(R*R+r*r)+L*L)/12)<=1e-6*(L*L),(n,p['name'],'pitch')
        tubes+=1
note('Body tubes match the closed-form mass, CG and inertia:',tubes,'tubes')

# ---------- 1c. Classic Barrowman (nose + trapezoidal fins) ----------
def barrowman(parts):
    nose=[p for p in parts if p['kind']=='NoseCone'];fins=[p for p in parts if p['kind']=='TrapezoidFinSet']
    other=[p for p in parts if p['kind'] in('Transition','EllipticalFinSet','FreeformFinSet','TubeFinSet','PodSet','ParallelStage')]
    if len(nose)!=1 or not fins or other or any(f['count'] not in(3,4) for f in fins): return None
    n=nose[0];rref=max(p.get('aftRadius',0) or 0 for p in parts if p['kind'] in('NoseCone','BodyTube'))
    aref=math.pi*rref*rref;d=2*rref
    prof=n['profile'];vol=sum(math.pi*(prof[i][1]**2+prof[i+1][1]**2)/2*(prof[i+1][0]-prof[i][0]) for i in range(len(prof)-1))
    abase=math.pi*n['aftRadius']**2
    cn=2*abase/aref;moment=cn*(n['x']+n['length']-vol/abase)
    for f in fins:
        s,cr,ct,xt,N,R=f['span'],f['root'],f['tip'],f['sweep'],f['count'],f['bodyRadius']
        lf=math.sqrt(s*s+(xt+ct/2-cr/2)**2)
        c=(1+R/(s+R))*4*N*(s/d)**2/(1+math.sqrt(1+(2*lf/(cr+ct))**2))
        xf=f['x']+xt*(cr+2*ct)/(3*(cr+ct))+((cr+ct)-cr*ct/(cr+ct))/6
        cn+=c;moment+=c*xf
    return moment/cn,cn
compared=0
for n in names:
    parts=ask('parts',source=sources[n],edits={})
    stages=[p for p in parts if p['kind'] in('AxialStage','ParallelStage')]
    if len(stages)!=1: continue
    hand=barrowman(parts)
    if not hand: continue
    v=call('vehicle',source=sources[n],edits={},index=0,settings={})
    if 'error' in v: continue
    ph=v['data']['vehicle']['phases'][0];L=ph['length']/1000
    dx=abs(ph['cp']/1000-hand[0])/L;dc=abs(ph['cna']-hand[1])/hand[1]
    note('  Barrowman %-36s CP engine %.1f mm hand %.1f mm (%.1f%% of length)  CNa %.2f vs %.2f (%.1f%%)'%(n,ph['cp'],hand[0]*1000,dx*100,ph['cna'],hand[1],dc*100))
    assert dx<0.02 and dc<0.10,(n,dx,dc)
    compared+=1
assert compared>=3,compared
note('CP within 2% of length and CNa within 10% of hand Barrowman on',compared,'rockets (OpenRocket adds Mach 0.3 compressibility)')

# ---------- 1d. Drag-free constant thrust against the rocket equation ----------
F,tb,prop,total=10.0,1.5,0.010,0.030
eng=';constant\nV10 18 70 0 %.3f %.3f VALIDATION\n   0.001 %.1f\n   %.3f %.1f\n   %.3f 0\n;\n'%(prop,total,F,tb,F,tb+0.001)
key=ask('motorfile',files=[{'name':'validation.eng','source':base64.b64encode(eng.encode()).decode()}])['motors'][0]['key']
src=sources['A simple model rocket.ork']
mount=next(i for i,c in enumerate(ask('inspect',source=src,edits={})['components']) if c.get('mount'))
spec={'staging':{'motors':[{'mount':mount,'motor':key,'ejectionDelay':-1,'ignition':{'event':'LAUNCH','delay':0}}]}}
settings=dict(CALM,rodAngle=0,latitude=0,_dragScale=0,**spec)
v=ask('vehicle',source=src,edits={},index=0,settings=settings)['vehicle']['phases'][0]
m0,m1=v['start']['mass']/1000,v['burnout']['mass']/1000
assert abs((m0-m1)-prop)<1e-6,(m0,m1)
g=9.7803253359;mdot=prop/tb;ve=F/mdot
vb=ve*math.log(m0/m1)-g*tb
hb=ve*(tb-(m1/mdot)*math.log(m0/m1))-g*tb*tb/2
apogee=hb+vb*vb/(2*g)
f=ask('run',source=src,edits={},index=0,settings=settings)
rows=f['rows'];vmax=max(r[2] for r in rows)
note('Rocket equation: burnout speed engine %.2f m/s, analytic %.2f m/s; apogee engine %.1f m, analytic %.1f m'%(vmax,vb,f['apogee'],apogee))
assert abs(vmax-vb)/vb<0.01 and abs(f['apogee']-apogee)/apogee<0.01

# ---------- 1e/2. Multi-stage reference cases ----------
for n in ['Three stage low power rocket.ork','Two stage high power rocket.ork','Parallel booster staging.ork','Airstart timing.ork']:
    stored=stored_apogees(n)
    for i,ref in enumerate(stored):
        plain=ask('run',source=sources[n],edits={},index=i,settings={})
        if ref: note('  %-34s sim %d apogee %.1f m, stored by OpenRocket %.1f m (%+.1f%%)'%(n,i+1,plain['apogee'],ref,(plain['apogee']-ref)/ref*100))
        assert not ref or abs(plain['apogee']-ref)/ref<0.05,(n,i,plain['apogee'],ref)
        # Restating the file's own staging must change nothing.
        calm=ask('run',source=sources[n],edits={},index=i,settings=CALM)
        staging=ask('vehicle',source=sources[n],edits={},index=i,settings={})['staging']
        restated={'motors':[{'mount':m['mount'],'motor':m['motor']['key'] if m['motor'] else '','ejectionDelay':m['ejectionDelay'],'ignition':m['ignition']} for s in staging for m in s['mounts']],
                  'stages':[{'stage':s['stage'],'separation':s['separation']} for s in staging if s['separation']]}
        again=ask('run',source=sources[n],edits={},index=i,settings=dict(CALM,staging=restated))
        assert again['apogee']==calm['apogee'] and again['branches']==calm['branches'],(n,i,again['apogee'],calm['apogee'])
        # Mass is conserved at each separation: the stack before equals the stack after plus the dropped stage.
        for b in calm['stages'][1:]:
            ts=b['separation']['time'];main=calm['rows']
            # OpenRocket records the sample at the separation instant after the stage has gone.
            before=[r for r in main if r[0]<ts-1e-6][-1];after=next(r for r in main if r[0]>=ts-1e-6)
            dropped=next(r for r in b['rows'] if r[0]>=ts-1e-6)
            assert abs(before[9]-(after[9]+dropped[9]))<0.01*before[9],(n,i,b['name'],before[9],after[9],dropped[9])
note('Multi-stage examples: stored results within 5%, restated staging identical, mass conserved at every separation')

# ---------- 3. Rules and tilt lockout ----------
two=sources['Two stage high power rocket.ork']
st=ask('vehicle',source=two,edits={},index=0,settings={})['staging']
sus,boo=st[0],st[1]
def refused(spec,text):
    r=call('run',source=two,edits={},index=0,settings=dict(CALM,staging=spec))
    assert 'error' in r and text in r['error'],r.get('error','flew')[:300]
refused({'motors':[{'mount':boo['mounts'][0]['mount'],'ignition':{'event':'NEVER'}}]},'No motor ignites at launch')
stuck=ask('run',source=two,edits={},index=0,settings=dict(CALM,staging={'motors':[{'mount':boo['mounts'][0]['mount'],'ejectionDelay':-1}],'stages':[{'stage':boo['stage'],'separation':{'event':'EJECTION'}}]}))
assert stuck['branches']==1 and any(c['code']=='separationImpossible' for c in stuck['checks']),(stuck['branches'],[c['code'] for c in stuck['checks']])
wide=next(m for m in ask('catalog') if m['diameter']>=75 and m['impulse'] and m['impulse']<3000)
refused({'motors':[{'mount':sus['mounts'][0]['mount'],'motor':wide['key']}]},'does not fit')
r=ask('run',source=two,edits={},index=0,settings=dict(CALM,staging={'stages':[{'stage':boo['stage'],'separation':{'event':'NEVER'}}]}))
assert any(c['code']=='noSeparation' for c in r['checks'])
air=sources['Airstart timing.ork']
tilted=dict(wind=6,deviation=0,rodAngle=12)
free=ask('run',source=air,edits={},index=4,settings=tilted)
ign=[i for i in free['stages'][0]['ignitions']] if free['stages'] else None
locked=ask('run',source=air,edits={},index=4,settings=dict(tilted,staging={'tiltLimit':1}))
assert any(e['name']=='Ignition inhibited' for e in locked['events']),[e['name'] for e in locked['events']]
assert locked['apogee']<free['apogee'],(locked['apogee'],free['apogee'])
assert any(c['code']=='ignitionInhibited' for c in locked['checks'])
note('Rules: impossible staging refused, separation warning given, tilt lockout inhibits the airstart (apogee %.0f m -> %.0f m)'%(free['apogee'],locked['apogee']))

# ---------- 3b. Stage builder ----------
# It only inserts: every existing part keeps every setting. Its mass bookkeeping matches the built parts, and the
# parachute it sizes analytically gives the same descent rate in the solver.
three=sources['Three stage low power rocket.ork']
c6=next(m for m in ask('catalog') if m['code']=='C6' and m['maker']=='Estes')
old=ask('inspect',source=three,edits={})['components']
def built(spec):
    edits={'_tree':[{'action':'stage','target':'0','spec':spec}]}
    return edits,ask('inspect',source=three,edits=edits)['components']
spec={'index':3,'motor':c6['key'],'fins':'copy','recovery':'chute','descent':5}
plan=ask('vehicle',source=three,edits={},index=0,settings={'stagePlan':spec})['plan']
assert not plan['errors'],plan['errors']
edits,new=built(spec)
byKey={c['key']:c for c in new}
def settings(c):
    """The user's settings of a part; a drag coefficient shown while its override is off is computed, not set."""
    s={e['key']:e['value'] for e in c.get('spec',[])}
    if not s.get('cdOn'):s.pop('cdOverride',None)
    return s,c['name'],c.get('material'),c.get('comment')
for c in old:
    assert c['key'] in byKey and settings(byKey[c['key']])==settings(c),c['name']
added=[c for c in new if c['key'].startswith('n0.')]
assert len(added)==plan['parts'],(len(added),plan['parts'])
rows=ask('parts',source=three,edits=edits)
keys=[c['key'] for c in new]
dry=sum(rows[keys.index(c['key'])]['mass'] for c in added)*1000
assert abs(dry-plan['dryMass'])<1e-6*plan['dryMass'],(dry,plan['dryMass'])
mount=keys.index('n0.%d'%plan['mountIndex'])
v=ask('vehicle',source=three,edits=edits,index=0,settings={'staging':{'motors':[{'mount':mount,'motor':c6['key'],'ejectionDelay':0}]}})
assert len(v['vehicle']['phases'])==4 and v['vehicle']['consistency']<1e-9,(len(v['vehicle']['phases']),v['vehicle']['consistency'])
assert not [c for c in v['checks'] if c['severity']=='error'],v['checks']
base=ask('run',source=three,edits={},index=0,settings=CALM)
four=ask('run',source=three,edits=edits,index=0,settings=dict(CALM,staging={'motors':[{'mount':mount,'motor':c6['key'],'ejectionDelay':0}]}))
assert four['branches']==4,four['branches']
booster=four['stages'][-1]
assert booster['recovered'] and booster['landing']['landed'],booster['landing']
vland=booster['landing']['speed'];vplan=plan['recovery']['chute']['descent']
assert abs(vland-vplan)<0.05*vplan,(vland,vplan)
assert four['apogee']>base['apogee'],(four['apogee'],base['apogee'])
# A different diameter between two stages brings a transition; refusals for a motor wider than the body and a stage above the sustainer.
mid=ask('vehicle',source=three,edits={},index=0,settings={'stagePlan':{'index':1,'diameter':30,'fins':'none'}})['plan']
assert mid['transition'] and mid['transition']['fore']==25 and mid['transition']['aft']==30 and any('left as it is' in n for n in mid['notes']),mid
fat=next(m for m in ask('catalog') if 28<m['diameter']<=30)
assert any('wider' in e or 'inside' in e for e in ask('vehicle',source=three,edits={},index=0,settings={'stagePlan':{'index':3,'motor':fat['key']}})['plan']['errors'])
assert ask('vehicle',source=three,edits={},index=0,settings={'stagePlan':{'index':0}})['plan']['errors']
r=call('inspect',source=three,edits={'_tree':[{'action':'stage','target':'0','spec':{'index':3,'motor':fat['key']}}]})
assert 'error' in r,r.keys()
note('Stage builder: inserts only (%d parts kept), plan mass = built mass, 4-stage flight with 4 branches, chute descent %.2f m/s vs %.2f m/s sized, refusals checked'%(len(old),vland,vplan))

# ---------- 4. Measured flights ----------
logs=sorted((root/'tests'/'flightlogs').glob('*.json')) if (root/'tests'/'flightlogs').exists() else []
if not logs: note('Measured flight data: pending. Put real logs in tests/flightlogs (none are invented).')
for path in logs:
    case=json.loads(path.read_text(encoding='utf-8'))
    design=base64.b64encode((path.parent/case['design']).read_bytes()).decode()
    sim=ask('run',source=design,edits=case.get('edits',{}),index=case.get('index',0),settings=case.get('settings',{}))
    csv=base64.b64encode((path.parent/case['csv']).read_bytes()).decode()
    real=ask('measured',source=csv,name=path.stem,**case['columns'])
    err=(sim['apogee']-real['apogee'])/real['apogee']
    note('  %s apogee simulated %.1f m, measured %.1f m (%+.1f%%)'%(path.stem,sim['apogee'],real['apogee'],err*100))

proc.stdin.close()
(root/'build'/'validation-report.txt').write_text('\n'.join(report)+'\n',encoding='utf-8')
print('Validation checks passed')
