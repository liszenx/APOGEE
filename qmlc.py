"""Compile a bundle's interface ahead of time (ui/X.qmlc beside each X.qml): python qmlc.py <bundle>

Without these files Qt compiles Main.qml on the first start after every install, which takes about 2 s. Qt uses X.qmlc only
if it was made by the same Qt version and holds the exact time of X.qml, else it compiles X.qml as before. Qt's own tool
leaves that time out, and Qt then uses the file however old it is, so it is written in here. Never ship one without it.
Rerun after any change in ui; both hosts read the same files.
"""
import os, struct, subprocess, sys
from pathlib import Path
root=Path(__file__).resolve().parent
ui=Path(sys.argv[1]).resolve()/'ui'
tool=Path(os.environ.get('APOGEE_TOOLS',root/'.tools'))/'Qt/6.8.3/mingw_64/bin/qmlcachegen.exe'
mingw=Path(os.environ.get('APOGEE_TOOLS',root/'.tools'))/'Qt/Tools/mingw1310_64/bin'
os.environ['PATH']=os.pathsep.join([str(mingw),str(tool.parent),os.environ['PATH']])
QT=0x060803   # the Qt version of both hosts
for old in [*ui.glob('*.qmlc'),*ui.glob('*.jsc')]:old.unlink()
total=0
for source in sorted([*ui.glob('*.qml'),*ui.glob('*.js')]):
    # Installer packages keep file times in steps of 2 s; a time they cannot keep would make Qt ignore the compiled file.
    second=int(source.stat().st_mtime)//2*2
    os.utime(source,(second,second))
    out=source.with_name(source.name+'c');part=out.with_name(out.name+'.part')
    subprocess.run([str(tool),'--only-bytecode','-o',str(part),str(source)],check=True)
    out.with_name(part.name+'.aotstats').unlink(missing_ok=True)   # a note the tool leaves beside its output
    data=bytearray(part.read_bytes())
    magic,_,version,time=struct.unpack_from('<8sIIq',data)
    if magic!=b'qv4cdata' or version!=QT or time!=0:
        part.unlink();raise SystemExit(f'{out.name}: not the format this script knows (Qt {version:#x}); nothing shipped for it')
    struct.pack_into('<q',data,16,second*1000)
    part.write_bytes(data);os.replace(part,out);total+=len(data)
print('compiled interface:',len(list(ui.glob('*.qmlc')))+len(list(ui.glob('*.jsc'))),'files,',total//1024,'KB')

