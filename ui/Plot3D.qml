import QtQuick
import "flights.js" as Flights
// Flight path in 3D (East, North, Altitude). Drag to orbit, wheel to zoom, double-click to reset,
// hold Shift and press near the path (or press with the right button) to read a point.
// East and North share one scale so the ground track keeps its true shape; altitude has its own.
Item {
    id: plot
    property var table: Flights.none     // samples of the flight (flights.js)
    property var compare: Flights.none
    // Separated stages: [{table, color, name, from}] drawn from their separation time, with their landing point.
    property var paths: []
    property var events: []
    property real time: -1
    property real pin: -1
    property color ink
    property color grid
    property color line
    property color panel: "#22252b"
    property real yaw: -35
    property real pitch: 24
    property real zoom: 1
    property int picked: -1
    property real probe: picked>=0&&picked<main.n ? main.at(picked,0) : pin
    function reset(){yaw=-35;pitch=24;zoom=1}
    function ok(v){return typeof v==="number"&&isFinite(v)}
    // What is drawn. While hidden, the plot reads and paints nothing; it catches up when it is shown.
    property var main: Flights.none
    property var second: Flights.none
    property var legs: []
    function take(){
        if(main!==table){picked=-1;main=visible?table:Flights.none}
        if(second!==compare)second=visible?compare:Flights.none
        if(legs!==paths)legs=visible?paths:[]
    }
    property var box: {
        let e0=0,e1=0,n0=0,n1=0,a1=1
        for(let T of [main,second].concat(legs.map(x=>x.table))){
            let e=T.extent(4),n=T.extent(5),a=T.extent(1)
            if(e){e0=Math.min(e0,e[0]);e1=Math.max(e1,e[1])}
            if(n){n0=Math.min(n0,n[0]);n1=Math.max(n1,n[1])}
            if(a)a1=Math.max(a1,a[1])
        }
        let half=Math.max(1,(e1-e0)/2,(n1-n0)/2)*1.08
        return {ce:(e0+e1)/2,cn:(n0+n1)/2,half:half,alt:a1*1.05}
    }
    // World point to screen: X east, Y north, Z up, each scaled into a unit cube.
    function project(e,n,a){return view((e-box.ce)/box.half,(n-box.cn)/box.half,a/box.alt*2-1)}
    // Point of the unit cube to screen, for the present angles and size.
    property var view: {
        const cy=Math.cos(yaw*Math.PI/180),sy=Math.sin(yaw*Math.PI/180),cp=Math.cos(pitch*Math.PI/180),sp=Math.sin(pitch*Math.PI/180)
        const s=scale3d*zoom,x0=width/2,y0=height*0.5+s*0.25*sp
        return (X,Y,Z)=>{const d=X*sy+Y*cy;return [x0+(X*cy-Y*sy)*s,y0-(Z*cp+d*sp)*s,d]}
    }
    readonly property real scale3d: Math.min(width*0.8,height)*0.36
    // Part of the flight the line that ends at a row belongs to: 0 coast, 1 powered, 2 descent.
    function phases(T){
        let ev=events||[],burn=ev.find(e=>e.name==="Motor burnout"),apo=ev.find(e=>e.name==="Apogee")
        const d=T.data,thrust=T.cols>15?15*T.n:-1,until=burn?burn.time:-Infinity,after=apo?apo.time:Infinity
        // Thrust tells powered flight for every stage; older flights without it fall back to the first burnout.
        return i=>{
            const t=d[i],f=thrust<0?NaN:d[thrust+i]
            return (f===f?f>0.5:t<=until)?1:t>after?2:0
        }
    }
    // The points worth drawing are chosen once for a flight and a size (left out: closer than a third of a pixel to the last
    // one); turning the view only moves them.
    property var kept: null
    function chosen(){
        const level=Math.ceil(Math.log2(Math.max(1,scale3d*zoom)))
        if(!kept||kept.level!==level||kept.box!==box||kept.events!==events){
            const tol=0.33/Math.pow(2,level)
            kept={level:level,box:box,events:events,ground:Flights.path(main,box,tol,{flat:true}),main:Flights.path(main,box,tol,{phase:phases(main)}),
                second:Flights.path(second,box,tol),legs:legs.map(s=>Flights.path(s.table,box,tol,{from:s.from||0,joined:true}))}
        }
        return kept
    }
    function drawRun(ctx,run,solid,dashed){
        const V=view,X=[],Y=[]
        for(let i=0;i<run.X.length;i++){const q=V(run.X[i],run.Y[i],run.Z[i]);X.push(q[0]);Y.push(q[1])}
        Flights.draw(ctx,X,Y,solid,dashed)
    }
    function fmtv(v,n){return ok(v)?v.toFixed(n):"—"}
    // The path is drawn once per view change; the replay clock and the probe only redraw the light marker layer.
    // Nothing paints while the plot is hidden (the replay clock moves every frame), and it repaints when shown.
    function redraw(){if(visible){canvas.requestPaint();marks.requestPaint()}else stale=true}
    function remark(){if(visible)marks.requestPaint();else stale=true}
    property bool stale:false
    onVisibleChanged:{take();if(visible&&stale){stale=false;redraw()}}
    onTableChanged:take()
    onCompareChanged:take()
    onPathsChanged:take()
    onBoxChanged:redraw()
    onEventsChanged:redraw()
    onYawChanged:redraw()
    onPitchChanged:redraw()
    onZoomChanged:redraw()
    onTimeChanged:remark()
    onProbeChanged:remark()
    onWidthChanged:redraw()
    onHeightChanged:redraw()
    onInkChanged:redraw()
    Canvas {
        id: canvas
        anchors.fill: parent
        onPaint: {
            let ctx=getContext("2d");ctx.reset()
            if(plot.width<120||plot.height<80)return
            const P=plot.project,b=plot.box
            ctx.font="11px Arial";ctx.lineWidth=1
            // Ground grid and the three axes, with their extents.
            let e0=b.ce-b.half,e1=b.ce+b.half,n0=b.cn-b.half,n1=b.cn+b.half
            ctx.strokeStyle=plot.grid
            for(let i=0;i<=4;i++){
                let e=e0+(e1-e0)*i/4,n=n0+(n1-n0)*i/4
                let a=P(e,n0,0),c=P(e,n1,0);ctx.beginPath();ctx.moveTo(a[0],a[1]);ctx.lineTo(c[0],c[1]);ctx.stroke()
                a=P(e0,n,0);c=P(e1,n,0);ctx.beginPath();ctx.moveTo(a[0],a[1]);ctx.lineTo(c[0],c[1]);ctx.stroke()
            }
            let corner=P(e0,n0,0),topc=P(e0,n0,b.alt)
            ctx.strokeStyle=plot.ink;ctx.globalAlpha=0.6
            ctx.beginPath();ctx.moveTo(corner[0],corner[1]);ctx.lineTo(topc[0],topc[1]);ctx.stroke();ctx.globalAlpha=1
            ctx.fillStyle=plot.ink;ctx.textAlign="right"
            for(let i=0;i<=4;i++){let q=P(e0,n0,b.alt*i/4);ctx.fillText((b.alt*i/4).toFixed(0)+" m",q[0]-6,q[1]+4)}
            let le=P(e1,n0,0),ln=P(e0,n1,0)
            ctx.textAlign="center"
            ctx.fillText("East "+e1.toFixed(0)+" m",le[0],le[1]+16)
            ctx.fillText("North "+n1.toFixed(0)+" m",ln[0],ln[1]+16)
            ctx.fillText("Altitude",topc[0],topc[1]-10)
            // Compare flight, ground track shadow, then the path coloured by phase.
            const K=plot.chosen(),R=plot.main,at=(T,r,low)=>P(T.at(r,4)||0,T.at(r,5)||0,Math.max(low,T.at(r,1)||0))
            // Both are faint: mixed with the background here, since a see-through line would get darker where its pieces cross.
            ctx.strokeStyle=Qt.tint(plot.panel,Qt.alpha("#f39856",0.6));ctx.setLineDash([6,4])
            for(let run of K.second)plot.drawRun(ctx,run,false,true)
            ctx.setLineDash([]);ctx.strokeStyle=Qt.tint(plot.panel,Qt.alpha(plot.ink,0.25))
            for(let run of K.ground)plot.drawRun(ctx,run,true,false)
            ctx.lineWidth=2.4
            for(let run of K.main){ctx.strokeStyle=[plot.line,"#f08a3c","#3fb68b"][run.phase];plot.drawRun(ctx,run,true,false)}
            // Spent stages after they separate, each to its landing point.
            plot.legs.forEach((s,k)=>{
                ctx.strokeStyle=s.color;ctx.lineWidth=1.8
                for(let run of K.legs[k])plot.drawRun(ctx,run,true,false)
                if(s.table.n){let q=at(s.table,s.table.n-1,0);ctx.fillStyle=s.color;ctx.beginPath();ctx.arc(q[0],q[1],3.5,0,Math.PI*2);ctx.fill();ctx.textAlign="left";ctx.fillText(s.name+" lands",q[0]+7,q[1]+12)}
            })
            ctx.lineWidth=1
            // Event markers.
            const names={"Motor burnout":"Burnout","Apogee":"Apogee","Recovery device deployment":"Deploy","Ground hit":"Landing","Launch rod clearance":"Off rod"}
            let seen={}
            for(let e of plot.events||[]){
                let n=names[e.name];if(!n||seen[n]||!R.n)continue;seen[n]=1
                let q=at(R,R.rowAt(e.time),-Infinity)
                ctx.fillStyle=plot.ink;ctx.beginPath();ctx.arc(q[0],q[1],3.5,0,Math.PI*2);ctx.fill()
                ctx.textAlign="left";ctx.fillText(n,q[0]+7,q[1]-5)
            }
            // Legend.
            ctx.textAlign="left"
            let lx=10
            for(let item of [["Powered","#f08a3c"],["Coast",plot.line],["Descent","#3fb68b"]].concat(plot.legs.map(s=>[s.name,s.color]))){
                ctx.fillStyle=item[1];ctx.fillRect(lx,10,14,4);ctx.fillStyle=plot.ink;ctx.fillText(item[0],lx+19,15);lx+=ctx.measureText(item[0]).width+36
            }
        }
    }
    Canvas {
        id: marks
        anchors.fill: parent
        onPaint: {
            let ctx=getContext("2d");ctx.reset()
            if(plot.width<120||plot.height<80)return
            const P=plot.project
            let R=plot.main
            ctx.font="11px Arial";ctx.lineWidth=1
            // Replay clock and the point being read.
            for(let t of [plot.time,plot.probe]){
                if(!(t>=0)||!R.n)continue
                let r=R.rowBetween(t),q=P(r[4]||0,r[5]||0,r[1]||0),g=P(r[4]||0,r[5]||0,0)
                ctx.strokeStyle=plot.ink;ctx.globalAlpha=0.5;ctx.setLineDash([3,3])
                ctx.beginPath();ctx.moveTo(q[0],q[1]);ctx.lineTo(g[0],g[1]);ctx.stroke();ctx.setLineDash([]);ctx.globalAlpha=1
                ctx.fillStyle="#ffffff";ctx.strokeStyle=plot.line;ctx.lineWidth=2
                ctx.beginPath();ctx.arc(q[0],q[1],5,0,Math.PI*2);ctx.fill();ctx.stroke();ctx.lineWidth=1
                if(t!==plot.probe)continue
                let lines=[r[0].toFixed(2)+" s","Altitude  "+plot.fmtv(r[1],1)+" m","East  "+plot.fmtv(r[4],1)+" m","North  "+plot.fmtv(r[5],1)+" m","Speed  "+plot.fmtv(r[2],1)+" m/s"]
                ctx.font="12px Arial"
                let bw=Math.max(...lines.map(s=>ctx.measureText(s).width))+20,bh=lines.length*17+10
                let bx=q[0]+14+bw>plot.width?q[0]-14-bw:q[0]+14,by=Math.max(4,Math.min(plot.height-bh-4,q[1]-bh/2))
                ctx.fillStyle=plot.panel;ctx.globalAlpha=0.94;ctx.fillRect(bx,by,bw,bh);ctx.globalAlpha=1
                ctx.strokeStyle=plot.grid;ctx.strokeRect(bx,by,bw,bh)
                ctx.fillStyle=plot.ink;ctx.textAlign="left"
                for(let i=0;i<lines.length;i++)ctx.fillText(lines[i],bx+10,by+18+i*17)
                ctx.font="11px Arial"
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton|Qt.RightButton
        property point prev
        property bool reading: false
        cursorShape: reading?Qt.CrossCursor:pressed?Qt.ClosedHandCursor:Qt.OpenHandCursor
        // Looks through every sample, also the ones the drawn line leaves out.
        function pick(mx,my){
            const T=plot.main,d=T.data,n=T.n,b=plot.box,V=plot.view
            let best=-1,bd=900
            for(let i=0;i<n;i++){
                const a=d[n+i];if(a!==a)continue
                const q=V(((d[4*n+i]||0)-b.ce)/b.half,((d[5*n+i]||0)-b.cn)/b.half,a/b.alt*2-1),x=q[0]-mx,y=q[1]-my
                if(x*x+y*y<bd){bd=x*x+y*y;best=i}
            }
            plot.picked=best
        }
        onPressed: mouse=>{
            prev=Qt.point(mouse.x,mouse.y)
            reading=mouse.button===Qt.RightButton||(mouse.modifiers&Qt.ShiftModifier)
            if(reading)pick(mouse.x,mouse.y);else plot.picked=-1
        }
        onReleased:{reading=false;plot.picked=-1}
        onPositionChanged: mouse=>{
            if(!pressed)return
            if(reading){pick(mouse.x,mouse.y);return}
            plot.yaw+=(mouse.x-prev.x)*0.5
            plot.pitch=Math.max(-5,Math.min(89,plot.pitch+(mouse.y-prev.y)*0.4))
            prev=Qt.point(mouse.x,mouse.y)
        }
        onDoubleClicked: plot.reset()
        onWheel: wheel=>plot.zoom=Math.max(0.4,Math.min(6,plot.zoom*Math.pow(1.0012,wheel.angleDelta.y)))
    }
}
