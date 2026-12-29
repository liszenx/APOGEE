"""Write the engine's class-data archive (worker/aerion.jsa) for a bundle: python cds.py <bundle>

The archive holds the Java classes a normal session loads, already parsed, so the engine starts about a second
sooner. Java checks it against the runtime and the jars on every start and ignores it if anything differs, so a
stale or missing archive only costs that second; results never change. Rerun after replacing any worker jar.
"""
import json, os, stat, subprocess, sys
from pathlib import Path
bundle=Path(sys.argv[1] if len(sys.argv)>1 else 'build/bundle').resolve()
java=str(bundle/'runtime/bin/java.exe')
classes=bundle/'worker/aerion.classes'
archive=bundle/'worker/aerion.jsa'
base=['-Xmx768m','-Djava.awt.headless=true','-cp','worker/*']   # must match how the hosts start the engine
# 1. Record the classes a typical session loads: open examples, inspect, simulate.
p=subprocess.Popen([java,f'-XX:DumpLoadedClassList={classes}',*base,'Engine'],cwd=bundle,
    stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,encoding='utf-8')
def ask(op,**k):
    p.stdin.write(json.dumps(dict(v=1,op=op,**k))+'\n');p.stdin.flush()
    r=json.loads(p.stdout.readline());assert 'data' in r,r;return r['data']
ask('examples');ask('catalog')
for name in ['A simple model rocket.ork','Three stage low power rocket.ork']:
    s=ask('example',file=name);ask('inspect',source=s,edits={});ask('parts',source=s,edits={})
    ask('run',source=s,edits={},index=0,settings={})
p.stdin.close();assert p.wait(120)==0
# 2. Dump them into the archive.
if archive.exists():os.chmod(archive,stat.S_IWRITE);archive.unlink()   # Java writes it read-only
subprocess.run([java,'-Xshare:dump',f'-XX:SharedClassListFile={classes}',f'-XX:SharedArchiveFile={archive}',*base],
    cwd=bundle,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
classes.unlink()
# 3. Confirm the engine starts with it (-Xshare:on refuses to start if the archive cannot be used).
r=subprocess.run([java,'-Xshare:on','-XX:SharedArchiveFile=worker/aerion.jsa',*base,'Engine'],cwd=bundle,
    input='{"v":1,"op":"examples"}\n',capture_output=True,text=True,encoding='utf-8',timeout=120)
assert r.stdout.startswith('{"v":1,"data"'),r.stdout[:300]+r.stderr[-300:]
print('Class archive written:',archive,'(%d MB)'%(archive.stat().st_size>>20))
