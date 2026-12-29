.pragma library
// Flight samples as the host sends them (flightInfo, flightTable): one block of numbers, column after column. Unpacking a
// long flight into an array per row took most of the time and memory of showing it, so everything here reads the block.

// No value is NaN in the block and null outside this file, as in the project file.
class Table {
    // info: {n: rows, cols: recorded columns, width: all columns}. load() fetches the block when it is first read.
    constructor(info,load){
        this.n=info.n;this.cols=info.cols;this.width=info.width||info.cols
        // Hidden from conversions of a flight to a C++ value, which would copy the whole block.
        Object.defineProperties(this,{load:{value:load,writable:true},block:{value:null,writable:true},extents:{value:{}}})
    }
    get data(){
        if(!this.block){
            let b=this.load&&this.load()
            this.load=null
            this.block=new Float64Array(b instanceof ArrayBuffer?b:0)
            if(this.block.length<this.n*this.width)this.n=0   // the flight is gone: its project was closed
        }
        return this.block
    }
    get bytes(){return this.block?this.block.length*8:0}
    get end(){return this.n?this.data[this.n-1]:0}
    at(r,c){return c<this.cols?this.value(r,c):null}
    // The same for any column, also the series behind the recorded ones. Only for a column number the flight itself names:
    // an old flight has fewer recorded columns, and a fixed number would then read a series.
    value(r,c){
        if(!(c>=0&&c<this.width&&r>=0&&r<this.n))return null
        let v=this.data[c*this.n+r]
        return v===v?v:null
    }
    row(r){let out=[];for(let c=0;c<this.cols;c++)out.push(this.at(r,c));return out}
    // The number of rows up to and including time t, and before it.
    upTo(t){const d=this.data;let a=0,b=this.n;while(a<b){let m=(a+b)>>1;if(d[m]<=t)a=m+1;else b=m}return a}
    before(t){const d=this.data;let a=0,b=this.n;while(a<b){let m=(a+b)>>1;if(d[m]<t)a=m+1;else b=m}return a}
    // The row at or before time t (the first one before the start).
    rowAt(t){return Math.max(0,this.upTo(t)-1)}
    // Column c at time t, between the samples around it; null where it has no value.
    mix(c,t){return c<this.cols?this.between(c,t):null}
    // The same for any column (see value).
    between(c,t){
        if(!this.n)return null
        let a=this.upTo(t),i=Math.max(0,a-1),j=Math.min(this.n-1,a),p=this.value(i,c),q=this.value(j,c)
        if(p===null)return null
        let t0=this.data[i],t1=this.data[j]
        if(q===null||t1<=t0)return p
        return p+(q-p)*Math.max(0,Math.min(1,(t-t0)/(t1-t0)))
    }
    // All recorded columns at time t. The compass azimuth (column 7) turns the short way round.
    rowBetween(t){
        let out=[]
        for(let c=0;c<this.cols;c++)out.push(this.between(c,t))
        if(this.n&&this.cols>7){
            const full=2*Math.PI,a=this.upTo(t),i=Math.max(0,a-1),j=Math.min(this.n-1,a),p=this.value(i,7),q=this.value(j,7),t0=this.data[i],t1=this.data[j]
            if(p!==null&&q!==null&&t1>t0&&Math.abs(q-p)>Math.PI)out[7]=p+(q-p-full*Math.round((q-p)/full))*Math.max(0,Math.min(1,(t-t0)/(t1-t0)))
        }
        return out
    }
    // Lowest and highest value of a column over the rows a to b (b excluded); null without values. The whole column is kept.
    extent(c,a=0,b=this.n){
        const whole=a<=0&&b>=this.n
        if(whole&&this.extents[c]!==undefined)return this.extents[c]
        let out=null
        if(c>=0&&c<this.cols){
            const d=this.data,base=c*this.n,to=base+Math.min(b,this.n)
            let lo=Infinity,hi=-Infinity
            for(let i=base+Math.max(0,a);i<to;i++){let v=d[i];if(v<lo)lo=v;if(v>hi)hi=v}
            if(lo<=hi)out=[lo,hi]
        }
        if(whole)this.extents[c]=out
        return out
    }
    // The rows as arrays, each made only when it is read. The window never reads them; tests and conversions do.
    get rows(){
        let out=[],self=this
        out.length=this.n
        Object.setPrototypeOf(out,new Proxy(Array.prototype,{get(t,k){
            let i=typeof k==="string"?Number(k):NaN
            return i>=0&&i<self.n&&Number.isInteger(i)?self.row(i):t[k]
        }}))
        return out
    }
}
const none=new Table({n:0,cols:0,width:0},null)

function own(o,load){
    let t=new Table(o.table,load)
    Object.defineProperty(o,"table",{value:t,enumerable:false})
    o.rows=t.rows
}
// A flight from the text of flightInfo. load(k) fetches the block of the flight (-1) or of its stage k.
function flight(text,load){
    let f=JSON.parse(text)
    own(f,()=>load(-1))
    let stages=f.stages||[]
    for(let k=0;k<stages.length;k++)own(stages[k],()=>load(k))
    return f
}
function bytes(f){return (f.stages||[]).reduce((n,s)=>n+s.table.bytes,f.table.bytes)}

// The rows (a to b, b excluded) a line needs on screen: of every column of the picture, step wide from time t0, the first,
// last, lowest and highest sample in time order, so no peak is lost. The samples beside the lowest and highest stay too:
// they keep the shape of a peak (a sharper corner would be drawn with a longer tip). -1 is a gap, samples without a value.
function visibleRows(T,c,a,b,t0,step){
    const out=[]
    if(!(c>=0&&c<T.cols))return out
    const d=T.data,base=c*T.n
    let i=Math.max(0,a),gap=true
    b=Math.min(b,T.n)
    while(i<b){
        let v=d[base+i]
        if(v!==v){if(!gap){out.push(-1);gap=true}i++;continue}
        const edge=t0+(Math.floor((d[i]-t0)/step)+1)*step,first=i
        let lo=i,hi=i,low=v,high=v
        for(i++;i<b&&d[i]<edge;i++){
            v=d[base+i]
            if(v!==v)break
            if(v<low){low=v;lo=i}else if(v>high){high=v;hi=i}
        }
        const end=i-1
        if(end-first<8)for(let k=first;k<=end;k++)out.push(k)
        else{
            const p=Math.min(lo,hi),q=Math.max(lo,hi)
            let at=first
            out.push(first)
            for(let k=Math.max(first+1,p-1);k<=p+1;k++)out.push(at=k)
            for(let k=Math.max(at+1,q-1);k<=q+1&&k<=end;k++)out.push(at=k)
            if(at<end)out.push(end)
        }
        gap=false
    }
    return out
}

// The path of a flight in a box, as runs of points {phase, X, Y, Z} (-1 to 1). A sample closer than tol to the last one kept
// is left out, except at the ends of a run. Options: from (start time), flat (the track on the ground, of every sample),
// joined (the line goes on across samples without an altitude), phase(row) (what the line that ends at a row belongs to).
function path(T,box,tol,options={}){
    const d=T.data,n=T.n,E=4*n,N=5*n,ground=T.cols>5,flat=!!options.flat,out=[]
    let run=null,had=false,skipped=false,px=0,py=0,pz=0,kx=0,ky=0,kz=0
    const add=(x,y,z)=>{run.X.push(x);run.Y.push(y);run.Z.push(z);kx=x;ky=y;kz=z;skipped=false}
    const finish=()=>{if(run&&skipped)add(px,py,pz);run=null}
    for(let i=options.from>0?T.before(options.from-1e-6):0;i<n;i++){
        const e=ground?d[E+i]:0,m=ground?d[N+i]:0,a=flat?0:d[n+i]
        if(a!==a){if(!options.joined){finish();had=false}continue}
        const x=((e===e?e:0)-box.ce)/box.half,y=((m===m?m:0)-box.cn)/box.half,z=a/box.alt*2-1
        if(had){
            const phase=options.phase?options.phase(i):0
            if(!run||phase!==run.phase){
                finish()
                run={phase:phase,X:[],Y:[],Z:[]};out.push(run)
                add(px,py,pz)
            }
            if(Math.abs(x-kx)+Math.abs(y-ky)+Math.abs(z-kz)>=tol)add(x,y,z)
            else skipped=true
        }
        px=x;py=y;pz=z;had=true
    }
    finish()
    return out
}

// Draws a line through screen points (NaN is a gap) with the pen the context has. The time of one stroke grows with the
// square of what it holds (22,000 samples: 0.6 s; in short strokes: 0.05 s), so the line is drawn in short strokes.
// solid: each begins two pixels early, which keeps the corner between them. A dashed or see-through line would show
// what is drawn twice, so there they only meet, and the dashes carry on.
function draw(ctx,X,Y,solid,dashed){
    let count=0,length=0,done=0,open=false
    ctx.beginPath()
    for(let i=0;i<X.length;i++){
        const x=X[i],y=Y[i]
        if(x!==x){open=false;continue}
        if(!open){ctx.moveTo(x,y);open=true;continue}
        ctx.lineTo(x,y);count++
        length+=dashed?Math.hypot(x-X[i-1],y-Y[i-1]):Math.abs(x-X[i-1])+Math.abs(y-Y[i-1])
        if(count<100&&length<600)continue
        ctx.stroke();ctx.beginPath()
        if(dashed){done+=length;ctx.lineDashOffset=done/ctx.lineWidth}   // Qt counts dashes in line widths
        if(solid){
            const u=x-X[i-1],v=y-Y[i-1],back=Math.min(1,2/Math.hypot(u,v))
            ctx.moveTo(x-u*back,y-v*back);ctx.lineTo(x,y)
        }else ctx.moveTo(x,y)
        count=0;length=0
    }
    ctx.stroke()
    if(dashed)ctx.lineDashOffset=0
}
