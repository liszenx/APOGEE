"""Runs the regression: independent tests four at a time, then the timing-sensitive ones alone. A failure in the parallel part
is run again on its own before it counts, because windows compete for focus there.
Each test runs its own app and engine: with little free memory use AERION_TEST_LANES=1. AERION_TESTS="a b c" runs only those
(one at a time) and adds to the log.
Usage: python tests/run_all.py <bundle folder> [log file] [folder with the tests]"""
import subprocess,sys,time,os
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
root=Path(__file__).resolve().parents[1];bundle=sys.argv[1]
log=root/(sys.argv[2] if len(sys.argv)>2 else 'build/regression.txt');folder=root/(sys.argv[3] if len(sys.argv)>3 else 'tests')
together='montecarlo tvc tvc_two stage_motors optimizer tvc_ui stages apogee2 apogee3 validation ui_layout apogee1 apogee4 desktop builder montecarlo_ui optimizer_ui printout motorimport shoulder welcome recovery documents flights export3d tvc_presets busy engine assembly verify fastflight flight_tables background_save'.split()
alone='replay_perf realtime bigproject charts drag_speed'.split()
lanes=int(os.environ.get('AERION_TEST_LANES','4'));only=os.environ.get('AERION_TESTS','').split()
if only:together,alone=[],only
else:log.write_text('')
def run(t,again=False):
    s=time.time()
    try:
        r=subprocess.run([sys.executable,str(folder/(t+'.py')),bundle],cwd=root,capture_output=True,timeout=600);rc=r.returncode;out=(r.stdout+r.stderr).decode('utf-8','replace').strip()
    except subprocess.TimeoutExpired:rc,out='timeout',''
    with open(log,'a',encoding='utf-8') as f:f.write('%s %s %.0fs%s | %s\n'%(t,'PASS' if rc==0 else 'FAIL(%s)'%rc,time.time()-s,' (alone)' if again else '',(out.splitlines() or [''])[-1][:200]))
    if rc!=0:(root/('build/fail-%s.txt'%t)).write_text(out[-6000:],encoding='utf-8')
    return t,rc
t0=time.time()
with ThreadPoolExecutor(lanes) as ex:first=list(ex.map(run,together))
bad=[t for t,rc in first if rc!=0]
final=[run(t,True) for t in bad]+[run(t,True) for t in alone]
bad=[t for t,rc in final if rc!=0]
with open(log,'a',encoding='utf-8') as f:f.write('DONE in %.0fs, %d tests, failed: %s\n'%(time.time()-t0,len(together)+len(alone),bad or 'none'))
sys.exit(1 if bad else 0)
