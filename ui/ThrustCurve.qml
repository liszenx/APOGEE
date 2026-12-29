import QtQuick

// Thrust against time for one motor. curve is [[seconds, newtons], ...].
Canvas {
    id: chart
    property var curve: []
    property real average: NaN
    property bool axes: true
    property color ink: "#8a93a0"
    property color grid: "#3b3f46"
    property color line: "#e8742c"
    onCurveChanged: requestPaint()
    onAverageChanged: requestPaint()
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
        if (!curve || curve.length < 2) return
        let left = axes ? 40 : 1, bottom = axes ? 20 : 1, top = axes ? 8 : 1, right = axes ? 8 : 1
        let w = width - left - right, h = height - top - bottom
        if (w <= 4 || h <= 4) return
        let tmax = curve[curve.length - 1][0], fmax = 0
        for (let p of curve) fmax = Math.max(fmax, p[1])
        if (!(tmax > 0) || !(fmax > 0)) return
        let fstep = nice(fmax / 4), ftop = Math.ceil(fmax * 1.05 / fstep) * fstep
        let tstep = nice(tmax / 4)
        let X = t => left + t / tmax * w, Y = f => top + h - f / ftop * h
        g.font = "10px Arial"
        g.lineWidth = 1
        if (axes) {
            g.fillStyle = ink
            g.textAlign = "right"
            for (let f = 0; f <= ftop + 1e-9; f += fstep) {
                g.strokeStyle = grid
                g.beginPath(); g.moveTo(left, Y(f)); g.lineTo(left + w, Y(f)); g.stroke()
                g.fillText(String(Number(f.toFixed(1))), left - 5, Y(f) + 3)
            }
            g.textAlign = "center"
            for (let t = 0; t <= tmax + 1e-9; t += tstep)
                g.fillText(String(Number(t.toFixed(2))) + (t === 0 ? " s" : ""), X(t), top + h + 14)
            g.save(); g.translate(10, top + h / 2); g.rotate(-Math.PI / 2); g.textAlign = "center"; g.fillText("N", 0, 0); g.restore()
        }
        g.beginPath()
        g.moveTo(X(curve[0][0]), Y(0))
        for (let p of curve) g.lineTo(X(p[0]), Y(p[1]))
        g.lineTo(X(curve[curve.length - 1][0]), Y(0))
        g.closePath()
        g.fillStyle = Qt.rgba(line.r, line.g, line.b, 0.22)
        g.fill()
        g.beginPath()
        for (let i = 0; i < curve.length; i++) i ? g.lineTo(X(curve[i][0]), Y(curve[i][1])) : g.moveTo(X(curve[i][0]), Y(curve[i][1]))
        g.strokeStyle = line
        g.lineWidth = axes ? 2 : 1.3
        g.stroke()
        if (axes && isFinite(average) && average > 0) {
            g.setLineDash([5, 4]); g.strokeStyle = ink; g.lineWidth = 1
            g.beginPath(); g.moveTo(left, Y(average)); g.lineTo(left + w, Y(average)); g.stroke()
            g.setLineDash([])
            g.fillStyle = ink; g.textAlign = "right"
            g.fillText("average " + average.toFixed(1) + " N", left + w - 2, Y(average) - 4)
        }
    }
}
