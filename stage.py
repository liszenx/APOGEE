"""Add the Qt for Python desktop host to the offline bundle."""
from pathlib import Path
import os, shutil, zipfile, hashlib, subprocess, sys
base=Path(__file__).resolve().parent
out=base/'dist/APOGEE'
dest=out/'desktop'
tools=Path(os.environ.get('APOGEE_TOOLS',base/'.tools'))
pkgs=tools/'Lib/site-packages'
embed=tools/'python.zip'
if not (dest/'python.exe').exists():
    if hashlib.file_digest(embed.open('rb'),'sha256').hexdigest()!='4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3':
        raise ValueError('Check embeddable Python archive')
    zipfile.ZipFile(embed).extractall(dest)
shutil.copytree(pkgs/'shiboken6',dest/'shiboken6',dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__','*.lib','*.pyi'))
qt=pkgs/'PySide6'
target=dest/'PySide6'
target.mkdir(exist_ok=True)
for pattern in ['*.py','pyside*.dll','msv*.dll','vcrun*.dll','concrt*.dll','Qt6Widgets.dll','Qt6Quick*.dll','Qt6Qml*.dll','Qt6OpenGL*.dll','Qt6Labs*.dll']+[dll.name for dll in out.glob('Qt6*.dll')]+['Qt'+m+'.pyd' for m in ('Core','Gui','Quick','Qml','QuickControls2','Quick3D','Network','OpenGL','Widgets')]:
    for dll in qt.glob(pattern): shutil.copy2(dll,target)
for folder in ['qml/QtQuick','qml/QtQml','qml/Qt/labs','qml/QtCore','qml/QtQuick3D','plugins/platforms','plugins/imageformats','plugins/styles','plugins/iconengines']:
    if (qt/folder).exists():
        shutil.copytree(qt/folder,target/folder,dirs_exist_ok=True,ignore=shutil.ignore_patterns('designer','*.qmltypes','*.pdb','*.lib'))
shutil.copytree(base/'ui',out/'ui',dirs_exist_ok=True)
subprocess.run([sys.executable,str(base/'qmlc.py'),str(out)],check=True)   # the first start is as quick as the later ones
if (base/'src/APOGEE.pyw').exists(): shutil.copy2(base/'src/APOGEE.pyw',dest)
