"""TVC presets (ui/Main.qml tvcPresets) fly as described, and the loss-of-control message names the right cause.

Usage: python tests/tvc_presets.py <bundle>
The presets are read from Main.qml itself, so the test always checks what the app offers.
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
ask, proc = engine(cp,'build/tvc.log')
def data(r):
    assert 'data' in r, r.get('error','')[:500]
    return r['data']
def note(*a): print(' '.join(str(x) for x in a), flush=True)
D = 180/math.pi

src = data(ask('example',file='A simple model rocket.ork'))
two = data(ask('example',file='Two stage high power rocket.ork'))
cat = data(ask('catalog'))
C6 = next(m['key'] for m in cat if m['code']=='C6' and 'Estes' in m['maker'])
FINS, MOUNT, BODY = '8', '11', '3'
import re
CALM = dict(wind=0, deviation=0, direction=90, rodAngle=0, seed=5)
D = 180/math.pi
qml = (root/'ui'/'Main.qml').read_text(encoding='utf-8')
block = qml[qml.index('readonly property var tvcPresets:['):]
block = block[block.index('['):block.index(']\n')+1] if ']\n' in block else block
names = re.findall(r'\{name:"([^"]+)"', block)
values = [dict((k, float(v) if re.match(r'^-?[\d.]+$', v) else v.strip('"')) for k, v in re.findall(r'(tvc\w+):("[^"]*"|-?[\d.]+)', m))
          for m in re.findall(r'v:\{([^}]*)\}', block)]
P = dict(zip(names, values))
assert list(P) == ['Hobby servo', 'Fast response', 'High torque', 'Fine precision', 'Ideal actuator'], list(P)
# The first preset is the engine default: choosing it changes nothing for an untouched TVC.
spec = {s['key']: s['value'] for s in next(p for p in data(ask('inspect', source=src, edits={'_tree': [dict(target='3', kind='TvcMount', action='add')]}))['components'] if p['kind']=='TvcMount')['spec']}
for k, v in P['Hobby servo'].items():
    assert (abs(float(spec[k]) - v) < 1e-9) if isinstance(v, float) else spec[k] == v, (k, spec[k], v)
note('presets read from Main.qml:', ', '.join(P), '; Hobby servo equals the engine defaults')

def flight(source, edits, mount, motor, wind):
    r = ask('run', source=source, edits=edits, index=0, settings=dict(CALM, wind=wind, mount=mount, motor=motor, delay=5))
    assert 'error' not in r, r['error']
    x = r['data'] if 'data' in r else r
    t = x['tvc']
    burn = [q[20]*D for q in x['rows'] if q[0] >= t['start'] and q[15] and q[15] > 1]
    return x, max(burn), t['lossTime']

# 1. Finless example rocket (fins and inner tube removed, gimbal in the body tube), 2 m/s wind.
FINS, MOUNT, BODY = '8', '11', '3'
finless = [dict(target=FINS, action='delete'), dict(target=MOUNT, action='delete'), dict(target=BODY, kind='TvcMount', action='add')]
key = next(p['key'] for p in data(ask('inspect', source=src, edits={'_tree': finless, BODY: {'mount': True}}))['components'] if p['kind']=='TvcMount')
res = {}
for n, v in P.items():
    x, err, loss = flight(src, {'_tree': finless, BODY: {'mount': True}, key: dict(v, tvcOn=True)}, int(BODY), C6, 2)
    res[n] = (err, loss, x['apogee'])
note('1. finless example, 2 m/s wind:', '; '.join(f'{n} {e:.1f}° {"lost at %.2f s" % l if l else "held"}, {a:.0f} m' for n, (e, l, a) in res.items()))
for n in ('Fast response', 'High torque', 'Fine precision', 'Ideal actuator'):
    assert res[n][1] is None and res[n][0] < 3, (n, res[n])

# 2. A new project as a user builds it: blank design, body tube, nose cone, TVC in the tube (a very unstable, short rocket).
blank = data(ask('example', file='__blank'))
tree = [dict(action='add', kind='BodyTube', target='1'), dict(action='add', kind='NoseCone', target='1')]
comps = data(ask('inspect', source=blank, edits={'_tree': tree}))['components']
tube = next(p for p in comps if p['kind']=='BodyTube')
assert 'TvcMount' in tube['allowed'], 'a new body tube must accept a TVC mount'
tree.append(dict(action='add', kind='TvcMount', target=tube['key']))
comps = data(ask('inspect', source=blank, edits={'_tree': tree}))['components']
tkey = next(p['key'] for p in comps if p['kind']=='TvcMount'); mount = next(i for i, p in enumerate(comps) if p['key']==tube['key'])
fresh = {}
for n, v in P.items():
    for w in (0, 2):
        fresh[n, w] = flight(blank, {'_tree': tree, tkey: dict(v, tvcOn=True)}, mount, C6, w)
note('2. new project (tube + nose, finless):', '; '.join(f'{n} wind {w}: {e:.1f}°{" lost" if l else ""}' for (n, w), (_, e, l) in fresh.items()))
for n in ('Fast response', 'High torque', 'Ideal actuator'):
    for w in (0, 2):
        assert fresh[n, w][2] is None and fresh[n, w][1] < 3, (n, w, fresh[n, w][1:])
# The default hardware loses this rocket; the message must blame the slow, loose actuator, not a lack of moment.
x, _, loss = fresh['Hobby servo', 0]
msgs = [c['message'] for c in x['checks'] if c['code']=='tvcAuthority']
assert loss is not None and msgs and msgs[0].startswith('Control lost before authority ran out') and 'Fast response' in msgs[0], msgs
note('2. Hobby servo on it:', msgs[0][:150], '…')

# 3. A truly authority-limited case (0.5° gimbal, finless example, 2 m/s): the message gives the moment shortfall instead.
x, _, loss = flight(src, {'_tree': finless, BODY: {'mount': True}, key: dict(P['Ideal actuator'], tvcOn=True, tvcMaxAngle=0.5)}, int(BODY), C6, 2)
msgs = [c['message'] for c in x['checks'] if c['code']=='tvcAuthority']
assert loss is not None and msgs and msgs[0].startswith('Insufficient control authority') and 'pivot to CG' in msgs[0], msgs
note('3. 0.5° ideal gimbal:', msgs[0][:160], '…')
print('TVC preset checks passed')
