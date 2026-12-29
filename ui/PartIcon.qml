import QtQuick

// Side-view line drawing of a component kind. Shapes stay distinct without colour.
Canvas {
    id: icon
    property string kind: ""
    property color ink: "#202020"
    property color fill: "#3d8bfd"
    property color paper: "transparent"
    implicitWidth: 48
    implicitHeight: 32
    onKindChanged: requestPaint()
    onInkChanged: requestPaint()
    onFillChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
        let c = getContext("2d")
        c.reset()
        let s = Math.min(width / 48, height / 32)
        c.translate((width - 48 * s) / 2, (height - 32 * s) / 2)
        c.scale(s, s)
        c.lineWidth = 1.6
        c.lineJoin = "round"
        c.lineCap = "round"
        c.strokeStyle = ink
        let tint = Qt.rgba(fill.r, fill.g, fill.b, 0.28)
        let solid = Qt.rgba(fill.r, fill.g, fill.b, 0.75)
        function shape(points, closed = true, filled = tint) {
            c.beginPath()
            c.moveTo(points[0][0], points[0][1])
            for (let i = 1; i < points.length; i++) c.lineTo(points[i][0], points[i][1])
            if (closed) { c.closePath(); if (filled) { c.fillStyle = filled; c.fill() } }
            c.stroke()
        }
        function tube(x0, x1, y0, y1, filled = tint) { shape([[x0, y0], [x1, y0], [x1, y1], [x0, y1]], true, filled) }
        function ring(x, y, r, inner, filled = tint) {
            c.beginPath(); c.arc(x, y, r, 0, Math.PI * 2)
            if (inner > 0) { c.moveTo(x + inner, y); c.arc(x, y, inner, 0, Math.PI * 2, true) }
            c.fillRule = Qt.OddEvenFill; c.fillStyle = filled; c.fill(); c.fillRule = Qt.WindingFill
            c.beginPath(); c.arc(x, y, r, 0, Math.PI * 2); c.stroke()
            if (inner > 0) { c.beginPath(); c.arc(x, y, inner, 0, Math.PI * 2); c.stroke() }
        }
        function body() { c.save(); c.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.45); tube(4, 44, 11, 23, "transparent"); c.restore() }
        function nose(x0, x1, y0, y1) {
            c.beginPath(); c.moveTo(x0, (y0 + y1) / 2)
            c.quadraticCurveTo(x0 + (x1 - x0) * 0.35, y0, x1, y0)
            c.lineTo(x1, y1)
            c.quadraticCurveTo(x0 + (x1 - x0) * 0.35, y1, x0, (y0 + y1) / 2)
            c.closePath(); c.fillStyle = tint; c.fill(); c.stroke()
        }
        switch (kind) {
        case "Rocket":
            nose(3, 16, 12, 20); tube(16, 40, 12, 20)
            shape([[33, 20], [44, 28], [44, 20]]); shape([[33, 12], [44, 4], [44, 12]]); break
        case "AxialStage":
            nose(3, 14, 12, 20); tube(14, 26, 12, 20); tube(28, 44, 12, 20, solid)
            c.beginPath(); c.moveTo(27, 8); c.lineTo(27, 24); c.stroke(); break
        case "ParallelStage":
            nose(8, 18, 12, 20); tube(18, 44, 12, 20)
            nose(18, 26, 3, 9); tube(26, 44, 3, 9, solid); nose(18, 26, 23, 29); tube(26, 44, 23, 29, solid); break
        case "PodSet":
            nose(4, 15, 16, 26); tube(15, 44, 16, 26)
            nose(16, 24, 3, 9); tube(24, 38, 3, 9, solid)
            c.beginPath(); c.moveTo(30, 9); c.lineTo(30, 16); c.stroke(); break
        case "NoseCone": nose(4, 44, 7, 25); break
        case "BodyTube":
            tube(4, 44, 9, 23)
            c.beginPath(); c.ellipse(41, 9, 6, 14); c.stroke(); break
        case "Transition": shape([[4, 11], [44, 5], [44, 27], [4, 21]]); break
        case "TrapezoidFinSet": body(); shape([[14, 23], [36, 23], [42, 31], [26, 31]], true, solid); shape([[14, 11], [36, 11], [42, 3], [26, 3]], true, solid); break
        case "EllipticalFinSet":
            body()
            for (let d of [-1, 1]) { c.beginPath(); c.moveTo(12, d < 0 ? 11 : 23); c.bezierCurveTo(14, d < 0 ? 1 : 33, 34, d < 0 ? 1 : 33, 38, d < 0 ? 11 : 23); c.closePath(); c.fillStyle = solid; c.fill(); c.stroke() }
            break
        case "FreeformFinSet": body(); shape([[10, 23], [38, 23], [43, 31], [30, 28], [20, 31]], true, solid); shape([[10, 11], [38, 11], [43, 3], [30, 6], [20, 3]], true, solid); break
        case "TubeFinSet": ring(24, 16, 6, 4.5, "transparent"); ring(13, 9, 5, 3.5); ring(35, 9, 5, 3.5); ring(24, 28, 4, 2.8); break
        case "LaunchLug": body(); tube(16, 32, 4, 10, solid); break
        case "RailButton": body(); shape([[18, 11], [18, 7], [15, 7], [15, 3], [27, 3], [27, 7], [24, 7], [24, 11]], true, solid); shape([[32, 11], [32, 8], [30, 8], [30, 5], [38, 5], [38, 8], [36, 8], [36, 11]], true, solid); break
        case "InnerTube":
            c.save(); if (c.setLineDash) c.setLineDash([3, 2]); tube(4, 44, 5, 27, "transparent"); c.restore()
            tube(16, 44, 11, 21, solid); break
        case "TubeCoupler":
            c.save(); if (c.setLineDash) c.setLineDash([3, 2]); tube(3, 23, 5, 27, "transparent"); tube(25, 45, 5, 27, "transparent"); c.restore()
            tube(14, 34, 8, 24, solid); break
        case "CenteringRing": ring(24, 16, 14, 7); break
        case "Bulkhead": ring(24, 16, 14, 0, solid); break
        case "EngineBlock": ring(24, 16, 14, 4, solid); break
        case "Parachute":
            c.beginPath(); c.moveTo(6, 15); c.bezierCurveTo(6, 1, 42, 1, 42, 15); c.closePath(); c.fillStyle = tint; c.fill(); c.stroke()
            c.beginPath(); for (let x of [6, 15, 24, 33, 42]) { c.moveTo(x, 15); c.lineTo(24, 30) } c.stroke(); break
        case "Streamer":
            c.beginPath(); c.moveTo(4, 8); c.bezierCurveTo(16, 0, 28, 18, 44, 8); c.lineTo(44, 18); c.bezierCurveTo(28, 28, 16, 10, 4, 18); c.closePath()
            c.fillStyle = tint; c.fill(); c.stroke(); break
        case "ShockCord":
            c.beginPath(); c.moveTo(4, 16)
            for (let i = 0; i < 5; i++) c.arc(10 + i * 7, 16, 5, Math.PI, Math.PI * 3, false)
            c.lineTo(44, 16); c.stroke(); break
        case "TvcMount":
            // Housing, a motor tilted about its pivot, and the swept range.
            c.save(); if (c.setLineDash) c.setLineDash([3, 2]); tube(4, 30, 6, 26, "transparent"); c.restore()
            c.save(); c.translate(26, 16); c.rotate(-0.22)
            shape([[-18, -6], [4, -6], [4, 6], [-18, 6]], true, solid)
            shape([[4, -4], [13, -7], [13, 7], [4, 4]])
            c.restore()
            c.beginPath(); c.arc(26, 16, 2.2, 0, Math.PI * 2); c.fillStyle = ink; c.fill()
            c.save(); if (c.setLineDash) c.setLineDash([2, 2]); c.beginPath(); c.arc(26, 16, 19, -0.42, 0.42); c.stroke(); c.restore()
            break
        case "MassComponent":
            shape([[12, 28], [36, 28], [32, 10], [16, 10]])
            c.beginPath(); c.arc(24, 7, 4, 0, Math.PI * 2); c.stroke()
            c.font = "bold 8px Arial"; c.fillStyle = ink; c.textAlign = "center"; c.fillText("g", 24, 23); break
        default:
            c.beginPath(); c.arc(24, 16, 9, 0, Math.PI * 2); c.stroke()
        }
    }
}
