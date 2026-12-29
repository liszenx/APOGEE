"""Generate a deterministic WiX v3 component tree and a private offline preview MSI."""
from pathlib import Path
import hashlib, subprocess, uuid, xml.etree.ElementTree as ET, zipfile, shutil, json
root=Path(__file__).resolve().parent
out=root/'dist'
bundle=out/'APOGEE'
import os
wix=Path(os.environ.get('APOGEE_TOOLS',root/'.tools'))/'wix'
version='0.5.0'
msi=out/f'APOGEE-{version}-Windows-x64.msi'
src=out/f'APOGEE-{version}-source.zip'
with zipfile.ZipFile(src,'w',zipfile.ZIP_DEFLATED) as archive:
    # Package only project inputs. Never collect local files from the root by wildcard.
    paths=[root/n for n in ['.gitignore','CMakeLists.txt','LICENSE','NOTICE.md','OPENROCKET-LICENSE.txt','README.md','build.py','cds.py','package.py','qmlc.py','stage.py']]
    for folder in ['src','ui','worker','docs','tests','desktop','assets','cfd']:
        paths.extend(p for p in (root/folder).iterdir() if p.is_file() and p.suffix.lower() in {
            '.java','.py','.pyw','.md','.txt','.json','.sh','.h','.cpp','.rc','.png','.ico','.qml','.js','.frag','.vert'})
    for p in sorted(paths):
        archive.write(p,p.relative_to(root))
for name in ['README.md','NOTICE.md','LICENSE','OPENROCKET-LICENSE.txt']:
    shutil.copy2(root/name,bundle)
shutil.copytree(root/'docs',bundle/'docs',dirs_exist_ok=True)
shutil.copy2(src,bundle/'docs')
def sha(p):
    with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
# Do not redistribute unused PDF, virtual keyboard, scene graph or extra image plugins.
# The embedded Python runtime uses the QtBase image plugins and QtSvg.
def needed(p):
    name=p.relative_to(bundle).as_posix().lower()
    if name.startswith('desktop/pyside6/plugins/imageformats/'):
        return p.name.lower() in ('qgif.dll','qico.dll','qjpeg.dll','qsvg.dll')
    if name.startswith('desktop/pyside6/qml/qtquick/'):
        return name.split('/')[4] not in ('pdf','virtualkeyboard','scene2d','scene3d')
    if name.startswith('desktop/shiboken6/') and p.name.lower() in ('vcamp140.dll','vccorlib140.dll','vcomp140.dll'):
        return False
    return True
files=[p for p in sorted(bundle.rglob('*')) if p.is_file() and needed(p) and '__pycache__' not in p.parts and p.name!='inventory.sha256' and not (p.parent==bundle/'docs' and p.name.endswith('-source.zip') and p.name!=src.name)]
inventory=bundle/'inventory.sha256'
inventory.write_text(''.join(f'{sha(p)}  {p.relative_to(bundle).as_posix()}\n' for p in files))
files.append(inventory)
def add(parent,tag,**attrs):
    return ET.SubElement(parent,tag,attrs)
def identifier(p):
    return hashlib.sha1(p.relative_to(bundle).as_posix().lower().encode()).hexdigest()[:24]
doc=ET.Element('Wix',xmlns='http://schemas.microsoft.com/wix/2006/wi')
product=add(doc,'Product',Id='*',Name='APOGEE Preview',Language='1033',Version=version,Manufacturer='liszenx',UpgradeCode='08F37536-A23D-4110-B431-3D889AB374CB')
add(product,'Package',InstallerVersion='500',Compressed='yes',InstallScope='perMachine',Description='APOGEE offline desktop preview')
add(product,'MajorUpgrade',DowngradeErrorMessage='A newer APOGEE preview is installed.')
add(product,'MediaTemplate',EmbedCab='yes',CompressionLevel='low')
add(product,'UIRef',Id='WixUI_FeatureTree')
lic=("APOGEE 0.5.0 - Copyright (C) 2026 liszenx. No warranty.\n"
     "Source: https://github.com/liszenx/APOGEE\n"
     "Third-party components have their own terms. See docs/Notices.txt.\n\n"
     +(root/'LICENSE').read_text(encoding='utf8'))
rtf=root/'build/license.rtf'
rtf.write_text(r'{\rtf1\ansi '+lic.replace('\\',r'\\').replace('{',r'\{').replace('}',r'\}').replace('\n','\\par\n')+'}',encoding='ascii',errors='replace')
add(product,'WixVariable',Id='WixUILicenseRtf',Value=str(rtf))
target=add(product,'Directory',Id='TARGETDIR',Name='SourceDir')
add(target,'Directory',Id='ProgramMenuFolder')
add(target,'Directory',Id='DesktopFolder')
base=add(add(target,'Directory',Id='ProgramFiles64Folder'),'Directory',Id='INSTALLFOLDER',Name='APOGEE')
feature=add(product,'Feature',Id='Application',Title='APOGEE offline desktop',Level='1',Absent='disallow',Display='expand')
shortcut=add(feature,'Feature',Id='DesktopLink',Title='Desktop shortcut',Level='1')
dirs={bundle:base}
def directory(p):
    if p not in dirs:dirs[p]=add(directory(p.parent),'Directory',Id='D'+identifier(p),Name=p.name)
    return dirs[p]
for p in files:
    key=identifier(p)
    c=add(directory(p.parent),'Component',Id='C'+key,Guid='*',Win64='yes')
    add(feature,'ComponentRef',Id='C'+key)
    fid='Launcher' if p==bundle/'desktop/pythonw.exe' else 'F'+key
    add(c,'File',Id=fid,KeyPath='yes',Source=str(p))
for location,feat in [('ProgramMenuFolder',feature),('DesktopFolder',shortcut)]:
    ident='Shortcut'+location
    c=add(base,'Component',Id=ident,Guid='*',Win64='yes')
    add(feat,'ComponentRef',Id=ident)
    add(c,'RegistryValue',Root='HKCU',Key='Software\\APOGEE\\Preview',Name=ident,Type='integer',Value='1',KeyPath='yes')
    add(c,'Shortcut',Id='Link'+location,Directory=location,Name='APOGEE Preview',Target='[INSTALLFOLDER]desktop\\pythonw.exe',Arguments='"[INSTALLFOLDER]desktop\\APOGEE.pyw"',WorkingDirectory='INSTALLFOLDER')
assoc=add(base,'Component',Id='Association',Guid='*',Win64='yes')
add(feature,'ComponentRef',Id='Association')
for k,value in [('.apogee','APOGEE.Design'),('.aerion','APOGEE.Design'),('APOGEE.Design','APOGEE project'),('APOGEE.Design\\shell\\open\\command','"[INSTALLFOLDER]desktop\\pythonw.exe" "[INSTALLFOLDER]desktop\\APOGEE.pyw" "%1"')]:
    add(assoc,'RegistryValue',Root='HKLM',Key='Software\\Classes\\'+k,Type='string',Value=value,KeyPath='yes' if k=='.apogee' else 'no')
ET.ElementTree(doc).write(root/'build/package.wxs',encoding='utf-8',xml_declaration=True)
subprocess.run([wix/'candle.exe','-nologo','-arch','x64','-out','build/package.wixobj','build/package.wxs'],check=True)
subprocess.run([wix/'light.exe','-nologo','-ext','WixUIExtension','-out',msi,'-pdbout','build/package.wixpdb','build/package.wixobj'],check=True)
(out/'SHA256SUMS.txt').write_text(''.join(f'{sha(p)}  {p.name}\n' for p in [msi,src]))
print(len(files),'files packaged')
