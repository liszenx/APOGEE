import QtQuick
import QtQuick3D
import Aerion

// Exhaust plume of one motor: a visualization of the recorded thrust, not a flow simulation (no CFD).
// Its origin is the nozzle exit and it is parented to the nozzle, so it turns with the recorded gimbal angle.
// Size and brightness follow the recorded thrust of this motor relative to its peak; it shows only while that
// thrust is above zero (ignition to burnout). Meshes are unit cones scaled per frame, never rebuilt.
Node {
    id: plume
    property real radius: 5          // nozzle exit radius, scene millimetres
    property real intensity: 0       // recorded thrust / peak thrust of this motor
    property real time: 0            // replay clock, s
    property int quality: 2          // 1 low, 2 medium, 3 high
    property real over: 0            // 0 glow (dark background), 1 painted (light background)
    readonly property real length: radius * (7 + 23 * Math.sqrt(Math.max(0, intensity)))
    visible: intensity > 0.002 && quality > 0
    objectName: "plume"
    component Flame: Model {
        property real strength: 1
        property real flow: 3
        property real wide: 1
        property real longer: 1
        geometry: PartMesh { part: ({profile: [[0, 0.9], [0.2, 1.25], [1, 0.12]], instances: [[0, 0, 0, 0]]}) }
        scale: Qt.vector3d(plume.radius * wide / 1000, plume.length * longer / 1000, plume.radius * wide / 1000)
        castsShadows: false
        receivesShadows: false
        pickable: false
        materials: CustomMaterial {
            shadingMode: CustomMaterial.Unshaded
            cullMode: Material.NoCulling
            depthDrawMode: Material.NeverDepthDraw
            sourceBlend: CustomMaterial.One
            destinationBlend: CustomMaterial.OneMinusSrcAlpha
            vertexShader: "plume.vert"
            fragmentShader: "plume.frag"
            property real uTime: plume.time
            property real uIntensity: plume.intensity
            property real uStrength: strength
            property real uFlow: flow
            property real uOver: plume.over
            property int uOctaves: plume.quality + 1
        }
    }
    Flame { objectName: "plumeOuter"; strength: 0.95; flow: 2.2; wide: 1.35 }
    Flame { objectName: "plumeCore"; strength: 2.2; flow: 4.0; wide: 0.7; longer: 0.45 }
    // Sparks and smoke on Medium and High. Loaded on its own, so a missing particle module costs only this layer.
    Loader3D {
        active: plume.quality >= 2 && plume.visible
        source: "PlumeSmoke.qml"
        onLoaded: item.plume = plume
    }
}
