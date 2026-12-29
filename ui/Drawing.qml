import QtQuick
import QtQuick.Controls

Item {
    id: drawing
    property var parts:[]
    // Thrust vector control: per gimbal its pivot, motor, nozzle, limit and nozzle direction (see Main.qml).
    property var gimbals:[]
    property var summary:({})
    property int selected:0
    property bool rear:false
    property real unit:1
    property string unitName:"mm"
    property bool markers:true
    property real launchCg:NaN
    property bool hold:false
    property var held:null
    property color paper:"#f5f8fc"
    property color ink:"#213047"
    readonly property bool night:paper.hslLightness<0.5
    property color faint:"#879eb6"
    property color grid:"#d7e2ee"
    property color highlight:"#1472ca"
    property real angle:0
    property real zoom:1
    property real panX:0
    property real panY:0
    property var bounds:{
        let low=0,high=0,radius=0
        for(let p of parts)for(let pos of p.instances||[]){
            const offset=Math.hypot(pos[1],pos[2])
            for(let pair of p.profile||p.outline||[]){
                low=Math.min(low,pos[0]+pair[0])
                high=Math.max(high,pos[0]+pair[0])
                radius=Math.max(radius,offset+Math.abs(pair[1]))
            }
        }
        return {start:low*1000,end:high*1000,span:1000*(high-low),radius:radius*1000}
    }
    // While a value is being dragged the framing stays put, so the part visibly grows instead of the view re-fitting.
    onHoldChanged:held=hold?Object.assign({},bounds):null
    property var frame:hold&&held?held:bounds
    property real scaleFactor:zoom*Math.max(0.01,Math.min((width-94)/(rear?Math.max(10,frame.radius*2):frame.span||1000),(height-94)/Math.max(10,2*frame.radius)))
    signal picked(int index)
    clip:true
    function fit(){zoom=1;panX=0;panY=0}
    function reset(){fit();angle=0}
    // Only while it is on screen: a drag in the 3D view changes the parts all the time. When shown again it paints once,
    // before the first frame that shows it.
    function repaint(){if(visible)sheet.requestPaint()}
    onScaleFactorChanged:repaint()
    onPanXChanged:repaint()
    onPanYChanged:repaint()
    onSelectedChanged:repaint()
    onAngleChanged:repaint()
    onPartsChanged:repaint()
    onGimbalsChanged:repaint()
    onSummaryChanged:repaint()
    onRearChanged:{fit();repaint()}
    onMarkersChanged:repaint()
    onUnitChanged:repaint()
    onLaunchCgChanged:repaint()
    onPaperChanged:repaint()
    onVisibleChanged:repaint()
    Canvas {
        id:sheet
        anchors.fill:parent
        property var shapes:[]
        onWidthChanged:drawing.repaint()
        onHeightChanged:drawing.repaint()
        onPaint:{
            if(width<=0||height<=0||!drawing.visible)return
            let ctx=getContext("2d")
            ctx.reset()
            ctx.fillStyle=drawing.paper
            ctx.fillRect(0,0,width,height)
            let s=drawing.scaleFactor, rad=angle*Math.PI/180, cs=Math.cos(rad), sn=Math.sin(rad)
            let x0=(width+32)/2+panX-(rear?0:(frame.span?(frame.start+frame.end)*s/2:500*s))
            let y0=height/2+10+panY
            let target=68/(s*unit)
            let base=Math.pow(10,Math.floor(Math.log10(target)))
            let tick=base*(target/base<=2?2:target/base<=5?5:10)
            let step=tick*unit*s
            // Arial by name: it is what "sans-serif" gives on Windows, but asking for that searches every font first (0.25 s).
            ctx.font="11px Arial"
            function line(x,y,u,v,color,w){
                ctx.strokeStyle=color;ctx.lineWidth=w||1
                ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(u,v);ctx.stroke()
            }
            ctx.fillStyle=ink;ctx.textAlign="center"
            for(let i=Math.ceil((38-x0)/step);x0+i*step<width;i++){
                let x=x0+i*step
                line(x,22,x,height,grid)
                ctx.fillText(String(Number((i*tick).toFixed(4))),x,16)
                for(let k=0;k<10;k++)line(x+k*step/10,29,x+k*step/10,k===0?20:25,faint)
            }
            ctx.textAlign="right"
            for(let i=Math.ceil((32-y0)/step);y0+i*step<height;i++){
                let y=y0+i*step
                line(34,y,width,y,grid)
                ctx.fillText(String(Number((-i*tick).toFixed(3))),30,y+4)
            }
            ctx.fillText(unitName,26,16)
            line(34,28,width,28,faint);line(34,28,34,height,faint)
            ctx.save();ctx.beginPath();ctx.rect(35,29,width-35,height-29);ctx.clip()
            ctx.setLineDash([8,6]);line(34,y0,width,y0,faint)
            if(rear)line(x0,29,x0,height,faint)
            ctx.setLineDash([])
            let all=[]
            for(let i=0;i<parts.length;i++){
                let p=parts[i]
                if(p.gimballed&&gimbals.length)continue   // drawn swung about its pivot below
                for(let pos of p.instances||[]){
                    let x=x0+pos[0]*s*1000
                    let y=y0-(pos[1]*cs-pos[2]*sn)*s*1000
                    let z=(pos[1]*sn+pos[2]*cs)*s*1000
                    let poly=[]
                    if(p.profile){
                        if(rear){
                            let r=0
                            for(let pair of p.profile)r=Math.max(r,pair[1]*s*1000)
                            for(let k=0;k<64;k++)poly.push([x0+z+r*Math.cos(k*Math.PI/32),y+r*Math.sin(k*Math.PI/32)])
                        }else{
                            for(let pair of p.profile)poly.push([x+pair[0]*s*1000,y-pair[1]*s*1000])
                            for(let k=p.profile.length-1;k>=0;k--){
                                let pair=p.profile[k];poly.push([x+pair[0]*s*1000,y+pair[1]*s*1000])
                            }
                        }
                    }else if(p.outline){
                        let a=pos[3]+rad,c=Math.cos(a),d=Math.sin(a)
                        let half=Math.max(0.8,p.width*s*500)
                        if(rear){
                            let span=Math.max(...p.outline.map(v=>v[1]))*s*1000
                            for(let pt of [[0,-half],[span,-half],[span,half],[0,half]])
                                poly.push([x0+z+d*pt[0]+c*pt[1],y-c*pt[0]+d*pt[1]])
                        }else{
                            for(let pair of p.outline)poly.push([x+pair[0]*s*1000,y-pair[1]*s*1000*c])
                        }
                    }
                    if(poly.length)all.push({points:poly,index:p.owner??i,depth:z+(p.motor?0.01:0),inside:p.inside,look:p.look,motor:p.motor,label:p.label,cx:x+((p.profile?.[p.profile.length-1]?.[0]||0)/2)*s*1000,cy:y})
                }
            }
            // Gimballed motor and nozzle, turned about the pivot by the in-plane part of the nozzle direction.
            let S=s*1000,swing=[]
            if(!rear)for(let g of gimbals){
                let lat=g.dir[0]*cs-g.dir[2]*sn,beta=Math.atan2(lat,g.dir[1]),cb=Math.cos(beta),sb=Math.sin(beta)
                let at=(ax,r)=>{let d=ax-g.pivot,f=-d*cb-r*sb,l=-d*sb+r*cb;return [x0+(g.pivot-f)*S,y0-l*S]}
                let box=(a,b,r0,r1)=>[at(a,r0),at(b,r1),at(b,-r1),at(a,-r0)]
                if(g.motor)all.push({points:box(g.motor.a,g.motor.a+g.motor.L,g.motor.r,g.motor.r),index:g.mount,depth:0.01,inside:true,motor:true,label:g.motor.label,
                    cx:at(g.motor.a+g.motor.L/2,0)[0],cy:at(g.motor.a+g.motor.L/2,0)[1]})
                let n=g.nozzle
                all.push({points:box(n.a,n.a+n.len,n.r0,n.r1),index:g.owner,depth:0.02,look:{color:"#5b6472",line:"solid",opacity:1}})
                swing.push({g:g,exit:at(n.a+n.len,0),reach:(n.a+n.len-g.pivot)*1.35})
            }
            all.sort((a,b)=>(a.index===selected?1:0)-(b.index===selected?1:0)||a.depth-b.depth)
            for(let shape of all){
                ctx.beginPath()
                for(let pt of shape.points)ctx.lineTo(pt[0],pt[1])
                ctx.closePath()
                let on=shape.index===selected, look=shape.look||{}
                let fill=shape.motor?"#d9e8742c":look.color?"#"+Math.round(255*(0.25+0.55*(look.opacity??1))).toString(16).padStart(2,"0")+String(look.color).slice(1):shape.inside?"#18e3ad62":"#12719dc4"
                ctx.fillStyle=on&&!look.color&&!shape.motor?"#4051afff":fill
                ctx.fill();ctx.strokeStyle=on?highlight:shape.motor?"#e8742c":look.color?Qt.darker(look.color,1.25):shape.inside?faint:ink
                ctx.lineWidth=on?2.6:1.45
                if(look.line==="dashed"||(shape.inside&&!shape.motor&&!look.line))ctx.setLineDash([5,3])
                else if(look.line==="dotted")ctx.setLineDash([1.5,3])
                ctx.stroke();ctx.setLineDash([])
                if(shape.motor&&shape.label&&!rear){
                    ctx.fillStyle="#2a1405";ctx.textAlign="center";ctx.font="bold 11px Arial"
                    ctx.fillText(shape.label,shape.cx,shape.cy+4);ctx.font="11px Arial"
                }
            }
            shapes=all
            for(let w of swing){
                let g=w.g,px=x0+g.pivot*S,m=g.maxAngle*Math.PI/180,R=Math.max(w.reach*S,18)
                if(g.range){
                    // Range of motion: every thrust line the gimbal can reach passes through the pivot within ±limit.
                    ctx.beginPath();ctx.moveTo(px,y0);ctx.arc(px,y0,R,-m,m);ctx.closePath()
                    ctx.fillStyle="#2ae8742c";ctx.fill()
                    ctx.setLineDash([4,3]);ctx.strokeStyle="#e8742c";ctx.lineWidth=1.2;ctx.stroke();ctx.setLineDash([])
                    ctx.fillStyle="#e8742c";ctx.textAlign="left";ctx.font="10px Arial"
                    ctx.fillText("±"+Number(g.maxAngle.toFixed(1))+"°",px+R*Math.cos(m)+4,y0+R*Math.sin(m)+4)
                }
                if(markers){
                    // Thrust along the nozzle axis, through the pivot.
                    let ex=w.exit,dx=px-ex[0],dy=y0-ex[1],len=Math.hypot(dx,dy)||1,ux=dx/len,uy=dy/len
                    let tx=px+ux*Math.min(28,len*0.6),ty=y0+uy*Math.min(28,len*0.6)
                    line(ex[0],ex[1],tx,ty,"#d84315",2)
                    ctx.fillStyle="#d84315";ctx.beginPath();ctx.moveTo(tx+ux*8,ty+uy*8);ctx.lineTo(tx-uy*4,ty+ux*4);ctx.lineTo(tx+uy*4,ty-ux*4);ctx.closePath();ctx.fill()
                }
                ctx.strokeStyle=ink;ctx.lineWidth=1.4;ctx.fillStyle=paper
                ctx.beginPath();ctx.arc(px,y0,4.5,0,Math.PI*2);ctx.fill();ctx.stroke()
                line(px-7,y0,px+7,y0,ink,1);line(px,y0-7,px,y0+7,ink,1)
            }
            if(markers&&!rear){
                // Both points sit on the rocket axis: CG as the quartered balance symbol, CP as a ringed dot.
                let cg=isFinite(launchCg)?launchCg:summary.cg
                let r=7
                if(typeof cg==="number"){
                    let x=x0+cg*s
                    ctx.fillStyle="#ffffff";ctx.beginPath();ctx.arc(x,y0,r,0,Math.PI*2);ctx.fill()
                    ctx.fillStyle="#1f6fe5"
                    for(let q of [0,2]){ctx.beginPath();ctx.moveTo(x,y0);ctx.arc(x,y0,r,q*Math.PI/2,(q+1)*Math.PI/2);ctx.closePath();ctx.fill()}
                    ctx.strokeStyle="#1f6fe5";ctx.lineWidth=1.6;ctx.beginPath();ctx.arc(x,y0,r,0,Math.PI*2);ctx.stroke()
                    ctx.textAlign="center";ctx.font="bold 11px Arial"
                    ctx.strokeStyle=paper;ctx.lineWidth=3;ctx.strokeText("CG",x,y0-r-6)
                    ctx.fillStyle=night?"#8ab6ff":"#1f6fe5";ctx.fillText("CG",x,y0-r-6)
                }
                if(typeof summary.cp==="number"){
                    let x=x0+summary.cp*s
                    ctx.fillStyle="#ffffff";ctx.beginPath();ctx.arc(x,y0,r,0,Math.PI*2);ctx.fill()
                    ctx.strokeStyle="#e0452b";ctx.lineWidth=2;ctx.beginPath();ctx.arc(x,y0,r,0,Math.PI*2);ctx.stroke()
                    ctx.fillStyle="#e0452b";ctx.beginPath();ctx.arc(x,y0,2.6,0,Math.PI*2);ctx.fill()
                    ctx.textAlign="center";ctx.font="bold 11px Arial"
                    ctx.strokeStyle=paper;ctx.lineWidth=3;ctx.strokeText("CP",x,y0+r+14)
                    ctx.fillStyle=night?"#ff9a86":"#e0452b";ctx.fillText("CP",x,y0+r+14)
                }
                ctx.font="11px Arial"
            }
            ctx.restore()
        }
        function pick(x,y){
            for(let k=shapes.length-1;k>=0;k--){
                let points=shapes[k].points,inside=false
                for(let i=0,j=points.length-1;i<points.length;j=i++){
                    let a=points[i],b=points[j]
                    if((a[1]>y)!==(b[1]>y) && x<(b[0]-a[0])*(y-a[1])/(b[1]-a[1])+a[0])inside=!inside
                }
                if(inside){drawing.picked(shapes[k].index);return}
            }
        }
    }
    MouseArea{
        anchors.fill:parent
        acceptedButtons:Qt.LeftButton|Qt.RightButton|Qt.MiddleButton
        property point prev
        property bool moved
        property bool panning:false
        cursorShape:panning?Qt.ClosedHandCursor:Qt.ArrowCursor
        onPressed:m=>{prev=Qt.point(m.x,m.y);moved=false;panning=m.button!==Qt.LeftButton||(m.modifiers&Qt.ControlModifier)}
        onReleased:panning=false
        onPositionChanged:m=>{
            let dx=m.x-prev.x,dy=m.y-prev.y
            if(!moved && Math.hypot(dx,dy)<3)return
            moved=true
            if(panning){panX+=dx;panY+=dy}
            else angle=((angle+dy+dx+540)%360)-180
            prev=Qt.point(m.x,m.y)
        }
        onClicked:m=>{if(!moved)sheet.pick(m.x,m.y)}
        onWheel:w=>zoom=Math.max(0.1,Math.min(24,zoom*Math.pow(1.001,w.angleDelta.y)))
        onDoubleClicked:drawing.fit()
    }
}
