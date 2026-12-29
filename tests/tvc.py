"""Thrust vector control validation (engine level).

1. Unchanged when off: designs without a TVC fly bit-identically to the engine before TVC existed (the motor-thrust
   recorder is a pure observer); a disabled TVC flies exactly like a mass component of the same mass, size and place.
2. Open-loop physics: a constant 2 degree gimbal on a vertical rocket in calm air rotates it by the double integral of
   T*sin(d)*L/I (plus the actuator reaction J*d/I) and pushes it sideways by the double integral of T/m*(sin d - tilt),
   both within 10 %; the recorded thrust direction is 2 degrees off the axis.
3. Finless rocket: refused as unstable without TVC; with TVC it flies and is judged by the flight, never assumed:
   held through the burn with a tuned controller, loss of control at tail-off or with too little gimbal reported.
4. Actuator chain: angle and rate limits, latency, response time, resolution, deadband, backlash and torque limit each
   show their signature in the recorded gimbal angle.
5. Design checks: wrong parent, second gimbal, motor wider than the bore, pivot ahead of the CG, mount off, clearance.
6. Deterministic: repeat runs and Monte Carlo with 1 and 4 threads are identical.
7. Recorded per-mount thrust adds up to the thrust column.
Usage: python tests/tvc.py [bundle]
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
CALM = dict(wind=0, deviation=0, direction=90, rodAngle=0, seed=5)

# Finless: fins and inner tube removed, the body tube is the motor mount, a gimbal in it.
FINLESS = [dict(target=FINS,action='delete'), dict(target=MOUNT,action='delete'), dict(target=BODY,kind='TvcMount',action='add')]
# Finned: the same but keeping the fins (stable), for the actuator tests.
FINNED = [dict(target=MOUNT,action='delete'), dict(target=BODY,kind='TvcMount',action='add')]
IDEAL = dict(tvcOn=True, tvcTau=0, tvcLatency=0, tvcMaxRate=1000, tvcTorque=100, tvcDeadband=0, tvcBacklash=0, tvcResolution=0)
def design(tree, tv=None):
    key = 'n%d.0' % (len(tree)-1)
    ed = {'_tree': tree, BODY: {'mount': True}}
    if tv is not None: ed[key] = tv
    return ed
def fly(edits, source=None, **settings):
    s = dict(CALM, mount=int(BODY), motor=C6, delay=5)
    s.update(settings)
    return ask('run', source=source or src, edits=edits, index=0, settings=s)
def col(d, i): return [r[i] for r in d['rows']]

# 1. Unchanged when off ---------------------------------------------------------------------------------------------
old, oldproc = engine(str(root/'build/pre-tvc/engine.jar')+f';{OR};.tools\\gson.jar', 'build/tvc_old.log')
osrc = data(old('example',file='A simple model rocket.ork'))
otwo = data(old('example',file='Two stage high power rocket.ork'))
for name, a, b in [('simple', src, osrc), ('two stage', two, otwo)]:
    st = dict(wind=3, deviation=0, direction=90, rodAngle=2, seed=11)
    new = data(ask('run', source=a, edits={}, index=0, settings=st))
    ref = data(old('run', source=b, edits={}, index=0, settings=st))
    assert new['rows'] == ref['rows'] and new['apogee'] == ref['apogee'], name
    assert all(len(r) == 17 for r in new['rows']) and new['tvc'] is None
    assert [len(s['rows'][0]) for s in new['stages']] == [len(s['rows'][0]) for s in ref['stages']]
    note(f'1. {name}: identical to the pre-TVC engine ({len(new["rows"])} samples, apogee {new["apogee"]:.2f} m), 17 columns')
oldproc.kill()
tvcoff = {'_tree': [dict(target=MOUNT, kind='TvcMount', action='add')]}
massed = {'_tree': [dict(target=MOUNT, kind='MassComponent', action='add')],
          'n0.0': dict(itemMass=40, length=45, diameter=18, diameterAuto=False, method='BOTTOM', offset=0)}
st = dict(CALM, wind=2, mount=int(MOUNT), motor=C6, delay=5)
a = data(ask('run', source=src, edits=tvcoff, index=0, settings=st))
b = data(ask('run', source=src, edits=massed, index=0, settings=st))
assert a['rows'] == b['rows'] and a['tvc'] is None, 'disabled TVC differs from the equivalent mass'
assert any(c['code'] == 'tvcOff' for c in a['checks'])
note(f'1. disabled TVC = 40 g mass component exactly (apogee {a["apogee"]:.2f} m); reported as locked')

# 2. Open-loop physics ----------------------------------------------------------------------------------------------
fixed = data(fly(design(FINLESS, IDEAL), _tvcFixed=[2, 0]))
zero = data(fly(design(FINLESS, IDEAL), _tvcFixed=[0, 0]))
assert len(fixed['rows'][0]) == 24
ini = fixed['tvc']['initial']
rows, zrows = fixed['rows'], zero['rows']
k0 = next(i for i, r in enumerate(rows) if r[17] is not None and r[17] > 1e-9)
kf = next(i for i, r in enumerate(rows) if r[17] is not None and abs(r[17]*D-2) < 1e-9)
assert rows[kf][0]-rows[k0][0] <= 0.003, [(r[0], r[17]*D) for r in rows[k0:kf+1]]   # the ideal actuator (1000 °/s) takes 2 ms
t0 = rows[k0][0]
# Expected tilt and sideways shift, integrating the recorded thrust and gimbal angle step by step.
L, I, m = ini['lever'], ini['inertia'], ini['mass']
w = th = v = x = 0.0
checks = []
for i in range(k0, len(rows)-1):
    t, dt = rows[i][0], rows[i+1][0]-rows[i][0]
    T, dl = rows[i][15], rows[i][17]
    a_rot = T*math.sin(dl)*L/I
    a_lat = T/m*(math.sin(dl) - th)
    w += a_rot*dt; th += w*dt; v += a_lat*dt; x += v*dt
    if rows[i+1][0]-t0 > 0.06: break
    checks.append((rows[i+1][0], th, x, i+1))
J = ini['moving']
tn, th_exp, x_exp, j = checks[-1]
def at(rs, t, c):
    for a, b in zip(rs, rs[1:]):
        if a[0] <= t <= b[0]: return a[c] + (b[c]-a[c])*(t-a[0])/(b[0]-a[0]) if b[0] > a[0] else a[c]
tj = rows[j][0]
tilt = (90 - rows[j][6]*D) - (90 - at(zrows, tj, 6)*D)
shift = math.hypot(rows[j][4]-at(zrows, tj, 4), rows[j][5]-at(zrows, tj, 5))
th_exp_deg = th_exp*D + J/I*2      # the nozzle's own swing turns the rocket the other way by J/I times its angle
assert abs(tilt/th_exp_deg - 1) < 0.10, (tilt, th_exp_deg)
assert abs(shift/x_exp - 1) < 0.10, (shift, x_exp)
d_up = rows[kf][23]
tilt_kf = 90 - rows[kf][6]*D        # the rocket already leans away from the deflected thrust by this much
assert abs(math.degrees(math.acos(min(1, d_up))) - (2 - tilt_kf)) < 0.002, (math.degrees(math.acos(d_up)), tilt_kf)
hx, hy = rows[kf][21], rows[kf][22]
sx, sy = rows[j][4]-at(zrows, tj, 4), rows[j][5]-at(zrows, tj, 5)
assert hx*sx + hy*sy > 0, 'the rocket must be pushed toward the tilted thrust'
note(f'2. 2° gimbal for {tn-t0:.3f} s: tilt {tilt:.3f}° vs {th_exp_deg:.3f}° expected, sideways {shift*1000:.2f} mm vs {x_exp*1000:.2f} mm; '
     f'thrust 2° off the rocket axis ({math.degrees(math.acos(d_up)):.3f}° off vertical with the rocket leaning {tilt_kf:.3f}° away), pushing toward it (L {L*1000:.0f} mm, I {I*1e3:.3f} g·m², J/I {J/I:.4f})')

# 3. Finless rocket ---------------------------------------------------------------------------------------------------
r = fly(design(FINLESS), wind=2)
assert 'error' in r and 'not stable' in r['error'], r
note('3. finless without TVC: flight refused as unstable (tumbles under thrust at', r['error'].split(' at ')[1].split(' ')[0], 's)')
off = data(fly(design(FINLESS, {'tvcOn': True}), wind=2))
codes = [c['code'] for c in off['checks']]
assert 'unstable' in codes and off['tvc']['active']
tuned = data(fly(design(FINLESS, {'tvcOn': True, 'tvcBandwidth': 15}), wind=1))
burn = [r[20]*D for r in tuned['rows'] if r[0] >= tuned['tvc']['start'] and r[15] and r[15] > 1]
assert max(burn) < 5 and tuned['aborted'] is None and tuned['tvc']['lossTime'] is None, (max(burn), tuned['aborted'])
assert tuned['apogee'] > 100
note(f'3. finless, tuned TVC in 1 m/s wind: error ≤ {max(burn):.2f}° while thrust > 1 N, flies to {tuned["apogee"]:.0f} m; '
     f'coast drift {tuned["tvc"]["coastError"]:.0f}° once the motor is out')
if off['aborted']:
    assert 'tvcTumble' in codes and off['tvc']['lossTime'] is not None
    note(f'3. finless, default TVC in 2 m/s wind: held until {off["tvc"]["lossTime"]:.2f} s, loss of control reported, partial flight returned')
small = data(fly(design(FINLESS, {'tvcOn': True, 'tvcMaxAngle': 0.5}), wind=2))
sc = [c['code'] for c in small['checks']]
assert small['tvc']['lossTime'] is not None and small['tvc']['lossTime'] < 1 and 'tvcLoss' in sc and ('tvcAuthority' in sc or 'tvcSaturated' in sc), sc
note(f'3. finless, 0.5° gimbal: loss of control at {small["tvc"]["lossTime"]:.2f} s, saturated {small["tvc"]["saturated"]*100:.0f}%, authority margin {small["tvc"]["minMargin"]:.2f}:', [c for c in sc if c.startswith('tvc')])
calm = data(fly(design(FINLESS, {'tvcOn': True})))
assert calm['tvc']['maxError'] < 0.01 and calm['aborted'] is None
note(f'3. finless, calm air: no disturbance, so nothing to correct (error {calm["tvc"]["maxError"]:.4f}°, apogee {calm["apogee"]:.0f} m)')

# 4. Actuator chain (finned, stable rocket; constant command through the real chain) ----------------------------------
def step(cmd, **hw):
    d = data(fly(design(FINNED, dict(IDEAL, **hw)), _tvcFixed=[cmd, 0]))
    s = d['tvc']['start']
    return d, s, [(r[0]-s, r[17]*D) for r in d['rows'] if r[17] is not None and r[0] >= s and r[0]-s < 0.5]
d, s, g = step(8, tvcMaxAngle=5)
assert max(a for _, a in g) == 5 and any(c['code'] == 'tvcSaturated' for c in d['checks'])
d, s, g = step(2, tvcMaxRate=20)
rates = [(g[i+1][1]-g[i][1])/(g[i+1][0]-g[i][0]) for i in range(len(g)-1) if g[i+1][0] > g[i][0]]
reach = next(t for t, a in g if a >= 2-1e-9)
assert max(rates) <= 20*1.001 and 0.095 < reach < 0.11, (max(rates), reach)
note(f'4. limits: 8° command held at 5° (saturation reported); 20°/s rate: peak {max(rates):.2f}°/s, 2° reached at {reach*1000:.0f} ms')
d, s, g = step(2, tvcLatency=50)
first = next(t for t, a in g if abs(a) > 1e-9)
assert 0.049 < first < 0.055, first
d, s, g = step(2, tvcTau=50)
t63 = next(t for t, a in g if a >= 2*(1-math.exp(-1)))
assert 0.045 < t63 < 0.056, t63
note(f'4. latency 50 ms: first motion at {first*1000:.1f} ms; response time 50 ms: 63 % at {t63*1000:.1f} ms')
finals = {}
for name, cmd, hw, want in [('resolution', 2.2, dict(tvcResolution=0.5), 2.0), ('resolution', 2.3, dict(tvcResolution=0.5), 2.5),
                            ('deadband', 0.3, dict(tvcDeadband=0.5), 0.0), ('backlash', 2, dict(tvcBacklash=1), 1.5)]:
    d, s, g = step(cmd, **hw)
    final = g[-1][1]
    assert abs(final-want) < 1e-9, (name, cmd, final)
    finals[f'{name} {cmd}°'] = final
note('4. settled angles:', ', '.join(f'{k} → {v:.2f}°' for k, v in finals.items()))
d, s, g = step(2, tvcTorque=0.001)
J = d['tvc']['initial']['moving']
alpha = 0.001/J*D
slow = next(t for t, a in g if a >= 1.9)
assert slow >= math.sqrt(2*1.9/alpha)*0.98, (slow, math.sqrt(2*1.9/alpha))
note(f'4. torque 1 mN·m on J {J*1e6:.1f} g·cm²… reaches 1.9° at {slow*1000:.0f} ms (≥ {math.sqrt(2*1.9/alpha)*1000:.0f} ms possible at {alpha:.0f}°/s²)')

# 5. Design checks ----------------------------------------------------------------------------------------------------
r = ask('inspect', source=src, edits={'_tree': [dict(target='2', kind='TvcMount', action='add')]})
assert 'error' in r and 'motor-mount tube' in r['error'], r
r = ask('inspect', source=src, edits={'_tree': [dict(target=MOUNT, kind='TvcMount', action='add')]*2})
assert 'error' in r and 'already has' in r['error'], r
r = fly(design(FINLESS, {'tvcOn': True, 'tvcBore': 10}))
assert 'error' in r and 'wider than the gimbal bore' in r['error'], r
r = fly(design(FINLESS, {'tvcOn': True, 'method': 'ABSOLUTE', 'offset': 60}))
assert 'error' in r and 'not aft of the centre of gravity' in r['error'], r
inner = {'_tree': [dict(target=BODY, kind='TvcMount', action='add')], 'n0.0': {'tvcOn': True}}
r = ask('run', source=src, edits=inner, index=0, settings=dict(CALM, mount=int(MOUNT), motor=C6, delay=5))
assert 'error' in r and 'motor-mount tube' in r['error'], r
tight = data(ask('run', source=src, edits={'_tree': [dict(target=MOUNT, kind='TvcMount', action='add')], 'n0.0': {'tvcOn': True}},
                 index=0, settings=dict(CALM, mount=int(MOUNT), motor=C6, delay=5)))
assert any(c['code'] == 'tvcClearance' for c in tight['checks'])
note('5. refused: gimbal in a nose cone, a second gimbal, motor wider than the bore, pivot ahead of the CG, tube not a mount; clearance warned')

# 6. Determinism --------------------------------------------------------------------------------------------------------
a = data(fly(design(FINLESS, {'tvcOn': True, 'tvcBandwidth': 15}), wind=1, seed=3))
b = data(fly(design(FINLESS, {'tvcOn': True, 'tvcBandwidth': 15}), wind=1, seed=3))
assert a['rows'] == b['rows'] and a['tvc'] == b['tvc']
spread = {'runs': 12, 'seed': 7, 'windSd': 0.5, 'directionSd': 20, 'rodSd': 0.5, 'thrustSd': 3, 'massSd': 2, 'dragSd': 5}
def mc(threads):
    return data(ask('montecarlo', source=src, edits=design(FINNED, {'tvcOn': True}), index=0,
                    settings=dict(CALM, wind=1, mount=int(BODY), motor=C6, delay=5), spread=dict(spread, threads=threads)))
one, four = mc(1), mc(4)
assert json.dumps(one['runs'], sort_keys=True) == json.dumps(four['runs'], sort_keys=True)
mode = next(m for m in one['modes'] if m['code'] == 'control')
assert all('tvcLoss' in r for r in one['runs'])
small = data(ask('montecarlo', source=src, edits=design(FINLESS, {'tvcOn': True, 'tvcMaxAngle': 0.5}), index=0,
                 settings=dict(CALM, wind=2, mount=int(BODY), motor=C6, delay=5), spread=dict(spread, threads=4)))
lost = next(m for m in small['modes'] if m['code'] == 'control')
assert lost['count'] == small['n'] - small['failed'] and lost['count'] > 0, lost
note(f'6. repeat run identical; Monte Carlo with TVC ({one["n"]} runs) identical with 1 and 4 threads; '
     f'loss-of-control mode {mode["count"]}/{one["n"]} for the finned rocket, {lost["count"]}/{small["n"]} with a 0.5° gimbal on the finless one')

# 7. Per-mount thrust ---------------------------------------------------------------------------------------------------
for name, d in [('simple TVC', tuned), ('two stage', data(ask('run', source=two, edits={}, index=0, settings=dict(CALM))))]:
    for br in [d] + d['stages'][1:]:
        mt = br['motorThrust']
        for i, row in enumerate(br['rows']):
            total = sum((m['thrust'][i] or 0) for m in mt)
            assert abs(total - (row[15] or 0)) <= 1e-9*max(1, abs(total)), (name, i, total, row[15])
    note(f'7. {name}: per-mount thrust sums to the thrust column at every sample ({len(d["motorThrust"])} mount(s) in the main branch)')

t = time.time(); data(fly(design(FINLESS, {'tvcOn': True, 'tvcBandwidth': 15}), wind=1)); tv = time.time()-t
t = time.time(); data(fly({'_tree': FINNED[:1], BODY: {'mount': True}}, wind=1)); base = time.time()-t
note(f'timing: TVC flight {tv*1000:.0f} ms (step {tuned["tvcStep"]*1000:.1f} ms) vs plain flight {base*1000:.0f} ms')
proc.kill()
print('TVC ENGINE TESTS PASSED')
