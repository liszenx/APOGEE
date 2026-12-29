import QtQuick
import "flights.js" as Flights
// Flight chart: several channels against time, each on its own scale (first on the left axis, second on the right),
// labelled flight events, and a press-and-hold readout of every channel at the pointer.
Item {
    id: chart
    property var table: Flights.none     // samples of the flight (flights.js)
    property var compare: Flights.none
    property var series: []          // [{i, name, unit, k, color}]
    property var events: []          // [{time, name}]
    property real time: -1           // replay clock, drawn as a line
    property real pin: -1            // time chosen elsewhere (event list), shown with a readout
    property bool seekable: false    // replay: press moves the clock
    property color ink
    property color grid
    property color panel: "#22252b"
    property real probe: pressArea.pressed ? pressArea.t : pin
    signal seek(real t)
    signal unpin()
    readonly property real l: 62
    readonly property real r: series.length>1 ? 62 : 22
    readonly property real padTop: 30
    readonly property real plotW: Math.max(1,width-l-r)
    readonly property real plotH: Math.max(1,height-padTop-28)
    // What is drawn. While hidden, the chart reads and paints nothing; it catches up when it is shown.
    property var main: Flights.none
    property var second: Flights.none
    function take(){
        if(main!==table){resetZoom();main=visible?table:Flights.none}
        if(second!==compare)second=visible?compare:Flights.none
    }
    readonly property real end: Math.max(0.01,main.end,second.end)
    // Visible time window. Wheel zooms around the pointer; Ctrl, middle or right drag pans; double-click resets.
    property real zoomStart: -1
    property real zoomEnd: -1
    readonly property bool zoomed: zoomStart>=0
    readonly property real vs: zoomed?zoomStart:0
    readonly property real ve: zoomed?zoomEnd:end
    function resetZoom(){zoomStart=-1;zoomEnd=-1}
    function setWindow(a,b){
        let span=Math.max(end/400,Math.min(end,b-a))
        a=Math.max(0,Math.min(end-span,a))
        if(span>=end-1e-9){resetZoom();return}
        zoomStart=a;zoomEnd=a+span
    }
    // Range per channel over both flights, padded, so every line fills the plot.
    property var ranges: {
        let out=[]
        for(let s of series){
            let lo=Infinity,hi=-Infinity
            for(let T of [main,second]){let x=T.extent(s.i,T.before(vs),T.upTo(ve));if(x){lo=Math.min(lo,x[0]*s.k);hi=Math.max(hi,x[1]*s.k)}}
            if(!isFinite(lo)){lo=0;hi=1}
            if(lo>0&&lo<hi*0.35)lo=0
            if(hi-lo<1e-9){hi+=1;lo-=1}
            let pad=(hi-lo)*0.06
            out.push([lo<=0&&lo>-0.05*Math.abs(hi)?lo:lo-pad,hi+pad])
        }
        return out
    }
    function px(t){return l+plotW*(t-vs)/Math.max(1e-9,ve-vs)}
    function tx(x){return vs+(ve-vs)*Math.max(0,Math.min(1,(x-l)/plotW))}
    function py(v,k){let g=ranges[k]||[0,1];return padTop+plotH*(g[1]-v)/(g[1]-g[0])}
    // The reading at a time comes from the samples themselves, not from the points that are drawn.
    function at(T,t,s){
        if(!T.n)return null
        let v=T.mix(s.i,t)
        if(v===null)v=T.at(Math.min(T.n-1,T.upTo(t)),s.i)
        return v===null?null:v*s.k
    }
    // Rows the line of a channel is drawn through: the visible window and one sample on either side, thinned to half a pixel.
    function drawnRows(T,s){return Flights.visibleRows(T,s.i,T.before(vs)-1,T.upTo(ve)+1,vs,(ve-vs)/plotW/2)}
    function label(v){let a=Math.abs(v);return a>=1000?v.toFixed(0):a>=100?v.toFixed(1):a>=1?v.toFixed(2):v.toFixed(3)}
    readonly property var keyEvents: {
        const names={"Lift-off":"Lift-off","Launch rod clearance":"Off rod","Motor burnout":"Burnout","Ejection charge":"Ejection","Recovery device deployment":"Deploy","Apogee":"Apogee","Ground hit":"Landing","Simulation abort":"Abort","Tumble":"Tumble"}
        let seen={},out=[]
        for(let e of events||[]){let n=names[e.name];if(!n||seen[n]||!(e.time>=0))continue;seen[n]=1;out.push({time:e.time,name:n})}
        return out.sort((a,b)=>a.time-b.time)
    }
    property bool stale: false
    function redraw(){if(visible){base.requestPaint();overlay.requestPaint()}else stale=true}
    // Another flight can also move the chart (a line of text comes above it): the layout goes first, or it is painted twice.
    function settled(){if(visible)Qt.callLater(settle);else stale=true}
    function settle(){for(let p=parent;p;p=p.parent)p.ensurePolished();redraw()}
    function remark(){if(visible)overlay.requestPaint();else stale=true}
    onVisibleChanged: {take();if(visible&&stale){stale=false;redraw()}}
    onTableChanged: take()
    onCompareChanged: take()
    onMainChanged: settled()
    onSecondChanged: settled()
    onVsChanged: redraw()
    onVeChanged: redraw()
    onSeriesChanged: redraw()
    onEventsChanged: redraw()
    onInkChanged: redraw()
    onWidthChanged: redraw()
    onHeightChanged: redraw()
    onTimeChanged: remark()
    onProbeChanged: remark()
    Canvas {
        id: base
        anchors.fill: parent
        onPaint: {
            let ctx=getContext("2d");ctx.reset()
            if(chart.width<120||chart.height<80)return
            const l=chart.l,w=chart.plotW,h=chart.plotH,top=chart.padTop,S=chart.series
            ctx.font="11px Arial";ctx.lineWidth=1
            for(let i=0;i<=4;i++){
                let y=top+h*i/4
                ctx.strokeStyle=chart.grid;ctx.beginPath();ctx.moveTo(l,y);ctx.lineTo(l+w,y);ctx.stroke()
                for(let k=0;k<Math.min(2,S.length);k++){
                    let g=chart.ranges[k];ctx.fillStyle=S[k].color
                    ctx.textAlign=k?"left":"right"
                    ctx.fillText(chart.label(g[1]-(g[1]-g[0])*i/4),k?l+w+8:l-8,y+4)
                }
                ctx.fillStyle=chart.ink;ctx.textAlign="center"
                let span=chart.ve-chart.vs
                ctx.fillText((chart.vs+i*span/4).toFixed(span<2?2:1)+" s",l+i*w/4,top+h+18)
            }
            for(let k=0;k<Math.min(2,S.length);k++){
                ctx.fillStyle=S[k].color;ctx.textAlign=k?"right":"left"
                ctx.fillText(S[k].name+(S[k].unit?" ("+S[k].unit+")":""),k?l+w:l,top-16)
            }
            ctx.save();ctx.beginPath();ctx.rect(l,top-2,w,h+4);ctx.clip()
            // Flight events: dashed lines with labels staggered on up to four rows.
            let ev=chart.keyEvents,lastX=[-1e9,-1e9,-1e9,-1e9]
            for(let e of ev){
                let x=chart.px(e.time)
                ctx.strokeStyle=chart.ink;ctx.globalAlpha=0.35;ctx.setLineDash([3,4])
                ctx.beginPath();ctx.moveTo(x,top);ctx.lineTo(x,top+h);ctx.stroke()
                ctx.setLineDash([]);ctx.globalAlpha=1
                let tw=ctx.measureText(e.name).width+8,row=lastX.findIndex(v=>x-v>tw)
                if(row<0)row=lastX.indexOf(Math.min(...lastX))
                lastX[row]=x
                ctx.fillStyle=chart.panel;ctx.fillRect(x+2,top+3+row*15,tw,13)
                ctx.fillStyle=chart.ink;ctx.textAlign="left";ctx.fillText(e.name,x+5,top+13+row*15)
            }
            for(let T of [chart.second,chart.main]){
                if(!T.n)continue
                const own=T===chart.main,d=T.data,fx=w/Math.max(1e-9,chart.ve-chart.vs),x0=l-chart.vs*fx
                for(let k=0;k<S.length;k++){
                    ctx.strokeStyle=S[k].color;ctx.lineWidth=own?2:1.5
                    ctx.globalAlpha=own?1:0.55
                    ctx.setLineDash(own?[]:[6,4])
                    const g=chart.ranges[k],fy=h/(g[1]-g[0]),y0=top+g[1]*fy,first=S[k].i*T.n,X=[],Y=[]
                    for(let r of chart.drawnRows(T,S[k])){X.push(r<0?NaN:x0+d[r]*fx);Y.push(r<0?NaN:y0-d[first+r]*S[k].k*fy)}
                    Flights.draw(ctx,X,Y,own,!own)
                }
                ctx.setLineDash([]);ctx.globalAlpha=1
            }
            ctx.restore()
        }
    }
    Canvas {
        id: overlay
        anchors.fill: parent
        onPaint: {
            let ctx=getContext("2d");ctx.reset()
            const top=chart.padTop,h=chart.plotH,S=chart.series
            if(chart.time>=chart.vs&&chart.time<=chart.ve){
                let x=chart.px(chart.time)
                ctx.strokeStyle=chart.ink;ctx.lineWidth=1.5
                ctx.beginPath();ctx.moveTo(x,top);ctx.lineTo(x,top+h);ctx.stroke()
            }
            let t=chart.probe
            if(!(t>=chart.vs)||t>chart.ve||!S.length)return
            let x=chart.px(t)
            ctx.strokeStyle=chart.ink;ctx.lineWidth=1;ctx.globalAlpha=0.8
            ctx.beginPath();ctx.moveTo(x,top);ctx.lineTo(x,top+h);ctx.stroke();ctx.globalAlpha=1
            let lines=[t.toFixed(2)+" s"]
            for(let k=0;k<S.length;k++){
                let v=chart.at(chart.main,t,S[k])
                if(v===null){lines.push(S[k].name+"  —");continue}
                let y=chart.py(v,k)
                ctx.fillStyle=S[k].color;ctx.beginPath();ctx.arc(x,y,4,0,Math.PI*2);ctx.fill()
                ctx.strokeStyle=chart.panel;ctx.lineWidth=1.5;ctx.stroke()
                lines.push(S[k].name+"  "+chart.label(v)+(S[k].unit?" "+S[k].unit:""))
            }
            let near=chart.keyEvents.find(e=>Math.abs(chart.px(e.time)-x)<6)
            if(near)lines.splice(1,0,near.name)
            ctx.font="12px Arial"
            let bw=Math.max(...lines.map(s=>ctx.measureText(s).width))+20,bh=lines.length*17+10
            let bx=x+12+bw>chart.width-4?x-12-bw:x+12,by=top+8
            ctx.fillStyle=chart.panel;ctx.globalAlpha=0.94;ctx.fillRect(bx,by,bw,bh);ctx.globalAlpha=1
            ctx.strokeStyle=chart.grid;ctx.strokeRect(bx,by,bw,bh)
            for(let i=0;i<lines.length;i++){
                let k=i-1-(near?1:0)
                ctx.fillStyle=i===0||k<0?chart.ink:S[k].color
                ctx.textAlign="left";ctx.fillText(lines[i],bx+10,by+18+i*17)
            }
        }
    }
    MouseArea {
        id: pressArea
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton|Qt.MiddleButton|Qt.RightButton
        property real t: -1
        property bool panning: false
        property real lastX
        cursorShape: panning?Qt.ClosedHandCursor:Qt.CrossCursor
        function update(mx){t=chart.tx(mx);if(chart.seekable)chart.seek(t)}
        onPressed: mouse=>{
            lastX=mouse.x
            panning=mouse.button!==Qt.LeftButton||(mouse.modifiers&Qt.ControlModifier)
            if(panning){t=-1;return}
            chart.unpin();update(mouse.x)
        }
        onReleased: {panning=false;t=-1}
        onPositionChanged: mouse=>{
            if(!pressed)return
            if(panning){
                if(chart.zoomed){let dt=(mouse.x-lastX)/chart.plotW*(chart.ve-chart.vs);chart.setWindow(chart.vs-dt,chart.ve-dt)}
                lastX=mouse.x;return
            }
            update(mouse.x)
        }
        onDoubleClicked: chart.resetZoom()
        onWheel: wheel=>{
            let at=chart.tx(wheel.x),k=Math.pow(1.0015,-wheel.angleDelta.y)
            chart.setWindow(at-(at-chart.vs)*k,at+(chart.ve-at)*k)
        }
    }
    Rectangle {
        visible: chart.zoomed
        anchors.right: parent.right;anchors.top: parent.top;anchors.rightMargin: chart.r;anchors.topMargin: 2
        width: resetText.implicitWidth+16;height: 20;radius: 10
        color: chart.panel;border.color: chart.grid
        Text{id:resetText;anchors.centerIn:parent;text:"Reset zoom  ·  "+(chart.ve-chart.vs).toFixed(1)+" s shown";color:chart.ink;font.pixelSize:11}
        MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:chart.resetZoom()}
    }
}
