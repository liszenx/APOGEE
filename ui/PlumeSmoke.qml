import QtQuick
import QtQuick3D
import QtQuick3D.Particles3D

// Sparks in the exhaust (visualization only). The system runs on the replay clock in manual time with a fixed seed,
// so it follows play, pause, seeking and speed changes instead of free-running.
ParticleSystem3D {
    id: system
    property var plume: null
    readonly property real r: plume ? plume.radius : 5
    readonly property real len: plume ? plume.length : 50
    running: false
    useRandomSeed: false
    seed: 1729
    time: plume ? Math.round(plume.time * 1000) : 0
    SpriteParticle3D {
        id: spark
        sprite: Texture { source: "plume-dot.png" }
        maxAmount: plume && plume.quality >= 3 ? 600 : 220
        color: "#ffc070"
        colorVariation: Qt.vector4d(0.1, 0.2, 0.2, 0.3)
        blendMode: SpriteParticle3D.Screen
        fadeInDuration: 20
        fadeOutDuration: 160
        billboard: true
    }
    ParticleEmitter3D {
        particle: spark
        y: -system.len * 0.05
        shape: ParticleShape3D { type: ParticleShape3D.Sphere; extents: Qt.vector3d(system.r * 0.6, system.r * 0.3, system.r * 0.6) }
        emitRate: plume && plume.intensity > 0.002 ? (plume.quality >= 3 ? 1500 : 550) * Math.min(1, 0.3 + plume.intensity) : 0
        lifeSpan: 240
        lifeSpanVariation: 90
        particleScale: system.r * 0.05
        particleEndScale: system.r * 0.015
        particleScaleVariation: system.r * 0.02
        velocity: VectorDirection3D {
            direction: Qt.vector3d(0, -system.len * 3.2, 0)
            directionVariation: Qt.vector3d(system.r * 3, system.len * 0.8, system.r * 3)
        }
    }
}
