import json, subprocess, pathlib, base64, os, sys
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
bundle = Path(sys.argv[1]) if len(sys.argv)>1 else None
cp = str(bundle/'worker'/'*') if bundle else r'build/classes;C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar;.tools\gson.jar'
java = str(bundle/'runtime/bin/java.exe') if bundle else 'java'
proc = subprocess.Popen([java,'-Xmx768m','-Djava.awt.headless=true','-cp',cp,'Engine'],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open('build/test.log','w'), text=True, encoding='utf-8')
def ask(op, **kw):
    proc.stdin.write(json.dumps(dict(v=1,op=op,**kw))+'\n')
    proc.stdin.flush()
    reply=json.loads(proc.stdout.readline())
    assert reply['v']==1 and 'data' in reply,reply
    return reply['data']
def check():
    catalog=ask('catalog')
    print(len(catalog),'records',flush=True)
    assert len(catalog)>1000 and len(set(m['key'] for m in catalog))==len(catalog)
    measured=ask('measured',source=base64.b64encode(b"ms,h_ft\n100,0\n1100,100\n").decode(),name="fixture",ms=True,ft=True,t=0,h=1)
    assert measured['duration']==1 and measured['apogee']==30.48
    names=ask('examples')
    bad=[]
    for name in names:
        source=ask('example',file=name)
        try:
            d=ask('inspect',source=source,edits={})
            print(name,len(d['components']),len(d['configs']),flush=True)
            if name=='Simulation scripting.ork': assert any('extension' in msg for msg in d['report'])
            if name=='A simple model rocket.ork':
                print(d['configs'], [(i,x['kind']) for i,x in enumerate(d['components'])])
                index=next(i for i,x in enumerate(d['components']) if x['kind']=='BodyTube')
                a=ask('inspect',source=source,edits={index:dict(name="Tube",length=350)})
                assert a['components'][index]['fields']['length']==350 and a['components'][index]['name']=='Tube'
                run=ask('run',source=source,edits={},index=0,settings={})
                print(run['apogee'],len(run['rows']),run['events'])
                assert run['apogee']>0 and len(run['rows'])>30 and len(run['rows'][0])==17
        except Exception as error:
            bad.append((name,repr(error)))
    fixtures=Path(".tools/openrocket/core/src/test/resources/file")
    for sample in sorted(fixtures.glob("*/*/*")):
        if sample.suffix.lower() not in (".cdx1",".rkt"):continue
        try:
            d=ask("inspect",source=base64.b64encode(sample.read_bytes()).decode(),edits={})
            print(sample.name,len(d["components"]),"parts")
        except AssertionError as error: bad.append((sample.name,repr(error)))
    print('Errors',bad)
    assert len(names)==17 and not bad
    for attack in [b'<!DOCTYPE openrocket><openrocket/>',b'invalid file data']:
        try: ask('inspect',source=base64.b64encode(attack).decode(),edits={})
        except AssertionError as e: assert 'error' in str(e)
        else: raise AssertionError('Invalid XML accepted')
if __name__=='__main__':
    try: check()
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)
