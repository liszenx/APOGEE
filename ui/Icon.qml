import QtQuick
import QtQuick.Shapes
import "icons.js" as Icons

// A line icon from icons.js, tinted with color. The stroke keeps the same width in pixels at any size.
Item {
    id: icon
    property string name: ""
    property color color: "#8a93a0"
    property real size: 20
    property real stroke: 1.6
    implicitWidth: size
    implicitHeight: size
    Shape {
        width: 24; height: 24
        scale: icon.size / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: icon.color
            strokeWidth: icon.stroke * 24 / Math.max(1, icon.size)
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: Icons.stroke(icon.name) }
        }
        ShapePath {
            strokeColor: "transparent"
            fillColor: icon.color
            PathSvg { path: Icons.fill(icon.name) }
        }
    }
}
