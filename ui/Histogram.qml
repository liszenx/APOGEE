import QtQuick

// Distribution of one value across the runs of a study.
Canvas {
    id: hist
    property var values: []
    property string unit: ""
    property color ink: "#8a93a0"
    property color bar: "#3d8bfd"
    onValuesChanged: requestPaint()
    onInkChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
        let g = getContext("2d")
        g.reset()
        let v = (values || []).filter(x => typeof x === "number" && isFinite(x))
        if (!v.length || width < 40 || height < 30) return
        let lo = Math.min(...v), hi = Math.max(...v)
        if (hi - lo < 1e-9) { lo -= 0.5; hi += 0.5 }
        let bins = Math.max(4, Math.min(14, Math.round(Math.sqrt(v.length)) + 2))
        let counts = new Array(bins).fill(0)
        for (let x of v) counts[Math.min(bins - 1, Math.floor((x - lo) / (hi - lo) * bins))]++
        let top = Math.max(...counts)
        let left = 4, bottom = 18, w = width - 8, h = height - bottom - 4
        let bw = w / bins
        g.fillStyle = bar
        for (let i = 0; i < bins; i++) {
            let bh = counts[i] / top * h
            g.fillRect(left + i * bw + 1, 4 + h - bh, bw - 2, bh)
        }
        g.fillStyle = ink
        g.font = "10px Arial"
        g.textAlign = "left"
        g.fillText(lo.toFixed(1) + " " + unit, left, height - 4)
        g.textAlign = "right"
        g.fillText(hi.toFixed(1) + " " + unit, width - 4, height - 4)
    }
}
