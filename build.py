"""Build the desktop and the isolated engine with project-local dependencies."""
from pathlib import Path
import hashlib, os, shutil, subprocess, sys

root=Path(__file__).resolve().parent
os.chdir(root)
tools=Path(os.environ.get('APOGEE_TOOLS',root/'.tools'))
qt=tools/'Qt/6.8.3/mingw_64'
mingw=tools/'Qt/Tools/mingw1310_64/bin'
dest=root/'dist/APOGEE'
os.environ['PATH']=os.pathsep.join(map(str,[mingw,qt/'bin',tools/'Lib/site-packages/cmake/data/bin',tools/'Scripts',os.environ['PATH']]))
def run(*args):
    subprocess.run([str(x) for x in args],check=True)
def check(path,expected):
    if hashlib.file_digest(path.open('rb'),'sha256').hexdigest()!=expected:
        raise ValueError(f'Unexpected dependency: {path}')
baseline=Path(r'C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar')
gson=tools/'gson.jar'
check(baseline,'4959b72f52f5f607941e9722abbb7b7f0c4a38ebbbf84204a329db9f31c4f897')
check(gson,'57928d6e5a6edeb2abd3770a8f95ba44dce45f3b23b7a9dc2b309c581552a78b')
(dest/'worker').mkdir(parents=True,exist_ok=True)
Path('build/classes').mkdir(parents=True,exist_ok=True)
run('javac','-encoding','UTF-8','-cp',f'{baseline};{gson}','-d','build/classes',*map(str,sorted(Path('worker').glob('*.java'))))
run('jar','cf',dest/'worker/engine.jar','-C','build/classes','.')
for jar in baseline,gson: shutil.copy2(jar,dest/'worker')
if not (dest/'runtime/bin/java.exe').exists():
    run('jlink','--add-modules','java.se,jdk.unsupported,jdk.crypto.ec,jdk.zipfs,jdk.localedata,jdk.charsets,jdk.management,jdk.naming.dns','--strip-debug','--no-header-files','--no-man-pages','--output',dest/'runtime')
run('cmake','-S','.','-B','build/native-apogee','-G','Ninja',f'-DCMAKE_PREFIX_PATH={qt}','-DCMAKE_BUILD_TYPE=Release')
run('cmake','--build','build/native-apogee','-j4')
run('cmake','--install','build/native-apogee','--prefix',dest)
if '--deploy' in sys.argv:
    run('windeployqt','--release','--no-translations','--qmldir',root/'ui',dest/'APOGEE.exe')
for name in ['OPENROCKET-LICENSE.txt','README.md','docs','LICENSE','NOTICE.md']:
    p=Path(name)
    if p.is_dir(): shutil.copytree(p,dest/p.name,dirs_exist_ok=True)
    elif p.exists(): shutil.copy2(p,dest)
run(sys.executable,'qmlc.py',dest)
run(sys.executable,'cds.py',dest)
