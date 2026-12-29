"""Faster flights must be the same flights. Every example design is flown three ways: with the kept results, with them
switched off (OpenRocket recomputes everything; done twice, as a control), and in check mode (both at every step).
The wind is steady: OpenRocket's gusts do not repeat from a seed. Rows, events, warnings and
key figures must match exactly. A Monte Carlo study must give identical samples with 1 and with 12 threads.
Usage: python tests/fastflight.py [bundle]"""
import json,subprocess,sys,time
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
root=Path(__file__).resolve().parents[1]
bundle=(Path(sys.argv[1]) if len(sys.argv)>1 else root/'dist/APOGEE').resolve()
class Engine:
    def __init__(self,*flags):
        self.p=subprocess.Popen([str(bundle/'runtime/bin/java.exe'),'-Xmx768m',*flags,'-Djava.awt.headless=true','-cp','worker/*','Engine'],cwd=bundle,
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,encoding='utf-8')
    def ask(self,op,**k):
        self.p.stdin.write(json.dumps(dict(v=1,op=op,**k))+'\n');self.p.stdin.flush()
        while True:
            r=json.loads(self.p.stdout.readline())
            if 'progress' not in r:return r
    def close(self):self.p.stdin.close();self.p.wait(20)
fast=Engine();names=fast.ask('examples')['data']
src={n:fast.ask('example',file=n)['data'] for n in names}
wind=dict(wind=3,deviation=0,direction=70,rodAngle=2,seed=11)
def fly(flags):
    e=Engine(*flags);out={};t=time.time()
    for n in names:
        for i in (0,1):
            r=e.ask('run',source=src[n],edits={},index=i,settings=wind)
            if 'data' in r:r['data'].pop('seconds',None)
            out[n,i]=r
    e.close();return out,time.time()-t
plain=['-Daerion.nofast=true']
with ThreadPoolExecutor(4) as ex:
    (a,ta),(b,tb),(b2,_),(c,tc)=ex.map(fly,([],plain,plain,['-Daerion.checkfast=true']))
flown=0;wild=[]
for k in a:
    x=json.dumps(a[k],sort_keys=True)
    if json.dumps(b[k],sort_keys=True)!=json.dumps(b2[k],sort_keys=True):
        assert 'differ' not in str(c[k].get('error')),(k,c[k]['error']);wild.append(k);continue
    assert x==json.dumps(b[k],sort_keys=True),('differs from plain OpenRocket',k)
    assert x==json.dumps(c[k],sort_keys=True),('check mode differs',k,c[k].get('error'))
    flown+='data' in a[k]
print('not repeatable in plain OpenRocket either (check mode still passed):',wild)
assert flown>=len(names) and len(wild)<=4,(flown,wild)
print('%d flights of %d example designs are identical (%.1f s fast, %.1f s plain)'%(flown,len(names),ta,tb))
two=src['Two stage high power rocket.ork']
sp=dict(runs=36,seed=7,windSd=1.5,directionSd=20,rodSd=1,thrustSd=4,massSd=2,dragSd=5,ignitionSd=0.3,separationSd=0.2)
def study(threads,flags=()):
    e=Engine(*flags);r=e.ask('montecarlo',source=two,edits={},index=0,settings=dict(wind=2,deviation=0,direction=90,rodAngle=0),spread=dict(sp,threads=threads))['data'];e.close();return r
one=study(1,['-Daerion.nofast=true']);many=study(12);again=study(12)
for k in ('runs','metrics','branches','modes'):
    assert json.dumps(one[k],sort_keys=True)==json.dumps(many[k],sort_keys=True)==json.dumps(again[k],sort_keys=True),k
fast.close()
print('Fast flight checks passed: Monte Carlo identical with 1 plain thread and 12 fast threads')
