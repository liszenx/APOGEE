"""Apogee 2 checks through the Qt for Python host: nose shoulder, motor drawing, stability, units, appearance,
steady framing while sliding, motor library sorting and filtering, flight statistics and the dispersion study.
Usage: python tests/apogee2.py [bundle folder, default dist/APOGEE]"""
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
app.setApplicationName('AerionApogee2Test')
app.setOrganizationName('Aerion')
QQuickStyle.setStyle('Basic')
qmlRegisterType(m['PartMesh'],'Aerion',1,0,'PartMesh')
b=m['Bridge']()
b.recovery=root/'build/apogee2-recovery.aerion'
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
def check():
    w.setTheme(0)
    # Blank design: the nose cone shoulder works from its length alone and is drawn.
    w.tree('add','NoseCone');yield
    w.tree('add','BodyTube');yield
    nose,tube=key('NoseCone'),key('BodyTube')
    w.selectKey(nose)
    w.beginGesture(nose+'/shLen');w.setField(nose,'shLen',30,0);yield
    shoulders=part(nose).get('shoulders')
    assert shoulders and shoulders[0][2]>0,('shoulder geometry',shoulders)
    assert any(p.get('kind')=='Shoulder' for p in prop('drawParts')),'shoulder drawn'
    # Removing the length removes it; setting only a diameter brings it back with a default length.
    w.beginGesture(nose+'/shLen');w.setField(nose,'shLen',0,0);yield
    assert not part(nose).get('shoulders')
    w.beginGesture(nose+'/shDia');w.setField(nose,'shDia',40,0);yield
    sh=part(nose).get('shoulders')
    assert sh and abs(sh[0][2]-0.02)<1e-9 and sh[0][1]-sh[0][0]>0.009,('diameter alone adds a shoulder',sh)
    w.beginGesture(nose+'/shCap');w.setField(nose,'shCap',True,0);yield
    # Shoulder sliders end at sizes that fit the part, not at fixed large values.
    hi={x['key']:x.get('hi') for x in part(nose)['spec']}
    base=next(x['value'] for x in part(nose)['spec'] if x['key']=='base')
    assert abs(hi['shDia']-base)<1e-6 and hi['shWall']<=base/2+1e-6 and hi['shLen']<=max(50,3*base)+1e-6,hi
    # Every part reports its own mass and its mass with the parts inside.
    for p in parts()[1:]:
        assert isinstance(p.get('partMass'),(int,float)) and p['sectionMass']>=p['partMass']-1e-9,p['name']
    stage=key('AxialStage')
    assert abs(part(stage)['sectionMass']-sum(p['partMass'] for p in parts()[2:]))<0.01
    typed('QQmlSettings').setProperty('closedGroups','')
    w.setProperty('adding',False);yield 'timer'
    capture('apogee2-shoulder')
    # The framing holds while a slider is pressed, so the part visibly grows instead of the view refitting.
    drawing=typed('Drawing')
    w.setProperty('sliding',True);yield 'timer'
    held=drawing.property('scaleFactor')
    w.beginGesture(tube+'/length');w.setField(tube,'length',900,0);yield
    assert abs(drawing.property('scaleFactor')-held)<1e-9,'framing held while sliding'
    w.setProperty('sliding',False);yield 'timer'
    assert abs(drawing.property('scaleFactor')-held)>1e-6,'framing refits after release'

    # Example with a motor: stability, motor outline, launch CG.
    b.example('A simple model rocket.ork');yield
    yield 'timer'
    for d in w.findChildren(QObject):
        if d.property('title')=='Import report' and d.property('visible'):d.setProperty('visible',False)
    s=b.model['summary']
    assert 1<s['stability']<4 and s['launchMass']>s['mass'] and s['diameter']>0,s
    assert any(p.get('motor') for p in prop('drawParts')),'configuration motor drawn'
    w.setProperty('adding',False);yield 'timer'
    capture('apogee2-design-dark')
    w.setProperty('viewMode',2);yield 'timer'
    capture('apogee2-3d')
    w.setProperty('viewMode',0)
    # Units change only what is shown.
    prefs=typed('QQmlSettings')
    prefs.setProperty('lengthUnit','cm');prefs.setProperty('massUnit','kg');yield 'timer'
    assert abs(w.property('lenScale')-10)<1e-9 and w.lenText(123.0,None)=='12.30 cm',w.lenText(123.0,None)
    capture('apogee2-units-cm')
    prefs.setProperty('lengthUnit','mm');prefs.setProperty('massUnit','g')
    # Appearance is stored with the project and undoes as one step.
    body=key('BodyTube')
    w.selectKey(body)
    before=len(b.backward)
    w.beginGesture(body+'/look');w.setField(body,'look',{'color':'#d63c3c','opacity':0.8},0);yield
    assert b.edits[body]['look']['color']=='#d63c3c' and len(b.backward)==before+1
    assert next(p for p in prop('drawParts') if p.get('key')==body)['look']['color']=='#d63c3c'
    yield 'timer'
    capture('apogee2-appearance')
    w.setTheme(1);yield 'timer'
    capture('apogee2-design-light')
    w.setTheme(0)
    # Motor library: loads, sorts and filters.
    w.go(4);yield
    yield 'timer'
    lib=prop('library')
    assert len(lib)>500 and all('impulse' in x and 'curve' in x for x in lib[:20])
    imp=[x['impulse'] for x in prop('motorView') if x.get('impulse') is not None]
    assert imp==sorted(imp),'sorted by impulse ascending'
    w.setProperty('motorSort','avgThrust');w.setProperty('motorDesc',True)
    thr=[x['avgThrust'] for x in prop('motorView') if x.get('avgThrust') is not None]
    assert thr==sorted(thr,reverse=True),'sorted by average thrust descending'
    w.setProperty('motorSort','impulse');w.setProperty('motorDesc',False)
    c6=next(x for x in prop('motorView') if x['code']=='C6' and x['maker']=='Estes')
    w.setProperty('pickedMotor',c6);yield 'timer'
    capture('apogee2-motors')
    checks=js(w.motorChecks(c6))
    assert checks[0]['title'].startswith('Thrust to weight'),checks
    # Use it for the setup, then fly.
    w.useMotor(c6);yield 'timer'
    assert prop('overrideMotor')['code']=='C6' and w.property('page')==1
    capture('apogee2-simulation')
    pre=prop('preflight')
    assert pre[0]['title'].startswith('Stability') and any('Recovery' in x['title'] for x in pre),pre
    w.launch();yield
    st=prop('flightStats')
    assert st['mach']>0 and st['range']>=0,st
    yield 'timer'
    capture('apogee2-results-flight')
    # Dispersion study: statistics and a landing plot.
    w.go(1)
    find('studyRuns').setProperty('text','12')
    w.runStudy();yield
    study=prop('study')
    assert study and study['n']==12 and study['apSd']>=0 and study['r95']>=0,study
    assert w.property('resultView')==1 and w.property('page')==2
    yield 'timer'
    capture('apogee2-dispersion')
    assert not warnings,warnings[:5]
    print('Apogee 2 checks passed')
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
