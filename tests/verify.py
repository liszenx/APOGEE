"""Verify packaged artifacts, source preservation, and exports without installing."""
import base64, csv, hashlib, json, math, os, zipfile, sys
from pathlib import Path

base=Path(__file__).resolve().parents[1]
os.chdir(base)
out=Path('dist/APOGEE')
work=Path('build')
def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
data=json.loads((work/'smoke.apogee').read_bytes())
raw=base64.b64decode(data['source'],validate=True)
with zipfile.ZipFile(out/'worker/OpenRocket-24.12.jar') as jar:
    assert raw==jar.read('datafiles/examples/A simple model rocket.ork')
assert hashlib.sha256(raw).hexdigest()==data['sha256']
assert data['edits']['3']['length']==350
run=data['runs'][0]
assert run['inputs']['edits']==data['edits'] and run['engine']=='OpenRocket 24.12'
with (work/'smoke.csv').open(newline='') as f:
    header,*rows=csv.reader(f)
assert len(header)==17 and len(rows)==len(run['rows'])
for a,b in zip(rows,run['rows']):
    assert len(a)==len(b)
    for value,ref in zip(a,b):
        if ref is None:assert value==''
        else:assert math.isclose(float(value),ref,rel_tol=1e-12,abs_tol=1e-14)
vertices=faces=0
for row in (work/'smoke.obj').read_text().splitlines():
    if row.startswith('v '):
        assert len(row.split())==4 and all(math.isfinite(float(x)) for x in row.split()[1:])
        vertices+=1
    if row.startswith('f '):
        assert all(0<int(i)<=vertices for i in row.split()[1:])
        faces+=1
assert vertices==3*faces and faces>100
print('Source identical. CSV matches all',len(rows),'samples. OBJ contains',faces,'triangles.')
if '--package' in sys.argv:
    for folder,manifest in [(out,'inventory.sha256'),(out.parent,'SHA256SUMS.txt')]:
        lines=(folder/manifest).read_text().splitlines()
        for line in lines:
            expected,name=line.split('  ',1)
            assert sha(folder/name)==expected,name
        print('Verified',len(lines),'hashes from',manifest)
    with zipfile.ZipFile('dist/APOGEE-0.5.0-source.zip') as z:
        assert z.testzip() is None
        for name in z.namelist():assert z.read(name)==Path(name).read_bytes(),name
