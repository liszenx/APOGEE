"""Logo and printable design: the header shows the logo, File > Print / export PDF writes a PDF with the design
report, parts detail, 1:1 templates and the fin marking guide for the selected configuration.
Usage: python tests/printout.py [bundle folder, default dist/APOGEE]"""
import sys, runpy, traceback
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'dist/APOGEE'
m=runpy.run_path(str(bundle/'desktop/APOGEE.pyw'))
from PySide6.QtGui import QGuiApplication
from PySide6.QtCore import QUrl,QTimer,QObject
from PySide6.QtQml import qmlRegisterType,QQmlApplicationEngine
from PySide6.QtQuickControls2 import QQuickStyle
app=QGuiApplication([])
app.setApplicationName('AerionPrintTest')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/print-recovery.aerion'
b.recovery.unlink(missing_ok=True)
e=QQmlApplicationEngine()
ctx=e.rootContext()
ctx.setContextProperty('core',b)
ctx.setContextProperty('smoke',False)
ctx.setContextProperty('initialFile',QUrl())
warnings=[]
e.warnings.connect(lambda ws:[warnings.append(x.toString()) or print('QML',x.toString()) for x in ws])
e.load(QUrl.fromLocalFile(str(bundle/'ui/Main.qml')))
assert e.rootObjects(),'QML failed to load'
w=e.rootObjects()[0]
w.resize(1440,900)
def capture(name):assert w.grabWindow().save(str(root/'build'/(name+'.png')))
def parts():return b.model['components']
def key(kind,n=0):return [p['key'] for p in parts() if p['kind']==kind][n]
def part(k):return next(p for p in parts() if p['key']==k)
def js(v):return v.toVariant() if hasattr(v,'toVariant') else v
def prop(name):return js(w.property(name))
def find(name):return w.findChild(QObject,name)
def typed(name):return next(c for c in w.findChildren(QObject) if c.metaObject().className().startswith(name))
def closeReport():
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
from PySide6.QtPdf import QPdfDocument
printed=[]
b.auxiliary.connect(lambda kind,data:printed.append(js(data)) if kind=='print' else None)
def check():
    b.example('Two stage high power rocket.ork');yield
    logo=find('appLogo');assert logo.property('implicitWidth')>0,'logo did not load'
    find('printOpen').setProperty('checked',False)
    dlg=find('printDialog');dlg.open();yield 'timer'
    capture('print-dialog')
    out=root/'build'/'print-test.pdf';out.unlink(missing_ok=True)
    w.setProperty('configId',1)
    dlg.write(QUrl.fromLocalFile(str(out)))
    yield
    assert printed and Path(printed[-1]['path'])==out and out.exists(),printed
    # The bundled iText license requires the PDF producer entry to survive export.
    assert b'/Producer(iText' in out.read_bytes()
    pdf=QPdfDocument();pdf.load(str(out))
    assert pdf.pageCount()==printed[-1]['pages']>=5,(pdf.pageCount(),printed[-1])
    text=pdf.getAllText(0).text()
    assert 'Two stage high power rocket' in text and 'I357T' in text and 'Simulated flights' in text,text[:400]
    assert 'parts detail' in pdf.getAllText(1).text()
    # Sections can be left out.
    out2=root/'build'/'print-templates.pdf'
    b.printPdf(QUrl.fromLocalFile(str(out2)),{'sections':['templates'],'paper':'letter'});yield
    pdf2=QPdfDocument();pdf2.load(str(out2))
    assert 'cutting templates' in pdf2.getAllText(0).text() and abs(pdf2.pagePointSize(0).width()-612)<1,pdf2.pagePointSize(0)
    assert not warnings,warnings[:5]
    print('Print checks passed')
    app.exit(0)
steps=check()
def advance():
    try:
        if next(steps)=='timer':QTimer.singleShot(800,advance)
    except StopIteration:pass
    except Exception:
        traceback.print_exc()
        app.exit(3)
b.opened.connect(lambda *_:QTimer.singleShot(250,advance))
b.auxiliary.connect(lambda kind,*_:kind!='progress' and QTimer.singleShot(250,advance))
b.finished.connect(lambda *_:QTimer.singleShot(250,advance))
def problem(msg):print('PROBLEM',msg);app.exit(2)
b.problem.connect(problem)
QTimer.singleShot(300000,lambda:(print('timeout'),app.exit(4)))
status=app.exec()
b.cancel()
del e
sys.exit(status)
