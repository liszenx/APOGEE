"""Exercise native assembly creation and stable edit identities with the actual engine."""
from engine import ask,proc

def test():
    source=ask('example',file='__blank')
    edits={'_tree':[]}
    def inspect():return ask('inspect',source=source,edits=edits)
    def action(target,kind='',action='add'):
        edits['_tree'].append(dict(target=target,kind=kind,action=action))
        return inspect()
    d=inspect()
    print(d,flush=True)
    assert [p['kind'] for p in d['components']]==['Rocket','AxialStage']
    assert d['summary'].get('mass',0)==0
    action('1','BodyTube')
    edits['n0.0']=dict(name='Main tube',length=310,diameter=30)
    d=action('1','NoseCone')
    assert d['components'][3]['name']=='Main tube'
    d=action('n0.0','TrapezoidFinSet')
    print(d['summary'],d['configs'],flush=True)
    assert len(d['components'][4]['instances'])==3 and d['summary']['mass']>0
    d=action('n0.0','Parachute')
    d=action('n0.0','InnerTube')
    d=action('n0.0',action='copy')
    assert len(d['components'])==11
    d=action('n5.0',action='up')
    assert d['components'][3]['key']=='n5.0'
    d=action('n5.0',action='down')
    d=action('n5.0',action='delete')
    assert len(d['components'])==7 and d['components'][3]['fields']['length']==310
    presets=ask('presets',type=d['components'][3]['presetType'])
    print('Tube presets:',len(presets))
    preset=next(p for p in presets if p['len'] and p['od'] and not p['legacy'])
    edits['n0.0']={'preset':preset['id']}
    d=inspect()
    assert abs(d['components'][3]['fields']['length']-preset['len'])<1e-6
    edits['n0.0']=dict(name='Main tube',mount=True)
    motors=ask('catalog')
    motor=next(m for m in motors if m['code']=='C6' and 'Estes' in m['maker'])
    try:
        run=ask('run',source=source,edits=edits,index=0,settings=dict(mount=3,motor=motor['key'],delay=5))
        assert len(run['rows'])>20
        print('Samples',len(run['rows']))
    except AssertionError as error:
        assert 'The flight stopped' in str(error) and 'Stability with the motor loaded' in str(error),error
        print('Engine reported a flight abort after ignition for the unvalidated test assembly')
    original=ask('example',file='A simple model rocket.ork')
    run=ask('run',source=original,edits={},index=0,settings=dict(title='Layer test',mount=11,motor=motor['key'],delay=5,windType='MULTI_LEVEL',levels=[dict(altitude=0,speed=1,direction=60,deviation=0.1),dict(altitude=200,speed=2,direction=120,deviation=0.1)],isa=False,temperature=21,pressure=1010,latitude=28,longitude=-80,rodLength=1.0,rodAngle=0,intoWind=True))
    assert len(run['rows'])>20 and any(e['name']=='Motor ignition' and e['detail']=='C6' for e in run['events'])
    assert run['windType']=='MULTI_LEVEL' and run['name']=='Layer test'
    edits['_tree']=edits['_tree'][:1]
    for parent in inspect()['components']:
        for kind in parent['allowed']:
            print('Testing',kind,flush=True)
            action(parent['key'],kind)
            edits['_tree'].pop()
    d=action('n0.0','FreeformFinSet')
    edits['n1.0']=dict(material='Balsa',points=[[0,0],[15,30],[42,20],[45,0]])
    d=inspect()
    assert d['components'][-1]['material']=='Balsa' and abs(d['components'][-1]['outline'][2][0]-0.042)<1e-8
    # Apogee 1: per-part properties, overrides, tree move and paste.
    source=ask('example',file='__blank')
    edits={'_tree':[dict(target='1',kind='BodyTube',action='add'),dict(target='1',kind='NoseCone',action='add'),
                    dict(target='n0.0',kind='TrapezoidFinSet',action='add'),dict(target='1',kind='BodyTube',action='add')]}
    d=inspect()
    keys=[p['key'] for p in d['components']]
    assert keys==['0','1','n1.0','n0.0','n2.0','n3.0'],keys
    nose=d['components'][2]
    spec={s['key']:s for s in nose['spec']}
    assert spec['shape']['type']=='choice' and spec['shape']['value']=='OGIVE' and 'shDia' in spec,spec.keys()
    edits['n1.0']=dict(shape='POWER',shapeParam=0.5,length=120,flipped=False,finish='POLISHED')
    d=inspect()
    spec={s['key']:s for s in d['components'][2]['spec']}
    assert spec['shape']['value']=='POWER' and abs(spec['shapeParam']['value']-0.5)<1e-9 and spec['finish']['value']=='POLISHED'
    edits['n1.0']=dict(shape='CONICAL')
    assert 'shapeParam' not in {s['key'] for s in inspect()['components'][2]['spec']}
    edits['n2.0']=dict(mass=42,cant=2,section='AIRFOIL')
    s={x['key']:x for x in inspect()['components'][4]['spec']}
    assert s['massOn']['value'] and abs(s['mass']['value']-42)<1e-9 and abs(s['cant']['value']-2)<1e-9
    edits['n2.0']=dict(mass=42,massOn=False)
    s={x['key']:x for x in inspect()['components'][4]['spec']}
    assert not s['massOn']['value'] and abs(s['mass']['value']-42)>1e-6
    edits['n2.0']=dict(shapeParam=3)  # ignored: fins have no shape
    inspect()
    edits['n1.0']=dict(length=-5)
    try:inspect()
    except AssertionError as e:assert 'Length must be within' in str(e),e
    else:raise AssertionError('Negative length accepted')
    edits['n1.0']={}
    # Move the fins from the first tube into the second tube, then reorder the tubes.
    edits['_tree'].append(dict(action='move',target='n2.0',parent='n3.0',index=0))
    d=inspect()
    assert [p['key'] for p in d['components']]==['0','1','n1.0','n0.0','n3.0','n2.0']
    assert d['components'][5]['parent']=='n3.0' and d['components'][5]['spec']
    edits['_tree'].append(dict(action='move',target='n3.0',parent='1',index=1))
    d=inspect()
    assert [p['key'] for p in d['components']]==['0','1','n1.0','n3.0','n2.0','n0.0']
    edits['_tree'].append(dict(action='paste',target='n3.0',parent='1',index=3))
    d=inspect()
    assert [p['key'] for p in d['components']][-2:]==['n6.0','n6.1'],[p['key'] for p in d['components']]
    for bad in [dict(action='move',target='n1.0',parent='n3.0',index=0),dict(action='move',target='n3.0',parent='n2.0',index=0)]:
        edits['_tree'].append(bad)
        try:inspect()
        except AssertionError as e:assert 'cannot hold' in str(e) or 'inside itself' in str(e),e
        else:raise AssertionError('Invalid move accepted '+str(bad))
        edits['_tree'].pop()
    print('Assembly checks passed')
if __name__=='__main__':
    try:test()
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)
