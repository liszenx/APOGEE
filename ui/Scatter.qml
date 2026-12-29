import QtQuick

// Landing points of a dispersion study seen from above. The launch site is the origin; north is up.
Canvas {
    id: plot
    property var runs: []
    property color ink: "#8a93a0"
    property color grid: "#3b3f46"
    property color dot: "#3d8bfd"
    property color mark: "#e0452b"
    property real radius95: NaN
    property var center: [0, 0]
    // Optional, one entry per flying piece: {name, color, points:[[east,north],...], ellipse:{center,a,b,angle}}.
    // When given, each piece is drawn in its own colour with its 95 % ellipse, instead of runs and the circle.
    property var sets: []
    onRunsChanged: requestPaint()
    onSetsChanged: requestPaint()
    onInkChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    function nice(v) {
        let base = Math.pow(10, Math.floor(Math.log10(v)))
        let f = v / base
        return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10) * base
    }
    onPaint: {
        let g = getContext("2d")
        g.reset()
        let many = sets && sets.length > 0
        if ((!runs || !runs.length) && !many || width < 40 || height < 40) return
        let extent = 1
        if (many) {
            for (let s of sets) {
                for (let q of s.points) extent = Math.max(extent, Math.abs(q[0]), Math.abs(q[1]))
                if (s.ellipse) extent = Math.max(extent, Math.abs(s.ellipse.center[0]) + s.ellipse.a, Math.abs(s.ellipse.center[1]) + s.ellipse.a)
            }
        } else for (let r of runs) extent = Math.max(extent, Math.abs(r.east), Math.abs(r.north))
        if (!many && isFinite(radius95)) extent = Math.max(extent, Math.abs(center[0]) + radius95, Math.abs(center[1]) + radius95)
        let ring = nice(extent / 3), outer = Math.ceil(extent * 1.08 / ring) * ring
        let cx = width / 2, cy = height / 2, k = (Math.min(width, height) / 2 - 22) / outer
        let X = e => cx + e * k, Y = n => cy - n * k
        g.font = "10px Arial"
        g.lineWidth = 1
        g.strokeStyle = grid
        g.fillStyle = ink
        g.textAlign = "left"
        for (let r = ring; r <= outer + 1e-9; r += ring) {
            g.beginPath(); g.arc(cx, cy, r * k, 0, Math.PI * 2); g.stroke()
            g.fillText(String(Number(r.toFixed(1))) + " m", cx + r * k * 0.71 + 3, cy - r * k * 0.71 - 3)
        }
        g.beginPath(); g.moveTo(cx - outer * k, cy); g.lineTo(cx + outer * k, cy); g.moveTo(cx, cy - outer * k); g.lineTo(cx, cy + outer * k); g.stroke()
        g.textAlign = "center"
        g.fillText("N", cx, cy - outer * k - 8)
        g.fillText("E", cx + outer * k + 10, cy + 3)
        if (many) {
            for (let s of sets) {
                let c = Qt.color(s.color)
                g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.65)
                for (let q of s.points) { g.beginPath(); g.arc(X(q[0]), Y(q[1]), 3.2, 0, Math.PI * 2); g.fill() }
            }
            for (let s of sets) {
                let e = s.ellipse
                if (!e) continue
                g.save()
                g.translate(X(e.center[0]), Y(e.center[1]))
                g.rotate(-e.angle * Math.PI / 180)
                g.scale(Math.max(0.5, e.a * k), Math.max(0.5, e.b * k))
                g.beginPath(); g.arc(0, 0, 1, 0, Math.PI * 2)
                g.restore()
                g.setLineDash([5, 4]); g.strokeStyle = s.color; g.lineWidth = 1.6; g.stroke(); g.setLineDash([])
                g.fillStyle = s.color
                g.beginPath(); g.arc(X(e.center[0]), Y(e.center[1]), 4.5, 0, Math.PI * 2); g.fill()
            }
            g.strokeStyle = ink; g.lineWidth = 2
            g.beginPath(); g.moveTo(cx - 7, cy); g.lineTo(cx + 7, cy); g.moveTo(cx, cy - 7); g.lineTo(cx, cy + 7); g.stroke()
            return
        }
        if (isFinite(radius95)) {
            g.setLineDash([5, 4]); g.strokeStyle = mark; g.lineWidth = 1.5
            g.beginPath(); g.arc(X(center[0]), Y(center[1]), radius95 * k, 0, Math.PI * 2); g.stroke()
            g.setLineDash([])
        }
        g.fillStyle = Qt.rgba(dot.r, dot.g, dot.b, 0.7)
        for (let r of runs) { g.beginPath(); g.arc(X(r.east), Y(r.north), 3.4, 0, Math.PI * 2); g.fill() }
        g.fillStyle = mark
        g.beginPath(); g.arc(X(center[0]), Y(center[1]), 4.5, 0, Math.PI * 2); g.fill()
        g.strokeStyle = ink; g.lineWidth = 2
        g.beginPath(); g.moveTo(cx - 7, cy); g.lineTo(cx + 7, cy); g.moveTo(cx, cy - 7); g.lineTo(cx, cy + 7); g.stroke()
    }
}
