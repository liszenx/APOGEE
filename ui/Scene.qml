import QtQuick
import QtQuick3D
import Aerion 1.0

Item {
    id: scene
    property var parts: []
    // Optional lookup of parts by fingerprint ("print"): parts that did not change are not touched at all during a drag.
    property var store: null
    // Thrust vector control: per gimbal its pivot, motor, nozzle, limit and nozzle direction (see Main.qml).
    property var gimbals: []
    // Exhaust plumes (visualization of recorded thrust): {gimbal: index or -1, x, y, z (m, fixed nozzles), start (m from the
    // pivot, gimballed nozzles), radius (m), intensity}. Delegates are keyed by count, so only their values change per frame.
    property var plumes: []
    property int effects: 0
    property real clock: 0
    property real plumeOver: 0
    property int selected: -1
    property bool inside: false
    // When the selected part has a shoulder, other outer parts turn see-through so the shoulder shows.
    readonly property bool peek: selected>=0 && parts.some(p=>p.kind==="Shoulder" && p.owner===selected)
    // Design-only controls. Replay keeps its original lighting and orientation.
    property bool studioLight:false
    property bool pointerZoom:false
    property real zoom: 1
    property real yaw: -30
    property real pitch: 0
    property real tilt: -33
    property real offsetX: 0
    property real offsetY: 0
    // Replay under a recovery device: 0 hidden, 1 fully open canopy hanging above the rocket's centre.
    property real chute: 0
    // Detached stages keep the original assembly coordinates and rotate about their own centre.
    property bool fitStage: false
    readonly property var stageBounds: {
        if(!fitStage)return {centre:0,diameter:1}
        // Fit a bounding sphere around the entire rotating mesh, including swept fins.
        let lo=Infinity,hi=-Infinity,radius=0
        for(let p of parts){
            if(p.inside)continue
            for(let pos of p.instances||[]){
                let radial=Math.hypot(pos[1],pos[2])+(p.width||0)/2
                for(let q of p.outline||p.profile||[]){
                    lo=Math.min(lo,pos[0]+q[0])
                    hi=Math.max(hi,pos[0]+q[0])
                    radius=Math.max(radius,radial+Math.abs(q[1]))
                }
            }
        }
        if(!Number.isFinite(lo))return {centre:0,diameter:1}
        return {centre:500*(lo+hi),diameter:Math.max(1,1000*Math.hypot(hi-lo,2*radius))}
    }
    property real span: {
        if(fitStage)return stageBounds.diameter
        let size=1
        for(let p of parts) if(p.profile && !p.inside)
            for(let pos of p.instances) size=Math.max(size,1000*(pos[0]+p.profile[p.profile.length-1][0]))
        return size
    }
    // While a value is dragged the framing stays put so the part visibly changes size.
    property bool hold: false
    property real heldSpan: 1
    onHoldChanged: if(hold) heldSpan=span
    // Extra room aft of the rocket for the exhaust (mm); fixed per flight so the view does not zoom with thrust.
    property real tail: 0
    readonly property real frame: (hold?heldSpan:span)+tail
    signal picked(int index)
    // Geometry goes to PartMesh as JSON text. Parts are meshed relative to their first instance and placed with the Model's
    // position, so a part that only moves (e.g. after the tube in front of it grows) keeps its text and nothing is sent.
    // Rounded to a nanometre: the same spacing must give the same number wherever the part stands.
    function nm(v){return Math.round(v*1e9)/1e9}
    function sameRows(a,b){
        if(a===b)return true
        if(!a||!b||a.length!==b.length)return false
        for(let i=0;i<a.length;i++){
            let p=a[i],q=b[i]
            for(let k=0;k<p.length;k++)if(p[k]!==q[k])return false
        }
        return true
    }
    // "last" belongs to one Model: what its text was made of. Comparing numbers is much quicker than writing them out again.
    function shapeOf(p,last){
        if(!p||!p.instances||!p.instances.length)return ""
        let x0=p.instances[0][0],at=p.instances.map(q=>[nm(q[0]-x0),q[1],q[2],q[3]])
        if(!last.text||last.width!==p.width||!sameRows(last.profile,p.profile)||!sameRows(last.outline,p.outline)||!sameRows(last.at,at)){
            last.profile=p.profile;last.outline=p.outline;last.width=p.width;last.at=at
            last.text=JSON.stringify({profile:p.profile,outline:p.outline,width:p.width,instances:at})
        }
        return last.text
    }
    // A revolved shape on the axis, measured from a gimbal's pivot.
    function turned(profile){return JSON.stringify({profile:profile.map(q=>[nm(q[0]),nm(q[1])]),instances:[[0,0,0,0]]})}
    readonly property var angles:[[-30,0,-33],[0,0,0],[0,0,-90],[0,90,0],[0,-90,0]]
    readonly property int cameraIndex: angles.findIndex(a=>a[0]===yaw && a[1]===pitch && a[2]===tilt)
    function frameModel(){zoom=1;offsetX=0;offsetY=0}
    function chooseCamera(i){
        const angle=angles[i]
        if(!angle)return
        frameModel()
        yaw=angle[0];pitch=angle[1];tilt=angle[2]
    }
    function reset(){chooseCamera(0)}
    function zoomAt(factor,px,py){
        const next=Math.max(0.2,Math.min(12,zoom*factor))
        const ratio=next/zoom
        offsetX+=(px-width/2-offsetX)*(1-ratio)
        offsetY+=(py-height/2-offsetY)*(1-ratio)
        zoom=next
    }
    View3D {
        id: view
        // Qt keeps the 3D view's buffers in memory at its full size even while it is hidden, for every scene in the window.
        width: scene.visible?scene.width:0
        height: scene.visible?scene.height:0
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.High
        }
        OrthographicCamera {
            z: 10000
            clipFar: 1000000
            horizontalMagnification: Math.max(1,Math.min(scene.width,scene.height))*0.82*scene.zoom/scene.frame
            verticalMagnification: horizontalMagnification
        }
        DirectionalLight { eulerRotation: Qt.vector3d(-25,-32,0); brightness: scene.studioLight?1.48:1.25; ambientColor:scene.studioLight?"#788597":"#656c78"
            castsShadow:scene.studioLight && !scene.inside && !scene.peek && !scene.hold
            shadowFactor:38;shadowBias:0.8 }
        DirectionalLight { eulerRotation: Qt.vector3d(40,135,0); brightness:scene.studioLight?1.55:1.2; color:"#a4ccff" }
        DirectionalLight {visible:scene.studioLight; eulerRotation:Qt.vector3d(12,68,0);brightness:0.55;color:"#ffe7ce"}
        Node {
            id: canopy
            visible: scene.chute>0.02
            property real lift: scene.frame*0.34*(0.55+0.45*scene.chute)
            property real rim: scene.frame*0.19*scene.chute
            Model {
                source: "#Sphere"
                y: canopy.lift
                scale: Qt.vector3d(canopy.rim/50,scene.frame*0.075/50,canopy.rim/50)
                materials: PrincipledMaterial { baseColor:"#e8453c"; roughness:0.7; cullMode:Material.NoCulling }
            }
            Repeater3D {
                model: 4
                delegate: Model {
                    required property int index
                    readonly property real len: Math.hypot(canopy.rim,canopy.lift)
                    readonly property real ang: Math.atan2(canopy.rim,canopy.lift)*180/Math.PI
                    source: "#Cylinder"
                    x: index===0?canopy.rim/2:index===2?-canopy.rim/2:0
                    z: index===1?canopy.rim/2:index===3?-canopy.rim/2:0
                    y: canopy.lift/2
                    eulerRotation: index%2===0?Qt.vector3d(0,0,index===0?-ang:ang):Qt.vector3d(index===1?ang:-ang,0,0)
                    scale: Qt.vector3d(scene.frame*0.0022/50,len/100,scene.frame*0.0022/50)
                    materials: PrincipledMaterial { baseColor:"#d8d8d8"; lighting:PrincipledMaterial.NoLighting }
                }
            }
        }
        Node {
            eulerRotation.z: scene.tilt
            x: scene.offsetX*scene.frame/Math.max(1,Math.min(scene.width,scene.height))/scene.zoom/0.82
            y: -scene.offsetY*scene.frame/Math.max(1,Math.min(scene.width,scene.height))/scene.zoom/0.82
            Node {
                eulerRotation: Qt.vector3d(scene.pitch,scene.yaw,0)
                Node {
                    y: scene.fitStage?scene.stageBounds.centre:scene.frame/2
                    Repeater3D {
                        // Count-based model: parts keep their Model between engine replies, so live edits do not flash.
                        model: scene.parts.length
                        delegate: Model {
                            id: part
                            required property int index
                            readonly property string mark: scene.store&&scene.parts[index]?.print||""
                            property var modelData: mark&&scene.store.get(mark)||scene.parts[index]||({})
                            property int partIndex: modelData.owner??index
                            property var look: modelData.look||({})
                            readonly property var last: ({})
                            // A property of its own: it only signals when the text differs, so unchanged parts never reach the host.
                            readonly property string shape: scene.shapeOf(modelData,last)
                            visible: !!modelData.instances && (!modelData.inside || scene.inside || modelData.kind==="Shoulder") && !(modelData.gimballed && scene.gimbals.length)
                            pickable: visible
                            y: -1000*(modelData.instances&&modelData.instances.length?modelData.instances[0][0]:0)
                            geometry: PartMesh { shape: part.shape }
                            materials: PrincipledMaterial {
                                baseColor: modelData.motor?"#e8742c":partIndex===scene.selected?"#73d8ff":look.color?look.color:modelData.kind==="NoseCone"?"#f47e45":modelData.outline?"#2388c9":modelData.inside?"#e3b76a":"#e1eafa"
                                metalness: scene.studioLight?0.17:0.12
                                roughness: 1-0.85*(look.shine??0.6)
                                cullMode: Material.NoCulling
                                opacity: ((scene.inside||scene.peek&&partIndex!==scene.selected) && !modelData.inside && !modelData.outline ? 0.24:1)*(look.opacity??1)
                            }
                        }
                    }
                    // Plumes of fixed nozzles, at each motor's aft end.
                    Repeater3D {
                        model: scene.effects>0 ? scene.plumes.length : 0
                        delegate: Plume {
                            required property int index
                            property var pl: scene.plumes[index]||({})
                            visible: pl.gimbal===-1 && intensity>0.002
                            x: 1000*(pl.y||0); z: 1000*(pl.z||0); y: -1000*(pl.x||0)
                            radius: 1000*(pl.radius||0.004)
                            intensity: pl.gimbal===-1 ? (pl.intensity||0) : 0
                            time: scene.clock
                            quality: scene.effects
                            over: scene.plumeOver
                        }
                    }
                    // Gimbals: a fixed node at the pivot (with the range-of-motion cone) and a turning node that carries
                    // the motor and nozzle. Only the rotation changes while it moves, so the meshes are never rebuilt.
                    Repeater3D {
                        model: scene.gimbals.length
                        delegate: Node {
                            id: gimbal
                            required property int index
                            property var g: scene.gimbals[index]||({})
                            property real pivot: g.pivot||0
                            property var motor: g.motor||null
                            property var nozzle: g.nozzle||({a:0,len:0,r0:0,r1:0})
                            property var d: g.dir||[0,1,0]
                            y: -1000*pivot
                            Model {
                                objectName: "gimbalRange"
                                visible: !!gimbal.g.range
                                property real reach: Math.max(0.01,(gimbal.nozzle.a+gimbal.nozzle.len-gimbal.pivot)*1.35)
                                readonly property string shape: scene.turned([[0,0],[reach,reach*Math.tan((gimbal.g.maxAngle||0)*Math.PI/180)]])
                                geometry: PartMesh { shape: mesh.shape }
                                id: mesh
                                materials: PrincipledMaterial { baseColor:"#e8742c"; opacity:0.22; lighting:PrincipledMaterial.NoLighting; cullMode:Material.NoCulling; depthDrawMode:Material.NeverDepthDraw }
                            }
                            Node {
                                id: swing
                                objectName: "gimbalSwing"
                                // The rotation that turns the rocket's forward axis (0,1,0) onto the nozzle direction.
                                rotation: {
                                    let d=gimbal.d,ax=d[2],az=-d[0],s=Math.hypot(ax,az)
                                    if(s<1e-9)return Qt.quaternion(1,0,0,0)
                                    let a=Math.atan2(s,d[1])/2,k=Math.sin(a)/s
                                    return Qt.quaternion(Math.cos(a),ax*k,0,az*k)
                                }
                                Model {
                                    id: tank
                                    visible: !!gimbal.motor && scene.inside
                                    readonly property string shape: {
                                        let m=gimbal.motor
                                        if(!m)return ""
                                        let a=m.a-gimbal.pivot
                                        return scene.turned([[a,0],[a,m.r],[a+m.L,m.r],[a+m.L,0]])
                                    }
                                    geometry: PartMesh { shape: tank.shape }
                                    property int partIndex: gimbal.g.mount??-1
                                    pickable: visible
                                    materials: PrincipledMaterial { baseColor:"#e8742c"; metalness:0.12; roughness:0.5; cullMode:Material.NoCulling }
                                }
                                Repeater3D {
                                    model: scene.effects>0 ? scene.plumes.length : 0
                                    delegate: Plume {
                                        required property int index
                                        property var pl: scene.plumes[index]||({})
                                        visible: pl.gimbal===gimbal.index && intensity>0.002
                                        y: -1000*(pl.start||0)
                                        radius: 1000*(pl.radius||0.004)
                                        intensity: pl.gimbal===gimbal.index ? (pl.intensity||0) : 0
                                        time: scene.clock
                                        quality: scene.effects
                                        over: scene.plumeOver
                                    }
                                }
                                Model {
                                    id: bell
                                    objectName: "nozzle"
                                    readonly property string shape: scene.turned([[gimbal.nozzle.a-gimbal.pivot,gimbal.nozzle.r0],[gimbal.nozzle.a+gimbal.nozzle.len-gimbal.pivot,gimbal.nozzle.r1]])
                                    geometry: PartMesh { shape: bell.shape }
                                    property int partIndex: gimbal.g.owner??-1
                                    pickable: true
                                    materials: PrincipledMaterial { baseColor:gimbal.g.owner===scene.selected?"#73d8ff":"#4a5160"; metalness:0.7; roughness:0.32; cullMode:Material.NoCulling }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton|Qt.RightButton|Qt.MiddleButton
        property point prev
        property bool moved
        property bool panning:false
        cursorShape:pressed?Qt.ClosedHandCursor:Qt.ArrowCursor
        onPressed: mouse=> {prev=Qt.point(mouse.x,mouse.y);moved=false;panning=mouse.button!==Qt.LeftButton||(mouse.modifiers&Qt.ControlModifier)}
        onReleased:panning=false
        onPositionChanged: mouse=> {
            const dx=mouse.x-prev.x,dy=mouse.y-prev.y
            if(panning){scene.offsetX+=dx;scene.offsetY+=dy}
            else {scene.yaw+=dx*0.6;scene.pitch=Math.max(-89,Math.min(89,scene.pitch+dy*0.5))}
            moved=true;prev=Qt.point(mouse.x,mouse.y)
        }
        onClicked: mouse=> {
            if(moved||mouse.button!==Qt.LeftButton||mouse.modifiers&Qt.ControlModifier) return
            let hit=view.pick(mouse.x,mouse.y)
            if(hit.objectHit) scene.picked(hit.objectHit.partIndex)
        }
        onDoubleClicked: scene.reset()
        onWheel: wheel=>{
            const factor=Math.pow(1.001,wheel.angleDelta.y)
            if(scene.pointerZoom)scene.zoomAt(factor,wheel.x,wheel.y)
            else scene.zoom=Math.max(0.2,Math.min(12,scene.zoom*factor))
        }
    }
}
