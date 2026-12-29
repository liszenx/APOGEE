"""CFD against NACA Report 1160: per-part drag, whether each run settled, and a second drag sum made here from the surface pressures."""
import csv,json,math,re
from pathlib import Path
root=Path(__file__).resolve().parents[1];ref={p['name']:p for p in json.load(open(root/'cfd/reference_rm10.json'))['points']}
A=math.pi/900;rb=0.8133/7.5*(1-0.8133)
def read(d):
    t=(d/'forces_breakdown.dat').read_text();out={}
    for name in('body','base'):
        m=re.search(rf'Surface name: {name}\s.*?Total CD .*?:\s*(\S+) \| Pressure .*?:\s*(\S+) \| Friction .*?:\s*(\S+)',t,re.S);out[name]=[float(m[i]) for i in(1,2,3)]
    L=[l.split('|') for l in open(d/'log.txt') if re.match(r'\|\s+\d+\|',l)]
    n=[int(l[1]) for l in L];cd=[float(l[6]) for l in L]
    back=[c for i,c in zip(n,cd) if i>=n[-1]-500]
    rows=[{k.strip().strip('"'):float(v) for k,v in r.items() if k} for r in csv.DictReader(open(d/'surface.csv'))]
    body=sorted((r for r in rows if r['x']<=0.8133+1e-9 and abs(r['y']-r['x']/7.5*(1-r['x']))<1e-7),key=lambda r:r['x'])
    cf=next(k for k in rows[0] if 'Skin_Friction' in k and k.endswith('x'))
    p=f=0
    for a,b in zip(body,body[1:]):
        r=(a['y']+b['y'])/2;p+=(a['Pressure_Coefficient']+b['Pressure_Coefficient'])/2*2*math.pi*r*(b['y']-a['y'])/A
        f+=(a[cf]+b[cf])/2*2*math.pi*r*math.hypot(b['x']-a['x'],b['y']-a['y'])/A
    return dict(total=out['body'][0]+out['base'][0],base=out['base'][0],pressure=out['body'][1],friction=out['body'][2],mine=(p,f),
        iterations=n[-1],drift=max(back)-min(back),residual=float(L[-1][4]),yplus=max(r['Y_Plus'] for r in body if r['x']>0.01))
if __name__=='__main__':
    for name,r in ref.items():
        print('\n%s  tunnel: total %.3f base %.3f pressure %.3f friction %.3f'%(name,r['total'],r['base'],r['pressure'],r['friction']))
        for d in sorted((root/'build/cfd').glob(name+'_x*')):
            if not (d/'surface.csv').exists():continue
            try:c=read(d)
            except Exception as e:print('  ',d.name,'not ready',type(e).__name__,e);continue
            print('   %-22s total %.4f (%+.0f%%) base %.4f pressure %.4f (own sum %.4f) friction %.4f (own sum %.4f) | %d steps, drift %.5f, residual %.1f, y+ %.2f'%(d.name[len(name)+1:],c['total'],100*(c['total']/r['total']-1),c['base'],c['pressure'],c['mine'][0],c['friction'],c['mine'][1],c['iterations'],c['drift'],c['residual'],c['yplus']))
