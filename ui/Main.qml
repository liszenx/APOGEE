import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtCore
import "flights.js" as Flights

ApplicationWindow {
    id: win
    visible: true
    width: Math.min(1440,Screen.desktopAvailableWidth)
    height: Math.min(900,Screen.desktopAvailableHeight-40)
    minimumWidth: 960
    minimumHeight: 640
    // A saved document and the rocket inside it may have different names.
    readonly property string projectName:{
        if(core.path)return core.path.split(/[\\/]/).pop().replace(/\.(apogee|aerion)$/i,"")
        if(doc.blank&&(!doc.title||doc.title==="Untitled rocket"))return "Untitled"
        return doc.title||"Workspace"
    }
    title:(core.dirty?"•  ":"")+projectName+"  —  APOGEE"
    font.family: "Segoe UI"
    font.pixelSize: 14
    Settings {
        id: prefs
        property int theme: 3            // 0 Dark, 1 Light, 2 System, 3 Studio dark
        property int darkTheme: 3        // the dark theme the sun/moon button returns to
        property bool studioOffered: false
        property bool inch: false
        property string lengthUnit: "mm"
        property string massUnit: "g"
        property bool masses: true
        property bool reduced: false
        property string closedGroups: "Fin tabs,Override,Shoulder"
        property real replayScene: 330
        // Workspaces whose ribbon is expanded. Results and Replay start collapsed to their tabs, for graph room.
        property string ribbonPages: "0,1,4"
        property bool browser: true
        property bool props: true
        // Recent projects, newest first: [{path, opened}] as JSON. The welcome window opens at startup unless turned off.
        property string recent: "[]"
        property bool welcome: true
        // Motor files the user imported, as [{name, source(base64)}], offered again in every session.
        property string userMotors: "[]"
        // Advanced TVC groups start folded once, also for settings saved before TVC existed.
        property bool tvcGroups: false
        // Exhaust plume in Replay: 0 off, 1 low, 2 medium, 3 high; adaptive lowers it when frames run slow.
        property int plume: 2
        property bool plumeAdaptive: true
    }

    // ---------- Theme ----------
    // Dark: neutral charcoal with lighter work surfaces. Light: white panels on cool grey with dark text and strong outlines.
    // Studio dark: Blender-like neutral greys, blue for what is selected, no colour cast around the model.
    readonly property bool studio: prefs.theme===3
    readonly property bool dark: studio || prefs.theme===0 || (prefs.theme===2 && Qt.styleHints.colorScheme===Qt.Dark)
    readonly property color bg: studio?"#13161b":dark?"#0b0f17":"#e6eaf1"
    readonly property color pane: studio?"#232830":dark?"#141a26":"#ffffff"
    readonly property color raised: studio?"#343c48":dark?"#1c2333":"#eef2f8"
    readonly property color edge: studio?"#353e4b":dark?"#262f42":"#d3dae5"
    readonly property color line: studio?"#485464":dark?"#4a556b":"#97a3b6"
    readonly property color field: studio?"#191e25":dark?"#0f141f":"#ffffff"
    readonly property color ink: studio?"#eff3fa":dark?"#e8ecf3":"#0f1729"
    readonly property color sub: studio?"#b1bdcd":dark?"#98a2b5":"#4b5669"
    readonly property color blue: studio?"#87c4ff":dark?"#86a8ff":"#2d56d8"
    readonly property color accent: studio?"#326fcb":dark?"#4f74f7":"#3b6cf6"
    readonly property color accent2: studio?"#275cba":dark?"#8b5cf6":"#7c4dee"
    readonly property color accentInk: "#ffffff"
    readonly property color selBg: studio?"#244875":dark?"#1e2d58":"#dde6fd"
    readonly property color caution: studio?"#ffb454":dark?"#ffb169":"#9a4300"
    readonly property color danger: studio?"#ff8178":dark?"#ff7b72":"#b42318"
    readonly property color good: studio?"#63d297":dark?"#4cd49a":"#13804f"
    // Window chrome (top bar, ribbon, status bar) and the workspace rail, which stays dark in both modes like the logo.
    readonly property color chrome: studio?"#1c2129":dark?"#10151f":"#ffffff"
    readonly property color railBg: studio?"#13161b":dark?"#06080c":"#0f1729"
    color:bg
    palette.window:pane
    palette.windowText:ink
    palette.base:field
    palette.alternateBase:raised
    palette.text:ink
    palette.button:raised
    palette.buttonText:ink
    palette.highlight:accent
    palette.highlightedText:accentInk
    palette.placeholderText:sub
    palette.light:raised
    palette.midlight:edge
    palette.mid:edge
    palette.dark:line
    palette.shadow:"#000000"
    palette.toolTipBase:raised
    palette.toolTipText:ink

    // ---------- State ----------
    property int viewMode:0
    property string pendingKey:""
    property bool adding:true
    // Layout: F11 hides the ribbon and side panels; the ribbon tab is kept per workspace.
    property bool focusMode:false
    property int designTab:0
    property int simTab:0
    readonly property var ribbonTabs:page===0?["Model","Stages","View"]:page===1?["Flight"]:page===2?["Flights","Monte Carlo","Compare","Optimize"]:page===3?["Replay"]:["Library"]
    readonly property int ribbonTab:page===0?designTab:page===2?shownResult:0
    readonly property bool ribbonOpen:prefs.ribbonPages.split(",").includes(String(page))
    function setRibbonOpen(open){
        let pages=prefs.ribbonPages.split(",").filter(x=>x!==""&&x!==String(page))
        if(open)pages.push(String(page))
        prefs.ribbonPages=pages.sort().join(",")
    }
    function chooseRibbonTab(i){
        // The active tab folds the ribbon away or back; another Design tab opens it; Results tabs switch the view only.
        if(ribbonTab===i)setRibbonOpen(!ribbonOpen)
        else if(page===0)setRibbonOpen(true)
        if(page===0)designTab=i
        else if(page===2&&[records.length>0,!!study,!!comparison,!!optimum][i])resultView=i
    }
    property var presets:[]
    property var hiddenBranches:({})
    property int modals:0
    property string notice:""
    property string toastText:""
    readonly property var groups:[
        ["Assembly",["AxialStage","ParallelStage","PodSet"]],
        ["Body & fins",["NoseCone","BodyTube","Transition","TrapezoidFinSet","EllipticalFinSet","FreeformFinSet","TubeFinSet","LaunchLug","RailButton"]],
        ["Internal",["InnerTube","TubeCoupler","CenteringRing","Bulkhead","EngineBlock","TvcMount"]],
        ["Recovery & payload",["Parachute","Streamer","ShockCord","MassComponent"]]]
    readonly property var labels:({AxialStage:"Stage",ParallelStage:"Boosters",PodSet:"Pods",TrapezoidFinSet:"Trapezoidal fins",EllipticalFinSet:"Elliptical fins",FreeformFinSet:"Freeform fins",TubeFinSet:"Tube fins",MassComponent:"Mass",TvcMount:"TVC mount"})
    readonly property var groupOrder:["TVC · Basic","TVC · Flight controller","TVC · Nozzle and motor (advanced)","TVC · Actuator (advanced)","General","Shoulder","Fin tabs","Packed size","Motor mount","Placement","Override"]
    readonly property var shapeHints:({CONICAL:"Straight-sided cone. Simple to build.",OGIVE:"Tangent ogive. The common, efficient choice.",ELLIPSOID:"Half ellipse. Blunt; good at low speed.",POWER:"Power series. Parameter 1 is a cone; lower values are blunter.",PARABOLIC:"Parabolic series. Parameter 0 is a cone, 1 a full parabola.",HAACK:"Haack series. Parameter 0 is Von Kármán (LD-Haack); 0.333 is LV-Haack."})
    function nameOf(kind){return labels[kind]||String(kind||"").replace(/([a-z])([A-Z])/g,"$1 $2")}
    function byKey(k){return parts.find(p=>p.key===k)}
    function folded(p){
        while(p?.parent){if(hiddenBranches[p.parent])return true;p=byKey(p.parent)}
        return false
    }
    function toggle(p){let h=Object.assign({},hiddenBranches);h[p.key]=!h[p.key];hiddenBranches=h}
    function setTheme(i){if(i===0||i===3)prefs.darkTheme=i;prefs.theme=i}
    readonly property var lengthUnits:({mm:1,cm:10,m:1000,"in":25.4})
    readonly property var massUnits:({g:1,kg:1000,oz:28.349523125})
    readonly property real lenScale:lengthUnits[prefs.lengthUnit]||1
    readonly property real massScale:massUnits[prefs.massUnit]||1
    function lenText(v,n){return typeof v==="number"&&isFinite(v)?fmt(v/lenScale,n??({mm:1,cm:2,m:3,"in":2})[prefs.lengthUnit])+" "+prefs.lengthUnit:"—"}
    function massText(v){return typeof v==="number"&&isFinite(v)?fmt(v/massScale,({g:1,kg:3,oz:2})[prefs.massUnit])+" "+prefs.massUnit:"—"}
    // Stability margin in calibers: distance from CG to CP divided by the reference diameter.
    function stabilityState(c){
        if(typeof c!=="number"||!isFinite(c))return {text:"—",color:sub,note:"Add body parts and fins to estimate stability."}
        if(c<0&&activeControl)return {text:"Passively unstable · active control",color:caution,note:"CP is ahead of CG, so only the enabled TVC can hold the attitude, and only while its motor burns. Whether it holds is decided by the flight: see the Thrust vector control card in Results."}
        if(c<0)return {text:"Unstable",color:danger,note:"CP is ahead of CG. Add fin area or nose weight."}
        if(c<1)return {text:"Marginal",color:caution,note:"Below 1 cal. Most designers aim for 1 to 2 cal."}
        if(c<=2.5)return {text:"Stable",color:good,note:"Within the usual 1 to 2.5 cal range."}
        return {text:"Overstable",color:caution,note:"Above 2.5 cal. The rocket may weathercock into the wind."}
    }
    function toast(msg){toastText=msg;toastTimer.restart()}
    // TVC hardware classes: realistic sets of actuator, gimbal and flight-computer values (not specific products).
    readonly property var tvcPresets:[
        {name:"Hobby servo",tag:"budget",about:"Standard RC servos on a printed gimbal: ±5°, 200°/s, 20 ms lag, some slop. Good for light, stable-ish rockets.",
         v:{tvcMaxAngle:5,tvcMaxRate:200,tvcTau:20,tvcLatency:10,tvcTorque:0.18,tvcDeadband:0.1,tvcBacklash:0.2,tvcResolution:0.1,tvcRate:100,tvcControl:"AUTOMATIC",tvcBandwidth:10,tvcDamping:0.7}},
        {name:"Fast response",tag:"default",about:"Coreless digital servos, short stiff linkage, 400 Hz computer: reacts quickly to gusts and holds tight. ±6°, 600°/s, 6 ms lag.",
         v:{tvcMaxAngle:6,tvcMaxRate:600,tvcTau:6,tvcLatency:3,tvcTorque:0.35,tvcDeadband:0.03,tvcBacklash:0.05,tvcResolution:0.03,tvcRate:400,tvcControl:"AUTOMATIC",tvcBandwidth:18,tvcDamping:0.7}},
        {name:"High torque",tag:"authority",about:"Strong metal-gear servos on a large gimbal and a 250 Hz computer: ±10° and 4 N·m for heavy or strongly unstable rockets. 350°/s, 12 ms lag.",
         v:{tvcMaxAngle:10,tvcMaxRate:350,tvcTau:12,tvcLatency:4,tvcTorque:4,tvcDeadband:0.05,tvcBacklash:0.05,tvcResolution:0.05,tvcRate:250,tvcControl:"AUTOMATIC",tvcBandwidth:14,tvcDamping:0.8}},
        {name:"Fine precision",tag:"smooth",about:"Low-slop gimbal with fine steps: small ±3° range, almost no deadband or backlash, well damped. For straight, smooth climbs of rockets that are stable or only mildly unstable.",
         v:{tvcMaxAngle:3,tvcMaxRate:150,tvcTau:12,tvcLatency:4,tvcTorque:0.4,tvcDeadband:0.01,tvcBacklash:0.01,tvcResolution:0.01,tvcRate:250,tvcControl:"AUTOMATIC",tvcBandwidth:8,tvcDamping:1}},
        {name:"Ideal actuator",tag:"reference",about:"No lag, slop, steps or torque limit; ±10°, 1 kHz. Not buildable: use it to see whether a design is controllable at all before blaming the hardware.",
         v:{tvcMaxAngle:10,tvcMaxRate:1000,tvcTau:0,tvcLatency:0,tvcTorque:100,tvcDeadband:0,tvcBacklash:0,tvcResolution:0,tvcRate:1000,tvcControl:"AUTOMATIC",tvcBandwidth:15,tvcDamping:0.7}}]
    function tvcPresetName(p){
        if(!p||p.kind!=="TvcMount")return ""
        let spec={};for(let s of (p.spec||[]))spec[s.key]=s.value
        for(let pr of tvcPresets){
            let same=true
            for(let k in pr.v){let a=spec[k],b=pr.v[k];if(typeof b==="number"?Math.abs(Number(a)-b)>1e-6:a!==b){same=false;break}}
            if(same)return pr.name
        }
        return ""
    }
    function applyTvcPreset(pr){
        if(!sel||sel.kind!=="TvcMount")return
        beginGesture(selKey+"/tvcPreset")
        let next=Object.assign({},pending)
        next[selKey]=Object.assign({},next[selKey]||{},pr.v,{tvcOn:true})
        pending=next
        flushEdits()
        toast("TVC preset: "+pr.name)
    }
    // Parts for FBX/OBJ export: what the 3D view draws (motors, shoulders and inside parts included), with its colours.
    function exportParts(){
        let out=[]
        for(let p of drawParts){
            if(!p.instances||!p.instances.length)continue
            let look=p.look||{}
            let c=Qt.color(p.motor?"#e8742c":look.color?look.color:p.kind==="NoseCone"?"#f47e45":p.outline?"#2388c9":p.inside?"#e3b76a":"#e1eafa")
            let owner=p.owner!==undefined?parts[p.owner]:null
            let name=p.motor?("Motor "+(p.code||p.name||"")).trim():p.kind==="Shoulder"&&owner?(owner.name||nameOf(owner.kind))+" shoulder":(p.name||nameOf(p.kind))
            out.push({name:name,kind:p.kind,colour:[c.r,c.g,c.b],opacity:look.opacity??1,instances:p.instances,profile:p.profile||[],outline:p.outline||[],width:p.width||0})
        }
        return out
    }
    // ---- Recent projects and the welcome window ----
    property bool welcomeOpen:false
    property int recentRev:0
    function recentItems(){try{let l=JSON.parse(prefs.recent);return Array.isArray(l)?l.filter(x=>x&&typeof x.path==="string"):[]}catch(e){return []}}
    function addRecent(path){
        if(!path||/[\\/]recovery\.(apogee|aerion)$/i.test(path))return
        let l=recentItems().filter(x=>x.path.toLowerCase()!==path.toLowerCase())
        l.unshift({path:path,opened:Date.now()})
        prefs.recent=JSON.stringify(l.slice(0,15));recentRev++
    }
    function forgetRecent(path){prefs.recent=JSON.stringify(recentItems().filter(x=>x.path!==path));recentRev++}
    // File details come from the host, so a moved or deleted file shows as missing.
    readonly property var recentRows:{recentRev;let items=recentItems();let info=items.length?core.fileInfo(items.map(x=>x.path)):[];return items.map((x,i)=>Object.assign({},info[i]||{path:x.path,name:x.path,kind:"",size:0,exists:false},{opened:x.opened}))}
    function ago(ms){
        let s=Math.max(0,(Date.now()-ms)/1000)
        let units=[[31536000,"year"],[2592000,"month"],[604800,"week"],[86400,"day"],[3600,"hour"],[60,"minute"]]
        for(let u of units)if(s>=u[0]){let n=Math.floor(s/u[0]);return n+" "+u[1]+(n>1?"s":"")+" ago"}
        return "Just now"
    }
    function sizeText(n){return n>=1048576?(n/1048576).toFixed(1)+" MB":n>=1024?Math.round(n/1024).toLocaleString()+" KB":n+" B"}
    function openRecent(r){
        if(!r.exists){toast("Not found: "+r.path+". Removed from the recent list.");forgetRecent(r.path);return}
        welcomeOpen=false
        let url="file:///"+r.path.replace(/\\/g,"/").replace(/^\/+/,"")
        guard(()=>core.open(url))
    }
    property string corePath:core.path
    onCorePathChanged:addRecent(corePath)
    // Step the replay clock to the previous or next recorded sample (rows as the engine stored them).
    function stepSample(n){
        if(!table.n)return
        playing=false
        let at=table.rowAt(clock+1e-9)
        if(n<0&&table.at(at,0)<clock-1e-9)at+=1   // between samples: the previous one is the one at or before
        clock=table.at(Math.max(0,Math.min(table.n-1,at+n)),0)
    }
    Shortcut{sequences:["Right"];enabled:page===3&&table.n>0;onActivated:stepSample(1)}
    Shortcut{sequences:["Left"];enabled:page===3&&table.n>0;onActivated:stepSample(-1)}
    Shortcut{sequences:["Shift+Right"];enabled:page===3&&table.n>0;onActivated:stepSample(10)}
    Shortcut{sequences:["Shift+Left"];enabled:page===3&&table.n>0;onActivated:stepSample(-10)}
    function clone(v){return JSON.parse(JSON.stringify(v))}

    property var doc:core.design
    // Parts the engine did not change keep their object (same fingerprint), so whatever shows them has nothing to redo.
    // "store" is a plain lookup by fingerprint, changed in place: reading it creates no binding.
    readonly property var store:new Map()
    readonly property var liveKeys:[[],[]]   // entries of the last two previews; older ones are dropped
    function keep(p){
        let k=p.print,have=store.get(k)
        if(have)return have
        store.set(k,p)
        if(k.startsWith("live"))liveKeys[0].push(k)
        return p
    }
    function ageStore(){for(let k of liveKeys[1])store.delete(k);liveKeys[1]=liveKeys[0];liveKeys[0]=[]}
    function tidyStore(){store.clear();liveKeys[0]=[];liveKeys[1]=[];for(let p of parts)store.set(p.print,p);for(let p of drawParts)store.set(p.print,p)}
    property var parts:(doc.components||[]).map(keep)
    property var edits:core.edits
    property var configs:doc.configs||[]
    property string selKey:""
    property int active:{let i=parts.findIndex(p=>p.key===selKey);return i<0?0:i}
    property var sel:parts[active]||({})
    property string stagedLookSig:{let o={};for(let k in pending)if(pending[k].look!==undefined)o[k]=pending[k].look;return JSON.stringify(o)}
    property var stagedLooks:JSON.parse(stagedLookSig)
    function lookOf(k){return stagedLooks[k]!==undefined?stagedLooks[k]:edits[k]?.look||null}
    property var mountPart:(page===4&&stagedMounts?byKey(targetMount):null)||(overrideMotor?byKey(mount.currentValue):parts.find(p=>p.motor))||parts.find(p=>p.mount)||null
    property string mountSig:parts.filter(p=>p.mount).map(p=>p.key+"\t"+p.name).join("\n")
    property var mountList:mountSig?mountSig.split("\n").map(x=>({key:x.split("\t")[0],name:x.split("\t")[1]})):[]
    property string materialSig:(doc.materials||[]).join("\n")
    property var materialList:materialSig?materialSig.split("\n"):[]
    // The motor this configuration flies: from the engine's staging for the chosen configuration, else from the design.
    // Branch names from the file can repeat ("Booster stage" twice); number them where they do.
    function branchName(i){
        let st=flight.stages||[],n=st[i]?.name||""
        return st.filter(b=>b.name===n).length>1?n+" "+(st.slice(0,i+1).filter(b=>b.name===n).length):n
    }
    property var configMotor:{
        let sv=(vehicleInfo&&!vehicleInfo.error?stagingView:[]).filter(s=>s.active).reduce((a,s)=>a.concat(s.mounts),[]).filter(m=>m.motor).sort((a,b)=>a.mount-b.mount)[0]
        if(sv)return library.find(x=>x.key===sv.motor.key)||{key:sv.motor.key,code:sv.motor.code,diameter:sv.motor.diameter,length:sv.motor.length,burn:sv.motor.burn}
        return parts.find(p=>p.motor)?.motor||null
    }
    property var activeMotor:overrideMotor?(library.find(m=>m.key===overrideMotor.key)||overrideMotor):configMotor
    // ---- Live preview: while a value is dragged the engine answers with just the parts and key figures that change.
    // It lies over the last full design until the full update with the same values has arrived.
    property var live:null            // {key, setup, parts:{index: part}, summary, lift}
    property bool liveBusy:false
    property bool liveStale:false
    property var liveAsked:null
    property int liveCount:0
    property string commitKey:""
    readonly property var livePartFields:["instances","profile","outline","width","inside","partMass","sectionMass","shoulders","mountDiameter","mountLength","overhang","motor","tvc","gimbal"]
    readonly property var figures:live?live.summary:doc.summary||({})
    property var shown:live?parts.map((p,i)=>live.parts[i]||p):parts
    function setupKey(){return configId+"|"+JSON.stringify(vehicleSettings())}
    function stagedEdits(){
        let e=clone(core.edits)
        for(let k in pending){
            if(!byKey(k))continue
            let f=Object.assign({},e[k]||{},pending[k])
            for(let x in f)if(f[x]===null)delete f[x]
            if(Object.keys(f).length)e[k]=f;else delete e[k]
        }
        return e
    }
    function pushLive(){
        if(!hasPending()||!parts.length)return
        if(liveBusy||core.busy){liveStale=true;return}
        let e=stagedEdits()
        liveAsked={key:JSON.stringify(e),setup:setupKey(),rev:designRev}
        liveStale=false
        if(core.live(e,Math.max(0,configId),vehicleSettings()))liveBusy=true
    }
    // The parts without the fields a preview sends, made once per design: only the new values are laid over them.
    readonly property var bare:({of:null,parts:[]})
    function bareOf(i){
        if(bare.of!==parts){bare.of=parts;bare.parts=[]}
        if(!bare.parts[i]){let o=Object.assign({},parts[i]);for(let k of livePartFields)delete o[k];bare.parts[i]=o}
        return bare.parts[i]
    }
    // One preview per frame: a reply that comes before the last one was drawn waits for that frame, so no preview is
    // worked out and never seen. When no frame comes (window covered or minimized) the timer takes it.
    property bool liveDrawn:true
    property var liveHeld:null
    onAfterAnimating:if(!liveDrawn){liveDrawn=true;if(liveHeld!==null)Qt.callLater(takeHeld)}
    function takeHeld(){if(liveHeld!==null)takeLive(liveHeld)}
    Timer{id:heldTimer;interval:30;onTriggered:{liveDrawn=true;takeHeld()}}
    function takeLive(text){
        if(text&&!liveDrawn){liveHeld=text;heldTimer.restart();return}
        heldTimer.stop();liveHeld=null
        liveBusy=false
        let r=null,asked=liveAsked
        try{r=text?JSON.parse(text).live:null}catch(e){}
        // The engine gets the next value first, so it works on it while this one is being shown.
        if(liveStale)pushLive()
        // An invalid value is reported by the full update; a late answer for older values is dropped.
        if(r&&!r.error&&asked.rev===designRev&&(hasPending()||commitKey===asked.key)){
            let next={}
            liveCount++;ageStore()
            for(let row of r.rows)next[row[0]]=keep(Object.assign({},bareOf(row[0]),row[1],{print:"live"+liveCount+"/"+row[0]}))
            liveDrawn=false
            live={key:asked.key,setup:asked.setup,parts:next,summary:r.summary,lift:r.lift||null}
        }
    }
    // Parts as drawn: engine parts with their appearance, plus shoulders and the loaded motor as extra outlines.
    property var drawParts:{
        let out=[],parts=shown
        for(let p of parts){let look=lookOf(p.key);out.push(look?keep(Object.assign({},p,{look:look,print:p.print+JSON.stringify(look)})):p)}
        for(let i=0;i<parts.length;i++){
            let p=parts[i],n=0
            for(let s of p.shoulders||[])out.push({print:out[i].print+"/s"+(n++)+"/"+i,kind:"Shoulder",owner:i,inside:true,instances:p.instances,look:out[i].look,profile:[[s[0],0],[s[0],s[2]],[s[1],s[2]],[s[1],0]]})
            if(p.mountLength===undefined)continue
            let m=motorFor(p)
            if(!m||!(m.length>0)||!(m.diameter>0))continue
            let L=m.length/1000,r=m.diameter/2000,a=(p.mountLength+(p.overhang||0))/1000-L
            out.push({print:p.print+"/m"+i+"/"+m.code+"/"+L+"/"+r,kind:"Motor",owner:i,inside:true,motor:true,label:m.code,gimballed:!!p.gimbal,instances:p.instances,profile:[[a,0],[a,r],[a+L,r],[a+L,0]]})
        }
        return out
    }
    property bool sliding:false
    property alias showMasses:aMasses.checked
    property bool slowUpdate:false
    property string specSig:(sel.key||"")+"|"+(sel.spec||[]).map(s=>s.group+":"+s.key).join(",")
    property var groupList:{
        let out=[]
        for(let x of specSig.split("|")[1].split(","))if(x){let g=x.split(":")[0];if(!out.includes(g))out.push(g)}
        return out.sort((a,b)=>groupOrder.indexOf(a)-groupOrder.indexOf(b))
    }
    function groupKeys(g){return specSig.split("|")[1].split(",").filter(x=>x.startsWith(g+":")).map(x=>x.slice(g.length+1))}
    function selectKey(k){
        if(!k||k===selKey)return
        flushEdits()
        selKey=k;renaming=""
        inspector.contentItem.contentY=0
        let p=byKey(k)
        adding=!!(p&&(p.kind==="Rocket"||p.kind==="AxialStage"||p.kind==="ParallelStage"||p.kind==="PodSet")&&!p.children)
        Qt.callLater(()=>treeList.positionViewAtIndex(active,ListView.Contain))
    }
    function select(i){selectKey(parts[i]?.key)}
    function parentFor(kind){
        let p=sel
        while(p){
            if(p.allowed?.includes(kind))return p
            p=p.parent?byKey(p.parent):null
        }
        if(kind==="AxialStage")return parts[0]
        return null
    }

    // ---------- Live editing ----------
    // Edits are staged per part, merged while the engine is busy and sent as the latest valid value.
    // A gesture (one drag, one typing session, one pick) carries a tag so it becomes one undo step.
    property var pending:({})
    property string mergeTag:""
    property int gesture:0
    property bool sentLive:false
    property string liveError:""
    property var settleQueue:[]
    function hasPending(){return Object.keys(pending).length>0}
    function beginGesture(tag){flushEdits();gesture++;mergeTag=tag+"#"+gesture}
    function partSpec(partKey){let p=byKey(partKey);let m={};for(let s of (p?.spec||[]))m[s.key]=s;return m}
    function setField(partKey,key,value,delay){
        let spec=partSpec(partKey), f={}
        f[key]=value
        let s=spec[key]
        if(s?.enable)f[s.enable]=true
        if(spec[key+"Auto"]&&s?.type!=="bool")f[key+"Auto"]=false
        let sh=/^(sh|fs|as)(Dia|Wall|Cap)$/.exec(key)
        if(sh&&value){
            let lenKey=sh[1]+"Len", staged=pending[partKey]?.[lenKey]
            let end=spec[sh[1]==="fs"?"front":sh[1]==="as"?"aft":"base"]?.value
            if(spec[lenKey]&&!(spec[lenKey].value>0)&&!(staged>0))f[lenKey]=Math.round(Math.max(10,Number(end)||25))
        }
        if(s?.type==="bool"&&value===true){
            let stored=core.edits[partKey]||{}
            for(let k in spec)if(spec[k].enable===key&&stored[k]===undefined&&spec[k].value!==null)f[k]=spec[k].value
        }
        let next=Object.assign({},pending)
        next[partKey]=Object.assign({},next[partKey]||{},f)
        pending=next
        liveError=""
        if(delay>0){flushTimer.interval=delay;flushTimer.restart();pushLive()}else flushEdits()
    }
    function flushEdits(){
        flushTimer.stop()
        if(!hasPending()||core.busy)return
        let e=stagedEdits()
        pending={}
        if(JSON.stringify(e)===JSON.stringify(core.edits)){live=null;Qt.callLater(drain);return}
        commitKey=JSON.stringify(e)
        sentLive=true;pendingKey=selKey
        core.revise(e,mergeTag)
    }
    function whenSettled(fn){
        if(!hasPending()&&!core.busy){fn();return}
        settleQueue=settleQueue.concat([fn])
        flushEdits()
    }
    function drain(){
        if(core.busy)return
        if(hasPending()&&sliding&&!settleQueue.length){flushTimer.restart();pushLive();return}
        if(hasPending()){flushEdits();return}
        if(settleQueue.length){let fn=settleQueue[0];settleQueue=settleQueue.slice(1);fn();if(!core.busy)Qt.callLater(drain)}
    }
    Timer{id:flushTimer;interval:250;onTriggered:flushEdits()}
    Timer{id:toastTimer;interval:3500;onTriggered:toastText=""}

    // ---------- Assembly tree operations ----------
    property var board:null
    property string renaming:""
    function treeOp(op,focus,then){
        whenSettled(()=>{
            let target=byKey(op.target)
            if(!target)return
            let e=clone(core.edits), ops=e._tree||[], next="n"+ops.length+"."
            if(op.action==="copy"||op.action==="paste"||op.action==="delete"){
                let i=parts.findIndex(p=>p.key===target.key)
                for(let j=i;j<parts.length&&(j===i||parts[j].depth>target.depth);j++){
                    if(op.action!=="delete"&&e[parts[j].key])e[next+(j-i)]=clone(e[parts[j].key])
                    if(op.action==="delete")delete e[parts[j].key]
                }
            }
            ops.push(op)
            e._tree=ops;filter.clear()
            pendingKey=focus!==undefined?focus:op.action==="add"||op.action==="copy"||op.action==="paste"||op.action==="stage"?next+"0":op.action==="delete"?target.parent:target.key
            // A new thrust vector mount starts with the quick actuator; "Hobby servo" is one click away in its presets.
            if(op.action==="add"&&op.kind==="TvcMount")e[next+"0"]=Object.assign({},tvcPresets.find(p=>p.name==="Fast response").v)
            if(then)then(next)
            core.revise(e)
        })
    }
    function tree(action,kind=""){
        if(action==="add"){let host=parentFor(kind);if(host)treeOp({action:"add",target:host.key,kind:kind});return}
        if(sel.parent)treeOp({action:action,target:sel.key,kind:""})
    }
    readonly property bool canEditSel:!!sel.parent&&!core.running
    readonly property bool canDelete:canEditSel&&!(sel.parent==="0"&&parts[0]?.children===1)
    function isWithin(ancestorKey,key){let p=byKey(key);while(p){if(p.key===ancestorKey)return true;p=p.parent?byKey(p.parent):null}return false}
    function canHold(holder,moving){return !!holder&&(holder.allowed||[]).includes(moving.kind)&&!isWithin(moving.key,holder.key)}
    function copySel(cut){if(!canEditSel)return;board={key:sel.key,kind:sel.kind,name:sel.name,cut:cut};toast((cut?"Cut  ":"Copied  ")+sel.name)}
    function pasteClip(){
        if(!board)return
        let source=byKey(board.key)
        if(!source){board=null;return toast("The copied part no longer exists.")}
        let moving={key:board.cut?source.key:"",kind:source.kind}
        let target=sel, op=null
        while(target&&!op){
            if(canHold(target,moving)&&target.key!==source.key)op={parent:target.key,index:source.kind==="NoseCone"?0:target.children}
            else{
                let parent=byKey(target.parent)
                if(canHold(parent,moving))op={parent:parent.key,index:target.position+1}
                else target=parent
            }
        }
        if(!op)return toast("Nothing here can hold "+nameOf(source.kind)+".")
        if(board.cut){treeOp({action:"move",target:source.key,parent:op.parent,index:op.index},source.key);board=null}
        else treeOp({action:"paste",target:source.key,parent:op.parent,index:op.index})
    }
    function resetPart(){
        if(!sel.key)return
        let next=Object.assign({},pending);delete next[sel.key];pending=next
        whenSettled(()=>{let e=clone(core.edits);if(!e[sel.key])return;delete e[sel.key];pendingKey=sel.key;core.revise(e)})
    }
    function showPresets(){let t=sel.presetType;if(t)whenSettled(()=>core.presets(t))}
    function applyPreset(p){
        let key=sel.key
        let next=Object.assign({},pending);delete next[key];pending=next
        whenSettled(()=>{let e=clone(core.edits);e[key]={preset:p.id,name:p.maker+" "+p.code};pendingKey=key;core.revise(e)})
        presetDialog.close()
    }

    // Drag and drop inside the tree
    property string dragKey:""
    property bool dragCancelled:false
    property var drop:({})
    property real dragViewY:0
    function subtreeEnd(i){let d=parts[i].depth,j=i;while(j+1<parts.length&&parts[j+1].depth>d)j++;return j}
    function rowGeom(i){let it=treeList.itemAtIndex(i);return it&&it.visible?{y:it.y,h:it.height}:null}
    function computeDrop(y){
        let moving=byKey(dragKey)
        if(!moving)return {}
        let i=treeList.indexAt(30,y)
        if(i<0){
            for(let j=parts.length-1;j>=0;j--)if(rowGeom(j)){i=j;break}
            if(i<0)return {}
            if(y<rowGeom(i).y)return {}
        }
        let row=parts[i], g=rowGeom(i)
        if(!g)return {}
        let rel=Math.max(0,Math.min(1,(y-g.y)/Math.max(1,g.h)))
        if(row.key===moving.key||isWithin(moving.key,row.key))return {ok:false,row:i,reason:""}
        let parent=byKey(row.parent), expanded=row.children>0&&!hiddenBranches[row.key]
        let order=rel>0.3&&rel<0.7?["inside",rel<0.5?"before":"after"]:[rel<0.5?"before":"after","inside"]
        let result=null
        for(let o of order){
            if(o==="inside"&&canHold(row,moving)){result={ok:true,parent:row.key,index:moving.kind==="NoseCone"?0:row.children,inside:true,row:i};break}
            if(o==="before"&&canHold(parent,moving)){result={ok:true,parent:parent.key,index:row.position,row:i,lineY:g.y,depth:row.depth};break}
            if(o==="after"){
                if(expanded&&canHold(row,moving)){result={ok:true,parent:row.key,index:0,row:i,lineY:g.y+g.h,depth:row.depth+1};break}
                if(canHold(parent,moving)){
                    let last=i,end=subtreeEnd(i)
                    for(let j=i+1;j<=end;j++)if(rowGeom(j))last=j
                    let e=rowGeom(last)
                    result={ok:true,parent:parent.key,index:row.position+1,row:i,lineY:e.y+e.h,depth:row.depth};break
                }
            }
        }
        if(!result)return {ok:false,row:i,reason:nameOf(row.kind)+" cannot hold "+nameOf(moving.kind)+(parent?", and neither can "+nameOf(parent.kind):"")}
        result.noop=result.parent===moving.parent&&(result.index===moving.position||result.index===moving.position+1)
        return result
    }
    function beginDrag(key){dragKey=key;dragCancelled=false;drop={}}
    function cancelDrag(){dragKey="";drop={};dragCancelled=true}
    function finishDrag(){
        let d=drop, key=dragKey
        dragKey="";drop={}
        if(d.ok&&!d.noop)treeOp({action:"move",target:key,parent:d.parent,index:d.index},key)
        else if(d.ok===false&&d.reason)toast(d.reason)
    }
    function moveSel(step){
        let i=active
        for(let j=i+step;j>=0&&j<parts.length;j+=step){
            let it=treeList.itemAtIndex(j)
            if(!it||it.visible){select(j);return}
        }
    }

    // ---------- Simulation state ----------
    property int page:0
    // Flights hold thousands of samples each: this is only their names; flightOf() fetches the one on screen.
    property var records:core.runList
    // The last flights shown, newest first: as many as fit in 24 MB of samples (22,000 of them take 3), at least three.
    readonly property var unpacked:[]
    function flightOf(i){
        let r=records[i]
        if(!r)return null
        let at=unpacked.findIndex(x=>x.id===r.id),hit=at>=0?unpacked.splice(at,1)[0]:null
        if(!hit){
            let text=core.flightInfo(i)
            if(!text)return null
            // The samples follow when something reads them. Another project may be open by then, so the flight is checked again.
            // Its place too: deleting flights moves the others.
            hit={id:r.id,data:Flights.flight(text,k=>{const at=core.runList.findIndex(x=>x.id===r.id);return at>=0?core.flightTable(at,k):null})}
        }
        unpacked.unshift(hit)
        let size=0
        for(let k=0;k<unpacked.length;k++){
            size+=Flights.bytes(unpacked[k].data)
            if(k>2&&size>24e6){unpacked.length=k;break}
        }
        return hit.data
    }
    // Deletes flights, or brings the deleted ones back (Undo). The flight on show, its replay and the one compared with it stay.
    property var shownBefore:null   // id of the flight on show when it was deleted itself: Undo shows it again
    function changeFlights(change,back){
        const id=records[runId]?.id||"",at=runId,with_=records[other.currentIndex-1]?.id,view={clock:clock,pinTime:pinTime,branchView:branchView}
        playing=false;runId=-1   // so that no other flight is unpacked in between
        change()
        const list=core.runList,place=x=>list.findIndex(r=>r.id===x)
        const now=place(back&&place(shownBefore)>=0?shownBefore:id)
        shownBefore=!back&&now<0?id:null
        if(now>=0&&list[now].id===id){runId=now;branchView=view.branchView;clock=view.clock;pinTime=view.pinTime}
        else selectRun(Math.min(now>=0?now:Math.max(0,at),list.length-1))
        const compare=()=>{const k=place(with_);other.currentIndex=k===runId?0:k+1}
        compare();Qt.callLater(compare)   // the list goes back to None when its length changes
        dropFlights()
    }
    // Asks about the flight in a row, or about all others. The flight is taken now: the dialog may have to wait for the engine,
    // and by then the rows or the flight on show can be different.
    function askFlights(row,others){const id=records[row]?.id;whenSettled(()=>{
        const rows=records.map((r,i)=>i),at=rows.find(i=>records[i].id===id),title=i=>"#"+(i+1)+"   "+records[i].name
        const list=at===undefined?[]:others?rows.filter(i=>i!==at):[at]
        if(!list.length)return
        flightRemoval.ids=list.map(i=>records[i].id)
        flightRemoval.keeps=others?title(at):""
        const i=list[0],f=list.length===1?JSON.parse(core.flightInfo(i)||"{}"):null
        flightRemoval.label=f?title(i):list.length+" flights"
        flightRemoval.detail=f?["Apogee "+fmt(f.apogee,1)+" m","peak speed "+fmt(f.speed,1)+" m/s","flight time "+fmt(f.duration,1)+" s"].join("   ·   "):""
        flightRemoval.open()
    })}
    function deleteFlights(ids){whenSettled(()=>{
        const rows=records.map((r,i)=>ids.includes(r.id)?i:-1).filter(i=>i>=0)
        if(!rows.length)return
        changeFlights(()=>core.removeRuns(rows),false)
        promised=true;Qt.callLater(keepPromise)
        toast(rows.length===1?"Flight deleted. Ctrl+Z brings it back.":rows.length+" flights deleted. Ctrl+Z brings them back.")
    })}
    // "Ctrl+Z brings it back": a text field that had the keyboard before the dialog, in view or not, would take that key for
    // its own Undo. It lets go once the flight is deleted and the dialog, which gives the keyboard back to it, is closed.
    property bool promised:false
    function keepPromise(){
        if(!promised||flightRemoval.visible)return
        promised=false
        if(activeFocusItem?.cursorPosition!==undefined)activeFocusItem.focus=false
    }
    // After another project is opened: lets go of the flights of the one before.
    function dropFlights(){
        for(let k=unpacked.length;k--;)if(!records.some(r=>r.id===unpacked[k].id))unpacked.splice(k,1)
        Qt.callLater(()=>gc())
    }
    property int runId:-1
    property var flight:flightOf(runId)||({})
    property int branchView:0
    property var shownBranch:page!==3&&branchView>0&&flight.stages?.[branchView]?flight.stages[branchView]:null
    // The samples on show (flights.js), and the same as an array of rows that are only made when read: nothing here reads them.
    property var table:(shownBranch||flight).table||Flights.none
    property var samples:table.rows
    readonly property int recordedColumns:table.n?table.cols:17
    readonly property bool charting:page===2||page===3
    property var replayTable:page===3?table:Flights.none
    property var compared:charting&&other.currentIndex>0?flightOf(other.currentIndex-1)?.table||Flights.none:Flights.none
    property var shownEvents:shownBranch?shownBranch.events:(flight.events||[])
    // Replay: parts of a stage disappear from the model once that stage has separated.
    property var stageOfPart:{
        let out={},stack=[]
        for(let p of parts){
            while(stack.length&&stack[stack.length-1].depth>=p.depth)stack.pop()
            out[p.key]=stack.map(s=>s.key)
            if(p.kind==="AxialStage"||p.kind==="ParallelStage"){stack.push({depth:p.depth,key:p.key});out[p.key]=stack.map(s=>s.key)}
        }
        return out
    }
    property string droppedSig:page===3&&runId>=0&&core.matches(runId)?(flight.events||[]).filter(e=>e.name==="Stage separation"&&e.time<=clock&&e.sourceIndex!==undefined&&e.sourceIndex!==null).map(e=>parts[e.sourceIndex]?.key||"").join(","):""
    property var replayParts:{
        let gone=droppedSig?droppedSig.split(","):[]
        if(!gone.length)return parts
        return parts.filter(p=>!(stageOfPart[p.key]||[]).some(k=>gone.includes(k)))
    }
    // Keep the launch clock shared. A missing stage ID must never display another stage's geometry.
    readonly property var separatedViews:{
        if(page!==3||!droppedSig||flight.measured)return []
        const gone=droppedSig.split(","),out=[],seen=new Set()
        for(let i=1;i<(flight.stages||[]).length;i++){
            const b=flight.stages[i],key=parts[b.stage]?.key
            if(!key||seen.has(key)||!gone.includes(key)||!b.table?.n)continue
            seen.add(key)
            const visibleParts=drawParts.filter(p=>{
                const ancestors=stageOfPart[p.key??parts[p.owner]?.key]||[]
                return ancestors.filter(k=>gone.includes(k)).pop()===key
            })
            if(visibleParts.length)out.push({i:i,parts:visibleParts})
        }
        return out
    }
    property bool showSeparated:true
    property int configId:0
    property var config:configs[configId]||({})
    property var library:[]
    property var exampleNames:[]
    property var overrideMotor:null
    property real clock:0
    // A recorded column at the replay clock, between the samples around it; null where it has no value (after the stage has left).
    function sampleAt(c){return replayTable.mix(c,clock)}
    // The same for a series of the flight (thrust of a motor, direction of a gimbal): the flight says which column it is.
    function seriesAt(c){return replayTable.between(c,clock)}
    property real deployTime:(flight.events||[]).find(e=>/deployment/i.test(e.name))?.time??-1
    property real landTime:(flight.events||[]).find(e=>/ground hit/i.test(e.name))?.time??-1
    // OpenRocket stops computing attitude once a recovery device opens, so from there the hang is illustrated.
    property var attitude:{
        let th=sampleAt(6),tilt=th===null?0:90-th*180/Math.PI
        if(landTime>0&&clock>=landTime&&deployTime>=0)return {tilt:90,chute:0,illustrated:true}
        if(deployTime<0||clock<deployTime)return {tilt:tilt,chute:0,illustrated:false}
        let u=Math.min(1,(clock-deployTime)/1.5),e=u*u*(3-2*u)
        let hang=90+7*Math.sin((clock-deployTime)*2.4)*(1-0.6*u)
        return {tilt:tilt+(hang-tilt)*e,chute:e,illustrated:true}
    }
    // ---------- Thrust vector control: gimbal geometry and nozzle direction ----------
    // Geometry comes from the engine (metres from the tip). The direction is the preview in Design and, in Replay, only
    // the recorded thrust direction (columns 21-23: east, north, up), interpolated at the replay clock; nothing is invented.
    property real gimbalPitch:0
    property real gimbalYaw:0
    property bool gimbalSweep:false
    property real sweepPhase:0
    property bool gimbalRange:true
    Timer{interval:16;repeat:true;running:gimbalSweep&&page===0&&win.visible;onTriggered:sweepPhase=(sweepPhase+0.04)%(2*Math.PI)}
    // The motor in a mount: the setup's main choice, else the one chosen for that mount in Staging, else the configuration's
    // (as the engine reports it for the chosen configuration). Every stage's motor flies, so every one is drawn.
    function motorFor(p){
        if(!p)return null
        if(overrideMotor&&mount.currentValue===p.key)return activeMotor
        let own=draftValue("motors",p.key,["motor"]),told=mountMotors[p.key]
        if(own==="")return null
        if(own!==undefined){
            let m=library.find(x=>x.key===own)
            return m||(told&&told.key===own?told:null)
        }
        if(told===undefined)return p.motor||null
        return told&&p.motor&&p.motor.key===told.key?p.motor:told
    }
    // Every motor mount with its stage, top stage first.
    property var mountRows:parts.filter(p=>p.mount).map(p=>{
        let st=(stageOfPart[p.key]||[]).slice(-1)[0]||"",stages=parts.filter(q=>q.kind==="AxialStage"||q.kind==="ParallelStage")
        return {key:p.key,name:p.name,stage:st,stageName:byKey(st)?.name||"",number:stages.findIndex(q=>q.key===st)+1}
    })
    property bool stagedMounts:mountRows.some(r=>r.stage!==mountRows[0].stage)
    function mountLabel(key){
        let r=mountRows.find(r=>r.key===key)
        return !r?"":stagedMounts?"Stage "+r.number+" · "+r.stageName+" · "+r.name:r.name
    }
    // What the motor library is choosing for: the mount asked for, else the setup's main mount.
    property string targetMount:stagingTarget&&stagingTarget!=="__builder"&&byKey(stagingTarget)?stagingTarget:mount.currentValue||mountRows[0]?.key||""
    // Length of a motor that does not fit its tube (mm); it is held at the back, so it sticks out of the front.
    function motorExcess(p,m){return p&&m&&m.length>0&&p.mountLength>0?Math.max(0,m.length-p.mountLength-(p.overhang||0)):0}
    // Ejection delay of the main motor: seconds, -1 for plugged, NaN when the text makes no sense.
    // Blank is the motor's own middle delay, or plugged (no ejection charge) when it has none.
    function ownDelay(m){let d=parseDelays(m?.delays).filter(x=>x>0&&isFinite(x));return d.length?d[Math.floor((d.length-1)/2)]:-1}
    function delayValue(){
        let t=delay.text.trim().toLowerCase().replace(",",".").replace(/\s*s$/,"")
        if(!t)return ownDelay(activeMotor)
        if(t.length>1&&"plugged".startsWith(t)||t==="p"||t==="-1")return -1
        let v=Number(t)
        return v>=0&&v<=600?v:NaN
    }
    function delayWords(v){return v<0?"plugged, no ejection charge":fmt(v,1)+" s after burnout"}
    property var gimbalGeometry:{
        let out=[],parts=shown
        for(let i=0;i<parts.length;i++){
            let p=parts[i]
            if(!p.tvc||!p.instances||!p.instances.length)continue
            let x0=p.instances[0][0],len=p.profile?.[p.profile.length-1]?.[0]||0
            let mi=parts.findIndex(q=>q.key===p.tvc.mount),mp=parts[mi],m=mp?motorFor(mp):null,motor=null
            if(mp&&m&&m.length>0&&m.diameter>0&&mp.mountLength!==undefined){
                let L=m.length/1000,r=m.diameter/2000,aft=mp.instances[0][0]+(mp.mountLength+(mp.overhang||0))/1000
                motor={a:aft-L,L:L,r:r,label:m.code}
            }
            let start=motor?motor.a+motor.L:x0+len,exit=p.tvc.nozzleExit
            out.push({owner:i,key:p.key,mount:mi,pivot:x0+p.tvc.pivot,maxAngle:p.tvc.maxAngle,enabled:p.tvc.enabled,motor:motor,
                nozzle:{a:start,len:p.tvc.nozzleLength,r0:Math.min(exit*0.6,motor?motor.r*0.7:exit),r1:exit}})
        }
        return out
    }
    // Unit thrust direction in the rocket's frame as drawn (y toward the nose; x and z across).
    function aimed(pitch,yaw){let a=Math.sin(pitch*Math.PI/180),b=Math.sin(yaw*Math.PI/180);return [a,Math.sqrt(Math.max(0,1-a*a-b*b)),b]}
    property var designGimbals:gimbalGeometry.map(g=>Object.assign({},g,{
        dir:aimed(gimbalSweep?g.maxAngle*Math.sin(sweepPhase):Math.max(-g.maxAngle,Math.min(g.maxAngle,gimbalPitch)),gimbalSweep?g.maxAngle*Math.cos(sweepPhase):Math.max(-g.maxAngle,Math.min(g.maxAngle,gimbalYaw))),
        range:gimbalRange&&(selKey===g.key||gimbalSweep)}))
    // Exhaust plumes in Replay, one per motor: on from ignition to burnout of that motor's recorded thrust.
    property int effectsCap:3
    readonly property int effects:Math.min(prefs.plume,effectsCap)
    property real slowFor:0
    property real frameAvg:0   // smoothed replay frame time (s); one early frame from uneven presentation must not reset the slow count
    Connections{target:prefs;function onPlumeChanged(){effectsCap=3;slowFor=0;frameAvg=0}}
    property var shownThrust:(shownBranch||flight).motorThrust||[]
    property var replayPlumes:{
        let out=[]
        if(!replayParts.length||effects<=0)return out
        for(let k=0;k<shownThrust.length;k++){
            let m=shownThrust[k],peak=m.peak,p=parts[m.mount]
            if(!p||!(peak>0))continue
            let intensity=Math.max(0,seriesAt(m.col)||0)/peak
            let gi=replayGimbals.findIndex(g=>g.mount===m.mount)
            if(gi>=0){
                let g=replayGimbals[gi]
                out.push({gimbal:gi,start:g.nozzle.a+g.nozzle.len-g.pivot,radius:g.nozzle.r1,intensity:intensity})
                continue
            }
            let mm=motorFor(p)
            let r=mm&&mm.diameter>0?mm.diameter/2000*0.55:0.004
            let aft=p.instances?.[0]?.[0]+((p.mountLength||0)+(p.overhang||0))/1000
            for(let pos of p.instances||[])out.push({gimbal:-1,x:aft-p.instances[0][0]+pos[0],y:pos[1],z:pos[2],radius:r,intensity:intensity})
        }
        return out
    }
    readonly property bool tvcFlight:replayTable.n>0&&replayTable.cols>=24
    // OpenRocket records the axis as elevation theta and compass azimuth phi (atan2(east, north)). The replay draws the
    // rocket tilted in the view plane and spun about its axis by phi, so the recorded world direction is mapped the same way.
    property var replayDir:tvcFlight?inFrame(sampleAt(21),sampleAt(22),sampleAt(23)):null
    function inFrame(e,n,u){
        if(e===null||n===null||u===null)return null
        let f=Math.hypot(e,n,u)||1;e/=f;n/=f;u/=f
        let phi=Number(sample[7]||0),t=attitude.tilt*Math.PI/180,sp=Math.sin(phi),cp=Math.cos(phi)
        let mx=-(e*sp+n*cp),my=u,mz=-e*cp+n*sp
        let x1=mx*Math.cos(t)+my*Math.sin(t),y1=-mx*Math.sin(t)+my*Math.cos(t)
        return [x1*Math.cos(phi)-mz*Math.sin(phi),y1,x1*Math.sin(phi)+mz*Math.cos(phi)]
    }
    property var replayGimbals:gimbalGeometry.filter(g=>replayParts.some(p=>p.key===g.key)).map(g=>Object.assign({},g,{dir:gimbalDir(g)||[0,1,0],range:false}))
    // Which gimbals steered in the flight on show: each has its own recorded direction when there are several. Flights
    // recorded before that steered with one only, the first enabled one from the top; the others stayed straight.
    property var flownGimbals:(shownBranch?shownBranch.gimbals:flight.gimbals)||null
    function gimbalDir(g){
        if(!g.enabled||!tvcFlight)return null
        let own=(flownGimbals||[]).find(x=>x.part===g.owner)
        if(own)return inFrame(seriesAt(own.e),seriesAt(own.n),seriesAt(own.u))
        let part=flight.tvc?.part,first=typeof part==="number"&&!shownBranch?part:gimbalGeometry.find(x=>x.enabled)?.owner
        return g.owner===first?replayDir:null
    }
    // Stage of the gimbal steering at the replay clock (flights with several gimbals).
    property string steeringNow:{
        let on=(flight.tvc?.gimbals||[]).filter(g=>g.active&&clock>=g.start&&clock<=(g.end??1e9))
        return on.length?on.map(g=>g.stage).join(" + "):"none"
    }
    property real last:charting||clock>0?table.end:0   // not read before a chart or the replay needs it
    property bool playing:false
    property var sample:replayTable.n?replayTable.rowBetween(clock):[]
    property int batchNext:-1
    // ---------- Motor choice ----------
    property var pickedMotor:null
    property string motorSort:"impulse"
    property bool motorDesc:false
    function classRank(c){return c==="1/4A"?-2:c==="1/2A"?-1:String(c).charCodeAt(0)-65}
    property var motorClasses:{let s=[];for(let m of library)if(m.class&&!s.includes(m.class))s.push(m.class);return s.sort((a,b)=>classRank(a)-classRank(b))}
    property var motorSizes:{let s=[];for(let m of library){let d=Math.round(m.diameter);if(d>0&&!s.includes(d))s.push(d)}return s.sort((a,b)=>a-b)}
    property var motorMakers:{let s=[];for(let m of library)if(m.maker&&!s.includes(m.maker))s.push(m.maker);return s.sort()}
    function thrustToWeight(m){let dry=figures.mass;return dry>0&&m?.avgThrust>0?m.avgThrust/((dry+(m.mass||0))*0.00981):NaN}
    property var motorView:{
        if(page!==4||!library.length)return []
        let q=search.text.trim().toLowerCase(), cls=classFilter.currentIndex>0?classFilter.currentText:""
        let size=sizeFilter.currentIndex, maker=makerFilter.currentIndex>0?makerFilter.currentText:"", type=typeFilter.currentIndex>0?typeFilter.currentText:""
        let md=mountPart?.mountDiameter, out=[]
        for(let m of library){
            if(!historical.checked&&!m.available)continue
            if(cls&&m.class!==cls||maker&&m.maker!==maker||type&&m.type!==type)continue
            if(size===1&&!(md>0&&m.diameter<=md+0.5&&m.diameter>=md-1.5))continue
            if(size>1&&Math.round(m.diameter)!==motorSizes[size-2])continue
            if(q&&!(m.code+" "+m.maker+" "+m.class).toLowerCase().includes(q))continue
            out.push(Object.assign({tw:thrustToWeight(m)},m))
        }
        let key=motorSort, dir=motorDesc?-1:1
        out.sort((a,b)=>{
            if(key==="code")return dir*String(a.code).localeCompare(String(b.code),undefined,{numeric:true})
            let x=a[key],y=b[key],fx=typeof x==="number"&&isFinite(x),fy=typeof y==="number"&&isFinite(y)
            if(!fx||!fy)return fx===fy?0:fx?-1:1
            return dir*(x-y)||String(a.code).localeCompare(String(b.code),undefined,{numeric:true})
        })
        return out
    }
    property real motorMaxLen:{
        let l=motorView.map(m=>m.length).filter(x=>x>0).sort((a,b)=>a-b)
        return l.length?Math.max(50,l[Math.floor((l.length-1)*0.75)]):100
    }
    function parseDelays(t){return String(t||"").replace(/[\[\]]/g,"").split(",").map(x=>x.trim()).filter(x=>x).map(x=>x==="Infinity"?Infinity:Number(x)).filter(x=>!isNaN(x))}
    function delaysText(t){let d=parseDelays(t);return d.length?d.map(x=>x===Infinity?"plugged":String(Number(x.toFixed(1)))).join(", ")+" s":"—"}
    // ---------- Imported motor files ----------
    property bool userMotorsSent:false
    property bool rememberImport:false
    function forgetUserMotors(){prefs.userMotors="[]"}
    function userMotorFiles(){try{let a=JSON.parse(prefs.userMotors);return Array.isArray(a)?a:[]}catch(e){return []}}
    function motorFileFor(name){return (core.edits._motors||[]).concat(userMotorFiles()).find(f=>f.name===name)||null}
    function importMotorFile(url){
        let f=core.readFile(url)
        if(!f||!f.name)return
        rememberImport=true;pendingImportFiles=[f]
        whenSettled(()=>core.motorFiles([f]))
    }
    function mergeLibrary(found){
        let known={},lib=library.slice()
        for(let m of lib)known[m.key]=true
        for(let m of found)if(!known[m.key]){lib.push(m);known[m.key]=true}
        library=lib
    }
    function motorFilesImported(data){
        let found=data.motors||[]
        mergeLibrary(found)
        if(!rememberImport)return
        rememberImport=false
        let names=[...new Set(found.map(m=>m.file))]
        let list=userMotorFiles().filter(f=>!names.includes(f.name))
        for(let n of names){let f=pendingImportFiles.find(x=>x.name===n);if(f)list.push(f)}
        prefs.userMotors=JSON.stringify(list)
        if(found.length){search.text=found.length===1?found[0].code:"";pickedMotor=found[0]}
        toast("Imported "+found.map(m=>m.code+" ("+m.maker+")").join(", "))
    }
    property var pendingImportFiles:[]
    // A project keeps a copy of every imported motor it uses, so it opens and flies anywhere.
    function keepMotorFile(m){
        if(!m?.imported||!m.file)return
        let have=core.edits._motors||[]
        if(have.some(f=>f.name===m.file))return
        let f=motorFileFor(m.file)
        if(!f)return
        whenSettled(()=>{let e=clone(core.edits);e._motors=(e._motors||[]).concat([f]);core.revise(e,"")})
    }
    function useMotor(m){
        if(!m)return
        if(!parts.some(p=>p.mount)&&stagingTarget!=="__builder")return warn("Turn on “Use as motor mount” on a tube in Properties first, then choose the motor.")
        keepMotorFile(m)
        if(stagingTarget==="__builder"){stagingTarget="";stageBuilder.motor=m;stageBuilder.open();return}
        if(stagingTarget&&byKey(stagingTarget)&&!(overrideMotor&&mount.currentValue===stagingTarget)){
            setDraft("motors",stagingTarget,["motor"],m.key)
            let name=byKey(stagingTarget).name;stagingTarget=""
            go(1);return toast("Using "+m.code+" in "+name)
        }
        stagingTarget=""
        overrideMotor=m
        if(mount.currentIndex<0)mount.currentIndex=0
        if(!delay.text.trim()&&ownDelay(m)>0)delay.text=String(ownDelay(m))
        go(1);toast("Using "+m.code+" for this setup")
    }
    function motorChecks(m){
        if(!m)return []
        let out=[], tw=thrustToWeight(m)
        out.push({level:!isFinite(tw)?3:tw>=5?0:tw>=3?1:2,title:"Thrust to weight "+(isFinite(tw)?fmt(tw,1)+" : 1":"—"),
            note:!isFinite(tw)?"Needs motor data and rocket mass.":tw>=5?"Enough to leave the rod at a safe speed.":"Below 5 : 1. Use a stronger motor or a longer rod."})
        let mp=mountPart, md=mp?.mountDiameter
        if(md>0&&m.diameter>0){
            let fits=m.diameter<=md+0.5, loose=fits&&m.diameter<md-1.5
            out.push({level:!fits?2:loose?1:0,title:!fits?"Too wide for "+mp.name:loose?"Needs an adapter in "+mp.name:"Fits "+mp.name,note:"Motor "+fmt(m.diameter,1)+" mm, mount "+fmt(md,1)+" mm inside"})
            if(mp.mountLength>0&&m.length>mp.mountLength+(mp.overhang||0)+0.5)
                out.push({level:1,title:"Longer than the mount",note:"Motor "+fmt(m.length,0)+" mm, mount "+fmt(mp.mountLength,0)+" mm. The motor is held at the back, so the extra length sticks out of the front."})
        }else if(!mp)out.push({level:3,title:"No motor mount",note:"Turn on “Use as motor mount” on a tube to check the fit."})
        return out
    }
    // Stability with the motor that will fly (Simulation choice or configuration motor) loaded into its mount.
    property var loaded:{
        // With a live preview its own lift-off figures lead: the same calculation, for the values shown right now.
        if(live&&live.lift&&activeMotor&&typeof live.lift.margin==="number"&&live.setup===setupKey())
            return {stability:live.lift.margin,cg:live.lift.cg,mass:live.lift.mass,code:activeMotor.code,engine:true}
        let lift=vehiclePhases[0]
        if(lift&&activeMotor&&typeof lift.start.margin==="number")return {stability:lift.start.margin,cg:lift.start.cg,mass:lift.start.mass,code:activeMotor.code,engine:true}
        let s=figures, m=activeMotor, p=mountPart
        if(!m||!p||!(m.mass>0)||!(m.length>0)||!(s.mass>0)||![s.cg,s.cp,s.diameter].every(v=>typeof v==="number"&&isFinite(v)&&v!==0))return null
        let pos=(p.instances||[]).map(q=>q[0]*1000)
        if(!pos.length)return null
        let n=pos.length, mx=pos.reduce((t,x)=>t+x,0)/n+(p.mountLength||0)+(p.overhang||0)-m.length+(isFinite(m.cgx)?m.cgx:m.length/2)
        let mass=s.mass+n*m.mass, cg=(s.mass*s.cg+n*m.mass*mx)/mass
        return {stability:(s.cp-cg)/s.diameter,cg:cg,mass:mass,code:m.code}
    }
    property real flyStability:loaded?loaded.stability:(figures.stability??NaN)
    property var preflight:{
        let s=figures, st=stabilityState(flyStability), lm=loaded
        let note=st.text==="Unstable"&&!activeControl?"CP is ahead of CG with "+(lm?lm.code:"the motor")+" loaded. The flight will tumble: add nose weight, bigger fins or pick a lighter motor.":st.note
        let out=[{level:!isFinite(flyStability)?3:st.text==="Stable"?0:st.text==="Unstable"?2:1,title:"Stability "+fmt(flyStability,2)+" cal  ·  "+st.text+(lm?"  ·  with "+lm.code:""),note:note}]
        if(!activeMotor)out.push({level:2,title:"No motor",note:"Choose a motor in step 1."})
        else out=out.concat(motorChecks(activeMotor))
        // The other stages' motors: the engine checks their width; length is only a warning here.
        for(let r of mountRows){
            let p=byKey(r.key),m=p===mountPart?null:motorFor(p),x=motorExcess(p,m)
            if(x>0.5)out.push({level:1,title:m.code+" is longer than its tube",note:mountLabel(r.key)+": the motor is "+fmt(x,0)+" mm longer than the tube, so it sticks out of the front, into the stage above. Lengthen the tube or pick a shorter motor."})
        }
        if(overrideMotor&&delayValue()<0&&parts.some(p=>(p.spec||[]).some(s=>s.key==="deployEvent"&&s.value==="EJECTION")&&(stageOfPart[p.key]||[]).slice(-1)[0]===(stageOfPart[mount.currentValue]||[]).slice(-1)[0]))
            out.push({level:1,title:"Ejection charge needed",note:"A recovery device in this stage opens on the ejection charge, but the motor is plugged. Enter an ejection delay, or let the device open at apogee."})
        let rec=parts.some(p=>p.kind==="Parachute"||p.kind==="Streamer")
        out.push({level:rec?0:1,title:rec?"Recovery device fitted":"No recovery device",note:rec?"Parachute or streamer found in the assembly.":"Add a parachute or streamer for a safe descent."})
        return out
    }
    function suggestDelay(){
        let ev=flight.events||[], a=ev.find(e=>/apogee/i.test(e.name)), b=ev.find(e=>/burnout/i.test(e.name))
        if(a&&b&&a.time>b.time&&runId>=0&&core.matches(runId))return "Best from last flight ≈ "+fmt(a.time-b.time,1)+" s"
        return "Seconds after burnout"
    }
    // ---------- Dispersion study ----------
    property bool studyRunning:false
    property bool compareRunning:false
    property bool compareAfterCatalog:false
    property var comparison:null
    property string compareSort:"apogee"
    property bool compareDesc:true
    property int shownResult:resultView===1&&study?1:resultView===2&&comparison?2:resultView===3&&optimum?3:0
    property var study:null
    property var studyProgress:null
    property bool studyStopping:false
    property int resultView:0
    function runStudy(){
        let options=optionsForRun()
        if(!options)return
        let spread={runs:Number(stRuns.text),seed:Number(stSeed.text),windSd:Number(stWind.text),directionSd:Number(stDir.text),rodSd:Number(stRod.text),
            thrustSd:Number(stThrust.text),massSd:Number(stMass.text),dragSd:Number(stDrag.text),ignitionSd:Number(stIgn.text),separationSd:Number(stSep.text),
            threads:Number(stThreads.text),confidence:0.95}
        for(let k in spread)if(!isFinite(spread[k])||spread[k]<0)return warn("Check the dispersion study values. Use zero or positive numbers.")
        if(spread.runs<10||spread.runs>2000)return warn("Use 10 to 2000 flights.")
        if(spread.thrustSd>30||spread.massSd>30||spread.dragSd>50)return warn("Use at most 30 % for thrust and mass and 50 % for drag.")
        if(spread.ignitionSd>10||spread.separationSd>10)return warn("Use at most 10 s for the ignition and separation delay spreads.")
        if(spread.threads>64)return warn("Use 0 (automatic) to 64 threads.")
        spread.runs=Math.round(spread.runs);spread.seed=Math.round(spread.seed);spread.threads=Math.round(spread.threads)
        whenSettled(()=>{
            if(!parts.some(p=>p.profile&&!p.inside)){go(0);return warn("Add body components before running a study.")}
            let o=forEngine(options)
            if(o.motor){o.mount=parts.findIndex(p=>p.mount&&p.key===o.mountKey);if(o.mount<0)return warn("The saved motor mount is missing. Choose another mount.")}
            if(!o.motor&&!flownMotors(o)&&!configs[configId]?.hasMotor)return warn("No motor selected. Choose a motor before running a study.")
            studyRunning=true;studyStopping=false
            studyProgress={done:0,total:spread.runs,failed:0,threads:0,elapsed:0}
            core.study(configId,o,spread)
        })
    }
    function stopStudy(){studyStopping=true;core.cancelStudy()}
    // ---- Design optimizer (worker/Optimizer.java): every candidate it reports is a real flight of that design. ----
    property var optVars:[]
    property var optimum:null
    property bool optRunning:false
    property bool optStopping:false
    property var optProgress:null
    readonly property var optGoals:[["targetApogee","Hit a target apogee"],["maxApogee","Fly as high as possible"],["minDrift","Land closest to the pad"],["minLiftoffMass","Lightest rocket for a target apogee"]]
    readonly property var optLimitDefs:[["minStability","Lowest stability ≥","cal"],["maxStability","Lowest stability ≤","cal"],["rodSpeed","Off-rod speed ≥","m/s"],["groundSpeed","Landing speed ≤","m/s"],["maxAccel","Peak acceleration ≤","g"]]
    property var optLimits:({minStability:{on:true,value:1.5},maxStability:{on:false,value:4},rodSpeed:{on:true,value:15},groundSpeed:{on:false,value:7},maxAccel:{on:false,value:20}})
    readonly property var optMetrics:[["apogee","Apogee","m",1],["minStability","Lowest stability","cal",2],["rodSpeed","Off-rod speed","m/s",1],["groundSpeed","Landing speed","m/s",1],
        ["drift","Landing distance","m",0],["liftoffMass","Lift-off mass","g",1],["maxAccel","Peak acceleration","g",1],["maxMach","Peak Mach","",2]]
    function optSpec(p){return (p?.spec||[]).filter(f=>(f.type==="num"||f.type==="int")&&typeof f.value==="number")}
    property var optParts:parts.filter(p=>optSpec(p).length>0)
    function optRound(v){return Math.round(v*100)/100}
    function addOptVar(part,f){
        if(!part||!f)return
        if(optVars.length>=8)return warn("Use at most 8 design values.")
        if(optVars.some(v=>v.part===part.key&&v.prop===f.key))return warn("That value is already in the list.")
        let v=f.value, lo=typeof f.min==="number"?f.min:-1e9, hi=typeof f.max==="number"?f.max:1e9
        let span=Math.abs(v)>1e-9?0.3*Math.abs(v):(typeof f.hi==="number"&&f.hi>0?f.hi:10)
        let a=Math.max(lo,v-span), b=Math.min(hi,v+span)
        if(!(b>a))b=a+1
        let whole=f.type==="int"
        optVars=optVars.concat([{part:part.key,prop:f.key,name:part.name,label:f.label,unit:f.unit||"",value:v,integer:whole,
            min:whole?Math.floor(a):optRound(a),max:whole?Math.ceil(b):optRound(b)}])
    }
    function setOptVar(i,k,val){let a=optVars.slice();a[i]=Object.assign({},a[i]);a[i][k]=val;optVars=a}
    function removeOptVar(i){let a=optVars.slice();a.splice(i,1);optVars=a}
    function setOptLimit(k,field,val){let o=Object.assign({},optLimits);o[k]=Object.assign({},o[k]);o[k][field]=val;optLimits=o}
    function optPickMotors(n,cls){
        let list=compareCandidates.filter(m=>!cls||m["class"]===cls).sort((a,b)=>a.impulse-b.impulse)
        if(list.length<=n)return list
        let out=[];for(let i=0;i<n;i++)out.push(list[Math.round(i*(list.length-1)/Math.max(1,n-1))])
        return [...new Set(out)]
    }
    function optBestText(v,feasible,kind){
        if(typeof v!=="number")return "—"
        let s=kind==="targetApogee"?(Math.abs(v)<0.05?"0.0":(v>0?"+":"")+fmt(v,1))+" m from target":kind==="maxApogee"?fmt(v,1)+" m apogee":kind==="minDrift"?fmt(v,0)+" m from the pad":fmt(v,1)+" g"
        return s+(feasible?"":" (breaks a limit)")
    }
    function optLabel(k){let d=optLimitDefs.find(x=>x[0]===k);return d?d[1]:k==="apogeeTolerance"?"Apogee within ± %":k}
    function runOptimize(){
        let options=optionsForRun()
        if(!options)return
        if(!optVars.length)return warn("Add at least one design value to vary.")
        for(let v of optVars)if(!(isFinite(v.min)&&isFinite(v.max)&&v.max>v.min))return warn("Give "+v.name+" · "+v.label+" a minimum below its maximum.")
        let kind=optGoals[optGoal.currentIndex][0], target=Number(optTarget.text)
        if((kind==="targetApogee"||kind==="minLiftoffMass")&&!(target>0))return warn("Enter the target apogee in metres.")
        let budget=Math.round(Number(optBudget.text))
        if(!(budget>=10&&budget<=2000))return warn("Use 10 to 2000 flights.")
        let constraints={}
        for(let d of optLimitDefs){let l=optLimits[d[0]];if(l.on){if(!isFinite(Number(l.value)))return warn("Check the limit “"+d[1]+"”.");constraints[d[0]]=Number(l.value)}}
        if(kind==="minLiftoffMass"){let tol=Number(optTol.text);if(!(tol>0&&tol<=50))return warn("Use an apogee tolerance of 0.1 to 50 %.");constraints.apogeeTolerance=tol}
        let motors=[]
        if(optMotors.checked){
            if(!library.length){catalogAsked=true;whenSettled(()=>core.catalog());return toast("Loading the motor list… run again when it is ready.")}
            let n=Math.round(Number(optMotorCount.text))
            if(!(n>=2&&n<=12))return warn("Try 2 to 12 motors.")
            if(!mountPart)return warn("Turn on “Use as motor mount” on a tube first.")
            motors=optPickMotors(n,optClass.currentIndex>0?optClass.currentText:"")
            if(!motors.length)return warn("No catalogue motor fits "+mountPart.name+".")
        }
        whenSettled(()=>{
            if(!parts.some(p=>p.profile&&!p.inside)){go(0);return warn("Add body components before optimizing.")}
            let o=forEngine(options)
            let problem={variables:optVars.map(v=>({part:v.part,prop:v.prop,min:Number(v.min),max:Number(v.max),value:v.value,label:v.name+" · "+v.label,unit:v.unit,integer:v.integer})),
                goal:{kind:kind,target:target>0?target:null},constraints:constraints,budget:budget,seed:1,threads:0}
            if(motors.length){
                let key=o.mountKey||mountPart?.key, mi=parts.findIndex(p=>p.mount&&p.key===key)
                if(mi<0)return warn("Choose a motor mount first.")
                problem.motors=motors.map(m=>m.key);problem.mount=mi
                delete o.motor;delete o.mountKey;delete o.mount
                if(!(o.delay>=0))o.delay=isFinite(Number(delay.text))&&delay.text.trim()?Number(delay.text):5
            }else{
                if(o.motor){o.mount=parts.findIndex(p=>p.mount&&p.key===o.mountKey);if(o.mount<0)return warn("The saved motor mount is missing. Choose another mount.")}
                if(!o.motor&&!configs[configId]?.hasMotor)return warn("No motor selected. Choose a motor, or let the optimizer try motors.")
            }
            optRunning=true;optStopping=false
            optProgress={done:0,total:budget,best:null,feasible:false,elapsed:0}
            core.optimize(configId,o,problem)
        })
    }
    function stopOptimize(){optStopping=true;core.cancelStudy()}
    // Writes a design's values into the edits as one undo step, and its motor (if it chose one) into the setup.
    function applyDesign(d,then){
        if(!d||!optimum)return
        whenSettled(()=>{
            let e=clone(core.edits)
            optimum.variables.forEach((v,i)=>{e[v.part]=Object.assign({},e[v.part]||{});e[v.part][v.prop]=d.values[i]})
            core.revise(e)
            if(d.motor){let m=library.find(x=>x.key===d.motor);if(m)useMotor(m)}
            toast("Optimized design applied. Undo (Ctrl+Z) restores the previous one.")
            if(then)whenSettled(then)
        })
    }
    function summarizeStudy(d){
        // Aborted samples carry an error and no results; the engine counts them in the failure modes.
        let r=(d.runs||[]).filter(x=>!x.error&&typeof x.apogee==="number"), n=r.length
        let mean=a=>a.reduce((t,x)=>t+x,0)/Math.max(1,a.length)
        let ap=r.map(x=>x.apogee), m=mean(ap)
        let sd=Math.sqrt(ap.reduce((t,x)=>t+(x-m)*(x-m),0)/Math.max(1,n-1))
        let ce=mean(r.map(x=>x.east)), cn=mean(r.map(x=>x.north))
        let dist=r.map(x=>Math.hypot(x.east,x.north)).sort((a,b)=>a-b)
        let off=r.map(x=>Math.hypot(x.east-ce,x.north-cn)).sort((a,b)=>a-b)
        // Sensitivity: apogee change for a one-standard-deviation change of each varied input (linear fit over the study).
        let sens=[]
        for(let f of [["wind","Wind speed","m/s",1],["rodAngle","Rod angle","°",1],["thrust","Thrust","%",100],["mass","Rocket mass","%",100],["drag","Drag","%",100]]){
            let xs=r.map(x=>f[0]==="rodAngle"?Math.abs(x[f[0]]):x[f[0]])
            if(n<3||xs.some(v=>typeof v!=="number"))continue
            let mx=mean(xs), sx=Math.sqrt(xs.reduce((t,x)=>t+(x-mx)*(x-mx),0)/(n-1))
            if(!(sx>1e-9))continue
            let cov=xs.reduce((t,x,i)=>t+(x-mx)*(ap[i]-m),0)/(n-1)
            sens.push({name:f[1],effect:cov/sx,corr:sd>0?cov/(sx*sd):0,sigma:sx*f[3],unit:f[2]})
        }
        sens.sort((a,b)=>Math.abs(b.effect)-Math.abs(a.effect))
        let low=k=>{let v=r.map(x=>x[k]).filter(x=>typeof x==="number");return v.length?Math.min(...v):NaN}
        let high=k=>{let v=r.map(x=>x[k]).filter(x=>typeof x==="number");return v.length?Math.max(...v):NaN}
        let sets=(d.branches||[]).map((b,k)=>({name:b.name||branchName(k),color:k===0?blue:stageColors[(k-1)%stageColors.length],ellipse:b.ellipse,
            points:r.map(x=>x.branches?.[k]).filter(x=>x&&x.landed&&typeof x.east==="number").map(x=>[x.east,x.north])}))
        return Object.assign({},d,{n:n,sets:sets,apMean:m,apSd:sd,apMin:Math.min(...ap),apMax:Math.max(...ap),center:[ce,cn],
            r95:off[Math.min(n-1,Math.ceil(0.95*n)-1)],farthest:dist[n-1],meanDist:mean(dist),apogees:ap,
            sensitivity:sens,lowRod:low("rodSpeed"),lowStability:low("minStability"),
            highHit:Math.max(high("groundSpeed"),...r.map(x=>Math.max(-Infinity,...(x.branches||[]).map(b=>typeof b.speed==="number"?b.speed:-Infinity))))})
    }
    // ---------- Flight checks: common hobby-rocketry guidelines, not certification limits ----------
    function flightChecks(a){
        if(!a)return []
        let out=[]
        if(typeof a.rodSpeed==="number"){
            let v=a.rodSpeed
            out.push({level:v>=15?0:v>=12?1:2,title:"Leaves the rod at "+fmt(v,1)+" m/s",
                note:v>=15?"At least 15 m/s, enough for the fins to keep it straight.":"Below the usual 15 m/s minimum. Use a longer rod or a stronger motor."})
        }
        if(typeof a.minStability==="number"){
            let st=a.minStability
            out.push({level:st<0.5?2:st<1||st>4?1:0,title:"Lowest stability in flight "+fmt(st,2)+" cal",
                note:st<0.5?"Too low: it may tumble or loop. Move the CG forward or enlarge the fins.":st<1?"Marginal. Aim for at least 1 calibre while it is fast.":st>4?"Very stable, so it turns into the wind more. Fine in calm weather.":"Stays above 1 calibre from the rod to apogee."})
        }
        if(typeof a.deployTime!=="number")out.push({level:2,title:a.lateDeploy?"Recovery opens only after landing":"No recovery deployment",
            note:(a.lateDeploy?"The ejection delay is longer than the flight. ":"No parachute or streamer opened. ")+(typeof a.groundSpeed==="number"?"It hits the ground at "+fmt(a.groundSpeed,1)+" m/s. ":"")+"Use a delay near the best delay"+(typeof a.bestDelay==="number"?" ("+fmt(a.bestDelay,1)+" s)":"")+"."})
        else{
            let off=a.deployOffset, sp=a.deploySpeed
            let when=Math.abs(off)<0.05?"at apogee":fmt(Math.abs(off),1)+" s "+(off>0?"after":"before")+" apogee"
            out.push({level:Math.max(Math.abs(off)<=1?0:Math.abs(off)<=3?1:2,sp<=15?0:sp<=30?1:2),title:"Deploys "+when+" at "+fmt(sp,1)+" m/s",
                note:(typeof a.bestDelay==="number"?"Best delay ≈ "+fmt(a.bestDelay,1)+" s"+(typeof a.delay==="number"?", this flight "+fmt(a.delay,1)+" s. ":". "):"")
                    +(sp>15?"Deploying this fast can tear the chute or zipper the tube.":"Gentle deployment.")})
        }
        if(typeof a.descentRate==="number"){
            let d=a.descentRate
            out.push({level:d>9?2:d>6.5||d<3?1:0,title:"Descends at "+fmt(d,1)+" m/s",
                note:d>9?"Too fast for a safe landing. Use a bigger parachute.":d>6.5?"Firm landing. A larger parachute lands more softly.":d<3?"Very slow, so it drifts far. A smaller chute lands closer.":"Inside the usual 3.5 to 6.5 m/s for a soft landing."})
        }
        return out
    }
    function worstLevel(list){let w=0;for(let c of list)if(c.level<3)w=Math.max(w,c.level);return w}
    property var compareCandidates:{
        let mp=mountPart, md=mp?.mountDiameter
        if(!(md>0)||!library.length)return []
        let room=(mp.mountLength||0)+(mp.overhang||0), seen={}
        return library.filter(m=>{
            if(!m.available||!(m.diameter<=md+0.5&&m.diameter>=md-1.5)||room>0&&m.length>room+0.5)return false
            let id=m.maker+"|"+m.code
            if(seen[id])return false
            seen[id]=true;return true
        })
    }
    property var compareClasses:[...new Set(compareCandidates.map(m=>m["class"]))].sort()
    function comparePick(){
        let list=compareCandidates.filter(m=>cmpClass.currentIndex<=0||m["class"]===cmpClass.currentText).sort((a,b)=>a.impulse-b.impulse)
        let n=Math.round(Number(cmpCount.text))
        if(!(n>=1&&n<=24))return null
        if(list.length<=n)return list
        // Spread the picks evenly across the impulse range.
        let out=[]
        for(let i=0;i<n;i++)out.push(list[Math.round(i*(list.length-1)/Math.max(1,n-1))])
        return [...new Set(out)]
    }
    function runCompare(){
        let options=optionsForRun()
        if(!options)return
        if(!library.length){compareAfterCatalog=true;catalogAsked=true;whenSettled(()=>core.catalog());return toast("Loading the motor list…")}
        let list=comparePick()
        if(list===null)return warn("Fly 1 to 24 motors.")
        if(!mountPart)return warn("Turn on “Use as motor mount” on a tube first.")
        if(!list.length)return warn("No catalogue motor fits "+mountPart.name+(cmpClass.currentIndex>0?" in class "+cmpClass.currentText:"")+".")
        whenSettled(()=>{
            let o=forEngine(options)
            let key=o.mountKey||mountPart?.key
            o.mount=parts.findIndex(p=>p.mount&&p.key===key)
            if(o.mount<0)return warn("Choose a motor mount first.")
            delete o.motor;delete o.mountKey
            if(!(o.delay>=0))o.delay=isFinite(Number(delay.text))&&delay.text.trim()?Number(delay.text):5
            compareRunning=true
            core.compare(configId,o,list.map(m=>m.key))
        })
    }
    property var compareColumns:[["Motor","code",132],["Class","class",52],["Delay","delayUsed",58],["Apogee","apogee",76],["Peak speed","speed",84],["Mach","mach",56],
        ["Off rod","rodSpeed",70],["Min stab.","minStability",74],["Deploy","deploySpeed",68],["Descent","descentRate",70],["Landing","groundSpeed",70],["Check","worst",56]]
    property var compareRows:{
        let rows=(comparison?.runs||[]).map(x=>{
            let a=x.analysis||{}, c=flightChecks(x.analysis)
            return Object.assign({},x,{rodSpeed:a.rodSpeed,minStability:a.minStability,deploySpeed:a.deploySpeed,descentRate:a.descentRate,groundSpeed:a.groundSpeed,checks:c,worst:x.error?3:worstLevel(c)})
        })
        let k=compareSort, d=compareDesc?-1:1
        return rows.sort((a,b)=>{
            let x=a[k],y=b[k]
            if(typeof x==="string"||typeof y==="string")return d*String(x??"").localeCompare(String(y??""))
            if(typeof x!=="number")return 1
            if(typeof y!=="number")return -1
            return d*(x-y)
        })
    }
    function compareCell(r,k){
        let v=r[k]
        if(k==="code")return r.code||"—"
        if(k==="class")return r["class"]||"—"
        if(k==="worst"||r.error)return ""   // the worst check is drawn as a coloured mark
        if(typeof v!=="number")return "—"
        return k==="delayUsed"?fmt(v,0)+" s":k==="mach"?fmt(v,2):k==="minStability"?fmt(v,2):k==="apogee"?fmt(v,1)+" m":fmt(v,1)
    }
    function useCompared(r){
        let m=library.find(x=>x.key===r.key)
        if(!m)return warn("That motor is not in the loaded list.")
        useMotor(m)
        if(typeof r.delayUsed==="number")delay.text=String(r.delayUsed)
    }
    property var flightStats:{
        const T=page===2?table:Flights.none,end=T.n-1
        if(end<0)return {mach:NaN,accel:NaN,range:NaN,hit:NaN}
        return {mach:T.extent(8)?.[1]??NaN,accel:T.extent(3)?.[1]??NaN,range:Math.hypot(T.at(end,4)||0,T.at(end,5)||0),hit:T.at(end,2)}
    }
    function cancelRun(){batchNext=-1;core.cancel()}
    function batch(){
        let list=setups.length?setups:configs
        if(batchNext<0||batchNext>=list.length){batchNext=-1;return}
        let i=batchNext++
        if(setups.length)runSetup(list[i].base,list[i].options)
        else runSetup(i,{})
    }
    function compareAltitude(a,b){
        if(!a.n||!b.n)return ""
        // Tables: time is column 0, altitude column 1; no value is NaN.
        const A=a.data,B=b.data,m=a.n,n=b.n
        let err=0,count=0,j=1
        for(let i=0;i<m;i++){
            const t=A[i],h=A[m+i]
            if(h!==h||t<B[0])continue
            while(j<n&&B[j]<t)j++
            if(j===n)break
            const p=B[n+j-1],q=B[n+j],t0=B[j-1],t1=B[j]
            if(p!==p||q!==q||t1<=t0)continue
            err+=Math.pow(h-(p+(q-p)*(t-t0)/(t1-t0)),2);count++
        }
        return count?"Altitude RMSE   "+fmt(Math.sqrt(err/count))+" m   /   "+count+" samples in common time range":"No overlapping samples"
    }
    property var nextAction:null
    property bool allowClose:false
    readonly property bool activeControl:gimbalGeometry.some(g=>g.enabled)
    // Flight channels for the graph: i is the column in a flight row, k converts to the unit shown.
    readonly property var channelSpecs:[
        {i:1,name:"Altitude",unit:"m",k:1,color:"#4f9dff"},{i:2,name:"Speed",unit:"m/s",k:1,color:"#f08a3c"},
        {i:12,name:"Vertical speed",unit:"m/s",k:1,color:"#e0c341"},{i:3,name:"Acceleration",unit:"m/s²",k:1,color:"#e0556b"},
        {i:8,name:"Mach",unit:"",k:1,color:"#b77cf0"},{i:13,name:"Angle of attack",unit:"°",k:180/Math.PI,color:"#3fc7c7"},
        {i:14,name:"Stability",unit:"cal",k:1,color:"#3fb68b"},{i:15,name:"Thrust",unit:"N",k:1,color:"#ff7a45"},
        {i:16,name:"Drag",unit:"N",k:1,color:"#9aa7b8"},{i:9,name:"Mass",unit:"kg",k:1,color:"#c99a6b"},
        {i:6,name:"Pitch",unit:"°",k:180/Math.PI,color:"#7fb2ff"},{i:4,name:"East",unit:"m",k:1,color:"#88c070"},
        {i:5,name:"North",unit:"m",k:1,color:"#d58ad8"},{i:10,name:"CG",unit:"mm",k:1000,color:"#e6a0a0"},{i:11,name:"CP",unit:"mm",k:1000,color:"#a0c8e6"},
        // Recorded only on flights with an enabled TVC (columns 17-20).
        {i:17,name:"Gimbal pitch",unit:"°",k:180/Math.PI,color:"#ff9f6e"},{i:18,name:"Gimbal yaw",unit:"°",k:180/Math.PI,color:"#ffcf6e"},
        {i:20,name:"Attitude error",unit:"°",k:180/Math.PI,color:"#ef6f8f"},{i:19,name:"TVC moment",unit:"N·m",k:1,color:"#9f8cff"}]
    property var plotChannels:[1,2]
    property var plotSeries:channelSpecs.filter(s=>plotChannels.includes(s.i)&&recordedColumns>s.i)
    function togglePlot(i){let a=plotChannels.slice(),k=a.indexOf(i);if(k>=0){if(a.length>1)a.splice(k,1)}else a.push(i);plotChannels=a}
    property bool plot3d:false
    property real pinTime:-1
    function fmt(v,n=2){return typeof v==="number" && isFinite(v)?v.toFixed(n):"—"}
    function warn(msg){notice=msg;errorDialog.open()}
    function guard(fn){whenSettled(()=>{
        if(core.saving)whenSaved(()=>guard(fn))
        else if(core.dirty){nextAction=fn;discard.open()}
        else fn()
    })}
    property var afterSaveDialog:null
    // The file is written beside the window. afterSaved needs this file: it runs once that is on disk, never after a failed
    // save. savedQueue only waits until the writing is over.
    property var afterSaved:null
    property var savedQueue:[]
    function whenSaved(fn){if(core.saving)savedQueue=savedQueue.concat([fn]);else fn()}
    function savingOver(){
        if(core.saving||!savedQueue.length)return
        const queue=savedQueue
        savedQueue=[]
        for(const fn of queue)fn()
    }
    // Waits until the engine is free and no file is being written, both at the same moment, then saves.
    function saveTo(target,fn){whenSettled(()=>{if(core.saving)whenSaved(()=>saveTo(target,fn));else writeFile(target,fn)})}
    property bool savingChosen:false   // the file being written was chosen in the dialog
    readonly property string notSaved:"Could not save. Choose a writable .apogee file."
    // target: a path, or the address a file dialog gives.
    function writeFile(target,fn){
        const chosen=typeof target!=="string"
        let ok
        if(core.saveFile){
            afterSaved=fn||null
            ok=chosen?core.saveFileAs(target):core.saveFile(target)
            if(!ok)afterSaved=null
            savingChosen=ok&&chosen
        }else{   // a host that saves while the window waits
            ok=chosen?core.saveAs(target):core.save(target)
            if(ok&&fn)whenSettled(fn)
        }
        if(!ok&&chosen)warn(notSaved)
    }
    function resolveChanges(choice){
        const fn=nextAction
        nextAction=null
        if(!fn || choice==="cancel")return
        if(choice==="save"){
            if(!core.path){afterSaveDialog=fn;saveDlg.open();return}
            saveTo(core.path,fn)
            return
        }
        // For a switch, the bridge drops the old copy only once the new design loads.
        whenSettled(fn)
    }
    function save(){whenSettled(()=>{
        if(core.saving)whenSaved(()=>{if(core.dirty)save()})   // changes made since then
        else if(core.path)writeFile(core.path)
        else saveDlg.open()
    })}
    function newDesign(){guard(()=>core.example("__blank"))}
    // Chosen from a list or dialog: the engine may have started a background update meanwhile, so wait for it (it would drop the request).
    function openExample(name){guard(()=>core.example(name))}
    function selectRun(i){playing=false;clock=0;pinTime=-1;branchView=0;runId=i}
    function go(i){page=i;playing=false;if((i===4||i===1&&overrideMotor)&&!library.length&&!catalogAsked){catalogAsked=true;whenSettled(()=>core.catalog())}}
    property bool catalogAsked:false
    // The motor list is fetched once the app has been idle for a moment after start, so the Motors page opens at once.
    // Only the real app does this; test drivers step on engine replies and switch it on themselves.
    property bool preloadMotors:typeof welcomeOnStart!=="undefined"&&welcomeOnStart
    Timer{id:catalogTimer;interval:1500;onTriggered:if(!library.length&&!catalogAsked){if(core.busy||hasPending()||sliding)restart();else{catalogAsked=true;core.catalog()}}}
    property var extras:({})
    property var setups:edits._sims||[]
    // ---------- Staging: per-mount motor, ignition and ejection, per-stage separation, kept by part key ----------
    // Only values the user sets are stored; everything left blank keeps what the design file says.
    property var stagingDraft:({})
    property string stagingTarget:""
    property var mountMotors:({})   // motor in each mount (by part key) for the last setup the engine looked at
    property var vehicleInfo:null
    property int designRev:0
    property string vehicleAsked:""
    readonly property var ignitionEvents:[["AUTOMATIC","Automatic"],["LAUNCH","At launch"],["EJECTION_CHARGE","Ejection charge below"],["BURNOUT","Burnout below"],["NEVER","Never"]]
    readonly property var separationEvents:[["UPPER_IGNITION","Stage above ignites"],["BURNOUT","Its motor burns out"],["EJECTION","Its ejection charge"],["IGNITION","Its motor ignites"],["LAUNCH","At launch"],["APOGEE","At apogee"],["ALTITUDE_ASCENDING","Altitude, climbing"],["ALTITUDE_DESCENDING","Altitude, falling"],["NEVER","Never"]]
    readonly property var stageColors:["#c07cf0","#3fc7c7","#e0c341","#e0556b","#88c070","#d58ad8"]
    function indexOfKey(k){return parts.findIndex(p=>p.key===k)}
    function draftValue(kind,key,path){let o=(stagingDraft[kind]||{})[key];for(let s of path)o=o?.[s];return o}
    function setDraft(kind,key,path,value){
        let d=clone(stagingDraft);d[kind]=d[kind]||{}
        let o=d[kind][key]=d[kind][key]||{},t=o
        for(let i=0;i<path.length-1;i++)t=t[path[i]]=t[path[i]]||{}
        if(value===undefined||value===null||value==="")delete t[path[path.length-1]];else t[path[path.length-1]]=value
        stagingDraft=d
    }
    function stagingSpec(draft){
        let out={motors:[],stages:[]}
        for(let k in draft?.motors||{}){let i=indexOfKey(k);if(i>=0&&parts[i].mount&&Object.keys(draft.motors[k]).length)out.motors.push(Object.assign({mount:i},draft.motors[k]))}
        for(let k in draft?.stages||{}){let i=indexOfKey(k);if(i>=0&&(parts[i].kind==="AxialStage"||parts[i].kind==="ParallelStage")&&draft.stages[k].separation&&Object.keys(draft.stages[k].separation).length)out.stages.push({stage:i,separation:draft.stages[k].separation})}
        if(draft?.tiltLimit>0)out.tiltLimit=draft.tiltLimit
        return out
    }
    function hasStaging(d){let s=stagingSpec(d);return s.motors.length>0||s.stages.length>0||s.tiltLimit>0}
    // Setups keep part keys; the engine wants positions in the part list.
    function forEngine(o){
        o=Object.assign({},o)
        if(o.stagingKeys){o.staging=stagingSpec(o.stagingKeys);delete o.stagingKeys}
        return o
    }
    function vehicleSettings(){
        let o={staging:stagingSpec(stagingDraft)}
        if(overrideMotor&&mount.currentValue){
            let i=indexOfKey(mount.currentValue),d=delayValue()
            if(i>=0){o.motor=overrideMotor.key;o.mount=i;if(isFinite(d))o.delay=d}
        }
        return o
    }
    function vehicleKey(){return designRev+"|"+configId+"|"+JSON.stringify(vehicleSettings())}
    property bool vehicleCurrent:!!vehicleInfo&&!vehicleInfo.error&&vehicleInfo.asked===vehicleKey()
    function refreshVehicle(){vehicleTimer.restart()}
    Timer{id:vehicleTimer;interval:350;onTriggered:if(win.sliding&&win.hasPending())restart();else win.whenSettled(()=>{if(!win.parts.length||!win.configs.length)return;win.vehicleAsked=win.vehicleKey();core.vehicle(win.configId,win.vehicleSettings())})}
    onStagingDraftChanged:refreshVehicle()
    onOverrideMotorChanged:refreshVehicle()
    onConfigIdChanged:refreshVehicle()
    property var stagingView:vehicleInfo?.staging||[]
    property bool multiStage:stagingView.filter(s=>s.active).length>1||stagingView.reduce((n,s)=>n+(s.active?s.mounts.length:0),0)>1
    property var vehiclePhases:vehicleCurrent?(vehicleInfo.vehicle?.phases||[]):[]
    readonly property var checkTitles:({noMotor:"No motor",noLaunchMotor:"Nothing lights at launch",motorTooWide:"Motor does not fit",neverIgnites:"Motor never ignites",
        ignitionImpossible:"Ignition can never happen",longIgnitionDelay:"Long coast before ignition",noSeparation:"Stage never separates",separatesBurning:"Separates while burning",
        separationImpossible:"Separation can never happen",tvcClearance:"Gimballed motor touches its tube",tvcOff:"Gimbal disabled",tvcNoMotor:"Gimbal without a motor",tvcRate:"Gimbal update rate is low",tvcLag:"Gimbal reacts slowly",tvcMount:"Gimbal not in a motor mount",tvcCluster:"Gimbal on a cluster",tvcAxis:"Gimbal off the axis",tvcBore:"Motor wider than the gimbal",tvcPivot:"Gimbal ahead of the CG",tvcInactive:"Gimbal never active",tvcSaturated:"Gimbal often at its limit",tvcLoss:"Loss of control",
        tvcAuthority:"Insufficient control authority",tvcUnstable:"No control after burnout",tvcHighAoa:"High angle of attack held",tvcTumble:"Tumbled under thrust",noRecovery:"No recovery",massless:"Stage without mass",unstable:"Unstable phase",marginLow:"Low stability",marginHigh:"Very stable",
        ignitionInhibited:"Ignition inhibited by tilt lockout",ignitionTilt:"Ignition far off vertical",ignitionSlow:"Slow at ignition",coast:"Coast before ignition",hardLanding:"Hard landing",tumbleLanding:"Tumble landing"})
    // Engine checks in the check-list format: errors red, warnings amber, information blue.
    function engineChecks(list,multi){
        let single=["tvcTumble","noMotor","noLaunchMotor","neverIgnites","massless","ignitionInhibited","ignitionTilt","ignitionSlow","coast","hardLanding","tumbleLanding","noSeparation","separatesBurning","separationImpossible","ignitionImpossible"]
        return (list||[]).filter(c=>multi||single.includes(c.code)).map(c=>({level:c.severity==="error"?2:c.severity==="warning"?1:4,
            title:(checkTitles[c.code]||c.code)+(c.stage?"  ·  "+c.stage:""),note:c.message,suggestion:c.suggestion||null}))
    }
    function applySuggestion(s){
        for(let st of s?.stages||[]){let k=parts[st.stage]?.key;if(k)for(let f in st.separation||{})setDraft("stages",k,["separation",f],st.separation[f])}
        toast(s?.label||"Applied")
    }
    function chooseForMount(key){stagingTarget=key;go(4);toast("Choose the motor for "+(mountLabel(key)||"this mount")+", then double-click it")}
    property int setupIndex:-1
    property int afterSave:-2
    property alias roll:drawing.angle
    function showConditions(){conditions.begin()}
    function acceptConditions(){conditions.apply()}
    function optionsForRun(){
        let options=Object.assign({},extras)
        for(let i=0;i<settingsFields.count;++i){
            let item=settingsFields.itemAt(i)
            if(item.value.text.trim() && item.enabled){
                if(!isFinite(Number(item.value.text)))return warn("Enter numeric settings.")
                options[item.key]=Number(item.value.text)
            }
        }
        if(overrideMotor){
            if(!mount.currentValue)return warn("Select a motor mount in the inspector first.")
            if(!isFinite(delayValue()))return warn("“"+delay.text.trim()+"” is not an ejection delay for "+overrideMotor.code+". Enter seconds after burnout (0 to 600) or “plugged”, or leave it blank.")
            options.motor=overrideMotor.key;options.mountKey=mount.currentValue;options.delay=delayValue()
        }
        if(simName.text.trim())options.title=simName.text.trim()
        if(hasStaging(stagingDraft))options.stagingKeys=clone(stagingDraft)
        return options
    }
    function runSetup(index,options){
        if(!options)return
        if(!parts.some(p=>p.profile&&!p.inside)){batchNext=-1;go(0);return warn("Add body components to the assembly before running a flight.")}
        options=forEngine(options)
        if(options.motor){
            options.mount=parts.findIndex(p=>p.mount&&p.key===options.mountKey)
            if(options.mount<0){batchNext=-1;return warn("The saved motor mount is missing. Choose another mount.")}
        }
        if(!options.motor&&!flownMotors(options)&&!configs[index]?.hasMotor){batchNext=-1;go(1);return warn("No motor selected. Choose a motor in Simulation before running this configuration.")}
        core.run(index,options)
    }
    // Motors chosen per mount count too: a setup need not have a main motor.
    function flownMotors(o){return (o.staging?.motors||[]).some(m=>m.motor)}
    function launch(){whenSettled(()=>runSetup(configId,optionsForRun()))}
    function saveSetup(create){whenSettled(()=>storeSetup(create))}
    function storeSetup(create){
        let options=optionsForRun()
        if(!options)return
        let e=clone(core.edits)
        let list=e._sims||[], i=create?list.length:setupIndex
        if(i<0)return
        options.title=options.title||("Simulation "+(i+1))
        list[i]={name:options.title,base:configId,options:options}
        e._sims=list;afterSave=i
        core.revise(e)
        if(!core.busy)afterSave=-2   // nothing had changed: no answer will come
    }
    readonly property var removedConfigs:edits._removedConfigs||[]
    readonly property bool canRemoveConfig:configs.length>0&&removedConfigs.length<doc.originalCount
    readonly property bool canRemoveRows:free&&!core.running&&batchNext<0
    property string previousRemovals:"[]"
    property var previousSetups:[]
    // A row of the configuration list and its number in the original file, which deletions leave as it is.
    function sourceOf(row,removed){let n=row;for(const id of removed)if(id<=n)n++;return n}
    function rowOf(source,removed){return removed.includes(source)?-1:source-removed.filter(id=>id<source).length}
    function sorted(ids){return ids.slice().sort((a,b)=>a-b)}
    function setupMarks(){const gone=sorted(removedConfigs);return setups.map(s=>JSON.stringify([s.name,sourceOf(s.base,gone),s.options]))}
    // After any change of the lists (a deletion, Undo, Redo): the same configuration and the same setup stay selected and the
    // form keeps what was typed. If the selected one itself is gone, the form starts again as a new setup.
    function keepSelected(){
        const signature=JSON.stringify(removedConfigs),marks=setupMarks()
        if(afterSave!==-2&&signature===previousRemovals){chooseSetup(afterSave);return}
        let gone=false
        if(signature!==previousRemovals){
            const row=rowOf(sourceOf(configId,sorted(JSON.parse(previousRemovals))),sorted(removedConfigs))
            gone=row<0||row>=configs.length
            configId=gone?Math.max(0,Math.min(configId,configs.length-1)):row
            vehicleInfo=null
        }
        if(setupIndex>=0&&!gone){
            const mark=previousSetups[setupIndex],at=marks[setupIndex]===mark?setupIndex:marks.indexOf(mark)
            if(at>=0)setupIndex=at
            else gone=marks.length!==previousSetups.length||setupIndex>=marks.length   // else its values changed: Undo of "Update setup"
        }
        if(gone)chooseSetup(-1)
    }
    function askRemoval(isSetup,row){
        whenSettled(()=>{
            const index=row??(isSetup?setupIndex:configId)
            if(isSetup?!setups[index]:!canRemoveConfig||!configs[index])return
            removal.saved=isSetup
            removal.index=index
            removal.revision=designRev
            removal.label=(isSetup?setups[index]:configs[index]).name
            removal.linked=isSetup?[]:setups.filter(s=>s.base===index).map(s=>s.name)
            removal.open()
        })
    }
    function deleteConfiguration(index){
        if(!canRemoveConfig||!configs[index])return
        const e=clone(core.edits),removed=sorted(e._removedConfigs||[])
        e._removedConfigs=sorted(removed.concat([sourceOf(index,removed)]))
        if(e._sims)e._sims=e._sims.filter(s=>s.base!==index).map(s=>{
            if(s.base>index)s.base--
            return s
        })
        core.revise(e)
    }
    function removeSetup(){whenSettled(()=>dropSetup(setupIndex))}
    function dropSetup(index){
        if(!setups[index])return
        let e=clone(core.edits)
        e._sims.splice(index,1)
        if(index===setupIndex)afterSave=-1
        core.revise(e)
    }
    function chooseSetup(i){
        setupIndex=i
        let saved=setups[i], o=Object.assign({},saved?.options||{})
        if(saved)configId=saved.base
        simName.text=saved?.name||""
        overrideMotor=o.motor?{key:o.motor,maker:o.motor.split(" / ")[0],code:o.motor.split(" / ")[1]}:null
        delay.text=o.delay<0?"plugged":String(o.delay??"")
        mount.currentIndex=o.mountKey?mount.indexOfValue(o.mountKey):0
        for(let j=0;j<settingsFields.count;j++){
            let f=settingsFields.itemAt(j)
            f.value.text=String(o[f.key]??"")
            delete o[f.key]
        }
        stagingDraft=o.stagingKeys?clone(o.stagingKeys):({})
        for(let key of ["motor","mountKey","delay","title","stagingKeys"])delete o[key]
        extras=o
    }
    Component.onCompleted:{
        if(!prefs.tvcGroups){
            let closed=prefs.closedGroups.split(",").filter(x=>x)
            for(let g of ["TVC · Nozzle and motor (advanced)","TVC · Actuator (advanced)"])if(closed.indexOf(g)<0)closed.push(g)
            prefs.closedGroups=closed.join(",");prefs.tvcGroups=true
        }
        // The Studio theme was asked for to replace the dark one: switch to it once; the older one stays in View › Theme.
        if(!prefs.studioOffered){prefs.studioOffered=true;if(prefs.theme===0)setTheme(3)}
        if(prefs.inch){prefs.lengthUnit="in";prefs.inch=false}
        if(typeof welcomeOnStart!=="undefined"&&welcomeOnStart&&prefs.welcome&&!initialFile.toString())welcomeOpen=true
        if(initialFile.toString())core.open(initialFile)
        else if(core.recoverable && !smoke)recover.open()
        else core.example(smoke?"A simple model rocket.ork":"__blank")
    }
    onClosing: close=> {
        if(allowClose)return
        if(discard.visible||saveDlg.visible){close.accepted=false;return}
        if(core.saving){close.accepted=false;whenSaved(()=>win.close());return}
        // A change can still be in the engine (core.changing): it must arrive before the question is asked.
        if(hasPending()||core.dirty||core.changing){close.accepted=false;guard(function(){if(core.dirty&&!core.discardRecovery())return;allowClose=true;win.close()})}
    }
    Connections {
        target:core
        function onLiveReady(text){takeLive(text)}
        function onProblem(message){
            // The engine is still at work, so this is about a file: a save or recovery copy that failed. The work goes on.
            if(core.busy){warn(message);return}
            live=null;commitKey=""
            pendingKey="";batchNext=-1;afterSave=-2;studyRunning=false;compareRunning=false;optRunning=false;compareAfterCatalog=false;if(!library.length)catalogAsked=false
            if(sentLive){sentLive=false;pending={};liveError=message.replace(/^java\.lang\.\w+:\s*/,"");Qt.callLater(drain)}
            else{settleQueue=[];warn(message)}
        }
        function onOpened(reset){
            sentLive=false;designRev++
            if(live&&(reset||live.key!==commitKey))live=null
            commitKey=""
            if(reset||store.size>5000)tidyStore()
            if(reset&&preloadMotors&&!library.length)catalogTimer.restart()
            if(reset){vehicleInfo=null;mountMotors={};stagingTarget="";branchView=0}
            if(reset){
                for(let i=0;i<settingsFields.count;i++)settingsFields.itemAt(i).value.clear()
                delay.clear();filter.clear();other.currentIndex=0;pending={};settleQueue=[];board=null;liveError="";study=null;comparison=null;optimum=null;optVars=[];resultView=0
                selKey=parts[Math.min(2,Math.max(0,parts.length-1))]?.key||"";configId=0;overrideMotor=null
                go(0);selectRun(records.length-1);dropFlights();scene.reset()
                viewMode=smoke?2:0;drawing.reset();hiddenBranches={}
                if(library.length&&(core.edits._motors||[]).length){rememberImport=false;let own=core.edits._motors;Qt.callLater(()=>whenSettled(()=>core.motorFiles(own)))}
                adding=parts.length<=2;chooseSetup(setups.length?0:-1)
                if(!smoke&&!doc.blank)report.open()
            }else{
                if(pendingKey&&byKey(pendingKey)&&pendingKey!==selKey){
                    let k=pendingKey;selKey="";selectKey(k)
                    if(parts.find(p=>p.key===k)?.kind!=="AxialStage")adding=false
                }else if(!byKey(selKey))selKey=parts[Math.min(active,parts.length-1)]?.key||""
            }
            if(!reset)keepSelected()
            else if(afterSave!==-2)chooseSetup(afterSave)
            afterSave=-2;previousRemovals=JSON.stringify(removedConfigs);previousSetups=setupMarks()
            pendingKey=""
            refreshVehicle()
            Qt.callLater(drain)
        }
        function onVehicleReady(data){if(data&&data.plan!==undefined){stageBuilder.plan=data.plan;return}let d=Object.assign({},data);d.asked=vehicleAsked
            let at={};for(let s of d.staging||[])for(let m of s.mounts){let k=parts[m.mount]?.key;if(k)at[k]=m.motor||null}
            mountMotors=at;vehicleInfo=d}
        function onState(){if(!core.busy)Qt.callLater(drain);if(!core.running){studyRunning=false;compareRunning=false;optRunning=false}}
        function onFinished(){shownBefore=null;selectRun(records.length-1);go(2);if(batchNext>=0)Qt.callLater(batch)}
        function onAuxiliary(kind,data){
            if(kind==="presets"){presets=data;catalogFilter.clear();presetDialog.open()}
            else if(kind==="export3d")toast("Exported "+data.objects+" parts ("+Number(data.triangles).toLocaleString(Qt.locale(),"f",0)+" triangles) to "+String(data.files[0]).split(/[\\/]/).pop()+(data.files.length>1?" and its .mtl":""))
            else if(kind==="print"){
                printDlg.saved=data
                toast("Saved "+data.pages+"-page PDF")
                if(printDlg.openAfter)Qt.openUrlExternally("file:///"+String(data.path).replace(/\\/g,"/"))
            }
            else if(kind==="catalog"){
                library=data
                let mine=userMotorFiles().concat(core.edits._motors||[])
                if(!userMotorsSent&&mine.length){userMotorsSent=true;rememberImport=false;whenSettled(()=>core.motorFiles(mine))}
                if(compareAfterCatalog){compareAfterCatalog=false;Qt.callLater(runCompare)}
            }
            else if(kind==="motorfile")motorFilesImported(data)
            else if(kind==="dispersion"){study=summarizeStudy(data);studyRunning=false;studyStopping=false;resultView=1;go(2)}
            else if(kind==="optimize"){optimum=data;optRunning=false;optStopping=false;resultView=3;go(2)}
            else if(kind==="progress"){if(studyRunning)studyProgress=data;else if(optRunning)optProgress=data}
            else if(kind==="sweep"){comparison=data;compareRunning=false;compareSort="apogee";compareDesc=true;resultView=2;go(2)}
            else {exampleNames=data;examples.open()}
        }
    }
    Connections {
        target:core
        ignoreUnknownSignals:true   // a host that saves while the window waits has no such signal
        // Changes made while the file was written are not in it: guard() asks about them before anything goes on.
        function onSaved(ok,path){const fn=afterSaved;afterSaved=null;if(ok&&fn)guard(fn);if(!ok&&savingChosen)warn(notSaved);Qt.callLater(savingOver)}
        function onState(){if(savedQueue.length)Qt.callLater(savingOver)}
        // Another project is coming: show no flight until its own is chosen, or the charts would first read one at the old place.
        function onLoaded(){if(unpacked.length&&!core.runList.some(r=>r.id===unpacked[0].id))runId=-1}
    }
    onPageChanged: playing=false

    // ---------- Commands: one definition feeds menus, shortcuts, context menu and search ----------
    readonly property bool free:modals===0&&renaming===""
    component Cmd: Action {property string glyph:"";property string keys:"";property string hint:"";shortcut:keys}
    Cmd{id:aHome;glyph:"home";text:"Home…";keys:"Ctrl+Shift+H";onTriggered:{recentRev++;welcomeOpen=true}}
    Cmd{id:aNew;glyph:"newfile";text:"New design";keys:"Ctrl+N";enabled:free&&!core.busy;onTriggered:newDesign()}
    Cmd{id:aOpen;glyph:"open";text:"Open…";keys:"Ctrl+O";enabled:free&&!core.busy;onTriggered:openDlg.open()}
    Cmd{id:aExamples;glyph:"list";text:"Open example…";enabled:!core.busy;onTriggered:whenSettled(()=>core.examples())}
    Cmd{id:aSave;glyph:"save";text:"Save";keys:"Ctrl+S";enabled:free&&!!parts.length;onTriggered:save()}
    Cmd{id:aSaveAs;glyph:"file";text:"Save as…";keys:"Ctrl+Shift+S";enabled:free&&!!parts.length;onTriggered:whenSettled(()=>saveDlg.open())}
    Cmd{id:aReport;glyph:"importfile";text:"Import report";enabled:!doc.blank&&parts.length>0;onTriggered:report.open()}
    Cmd{id:aPrint;glyph:"print";text:"Print / export PDF…";keys:"Ctrl+P";enabled:free&&parts.length>0;onTriggered:printDlg.open()}
    Cmd{id:aObj;glyph:"cube";text:"Export 3D model (FBX, OBJ)…";enabled:parts.length>2;onTriggered:objDlg.open()}
    Cmd{id:aRemoveFlight;glyph:"trash";text:"Delete flight…";hint:"Removes the flight on show in Results from this project";enabled:canRemoveRows&&runId>=0;onTriggered:askFlights(runId,false)}
    Cmd{id:aRemoveOthers;glyph:"trash";text:"Delete all other flights…";hint:"Keeps only the flight on show in Results";enabled:canRemoveRows&&runId>=0&&records.length>1;onTriggered:askFlights(runId,true)}
    Cmd{id:aCsv;glyph:"exportfile";text:"Export flight CSV…";keys:"Ctrl+E";enabled:runId>=0;onTriggered:csvDlg.open()}
    Cmd{id:aQuit;glyph:"close";text:"Exit";keys:"Ctrl+Q";onTriggered:win.close()}
    Cmd{id:aUndo;glyph:"undo";text:"Undo";keys:"Ctrl+Z";enabled:free&&(core.canUndo||hasPending());onTriggered:whenSettled(()=>{if(core.canRestoreRuns)changeFlights(()=>core.undo(),true);else core.undo()})}
    Cmd{id:aRedo;glyph:"redo";text:"Redo";keys:"Ctrl+Y";enabled:free&&core.canRedo;onTriggered:whenSettled(()=>core.redo())}
    Cmd{id:aCut;glyph:"cut";text:"Cut";keys:"Ctrl+X";enabled:free&&canDelete&&page===0;onTriggered:copySel(true)}
    Cmd{id:aCopy;glyph:"copy";text:"Copy";keys:"Ctrl+C";enabled:free&&canEditSel;onTriggered:copySel(false)}
    Cmd{id:aPaste;glyph:"paste";text:"Paste";keys:"Ctrl+V";enabled:free&&!!board&&!core.running;onTriggered:pasteClip()}
    Cmd{id:aDuplicate;glyph:"duplicate";text:"Duplicate";keys:"Ctrl+D";enabled:free&&canEditSel;onTriggered:tree("copy")}
    Cmd{id:aDelete;glyph:"trash";text:"Delete";keys:"Del";enabled:free&&canDelete&&page===0;onTriggered:{let n=sel.name;tree("delete");toast("Deleted  "+n+"   ·   Ctrl+Z to undo")}}
    Cmd{id:aRename;glyph:"rename";text:"Rename";keys:"F2";enabled:free&&canEditSel&&page===0;onTriggered:{renaming=sel.key}}
    Cmd{id:aUp;glyph:"up";text:"Move up";keys:"Ctrl+Up";enabled:free&&canEditSel&&sel.position>0;onTriggered:tree("up")}
    Cmd{id:aDown;glyph:"down";text:"Move down";keys:"Ctrl+Down";enabled:free&&canEditSel&&sel.position+1<(byKey(sel.parent)?.children||0);onTriggered:tree("down")}
    Cmd{id:aResetPart;glyph:"reset";text:"Reset part settings";enabled:!!(edits[sel.key]||pending[sel.key])&&!core.running;onTriggered:resetPart()}
    Cmd{id:aPreset;glyph:"preset";text:"Choose preset…";enabled:!!sel.presetType&&!core.running;onTriggered:showPresets()}
    Cmd{id:aSide;glyph:"side";text:"Side view";keys:"Ctrl+1";checkable:true;checked:viewMode===0;onTriggered:{viewMode=0;go(0)}}
    Cmd{id:aRear;glyph:"rear";text:"Rear view";keys:"Ctrl+2";checkable:true;checked:viewMode===1;onTriggered:{viewMode=1;go(0)}}
    Cmd{id:a3d;glyph:"cube";text:"3D view";keys:"Ctrl+3";checkable:true;checked:viewMode===2;onTriggered:{viewMode=2;go(0)}}
    Cmd{id:aFit;glyph:"fit";text:"Fit to window";keys:"Ctrl+0";onTriggered:viewMode===2?scene.reset():drawing.fit()}
    Cmd{id:aMarkers;text:"Show CG / CP markers";checkable:true;checked:true}
    Cmd{id:aMasses;glyph:"mass";text:"Show part masses";checkable:true;checked:prefs.masses;onToggled:prefs.masses=checked}
    Cmd{id:aXray;glyph:"xray";text:"X-ray 3D view";checkable:true;checked:scene.inside;onTriggered:scene.inside=checked}
    Cmd{id:aRoll;glyph:"roll";text:"Reset roll";onTriggered:drawing.angle=0}
    Cmd{id:aPrefs;glyph:"settings";text:"Preferences…";keys:"Ctrl+,";onTriggered:settings.open()}
    Cmd{id:aRun;glyph:"run";text:core.running?"Cancel run":"Run flight";keys:"F5";enabled:core.running||!!configs.length&&parts.length>2;onTriggered:core.running?cancelRun():launch()}
    Cmd{id:aRemoveConfig;glyph:"trash";text:"Delete flight configuration…";enabled:free&&canRemoveConfig&&!core.running&&batchNext<0;onTriggered:askRemoval(false)}
    Cmd{id:aRemoveSetup;glyph:"trash";text:"Delete saved setup…";enabled:free&&setupIndex>=0&&!core.running&&batchNext<0;onTriggered:askRemoval(true)}
    Cmd{id:aRunAll;glyph:"runall";text:"Run all setups";enabled:!!configs.length&&!core.running;onTriggered:whenSettled(()=>{batchNext=0;batch()})}
    Cmd{id:aStudy;glyph:"study";text:"Monte Carlo study";enabled:!!configs.length;onTriggered:{go(1);simTab=2;studyBox.open=true}}
    Cmd{id:aConditions;glyph:"wind";text:"Launch conditions…";onTriggered:{go(1);showConditions()}}
    Cmd{id:aMotors;glyph:"motors";text:"Motor library";keys:"Alt+5";enabled:!core.running;onTriggered:go(4)}
    Cmd{id:aMeasured;glyph:"measured";text:"Import measured CSV…";enabled:!!parts.length&&!core.busy;onTriggered:logFile.open()}
    Cmd{id:aDesign;glyph:"design";text:"Design workspace";keys:"Alt+1";onTriggered:go(0)}
    Cmd{id:aSimulation;glyph:"simulation";text:"Simulation workspace";keys:"Alt+2";onTriggered:go(1)}
    Cmd{id:aResults;glyph:"results";text:"Results";keys:"Alt+3";onTriggered:go(2)}
    Cmd{id:aReplay;glyph:"replay";text:"Replay";keys:"Alt+4";onTriggered:go(3)}
    Cmd{id:aBuilder;glyph:"builder";text:"Stage builder…";enabled:!core.running&&parts.length>0;onTriggered:stageBuilder.begin()}
    Cmd{id:aStaging;glyph:"stage";text:"Staging and flight phases";onTriggered:{go(1);simTab=1}}
    Cmd{id:aCompare;glyph:"compare";text:"Compare motors";enabled:!!configs.length;onTriggered:{go(1);simTab=3}}
    Cmd{id:aOptimize;glyph:"optimize";text:"Optimize design";keys:"Ctrl+Shift+O";enabled:!!configs.length;onTriggered:{go(1);simTab=4;prefs.props=true;focusMode=false}}
    Cmd{id:aRibbon;text:"Show the ribbon";keys:"Ctrl+F1";checkable:true;checked:ribbonOpen;onTriggered:setRibbonOpen(!ribbonOpen)}
    Cmd{id:aBrowser;glyph:"panelLeft";text:"Show the assembly";keys:"Ctrl+B";checkable:true;checked:prefs.browser;onTriggered:{prefs.browser=!prefs.browser;focusMode=false}}
    Cmd{id:aProps;glyph:"panelRight";text:"Show the side panel";keys:"Ctrl+I";checkable:true;checked:prefs.props;onTriggered:{prefs.props=!prefs.props;focusMode=false}}
    Cmd{id:aFocus;glyph:"focus";text:"Focus mode";keys:"F11";checkable:true;checked:focusMode;onTriggered:focusMode=!focusMode}
    Cmd{id:aSearch;glyph:"search";text:"Find a command…";keys:"Ctrl+K";onTriggered:commands.open()}
    Cmd{id:aHelp;glyph:"help";text:"Keyboard shortcuts";keys:"F1";onTriggered:help.open()}
    readonly property var allCommands:[aHome,aNew,aOpen,aExamples,aSave,aSaveAs,aPrint,aReport,aObj,aCsv,aRemoveFlight,aRemoveOthers,aQuit,aUndo,aRedo,aCut,aCopy,aPaste,aDuplicate,aDelete,aRename,aUp,aDown,aResetPart,aPreset,aSide,aRear,a3d,aFit,aRoll,aMarkers,aMasses,aXray,aRun,aRunAll,aRemoveConfig,aRemoveSetup,aStudy,aCompare,aOptimize,aStaging,aBuilder,aConditions,aMotors,aMeasured,aDesign,aSimulation,aResults,aReplay,aRibbon,aBrowser,aProps,aFocus,aPrefs,aHelp,aSearch]
    Shortcut{sequences:["Ctrl+Shift+Z"];enabled:free&&core.canRedo;onActivated:aRedo.trigger()}
    Shortcut{sequence:"Esc";enabled:dragKey!=="";onActivated:cancelDrag()}
    Shortcut{sequence:"Esc";enabled:dragKey===""&&core.running;onActivated:studyRunning?stopStudy():cancelRun()}
    Shortcut{sequence:"Shift+F10";enabled:free&&page===0;onActivated:treeMenu.popup(treeList,40,(treeList.itemAtIndex(active)?.y||0)-treeList.contentY+24)}

    component MenuRule:MenuSeparator {
        padding:0;implicitHeight:9
        contentItem:Item{
            Rectangle{anchors.verticalCenter:parent.verticalCenter;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:9;height:1;color:win.edge}
        }
    }
    component Item_:MenuItem {
        id:mi
        property string keys:action&&action.keys!==undefined?action.keys:""
        property string glyph:action&&action.glyph!==undefined?action.glyph:""
        Accessible.name:text.replace("&","")
        implicitHeight:32
        leftPadding:10;rightPadding:10;topPadding:0;bottomPadding:0
        indicator:null
        arrow:null
        background:Rectangle{radius:5;color:mi.highlighted&&mi.enabled?win.selBg:"transparent"}
        contentItem:RowLayout{
            spacing:10;opacity:mi.enabled?1:0.46
            Item{
                implicitWidth:17;implicitHeight:17
                Icon{
                    anchors.centerIn:parent;size:16
                    visible:name!==""
                    name:mi.checkable&&mi.checked?"check":mi.subMenu===recentMenu?"recent":mi.glyph
                    color:mi.highlighted||mi.checked?win.blue:win.sub
                }
            }
            Txt{Layout.fillWidth:true;Layout.minimumWidth:0;text:mi.text.replace("&","");font.pixelSize:13;color:win.ink}
            Small{visible:mi.keys!=="";text:mi.keys;Layout.maximumWidth:mi.width*0.42;horizontalAlignment:Text.AlignRight;color:mi.highlighted?win.ink:win.sub}
            Icon{visible:!!mi.subMenu;name:"chevronRight";size:14;color:win.sub}
        }
    }
    component Menu_: Menu {
        id:menuRoot
        implicitWidth:294;padding:5;overlap:2
        margins:6
        delegate:Item_{}
        background:Rectangle{
            implicitWidth:294;radius:9;border.color:win.line
            gradient:Gradient{
                GradientStop{position:0;color:win.dark?Qt.lighter(win.pane,1.10):win.pane}
                GradientStop{position:1;color:win.pane}
            }
            Rectangle{z:-1;x:1;y:4;width:parent.width;height:parent.height;radius:10;color:"#24000000"}
            Rectangle{anchors.fill:parent;anchors.margins:1;color:"transparent";radius:8;border.color:win.dark?"#0effffff":"#f4ffffff"}
        }
    }
    property MenuBar mainMenu: MenuBar {
        objectName:"mainMenu"
        padding:0;spacing:1
        background:Item{}
        delegate:MenuBarItem{
            id:mbi
            implicitHeight:30;implicitWidth:barText.implicitWidth+20
            leftPadding:8;rightPadding:8;topPadding:0;bottomPadding:0
            contentItem:Txt{id:barText;objectName:"menuLabel"+text;text:mbi.text.replace("&","");horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter;color:mbi.highlighted||mbi.down?win.ink:win.sub;font.pixelSize:13;font.weight:Font.Medium}
            background:Rectangle{
                radius:6;color:mbi.down?win.selBg:mbi.highlighted?win.raised:"transparent"
                border.width:mbi.highlighted||mbi.down?1:0;border.color:win.line
            }
        }
        Menu_{title:"&File";objectName:"fileMenu"
            Item_{action:aHome}
            Item_{action:aNew} Item_{action:aOpen}
            Menu_{
                id:recentMenu;title:"Open recent";enabled:recentRows.length>0
                Instantiator{
                    model:recentRows.slice(0,10)
                    delegate:Item_{required property var modelData;text:modelData.name+(modelData.exists?"":"   (missing)");onTriggered:openRecent(modelData)}
                    onObjectAdded:(i,o)=>recentMenu.insertItem(i,o)
                    onObjectRemoved:(i,o)=>recentMenu.removeItem(o)
                }
                MenuRule{}
                Item_{text:"Clear recent list";onTriggered:{prefs.recent="[]";recentRev++}}
            }
            Item_{action:aExamples} MenuRule{}
            Item_{action:aSave} Item_{action:aSaveAs} MenuRule{}
            Item_{action:aPrint}
            Item_{action:aReport} Item_{action:aObj} Item_{action:aCsv} MenuRule{}
            Item_{action:aPrefs} Item_{action:aQuit}
        }
        Menu_{title:"&Edit"
            Item_{action:aUndo} Item_{action:aRedo} MenuRule{}
            Item_{action:aCut} Item_{action:aCopy} Item_{action:aPaste} Item_{action:aDuplicate} Item_{action:aDelete} MenuRule{}
            Item_{action:aRename} Item_{action:aUp} Item_{action:aDown} MenuRule{}
            Item_{action:aPreset} Item_{action:aResetPart} MenuRule{}
            Item_{action:aSearch}
        }
        Menu_{title:"&View"
            Item_{action:aDesign} Item_{action:aSimulation} Item_{action:aResults} Item_{action:aReplay} Item_{action:aMotors} MenuRule{}
            Item_{action:aRibbon} Item_{action:aBrowser} Item_{action:aProps} Item_{action:aFocus} MenuRule{}
            Item_{action:aSide} Item_{action:aRear} Item_{action:a3d} MenuRule{}
            Item_{action:aFit} Item_{action:aRoll} Item_{action:aMarkers} Item_{action:aMasses} Item_{action:aXray} MenuRule{}
            Menu_{title:"Theme"
                Item_{text:"Studio dark";checkable:true;checked:prefs.theme===3;onTriggered:setTheme(3)}
                Item_{text:"Dark blue";checkable:true;checked:prefs.theme===0;onTriggered:setTheme(0)}
                Item_{text:"Light";checkable:true;checked:prefs.theme===1;onTriggered:setTheme(1)}
                Item_{text:"System";checkable:true;checked:prefs.theme===2;onTriggered:setTheme(2)}
            }
            Menu_{title:"Length unit"
                Item_{text:"Millimetre (mm)";checkable:true;checked:prefs.lengthUnit==="mm";onTriggered:prefs.lengthUnit="mm"}
                Item_{text:"Centimetre (cm)";checkable:true;checked:prefs.lengthUnit==="cm";onTriggered:prefs.lengthUnit="cm"}
                Item_{text:"Metre (m)";checkable:true;checked:prefs.lengthUnit==="m";onTriggered:prefs.lengthUnit="m"}
                Item_{text:"Inch (in)";checkable:true;checked:prefs.lengthUnit==="in";onTriggered:prefs.lengthUnit="in"}
            }
            Menu_{title:"Mass unit"
                Item_{text:"Gram (g)";checkable:true;checked:prefs.massUnit==="g";onTriggered:prefs.massUnit="g"}
                Item_{text:"Kilogram (kg)";checkable:true;checked:prefs.massUnit==="kg";onTriggered:prefs.massUnit="kg"}
                Item_{text:"Ounce (oz)";checkable:true;checked:prefs.massUnit==="oz";onTriggered:prefs.massUnit="oz"}
            }
            Item_{text:"Reduce motion";checkable:true;checked:prefs.reduced;onTriggered:prefs.reduced=checked}
        }
        Menu_{id:insertMenu;title:"&Insert"
            Item_{action:aBuilder}
            Instantiator{
                model:groups
                delegate:Menu_{
                    id:insertGroup
                    required property var modelData
                    title:modelData[0]
                    Instantiator{
                        model:insertGroup.modelData[1]
                        delegate:Item_{
                            required property string modelData
                            text:nameOf(modelData)
                            keys:parentFor(modelData)?"→ "+parentFor(modelData).name:""
                            enabled:!!parentFor(modelData)&&!core.running
                            onTriggered:tree("add",modelData)
                        }
                        onObjectAdded:(i,o)=>insertGroup.insertItem(i,o)
                        onObjectRemoved:(i,o)=>insertGroup.removeItem(o)
                    }
                }
                onObjectAdded:(i,o)=>insertMenu.insertMenu(i,o)
                onObjectRemoved:(i,o)=>insertMenu.removeMenu(o)
            }
        }
        Menu_{title:"&Simulation"
            Item_{action:aRun} Item_{action:aRunAll} Item_{action:aStudy} Item_{action:aCompare} Item_{action:aOptimize} Item_{action:aStaging} MenuRule{}
            Item_{action:aRemoveConfig} Item_{action:aRemoveSetup} MenuRule{}
            Item_{action:aRemoveFlight} Item_{action:aRemoveOthers} MenuRule{}
            Item_{action:aConditions} Item_{action:aMotors} Item_{action:aMeasured} MenuRule{}
            Item_{action:aSimulation} Item_{action:aResults} Item_{action:aReplay}
        }
        Menu_{title:"&Help"
            Item_{action:aHelp} Item_{action:aSearch}
            Item_{text:"About APOGEE";onTriggered:aboutDialog.open()}
        }
    }
    Menu_{
        id:treeMenu
        Item_{action:aCut} Item_{action:aCopy} Item_{action:aPaste} Item_{action:aDuplicate} MenuRule{}
        Item_{action:aRename} Item_{action:aUp} Item_{action:aDown} MenuRule{}
        Menu_{
            id:addMenu;title:"Add part inside"
            Instantiator{
                model:groups.reduce((a,g)=>a.concat(g[1]),[]).filter(k=>(sel.allowed||[]).includes(k))
                delegate:Item_{required property string modelData;text:nameOf(modelData);onTriggered:treeOp({action:"add",target:sel.key,kind:modelData})}
                onObjectAdded:(i,o)=>addMenu.insertItem(i,o)
                onObjectRemoved:(i,o)=>addMenu.removeItem(o)
            }
        }
        Item_{action:aPreset} Item_{action:aResetPart} MenuRule{}
        Item_{action:aDelete}
    }

    FileDialog {id:openDlg; nameFilters:["Designs (*.apogee *.aerion *.ork *.rkt *.CDX1 *.cdx1)","All files (*)"];onAccepted:{let f=selectedFile;guard(()=>core.open(f))}}
    FileDialog {id:saveDlg;fileMode:FileDialog.SaveFile;defaultSuffix:"apogee";nameFilters:["APOGEE project (*.apogee)"];onRejected:afterSaveDialog=null
        onAccepted:{
            const fn=afterSaveDialog
            afterSaveDialog=null
            const file=selectedFile
            saveTo(file,fn)
        }}
    FileDialog {id:motorFileDlg;title:"Import motor file";nameFilters:["Motor files (*.eng *.rse *.zip)","All files (*)"];onAccepted:importMotorFile(selectedFile)}
    FileDialog {id:pdfDlg;title:"Export printable design";fileMode:FileDialog.SaveFile;defaultSuffix:"pdf";nameFilters:["PDF (*.pdf)"];onAccepted:printDlg.write(selectedFile)}
    FileDialog {id:csvDlg;fileMode:FileDialog.SaveFile;defaultSuffix:"csv";nameFilters:["CSV (*.csv)"];onAccepted:core.csv(selectedFile,runId)}
    FileDialog {id:objDlg;fileMode:FileDialog.SaveFile;defaultSuffix:selectedNameFilter.index===1?"obj":"fbx";nameFilters:["FBX 3D model (*.fbx)","OBJ 3D model (*.obj)"];onAccepted:{let f=selectedFile,list=exportParts();whenSettled(()=>core.exportModel(f,list))}}
    FileDialog {id:logFile;nameFilters:["Flight log (*.csv *.tsv)"];onAccepted:columns.open()}

    // ---------- Building blocks ----------
    component Txt: Label {
        color:win.ink
        textFormat:Text.PlainText
        elide:Text.ElideRight
        verticalAlignment: Text.AlignVCenter
    }
    // Marks (✓ ✕ ▾ ▸ ⓘ) are not in Segoe UI. Naming the font Windows would pick anyway saves its search through every
    // installed font at startup (0.3 s, 2 s after a restart); the mark looks the same.
    readonly property string markFont:"MS UI Gothic"
    component Small:Txt {color:win.sub;font.pixelSize:12}
    component Heading:Txt {font.pixelSize:16;font.weight:Font.DemiBold}
    component Tag:Small {font.weight:Font.DemiBold;font.letterSpacing:1.2;font.pixelSize:11}
    component Rule:Rectangle {Layout.fillWidth:true;implicitHeight:1;color:win.edge}
    component Btn:Button {
        id:btn
        property bool primary:false
        property bool flatStyle:false
        implicitHeight:32
        implicitWidth:Math.max(32,label.implicitWidth+24)
        hoverEnabled:true
        opacity: enabled?1:0.45
        ToolTip.delay:500
        contentItem:Txt {id:label;text:btn.text;font.weight:Font.Medium;color:btn.primary?win.accentInk:win.ink;horizontalAlignment:Text.AlignHCenter}
        background:Rectangle {
            radius:6
            color:btn.down?win.edge:btn.hovered?win.raised:btn.flatStyle?"transparent":win.raised
            border.width:btn.activeFocus?2:1
            border.color:btn.activeFocus?win.blue:btn.flatStyle||btn.primary?"transparent":win.line
            Rectangle{
                anchors.fill:parent;radius:parent.radius;visible:btn.primary;opacity:btn.down?0.82:btn.hovered?0.92:1
                gradient:Gradient{orientation:Gradient.Horizontal;GradientStop{position:0;color:win.accent}GradientStop{position:1;color:win.accent2}}
            }
        }
    }
    component Field:TextField {
        property bool bad:false
        color:win.ink;selectionColor:win.accent;selectedTextColor:win.accentInk;selectByMouse:true;implicitHeight:32;leftPadding:9;rightPadding:9
        placeholderTextColor:win.sub
        background:Rectangle {color:win.field;radius:5;border.width:parent.activeFocus||parent.bad?2:1;border.color:parent.bad?win.danger:parent.activeFocus?win.blue:win.line}
    }
    component Card:Rectangle {color:win.pane;radius:win.studio?6:10;border.color:win.edge;clip:true}
    // ---------- Rail, ribbon and toolbar pieces ----------
    // A command button. With cmd it takes the command's text, shortcut and enabled state and runs it when clicked.
    component RibbonButton: AbstractButton {
        id:rb
        property string glyph:""
        property string part:""
        property Action cmd:null
        property string label:cmd?cmd.text.replace("…",""):text
        property string keys:cmd?cmd.keys:""
        property string tip:""
        property bool large:true
        property bool on:false
        property bool primary:false
        enabled:cmd?cmd.enabled:true
        onClicked:if(cmd)cmd.trigger()
        hoverEnabled:true;focusPolicy:Qt.NoFocus
        readonly property bool compact:win.width<1380
        implicitWidth:large?Math.max(compact?46:54,bigLabel.implicitWidth+(compact?7:14)):smallRow.implicitWidth+(compact?10:14)
        implicitHeight:large?66:22
        opacity:enabled?1:0.48
        Accessible.name:label
        ToolTip.visible:hovered;ToolTip.delay:500
        ToolTip.text:(tip||label)+(keys?"     "+keys:"")
        background:Rectangle{
            radius:7
            color:rb.down?win.edge:rb.on?Qt.rgba(win.accent.r,win.accent.g,win.accent.b,win.dark?0.22:0.12):rb.hovered?win.raised:"transparent"
            border.width:rb.on?1:0;border.color:Qt.rgba(win.accent.r,win.accent.g,win.accent.b,0.55)
            Rectangle{
                anchors.fill:parent;radius:7;visible:rb.primary;opacity:rb.hovered?0.9:1
                gradient:Gradient{orientation:Gradient.Horizontal;GradientStop{position:0;color:win.accent}GradientStop{position:1;color:win.accent2}}
            }
        }
        contentItem:Item{
            ColumnLayout{
                visible:rb.large;anchors.centerIn:parent;spacing:5
                Item{
                    Layout.alignment:Qt.AlignHCenter;implicitWidth:36;implicitHeight:26
                    Icon{anchors.centerIn:parent;visible:rb.part==="";name:rb.glyph;size:24;color:rb.primary?"#ffffff":rb.on?win.blue:win.ink}
                    PartIcon{anchors.centerIn:parent;visible:rb.part!=="";kind:rb.part;ink:win.ink;fill:win.accent;width:36;height:24}
                }
                Txt{id:bigLabel;text:rb.label;font.pixelSize:12;color:rb.primary?"#ffffff":rb.on?win.blue:win.ink;font.weight:rb.enabled?Font.Medium:Font.Normal;Layout.alignment:Qt.AlignHCenter}
            }
            RowLayout{
                id:smallRow;visible:!rb.large;anchors.verticalCenter:parent.verticalCenter;x:rb.compact?5:7;spacing:rb.compact?5:7
                Icon{name:rb.glyph;size:16;color:rb.on?win.blue:win.ink}
                Txt{text:rb.label;font.pixelSize:12}
            }
        }
    }
    component RibbonGroup: ColumnLayout {
        id:rg
        default property alias content:holder.data
        property string title
        spacing:2;Layout.fillHeight:true
        RowLayout{id:holder;spacing:2;Layout.alignment:Qt.AlignTop|Qt.AlignHCenter}
        Item{Layout.fillHeight:true}
        Small{text:rg.title.toUpperCase();font.letterSpacing:0.85;font.weight:Font.DemiBold;font.pixelSize:10;Layout.alignment:Qt.AlignHCenter;Layout.bottomMargin:4}
    }
    component RibbonStack: ColumnLayout {spacing:1;Layout.alignment:Qt.AlignTop}
    component RibbonSep: Rectangle {implicitWidth:1;Layout.fillHeight:true;Layout.topMargin:8;Layout.bottomMargin:8;Layout.leftMargin:win.width<1380?3:6;Layout.rightMargin:win.width<1380?3:6;color:win.edge}
    component IconBtn: AbstractButton {
        id:ib
        property string glyph
        property string tip
        property bool on:false
        property color tint:win.ink
        property real box:30
        hoverEnabled:true;focusPolicy:Qt.NoFocus
        implicitWidth:box;implicitHeight:box
        opacity:enabled?1:0.35
        Accessible.name:tip
        ToolTip.visible:hovered&&tip!=="";ToolTip.delay:500;ToolTip.text:tip
        background:Rectangle{radius:7;color:ib.down?win.edge:ib.on?Qt.rgba(win.accent.r,win.accent.g,win.accent.b,win.dark?0.25:0.14):ib.hovered?win.raised:"transparent"}
        contentItem:Item{Icon{anchors.centerIn:parent;name:ib.glyph;size:18;color:ib.on?win.blue:ib.tint}}
    }
    component RailBtn: AbstractButton {
        id:rl
        property string glyph
        property string tip
        property bool on:false
        hoverEnabled:true;focusPolicy:Qt.NoFocus
        implicitWidth:44;implicitHeight:44
        Layout.alignment:Qt.AlignHCenter
        opacity:enabled?1:0.4
        Accessible.name:tip
        ToolTip.visible:hovered;ToolTip.delay:300;ToolTip.text:tip
        background:Rectangle{
            radius:12;color:rl.hovered&&!rl.on?(win.studio?"#2f2f2f":"#1b2232"):"transparent"
            Rectangle{
                anchors.fill:parent;radius:12;visible:rl.on
                gradient:Gradient{orientation:Gradient.Horizontal;GradientStop{position:0;color:win.accent}GradientStop{position:1;color:win.accent2}}
            }
        }
        contentItem:Item{Icon{anchors.centerIn:parent;name:rl.glyph;size:22;color:rl.on?"#ffffff":rl.hovered?"#e8ecf3":win.studio?"#a0a0a0":"#8792a6"}}
    }
    component VSep: Rectangle {implicitWidth:1;implicitHeight:20;color:win.edge;Layout.leftMargin:3;Layout.rightMargin:3}
    // Combo and Check set every colour themselves. The stock style draws hovered list items with white text on a pale fill.
    component Combo: ComboBox {
        id:cb
        property var removable:null   // row => whether it shows a trash icon in the open list; a click there asks removeRow
        signal removeRow(int row)
        // The row the window means. Qt goes back to the first row when the length of a list changes; this keeps the list on it.
        property var pick
        function repick(){if(pick!==undefined&&currentIndex!==pick)currentIndex=pick}
        onPickChanged:repick()
        onCountChanged:Qt.callLater(repick)
        onModelChanged:Qt.callLater(repick)
        onActivated:Qt.callLater(repick)
        implicitHeight:32
        hoverEnabled:true
        font.pixelSize:13
        contentItem:Txt{leftPadding:10;rightPadding:cb.indicator.width+4;text:cb.displayText;font:cb.font}
        indicator:Txt{x:cb.width-width-10;anchors.verticalCenter:parent.verticalCenter;text:"▾";font.family:win.markFont;color:win.sub}
        background:Rectangle{implicitWidth:120;radius:5;color:cb.hovered?win.raised:win.field;border.width:cb.activeFocus?2:1;border.color:cb.activeFocus?win.blue:win.line}
        delegate:ItemDelegate{
            id:cbItem
            required property var modelData
            required property int index
            width:ListView.view?ListView.view.width:cb.width
            implicitHeight:30
            hoverEnabled:true
            highlighted:cb.highlightedIndex===index
            Loader{
                active:!!cb.removable&&!!cb.removable(cbItem.index)
                anchors.right:parent.right;anchors.rightMargin:3;anchors.verticalCenter:parent.verticalCenter
                sourceComponent:IconBtn{objectName:"rowDelete";box:26;glyph:"trash";tip:"Delete "+cbItem.contentItem.text;tint:win.danger;onClicked:{const row=cbItem.index;cb.popup.close();cb.removeRow(row)}}
            }
            contentItem:Txt{rightPadding:cb.removable?26:0;text:cb.textRole&&cbItem.modelData&&typeof cbItem.modelData==="object"?cbItem.modelData[cb.textRole]:cbItem.modelData;font.pixelSize:13;font.weight:cb.currentIndex===cbItem.index?Font.DemiBold:Font.Normal}
            background:Rectangle{radius:4;color:cbItem.highlighted||cbItem.hovered?win.selBg:"transparent"}
        }
        popup.background:Rectangle{color:win.pane;border.color:win.line;radius:6}
    }
    component TipMark:Txt {text:"ⓘ";font.family:win.markFont;anchors.verticalCenter:parent.verticalCenter}
    component Check: CheckBox {
        id:ck
        property bool tip:false   // an ⓘ after the text: there is an explanation to hover
        hoverEnabled:true
        contentItem:Txt{
            id:ckText;text:ck.text;leftPadding:ck.indicator.width+ck.spacing;rightPadding:ck.tip?21:0;font.pixelSize:13;wrapMode:Text.Wrap;elide:Text.ElideNone
            TipMark{visible:ck.tip;x:ckText.leftPadding+ckText.contentWidth+7;font.pixelSize:13}
        }
        indicator:Rectangle{
            x:ck.leftPadding;y:ck.topPadding+(ck.availableHeight-height)/2;width:18;height:18;radius:4
            color:ck.checked?win.accent:win.field;border.width:1.5;border.color:ck.checked?win.accent:ck.hovered||ck.activeFocus?win.blue:win.line
            Txt{anchors.centerIn:parent;text:"✓";font.family:win.markFont;visible:ck.checked;color:win.accentInk;font.pixelSize:13;font.bold:true}
        }
    }
    component Slide: Slider {
        id:sl
        background:Rectangle{
            x:sl.leftPadding;y:sl.topPadding+sl.availableHeight/2-height/2
            width:sl.availableWidth;height:4;radius:2;color:win.edge
            Rectangle{width:sl.visualPosition*parent.width;height:parent.height;radius:2;color:win.accent}
        }
        handle:Rectangle{
            x:sl.leftPadding+sl.visualPosition*(sl.availableWidth-width);y:sl.topPadding+sl.availableHeight/2-height/2
            width:16;height:16;radius:8;color:sl.pressed?win.accent:win.pane;border.width:2;border.color:sl.activeFocus?win.blue:win.accent
        }
    }
    component LookSlider: RowLayout {
        id:ls
        property var host
        property string label
        property string key
        property real from:0
        property real to:1
        property real fallback:1
        property real value:host&&host.look&&typeof host.look[key]==="number"?host.look[key]:fallback
        Layout.fillWidth:true;spacing:8
        Small{text:ls.label;color:win.ink;Layout.preferredWidth:118}
        Slide{
            Layout.fillWidth:true;from:ls.from;to:ls.to;value:ls.value
            onPressedChanged:if(pressed)win.beginGesture(win.selKey+"/look/"+ls.key);else win.flushEdits()
            onMoved:{let change={};change[ls.key]=Number(value.toFixed(2));ls.host.patch(change,60)}
        }
        Small{text:Math.round(ls.value*100)+" %";Layout.preferredWidth:40;horizontalAlignment:Text.AlignRight}
    }
    component StepHead: RowLayout {
        id:sh
        property int number
        property string title
        Layout.fillWidth:true;Layout.topMargin:8;spacing:8
        Rectangle{implicitWidth:22;implicitHeight:22;radius:11;color:win.accent
            Txt{anchors.centerIn:parent;text:sh.number;color:win.accentInk;font.pixelSize:12;font.bold:true}}
        Txt{text:sh.title;font.pixelSize:14;font.weight:Font.DemiBold;Layout.fillWidth:true}
    }
    component CheckRow: RowLayout {
        id:cr
        required property var modelData
        Layout.fillWidth:true;spacing:8
        Rectangle{
            Layout.alignment:Qt.AlignTop;Layout.topMargin:1;implicitWidth:18;implicitHeight:18;radius:9
            color:[win.good,win.caution,win.danger,win.sub,win.blue][cr.modelData.level]
            Txt{anchors.centerIn:parent;text:["✓","!","✕","?","i"][cr.modelData.level];font.family:cr.modelData.level===0||cr.modelData.level===2?win.markFont:win.font.family;color:"#ffffff";font.pixelSize:11;font.bold:true}
        }
        ColumnLayout{
            Layout.fillWidth:true;spacing:0
            Txt{text:cr.modelData.title;font.pixelSize:13;font.weight:Font.Medium;Layout.fillWidth:true}
            Small{text:cr.modelData.note;Layout.fillWidth:true;wrapMode:Text.Wrap}
            Btn{visible:!!cr.modelData.suggestion;text:cr.modelData.suggestion?.label||"";flatStyle:true;implicitHeight:26;onClicked:win.applySuggestion(cr.modelData.suggestion)}
        }
    }
    component ResultSwitch: RowLayout {
        spacing:4
        Btn{text:"Flights";primary:win.shownResult===0;flatStyle:win.shownResult!==0;enabled:records.length>0;onClicked:resultView=0}
        Btn{visible:!!study;text:"Dispersion";primary:win.shownResult===1;flatStyle:win.shownResult!==1;onClicked:resultView=1}
        Btn{visible:!!comparison;text:"Motors";primary:win.shownResult===2;flatStyle:win.shownResult!==2;onClicked:resultView=2}
    }
    component Stat: Rectangle {
        id:st
        property string label
        property string value
        property string note:""
        Layout.fillWidth:true;implicitHeight:page===2?62:74;radius:8;color:win.raised
        Column{
            anchors.verticalCenter:parent.verticalCenter;anchors.left:parent.left;anchors.right:parent.right;anchors.leftMargin:12;anchors.rightMargin:8;spacing:2
            Small{text:st.label;width:parent.width;elide:Text.ElideRight;wrapMode:Text.NoWrap}
            Txt{font.pixelSize:page===2?17:19;font.weight:Font.DemiBold;text:st.value;width:parent.width;elide:Text.ElideRight}
            Small{text:st.note;visible:st.note!=="";width:parent.width}
        }
    }
    // A motor drawn to scale: casing, nozzle and designation.
    component MotorGlyph: Item {
        id:mg
        property real length:70
        property real diameter:18
        property real k:1
        property string label:""
        implicitWidth:Math.max(8,length*k);implicitHeight:Math.max(5,diameter*k)
        Rectangle{anchors.fill:parent;radius:Math.min(3,height/3);color:"#e8742c";border.color:Qt.darker("#e8742c",1.4)}
        Rectangle{width:Math.max(2,Math.min(parent.width*0.12,parent.height*0.6));height:parent.height*0.7;anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;color:"#5b3315";radius:1}
        Rectangle{width:Math.max(2,parent.width*0.06);height:parent.height;color:"#f6d2b6";opacity:0.7}
        Txt{anchors.centerIn:parent;text:mg.label;visible:mg.label!==""&&parent.width>contentWidth+14&&parent.height>=13;color:"#2a1405";font.pixelSize:Math.min(12,parent.height-3);font.bold:true}
    }
    component Modal:Dialog {
        anchors.centerIn:Overlay.overlay
        width:Math.min(510,win.width-60)
        modal:true
        padding:22
        standardButtons:Dialog.Ok
        onOpened:win.modals++
        onClosed:win.modals=Math.max(0,win.modals-1)
        background:Rectangle {color:win.pane;radius:12;border.color:win.line}
    }
    component Section: ColumnLayout {
        id:section
        property string title
        property bool open:!prefs.closedGroups.split(",").includes(title)
        default property alias body:inner.data
        Layout.fillWidth:true;spacing:8
        Rectangle{
            Layout.fillWidth:true;implicitHeight:30;radius:5;color:head.hovered?win.raised:win.chrome
            HoverHandler{id:head}
            RowLayout{
                anchors.fill:parent;anchors.leftMargin:4
                Txt{text:section.open?"▾":"▸";font.family:win.markFont;color:win.sub;Layout.preferredWidth:14}
                Tag{text:section.title.toUpperCase();color:section.open?win.blue:win.sub;Layout.fillWidth:true}
            }
            TapHandler{onTapped:{
                let closed=prefs.closedGroups.split(",").filter(x=>x&&x!==section.title)
                if(section.open)closed.push(section.title)
                prefs.closedGroups=closed.join(",")
            }}
        }
        ColumnLayout{id:inner;visible:section.open;Layout.fillWidth:true;Layout.leftMargin:4;spacing:10}
    }

    // One editable property. Its text and slider keep the user's draft while the engine catches up.
    component PropRow: ColumnLayout {
        id:pr
        required property string modelData
        property string key:modelData
        property string partKey:win.selKey
        property var specs:win.sel.spec||[]
        property var spec:specs.find(s=>s.key===key)||({})
        property string kind:spec.type||""
        property bool numeric:kind==="num"||kind==="int"
        property real scale:spec.unit==="mm"?win.lenScale:spec.unit==="g"?win.massScale:1
        property string unitText:spec.unit==="mm"?prefs.lengthUnit:spec.unit==="g"?prefs.massUnit:spec.unit||""
        property var engineValue:spec.value
        property bool locked:!!spec.enable&&!specs.find(s=>s.key===spec.enable)?.value
        property real lo:0
        property real hi:1
        property string problem:""
        property var startValue
        property var lastSent
        Layout.fillWidth:true;spacing:4
        visible:kind!==""
        opacity:locked?0.5:1
        function display(v){return typeof v==="number"&&isFinite(v)?String(Number((v/scale).toFixed(kind==="int"?0:4))):""}
        function snap(v){
            if(kind==="int")return Math.round(v)
            let step=Math.pow(10,Math.floor(Math.log10(Math.max(1e-9,hi-lo))-2))
            return Number((Math.round(v/step)*step).toFixed(6))
        }
        function rerange(){
            let v=Math.abs(Number(engineValue)||0)/scale,mn=spec.min/scale,mx=spec.max/scale
            // Never grow from the slider's own value, or each drag to the end would stretch the range again.
            let top=Math.min(mx,Math.max(spec.hi/scale,v))
            if(!(top>mn))top=mn+1
            lo=mn<0?Math.max(mn,-top):mn;hi=top
        }
        function sync(){
            if(!numeric)return
            if(!slider.pressed){rerange();slider.value=(Number(engineValue)||0)/scale}
            if(!entry.activeFocus){entry.text=display(engineValue);entry.bad=false;problem=""}
        }
        property real specHi:spec.hi||0
        onEngineValueChanged:sync()
        onSpecHiChanged:sync()
        onScaleChanged:sync()
        Component.onCompleted:sync()
        function begin(){startValue=engineValue;win.beginGesture(partKey+"/"+key)}
        function push(v,delay){
            let n=kind==="int"?Math.round(v*scale):v*scale
            if(!(n>=spec.min-1e-9&&n<=spec.max+1e-9)){problem="Use "+display(spec.min)+" to "+display(spec.max)+(unitText?" "+unitText:"");entry.bad=true;return false}
            problem="";entry.bad=false;lastSent=n
            win.setField(partKey,key,n,delay)
            return true
        }
        function typed(t){
            let s=t.trim().replace(",",".")
            if(s===""||/^[-+]?\.?$/.test(s)||/e[-+]?$/i.test(s)){problem="";entry.bad=false;return}
            let v=Number(s)
            if(!isFinite(v)){problem="Enter a number";entry.bad=true;return}
            if(kind==="int"&&!Number.isInteger(v)){problem="Use a whole number";entry.bad=true;return}
            if(push(v,350)&&!slider.pressed){if(v>hi)hi=v;if(v<lo)lo=v;slider.value=v}
        }
        function revert(){
            if(startValue!==undefined&&startValue!==null)win.setField(partKey,key,startValue,0)
            entry.text=display(startValue??engineValue);problem="";entry.bad=false
            treeList.forceActiveFocus()
        }
        RowLayout{
            visible:pr.numeric||pr.kind==="choice";Layout.fillWidth:true
            Small{
                id:labelText;text:pr.spec.label||"";rightPadding:pr.spec.tip?21:0;Layout.fillWidth:true;color:win.ink;font.pixelSize:13
                TipMark{visible:!!pr.spec.tip;x:labelText.contentWidth+7;font.pixelSize:13;color:win.ink}
                HoverHandler{id:labelHover}
                ToolTip.visible:labelHover.hovered&&!!pr.spec.tip;ToolTip.text:pr.spec.tip||"";ToolTip.delay:300
            }
            Small{text:pr.unitText;visible:pr.numeric&&pr.unitText.length>5}
        }
        RowLayout{
            visible:pr.numeric;Layout.fillWidth:true;spacing:8
            Slide{
                id:slider;Layout.fillWidth:true;from:pr.lo;to:pr.hi;enabled:!pr.locked
                stepSize:pr.kind==="int"?1:0;snapMode:pr.kind==="int"?Slider.SnapAlways:Slider.NoSnap
                onPressedChanged:{win.sliding=pressed;if(pressed)pr.begin();else{pr.rerange();win.flushEdits()}}
                onMoved:{let v=pr.snap(value);entry.text=pr.display(v*pr.scale);pr.push(v,150)}
                Accessible.name:pr.spec.label||""
            }
            Field{
                id:entry;Layout.preferredWidth:(pr.kind==="int"?60:82)+rightPadding;horizontalAlignment:Text.AlignRight;enabled:!pr.locked
                rightPadding:suffix.visible?suffix.implicitWidth+16:9
                Small{
                    id:suffix;text:pr.unitText;visible:text.length>0&&text.length<=5
                    anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter
                    color:entry.activeFocus?win.blue:win.sub
                }
                inputMethodHints:Qt.ImhFormattedNumbersOnly
                onTextEdited:pr.typed(text)
                onActiveFocusChanged:{
                    if(activeFocus){pr.begin();selectAll()}
                    else{win.flushEdits();if(bad||pr.problem!==""){text=pr.display(pr.engineValue);bad=false;pr.problem=""}}
                }
                onAccepted:win.flushEdits()
                Keys.onEscapePressed:pr.revert()
                Accessible.name:pr.spec.label||""
            }
        }
        Check{
            visible:pr.kind==="bool";text:pr.spec.label||"";tip:!!pr.spec.tip;checked:!!pr.engineValue;enabled:!pr.locked;padding:0
            ToolTip.visible:hovered&&!!pr.spec.tip;ToolTip.text:pr.spec.tip||"";ToolTip.delay:300
            onToggled:{win.beginGesture(pr.partKey+"/"+pr.key);win.setField(pr.partKey,pr.key,checked,0)}
        }
        Combo{
            id:choiceBox;visible:pr.kind==="choice";Layout.fillWidth:true;enabled:!pr.locked
            model:(pr.spec.choices||[]).map(c=>c[1])
            currentIndex:(pr.spec.choices||[]).findIndex(c=>c[0]===pr.engineValue)
            displayText:((pr.spec.choices||[]).find(c=>c[0]===pr.engineValue)||["",""])[1]
            onActivated:i=>{win.beginGesture(pr.partKey+"/"+pr.key);win.setField(pr.partKey,pr.key,pr.spec.choices[i][0],0)}
        }
        Small{visible:pr.key==="shape";text:win.shapeHints[pr.engineValue]||"";wrapMode:Text.Wrap;Layout.fillWidth:true}
        Small{visible:pr.problem!=="";text:pr.problem;color:win.danger;Layout.fillWidth:true;wrapMode:Text.Wrap}
    }

    // ---------- Dialogs ----------
    Modal {id:columns;title:"Map flight log columns";standardButtons:Dialog.Ok|Dialog.Cancel
        contentItem:ColumnLayout{
            spacing:12
            Txt{Layout.fillWidth:true;text:"Use a header row and numeric data. Column numbers start at 1. Time starts at the first sample. Match the altitude datum before comparison.";wrapMode:Text.Wrap}
            RowLayout{Txt{text:"Time";Layout.fillWidth:true}SpinBox{id:tCol;from:1;to:1000;editable:true;value:1}Combo{id:tUnit;model:["Seconds","Milliseconds"]}}
            RowLayout{Txt{text:"Altitude";Layout.fillWidth:true}SpinBox{id:hCol;from:1;to:1000;editable:true;value:2}Combo{id:hUnit;model:["Metres","Feet"]}}
        }
        onAccepted:{let f=logFile.selectedFile,o={t:tCol.value-1,h:hCol.value-1,ms:tUnit.currentIndex===1,ft:hUnit.currentIndex===1};whenSettled(()=>core.telemetry(f,o))}
    }
    Modal {
        id:removal;objectName:"removeSimulationDialog"
        property bool saved:false
        property int index:-1
        property int revision:-1
        property string label:""
        property var linked:[]
        title:saved?"Delete saved setup?":"Delete flight configuration?"
        standardButtons:Dialog.NoButton
        contentItem:ColumnLayout{
            spacing:14
            Txt{Layout.fillWidth:true;wrapMode:Text.Wrap;font.weight:Font.DemiBold;text:removal.label}
            ScrollView{
                visible:removal.linked.length>0;Layout.fillWidth:true
                Layout.preferredHeight:Math.min(138,linkedNames.implicitHeight)
                contentWidth:availableWidth;clip:true
                Txt{id:linkedNames;width:parent.width;wrapMode:Text.Wrap;color:win.caution;text:(removal.linked.length===1?"This also deletes the linked setup":"This also deletes "+removal.linked.length+" linked setups")+"\n• "+removal.linked.join("\n• ")}
            }
            Txt{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(!removal.saved&&configs.length===1?"A fresh default configuration will take its place. ":"")+"Completed flights will stay in Results. You can undo this change with Ctrl+Z."}
            RowLayout{
                Layout.alignment:Qt.AlignRight;spacing:10
                Btn{text:"Cancel";onClicked:removal.reject()}
                Btn{objectName:"confirmRemoval";text:"Delete";enabled:!core.busy&&removal.revision===designRev;onClicked:removal.accept()
                    contentItem:Txt{text:"Delete";color:"white";horizontalAlignment:Text.AlignHCenter}
                    implicitWidth:86
                    background:Rectangle{radius:6;color:parent.hovered?"#bc3037":"#a62731"}}
            }
        }
        onAccepted:{
            if(revision!==designRev||core.busy)return
            if(saved)dropSetup(index)
            else deleteConfiguration(index)
        }
    }
    Modal {
        id:flightRemoval;objectName:"removeFlightDialog"
        property var ids:[]
        property string label:""
        property string detail:""
        property string keeps:""
        title:ids.length===1?"Delete flight?":"Delete flights?"
        standardButtons:Dialog.NoButton
        contentItem:ColumnLayout{
            spacing:14
            Txt{Layout.fillWidth:true;wrapMode:Text.Wrap;font.weight:Font.DemiBold;text:flightRemoval.label}
            Txt{visible:text!=="";Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.sub;text:flightRemoval.keeps?"Only "+flightRemoval.keeps+" stays.":flightRemoval.detail}
            Txt{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"The design, its configurations and setups stay as they are. Ctrl+Z brings "+(flightRemoval.ids.length===1?"the flight":"the flights")+" back until you change the design."}
            RowLayout{
                Layout.alignment:Qt.AlignRight;spacing:10
                Btn{text:"Cancel";onClicked:flightRemoval.reject()}
                Btn{objectName:"confirmFlightRemoval";text:"Delete";onClicked:flightRemoval.accept()
                    contentItem:Txt{text:"Delete";color:"white";horizontalAlignment:Text.AlignHCenter}
                    implicitWidth:86
                    background:Rectangle{radius:6;color:parent.hovered?"#bc3037":"#a62731"}}
            }
        }
        onAccepted:deleteFlights(ids)
        onClosed:keepPromise()
    }
    Modal {
        id:aboutDialog
        objectName:"aboutApogee"
        title:"About APOGEE"
        width:Math.min(540,win.width-60)
        contentItem:ColumnLayout {
            spacing:12
            RowLayout {
                spacing:14
                Image {source:win.dark?"logo-mark-dark.png":"logo-mark.png";sourceSize.width:52;sourceSize.height:52;fillMode:Image.PreserveAspectFit}
                ColumnLayout {
                    spacing:3
                    Heading {text:"APOGEE 0.5.0";font.pixelSize:22}
                    Small {text:"Windows x64 preview  ·  Copyright © 2026 liszenx"}
                }
            }
            Rule {}
            Txt {
                Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
                text:"You may use, modify and redistribute APOGEE under the GNU General Public License, version 3. It comes with no warranty."
            }
            Txt {
                Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
                text:"Flight simulations use OpenRocket 24.12 by Sampo Niskanen and contributors. This independent project is not endorsed by OpenRocket or Apogee Components."
            }
            Small {
                Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
                text:"Built with Qt 6.8.3, Qt for Python, Temurin 17, Python 3.12 and Gson. OpenRocket includes iText 5.5.13.3 (AGPLv3)."
            }
            Small {
                Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
                text:"For education only. Predictions have not been validated against measured flights."
            }
            RowLayout {
                Btn {text:"Source code";primary:true;onClicked:Qt.openUrlExternally("https://github.com/liszenx/APOGEE")}
                Btn {text:"License";onClicked:Qt.openUrlExternally(Qt.resolvedUrl("../docs/GPL-3.0.txt"))}
                Btn {text:"Third-party notices";onClicked:Qt.openUrlExternally(Qt.resolvedUrl("../docs/Notices.txt"))}
            }
        }
    }
    Modal {id:errorDialog;title:"APOGEE"; contentItem:Txt{text:notice;wrapMode:Text.Wrap;elide:Text.ElideNone;maximumLineCount:16}}
    Modal {
        id:discard
        objectName:"unsavedDialog"
        title:"Save changes before continuing?"
        standardButtons:Dialog.Save|Dialog.Discard|Dialog.Cancel
        contentItem:Txt{text:"Discard removes this project’s unsaved changes and its recovery copy.";wrapMode:Text.WordWrap}
        onAccepted:win.resolveChanges("save")
        onDiscarded:{close();win.resolveChanges("discard")}
        onRejected:win.resolveChanges("cancel")
    }
    Modal {
        id:recover
        objectName:"recoveryDialog"
        title:"Recover unsaved work?"
        standardButtons:Dialog.Ok|Dialog.Cancel
        contentItem:ColumnLayout{
            spacing:12
            Txt{Layout.fillWidth:true;text:"Select a copy to open as an unsaved project. Cancel keeps all copies for later.";wrapMode:Text.WordWrap}
            Combo{id:copyChoice;objectName:"recoveryChoice";Layout.fillWidth:true;model:core.recoveryLabels}
        }
        onAccepted:{win.welcomeOpen=false;const i=copyChoice.currentIndex;whenSettled(()=>core.recoverAt(i))}
        onRejected:whenSettled(()=>core.example("__blank"))
    }
    Modal {id:report;title:"Import report";contentItem:Txt{wrapMode:Text.Wrap;elide:Text.ElideNone;maximumLineCount:20;text:(doc.report||[]).join("\n\n")+"\n\n"+parts.length+" components     •     "+configs.length+" simulations\nOpenRocket 24.12  /  Imported scripts disabled"}}
    Modal {id:help;title:"Keyboard shortcuts";width:Math.min(920,win.width-60)
        contentItem:ColumnLayout{
            spacing:6
            GridLayout{
                columns:2;columnSpacing:28;rowSpacing:5
                Repeater{
                    model:[["Alt+1 … 5","Design, Simulation, Results, Replay, Motor library"],["Ctrl+K","Search every command"],["Ctrl+F1","Collapse or expand the ribbon"],["Ctrl+B / Ctrl+I","Hide or show the assembly / side panel"],["F11","Focus mode: only the model or results"],["F5 / Esc","Run the flight / cancel a run or study"],["Ctrl+E","Export the flight as CSV"],["Ctrl+Shift+O","Optimize the design"],["Ctrl+N / O / S","New, open, save"],["Ctrl+Shift+S","Save as"],["Ctrl+P","Print / export PDF"],["Ctrl+Z / Ctrl+Y","Undo / redo (in a text box: text undo)"],["Ctrl+X / C / V","Cut, copy, paste the selected part"],["Ctrl+D","Duplicate the selected part"],["Del","Delete the selected part"],["F2","Rename in the tree"],["Ctrl+Up / Ctrl+Down","Move the part up or down"],["↑ ↓ ← →","Walk and fold the tree"],["Shift+F10","Tree context menu"],["Ctrl+1 / 2 / 3","Side, rear, 3D view"],["Ctrl+0","Fit the drawing"],["Middle-drag or Ctrl+drag","Pan the view"],["Wheel","Zoom the view"],["Esc","Cancel a drag or restore a field"]]
                    delegate:Item{
                        required property var modelData
                        required property int index
                        implicitWidth:row.implicitWidth;implicitHeight:row.implicitHeight
                        Layout.fillWidth:true;Layout.preferredWidth:1
                        RowLayout{id:row;anchors.left:parent.left;anchors.right:parent.right
                            Txt{text:modelData[0];font.weight:Font.DemiBold;Layout.preferredWidth:165}
                            Small{text:modelData[1];Layout.fillWidth:true}
                        }
                    }
                }
            }
            Rule{Layout.topMargin:8}
            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Drag a part in the tree onto a line to reorder it, or onto a part to place it inside. Every change updates the design immediately; one drag or one typing session is one undo step. Right-click a part for more actions. Save as .apogee to keep the source, overrides and flight history. Results are for educational use and have not been validated against measured flights."}
        }
    }
    Modal {
        id:presetDialog;width:Math.min(1050,win.width-50);title:"Choose a preset   /   "+nameOf(sel.kind||"")
        standardButtons:Dialog.Close
        contentItem:ColumnLayout{
            spacing:12
            RowLayout{
                Field{id:catalogFilter;Layout.fillWidth:true;placeholderText:"Filter by manufacturer, part number or description"}
                Check{id:legacy;text:"Include legacy"}
            }
            RowLayout{
                Repeater{
                    model:["Manufacturer","Part number","Description","Outer mm","Inner mm","Length mm"]
                    Tag{text:modelData;Layout.preferredWidth:[142,142,190,85,85,94][index];Layout.fillWidth:index===2}
                }
                Item{Layout.preferredWidth:92}
            }
            ListView{
                id:catalogRows;Layout.fillWidth:true;Layout.preferredHeight:Math.min(450,win.height-340);clip:true
                model:presets.filter(p=>(legacy.checked||!p.legacy)&&(p.maker+" "+p.code+" "+p.label).toLowerCase().includes(catalogFilter.text.toLowerCase()))
                ScrollBar.vertical:ScrollBar{}
                delegate:Rectangle{
                    id:catalogRow;required property var modelData;required property int index
                    width:catalogRows.width-13;height:46;color:rowHover.hovered?edge:index%2?pane:raised;radius:5
                    HoverHandler{id:rowHover}
                    TapHandler{onDoubleTapped:applyPreset(catalogRow.modelData)}
                    RowLayout{
                        anchors.fill:parent
                        Repeater{
                            model:[catalogRow.modelData.maker,catalogRow.modelData.code,catalogRow.modelData.label||"—",fmt(catalogRow.modelData.od),fmt(catalogRow.modelData.inner),fmt(catalogRow.modelData.len)]
                            Txt{text:modelData;Layout.preferredWidth:[142,142,190,85,85,94][index];Layout.fillWidth:index===2;font.pixelSize:13;leftPadding:5}
                        }
                        Btn{text:"Use";Layout.preferredWidth:79;onClicked:applyPreset(catalogRow.modelData)}
                    }
                }
            }
            Small{text:catalogRows.count+" presets   •   A preset replaces this part’s settings. Undo restores them."}
        }
    }
    Modal {
        id:conditions
        width:Math.min(win.width-70,1020);title:"Launch conditions and simulation options"
        standardButtons:Dialog.NoButton
        property var draft:({})
        // Field groups: wind (average model), atmosphere (custom only), site, launch rod, solver.
        property var groups:[
            [["deviation","Standard deviation","m/s"],["turbulence","Turbulence intensity","%"],["direction","Wind direction","°"]],
            [["temperature","Temperature","°C"],["pressure","Pressure","mbar"]],
            [["latitude","Latitude","° N"],["longitude","Longitude","° E"]],
            [["rodLength","Length","m"],["rodAngle","Angle from vertical","°"],["rodDirection","Direction","°"]],
            [["stepAngle","Maximum step angle","°"],["maxTime","Maximum flight time","s"]]]
        readonly property var earthModels:[["FLAT","Flat Earth (fastest)"],["SPHERICAL","Spherical Earth"],["WGS84","WGS84 ellipsoid (most accurate)"]]
        property var repeaters:[windFields,airFields,siteFields,rodFields,solverFields]
        function averageWind(){let it=settingsFields.itemAt(0);let v=Number(it?.value.text);return isFinite(v)&&it.value.text.trim()?v:(config.wind||0)}
        function turbulenceName(pc){return pc<1?"None":pc<5?"Very low":pc<10?"Low":pc<15?"Medium":pc<20?"High":pc<25?"Very high":"Extreme"}
        function entryFor(key){for(let r of repeaters)for(let j=0;j<r.count;j++)if(r.itemAt(j).key===key)return r.itemAt(j);return null}
        // Deviation and turbulence describe the same gusts: deviation = turbulence × average speed.
        function linked(key){
            let w=averageWind(),dev=entryFor("deviation"),tur=entryFor("turbulence")
            if(!dev||!tur||!(w>0))return
            if(key==="deviation"){let v=Number(dev.value.text);if(isFinite(v))tur.value.text=String(Number((100*v/w).toFixed(2)))}
            else{let v=Number(tur.value.text);if(isFinite(v))dev.value.text=String(Number((v/100*w).toFixed(3)))}
        }
        function begin(reset=false){
            let d=Object.assign({},config,reset?{}:extras)
            let w=averageWind()
            d.turbulence=w>0?100*(d.deviation||0)/w:0
            if(d.maxTime===undefined)d.maxTime=1200
            if(d.stepAngle===undefined)d.stepAngle=3
            draft=d
            windMode.currentIndex=d.windType==="MULTI_LEVEL"?1:0
            stdAtmos.checked=d.isa
            followWind.checked=d.intoWind
            earth.currentIndex=Math.max(0,earthModels.findIndex(m=>m[0]===(d.geodetic||"FLAT")))
            layerInput.text=(d.levels||[]).map(l=>[l.altitude,l.speed,l.direction,l.deviation].join(", ")).join("\n")
            for(let group of repeaters)for(let j=0;j<group.count;j++){
                let item=group.itemAt(j)
                item.value.text=String(Number((d[item.key]||0).toFixed(5)))
            }
            open()
        }
        function apply(){
            let result={windType:windMode.currentIndex?"MULTI_LEVEL":"AVERAGE",isa:stdAtmos.checked,intoWind:followWind.checked,geodetic:earthModels[earth.currentIndex][0]}
            for(let group of repeaters)for(let j=0;j<group.count;j++){
                let item=group.itemAt(j)
                if(!item.enabled||item.key==="turbulence")continue
                let val=item.value.text.trim()
                if(!val||!isFinite(Number(val)))return warn("Check "+item.label.toLowerCase()+".")
                result[item.key]=Number(val)
            }
            if(windMode.currentIndex){
                let levels=[]
                for(let line of layerInput.text.trim().split("\n")){
                    let cells=line.split(",")
                    if(cells.length!==4 || cells.some(v=>!v.trim()||!isFinite(Number(v))))return warn("Each wind level needs four numbers.")
                    let f=cells.map(Number)
                    if(levels.length && f[0]<=levels[levels.length-1].altitude)return warn("List levels in ascending altitude order.")
                    levels.push({altitude:f[0],speed:f[1],direction:f[2],deviation:f[3]})
                }
                result.levels=levels
            }
            extras=result;close()
        }
        component Entry:RowLayout{
            required property var modelData
            property string key:modelData[0]
            property string label:modelData[1]
            property alias value:v
            Layout.fillWidth:true;spacing:8
            Small{text:modelData[1];Layout.fillWidth:true;elide:Text.ElideRight}
            Field{id:v;Layout.preferredWidth:92;onTextEdited:if(key==="deviation"||key==="turbulence")conditions.linked(key)}
            Small{text:modelData[2];Layout.preferredWidth:34}
        }
        component Box:Rectangle{
            default property alias content:col.data
            property string title
            Layout.fillWidth:true;Layout.alignment:Qt.AlignTop;implicitHeight:col.implicitHeight+28;radius:8
            color:"transparent";border.color:win.edge
            ColumnLayout{id:col;anchors.fill:parent;anchors.margins:14;spacing:9
                Heading{text:parent.parent.title}}
        }
        contentItem:ColumnLayout{
            spacing:14
            GridLayout{
                columns:3;columnSpacing:14;rowSpacing:14;Layout.fillWidth:true
                Box{
                    title:"Wind";Layout.rowSpan:2
                    Combo{id:windMode;model:["Average wind","Multi-level wind"];Layout.fillWidth:true}
                    Small{visible:!windMode.currentIndex;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Average speed "+fmt(conditions.averageWind(),1)+" m/s, set in the Simulation panel. Turbulence is the gust spread as a share of it."}
                    Small{visible:!!windMode.currentIndex;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"One level per line: altitude ("+(config.reference||"MSL")+" m), speed (m/s), direction (°), deviation (m/s)"}
                    ScrollView{visible:!!windMode.currentIndex;Layout.fillWidth:true;Layout.preferredHeight:110;clip:true
                        TextArea{id:layerInput;color:ink;selectByMouse:true;background:Rectangle{color:field;radius:6;border.color:line}}
                    }
                    Repeater{id:windFields;model:conditions.groups[0]
                        Entry{enabled:!windMode.currentIndex;opacity:enabled?1:0.45}
                    }
                    Small{
                        visible:!windMode.currentIndex;color:win.blue
                        text:{let f=conditions.entryFor("turbulence");let v=Number(f?.value.text);return isFinite(v)?conditions.turbulenceName(v)+" turbulence":""}
                    }
                }
                Box{
                    title:"Atmosphere"
                    Check{id:stdAtmos;text:"International Standard Atmosphere"}
                    Repeater{id:airFields;model:conditions.groups[1]
                        Entry{enabled:!stdAtmos.checked;opacity:enabled?1:0.45}
                    }
                }
                Box{
                    title:"Launch rod"
                    Repeater{id:rodFields;model:conditions.groups[3]
                        Entry{enabled:key!=="rodDirection"||!followWind.checked;opacity:enabled?1:0.45}
                    }
                    Check{id:followWind;text:"Always launch straight into or with the wind"}
                }
                Box{
                    title:"Launch site"
                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Elevation is set in the Simulation panel. Latitude changes gravity and, with a round Earth, the drift."}
                    Repeater{id:siteFields;model:conditions.groups[2];Entry{}}
                }
                Box{
                    title:"Simulation options"
                    RowLayout{Layout.fillWidth:true;spacing:8
                        Small{text:"Earth model";Layout.fillWidth:true}
                        Combo{id:earth;model:conditions.earthModels.map(m=>m[1]);Layout.preferredWidth:210}}
                    Repeater{id:solverFields;model:conditions.groups[4];Entry{}}
                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Time step and random seed are in the Simulation panel. Smaller steps are more accurate and slower. The time limit is checked at each flight event, as in OpenRocket."}
                }
            }
            Rule{}
            RowLayout{
                Btn{text:"Reset to configuration";flatStyle:true;onClicked:conditions.begin(true)}
                Item{Layout.fillWidth:true}
                Btn{text:"Cancel";onClicked:conditions.close()}
                Btn{text:"Apply";primary:true;onClicked:conditions.apply()}
            }
        }
    }
    // Optional guided builder for a new lower stage. The engine plans it (same code that builds it), so the preview is
    // exactly what is added. It only inserts: existing stages keep every setting.
    Modal {
        id:stageBuilder
        objectName:"stageBuilder"
        width:Math.min(win.width-70,900);title:"Add a stage"
        standardButtons:Dialog.NoButton
        property var plan:null
        property var motor:null
        property string asked:""
        readonly property var stages:win.parts.filter(p=>p.kind==="AxialStage"&&p.parent===win.parts[0]?.key)
        readonly property var positions:stages.slice(1).map((s,k)=>"Between "+stages[k].name+" and "+s.name).concat(stages.length?["Below "+stages[stages.length-1].name+" (new bottom booster)"]:[])
        function num(f){let v=f.text.trim();return v&&isFinite(Number(v))?Number(v):undefined}
        function spec(){
            let s={index:where.currentIndex+1,motor:motor?motor.key:"",fins:["copy","trapezoid","none"][finKind.currentIndex],recovery:["none","streamer","chute"][recKind.currentIndex],transition:joint.checked}
            if(nameField.text.trim())s.name=nameField.text.trim()
            let d=num(diaField),l=num(lenField),v=num(descentField)
            if(d!==undefined)s.diameter=d
            if(l!==undefined)s.length=l
            if(v!==undefined)s.descent=v
            return s
        }
        readonly property bool current:!!plan&&asked===JSON.stringify(spec())
        function ask(){planTimer.restart()}
        function begin(){
            if(!stages.length)return
            plan=null;motor=null;nameField.text="";diaField.text="";lenField.text="";descentField.text="";joint.checked=true
            where.currentIndex=positions.length-1;finKind.currentIndex=0;recKind.currentIndex=0
            open();ask()
        }
        function add(){
            if(!current||plan.errors.length)return
            let s=spec(),m=motor,mi=plan.mountIndex,name=plan.name
            close()
            win.treeOp({action:"stage",target:win.parts[0].key,spec:s},undefined,next=>{
                if(m){win.setDraft("motors",next+mi,["motor"],m.key);win.setDraft("motors",next+mi,["ejectionDelay"],0)}
            })
            win.toast("Added "+name+(m?" with "+m.code+" (0 s delay) in this flight setup":""))
        }
        onMotorChanged:ask()
        Timer{id:planTimer;interval:200;onTriggered:win.whenSettled(()=>{stageBuilder.asked=JSON.stringify(stageBuilder.spec());core.vehicle(win.configId,{stagePlan:stageBuilder.spec()})})}
        component Line:RowLayout{
            property string label
            default property alias content:cell.data
            Layout.fillWidth:true;spacing:10
            Small{text:parent.label;Layout.preferredWidth:92}
            RowLayout{id:cell;Layout.fillWidth:true;Layout.preferredWidth:1;spacing:8}
        }
        contentItem:ColumnLayout{
            spacing:12
            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Builds a complete lower stage from your choices and adds it to the rocket. Nothing already in the rocket is changed. Blank fields use the value shown in grey, taken from the stage above or the motor."}
            GridLayout{
                columns:2;columnSpacing:20;rowSpacing:10;Layout.fillWidth:true
                ColumnLayout{
                    Layout.fillWidth:true;Layout.preferredWidth:1;Layout.alignment:Qt.AlignTop;spacing:9
                    Line{label:"Position";Combo{id:where;objectName:"builderWhere";model:stageBuilder.positions;Layout.fillWidth:true;onActivated:stageBuilder.ask()}}
                    Line{label:"Name";Field{id:nameField;placeholderText:"Booster";Layout.fillWidth:true;onTextEdited:stageBuilder.ask()}}
                    Line{label:"Motor"
                        Small{text:stageBuilder.motor?stageBuilder.motor.code+"  ·  "+fmt(stageBuilder.motor.diameter,0)+" × "+fmt(stageBuilder.motor.length,0)+" mm":"None yet";color:stageBuilder.motor?win.ink:win.sub;Layout.fillWidth:true}
                        Btn{text:"Choose…";onClicked:{win.stagingTarget="__builder";stageBuilder.close();win.go(4);win.toast("Choose the new stage's motor, then double-click it")}}
                        Btn{text:"Clear";flatStyle:true;visible:!!stageBuilder.motor;onClicked:stageBuilder.motor=null}}
                    Line{label:"Body diameter";Field{id:diaField;objectName:"builderDiameter";placeholderText:stageBuilder.plan?fmt(stageBuilder.plan.aboveDiameter,1):"";Layout.fillWidth:true;onTextEdited:stageBuilder.ask()}Small{text:"mm"}}
                    Line{label:"Body length";Field{id:lenField;placeholderText:stageBuilder.plan?fmt(stageBuilder.plan.length,0):"";Layout.fillWidth:true;onTextEdited:stageBuilder.ask()}Small{text:"mm"}}
                    Check{id:joint;visible:!!stageBuilder.plan&&Math.abs((stageBuilder.num(diaField)??stageBuilder.plan.aboveDiameter)-stageBuilder.plan.aboveDiameter)>0.05
                        text:stageBuilder.plan?"Conical transition from "+fmt(stageBuilder.plan.aboveDiameter,1)+" mm":"";onToggled:stageBuilder.ask()}
                    Line{label:"Fins";Combo{id:finKind;model:["Copy from the stage above","Trapezoid sized to this body","None"];Layout.fillWidth:true;onActivated:stageBuilder.ask()}}
                    Line{label:"Recovery";Combo{id:recKind;objectName:"builderRecovery";model:["None (tumbles)","Streamer","Parachute"];Layout.fillWidth:true;onActivated:stageBuilder.ask()}}
                    Line{label:"Descent rate";visible:recKind.currentIndex===2;Field{id:descentField;placeholderText:"5";Layout.fillWidth:true;onTextEdited:stageBuilder.ask()}Small{text:"m/s"}}
                }
                Rectangle{
                    Layout.fillWidth:true;Layout.preferredWidth:1;Layout.alignment:Qt.AlignTop;implicitHeight:pv.implicitHeight+28;radius:8;color:"transparent";border.color:win.edge
                    ColumnLayout{
                        id:pv;anchors.fill:parent;anchors.margins:14;spacing:6
                        property var p:stageBuilder.plan
                        Heading{text:"What will be built"}
                        Small{visible:!pv.p;text:"Working it out…"}
                        Repeater{
                            model:pv.p&&!pv.p.errors.length?[
                                ["Body",fmt(pv.p.diameter,1)+" × "+fmt(pv.p.length,0)+" mm, wall "+fmt(pv.p.wall,1)+" mm"],
                                ["Motor mount",pv.p.mount.kind==="body"?"The body tube (the motor fills it)":"Inner tube "+fmt(pv.p.mount.inner,1)+" mm inside × "+fmt(pv.p.mount.length,0)+" mm, two centering rings"],
                                ["Joint",pv.p.transition?"Conical transition "+fmt(pv.p.transition.fore,1)+" → "+fmt(pv.p.transition.aft,1)+" mm, "+fmt(pv.p.transition.length,0)+" mm long":"Same diameter as the stage above"],
                                ["Fins",pv.p.fins.kind==="none"?"None":(pv.p.fins.kind==="copy"?"Copy of the stage above's, ":"Trapezoid, ")+pv.p.fins.count+" fins"+(pv.p.fins.root?", root "+fmt(pv.p.fins.root,0)+" mm, span "+fmt(pv.p.fins.span,0)+" mm":"")],
                                ["Recovery",pv.p.recovery.kind==="chute"?"Parachute "+fmt(pv.p.recovery.chute.diameter,0)+" mm, "+fmt(pv.p.recovery.chute.descent,1)+" m/s at sea level (Cd "+pv.p.recovery.chute.cd+"), opens at its apogee":pv.p.recovery.kind==="streamer"?"Streamer, opens at its apogee":"None, it tumbles down"],
                                ["Mass",massText(pv.p.dryMass)+" empty"+(pv.p.motor?", "+massText(pv.p.loadedMass)+" with the motor":"")]]:[]
                            RowLayout{required property var modelData;Layout.fillWidth:true;spacing:10
                                Small{text:modelData[0];color:win.sub;Layout.preferredWidth:96;Layout.alignment:Qt.AlignTop}
                                Small{text:modelData[1];color:win.ink;Layout.fillWidth:true;wrapMode:Text.Wrap}}
                        }
                        Repeater{model:pv.p?pv.p.errors:[];RowLayout{required property string modelData;Layout.fillWidth:true;spacing:7
                            Small{text:"✕";font.family:win.markFont;color:win.danger;Layout.alignment:Qt.AlignBaseline}
                            Small{text:parent.modelData;color:win.danger;Layout.fillWidth:true;Layout.alignment:Qt.AlignBaseline;wrapMode:Text.Wrap}}}
                        Repeater{model:pv.p?pv.p.notes.concat(pv.p.lights?[pv.p.lights]:[]).concat(pv.p.motor?[]:["No motor yet: the stage is dead weight until you choose one, and the stages above it cannot light."]):[]
                            Small{required property string modelData;text:"•  "+modelData;color:win.caution;Layout.fillWidth:true;wrapMode:Text.Wrap}}
                        Small{visible:!!pv.p&&!pv.p.errors.length;Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.sub
                            text:"Stability for every flight phase is checked in Simulation once it is added. Undo removes the whole stage."}
                    }
                }
            }
            Rule{}
            RowLayout{
                Item{Layout.fillWidth:true}
                Btn{text:"Cancel";onClicked:stageBuilder.close()}
                Btn{text:"Add stage";objectName:"builderAdd";primary:true;enabled:stageBuilder.current&&!stageBuilder.plan.errors.length;onClicked:stageBuilder.add()}
            }
        }
    }
    // Printable design, as OpenRocket's "Print / Export PDF": report, parts, 1:1 templates and the fin marking guide.
    Modal {
        id:printDlg
        objectName:"printDialog"
        title:"Print / export PDF"
        width:Math.min(win.width-70,520)
        standardButtons:Dialog.NoButton
        property var saved:null
        property bool openAfter:openCheck.checked
        readonly property var sectionList:[["report","Design report","Drawing to scale, key figures, motors and every stored simulation run by the engine"],
            ["parts","Parts detail","Every part with type, material, size and mass"],
            ["templates","Cutting templates (1:1)","Fins, centering rings and bulkheads, nose cone profile, transition wraps"],
            ["guide","Fin marking guide","Strips to wrap round each tube, marking fins, lugs and rail buttons"]]
        function options(){
            let s=[];for(let i=0;i<sectionRep.count;i++)if(sectionRep.itemAt(i).checked)s.push(sectionList[i][0])
            return {sections:s,paper:paper.currentIndex?"letter":"a4",flights:!!sectionRep.itemAt(0)?.flights,index:win.configId}
        }
        function write(url){close();win.whenSettled(()=>core.printPdf(url,options()))}
        contentItem:ColumnLayout{
            spacing:10
            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"One PDF with the sections you choose, for the configuration selected in Simulation ("+(win.configs[win.configId]?.name||"")+"). Templates are full size: print at 100 %."}
            Repeater{
                id:sectionRep
                model:printDlg.sectionList
                ColumnLayout{
                    required property var modelData
                    required property int index
                    property alias checked:box.checked
                    property alias flights:runs.checked
                    Layout.fillWidth:true;spacing:0
                    Check{id:box;text:modelData[1];checked:true}
                    Small{text:modelData[2];Layout.leftMargin:30;Layout.fillWidth:true;wrapMode:Text.Wrap}
                    Check{id:runs;visible:index===0;enabled:box.checked;checked:true;Layout.leftMargin:26;text:"Include the stored simulations (runs each one)"}
                }
            }
            RowLayout{Layout.fillWidth:true;spacing:10
                Small{text:"Paper"}
                Combo{id:paper;model:["A4","US Letter"];Layout.preferredWidth:150;currentIndex:Qt.locale().measurementSystem===Locale.ImperialUSSystem?1:0}
                Item{Layout.fillWidth:true}
                Check{id:openCheck;objectName:"printOpen";text:"Open when done";checked:true}}
            Rule{}
            RowLayout{
                Item{Layout.fillWidth:true}
                Btn{text:"Cancel";onClicked:printDlg.close()}
                Btn{text:"Export PDF…";primary:true;objectName:"printExport"
                    enabled:{for(let i=0;i<sectionRep.count;i++)if(sectionRep.itemAt(i)?.checked)return true;return false}
                    onClicked:pdfDlg.open()}
            }
        }
    }
    Modal {id:examples;title:"OpenRocket examples";standardButtons:Dialog.Cancel
        contentItem:ListView{implicitHeight:420;clip:true;model:exampleNames
            delegate:Btn{width:ListView.view.width;text:modelData;flatStyle:true;onClicked:{examples.close();openExample(modelData)}}}}
    Modal {id:commands;title:"Find a command";standardButtons:Dialog.Close;onOpened:{query.clear();query.forceActiveFocus()}
        property bool used:false   // its rows are made just before it first shows, not at every start
        onAboutToShow:used=true
        contentItem:ColumnLayout{
            spacing:2
            Field{id:query;Layout.fillWidth:true;placeholderText:"Type to filter";Layout.bottomMargin:8
                Keys.onReturnPressed:{let a=allCommands.find(c=>c.enabled&&c.text.toLowerCase().includes(query.text.toLowerCase()));if(a){commands.close();a.trigger()}}}
            ScrollView{
                id:commandList;Layout.fillWidth:true;Layout.preferredHeight:Math.min(420,win.height-260);clip:true
                ColumnLayout{
                    width:commandList.availableWidth;spacing:1
                    Repeater{
                        model:commands.used?allCommands:[]
                        Btn{
                            required property var modelData
                            Layout.fillWidth:true;flatStyle:true;enabled:modelData.enabled
                            visible:modelData.text.toLowerCase().includes(query.text.toLowerCase())
                            contentItem:RowLayout{Txt{text:modelData.text;Layout.fillWidth:true}Small{text:modelData.keys}}
                            onClicked:{commands.close();modelData.trigger()}
                        }
                    }
                }
            }
        }
    }
    Modal {id:settings;title:"Preferences"
        contentItem:ColumnLayout{
            spacing:10
            GridLayout{
                columns:2;columnSpacing:16;rowSpacing:10;Layout.fillWidth:true
                Txt{text:"Theme"}
                Combo{Layout.fillWidth:true;objectName:"themeChoice";model:["Dark blue","Light","System","Studio dark"];currentIndex:prefs.theme;onActivated:setTheme(currentIndex)}
                Txt{text:"Length unit"}
                Combo{Layout.fillWidth:true;model:["mm","cm","m","in"];currentIndex:model.indexOf(prefs.lengthUnit);onActivated:prefs.lengthUnit=model[currentIndex]}
                Txt{text:"Mass unit"}
                Combo{Layout.fillWidth:true;model:["g","kg","oz"];currentIndex:model.indexOf(prefs.massUnit);onActivated:prefs.massUnit=model[currentIndex]}
                Txt{text:"Exhaust effects"}
                Combo{objectName:"effectsQuality";Layout.fillWidth:true;model:["Off","Low","Medium","High"];currentIndex:prefs.plume;onActivated:prefs.plume=currentIndex}
            }
            Check{text:"Lower effects automatically when the replay runs slowly";checked:prefs.plumeAdaptive;onToggled:prefs.plumeAdaptive=checked}
            Check{text:"Show CG and CP markers";checked:aMarkers.checked;onToggled:aMarkers.checked=checked}
            Check{text:"Reduce motion";checked:prefs.reduced;onToggled:prefs.reduced=checked}
            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Units change what you see and type. Projects always store millimetres and grams."}
        }
    }

    // ---------- Workspace ----------
    RowLayout {
        anchors.fill:parent
        spacing:0
        // ---------- Rail: chooses the workspace ----------
        Rectangle {
            id:rail;objectName:"rail"
            Layout.fillHeight:true;implicitWidth:60;color:win.railBg
            ColumnLayout{
                anchors.fill:parent;anchors.topMargin:10;anchors.bottomMargin:12;spacing:6
                Image {
                    objectName:"appLogo"
                    source:"logo-mark-dark.png"
                    Layout.preferredWidth:38;Layout.preferredHeight:38;Layout.alignment:Qt.AlignHCenter;Layout.bottomMargin:12
                    sourceSize:Qt.size(76,76);smooth:true;mipmap:true;fillMode:Image.PreserveAspectFit
                }
                Repeater{
                    model:[["design","Design","Alt+1"],["simulation","Simulation","Alt+2"],["results","Results","Alt+3"],["replay","Replay","Alt+4"],["motors","Motor library","Alt+5"]]
                    RailBtn{
                        required property var modelData
                        required property int index
                        objectName:"rail"+index;glyph:modelData[0];tip:modelData[1]+"     "+modelData[2]
                        on:page===index;enabled:!core.running||index!==4;onClicked:go(index)
                    }
                }
                Item{Layout.fillHeight:true}
                RailBtn{glyph:dark?"sun":"moon";tip:dark?"Light theme":"Dark theme";onClicked:setTheme(dark?1:prefs.darkTheme)}
                RailBtn{glyph:"settings";tip:"Preferences     Ctrl+,";onClicked:settings.open()}
                RailBtn{glyph:"help";tip:"Keyboard shortcuts     F1";onClicked:help.open()}
            }
        }
        ColumnLayout{
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            // ---------- Top bar: menus, document, quick actions, command search, run ----------
            Rectangle{
                id:topBar;objectName:"topBar"
                Layout.fillWidth:true;implicitHeight:44;color:win.chrome
                Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:win.edge}
                RowLayout{
                    anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:10;spacing:4
                    Txt{text:"APOGEE";font.pixelSize:14;font.bold:true;font.letterSpacing:3.5;Layout.rightMargin:8}
                    Item{id:menuSlot;implicitWidth:mainMenu.implicitWidth;implicitHeight:30;Component.onCompleted:mainMenu.parent=menuSlot}
                    VSep{}
                    IconBtn{glyph:"undo";tip:"Undo     Ctrl+Z";enabled:aUndo.enabled;onClicked:aUndo.trigger()}
                    IconBtn{glyph:"redo";tip:"Redo     Ctrl+Y";enabled:aRedo.enabled;onClicked:aRedo.trigger()}
                    IconBtn{glyph:"save";tip:"Save     Ctrl+S";enabled:aSave.enabled;onClicked:aSave.trigger()}
                    VSep{}
                    Rectangle{
                        objectName:"documentChip"
                        implicitWidth:docRow.implicitWidth+22;implicitHeight:28;radius:7;color:win.raised
                        Layout.minimumWidth:72;Layout.maximumWidth:Math.max(106,topBar.width-860)
                        RowLayout{
                            id:docRow;anchors.verticalCenter:parent.verticalCenter;x:11;width:Math.min(implicitWidth,parent.width-22);spacing:7
                            Rectangle{implicitWidth:7;implicitHeight:7;radius:4;color:core.dirty?win.caution:win.good}
                            Txt{objectName:"projectLabel";text:win.projectName;font.pixelSize:13;font.weight:Font.Medium;Layout.fillWidth:true;Layout.minimumWidth:0;elide:Text.ElideMiddle}
                        }
                        HoverHandler{id:docHover}
                        ToolTip.visible:docHover.hovered;ToolTip.delay:400
                        ToolTip.text:(core.path||"Working copy, not saved to a file yet")+(core.dirty?"\nUnsaved changes":"")
                    }
                    Item{Layout.fillWidth:true}
                    Rectangle{
                        objectName:"commandSearch"
                        implicitWidth:topBar.width<1000?34:Math.min(280,Math.max(170,topBar.width*0.2));implicitHeight:30;radius:7
                        color:win.field;border.color:searchHover.hovered?win.accent:win.edge
                        RowLayout{
                            anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:6;spacing:8
                            Icon{name:"search";size:15;color:win.sub}
                            Small{visible:topBar.width>=1000;text:"Search commands";Layout.fillWidth:true}
                            Rectangle{visible:topBar.width>=1000;implicitWidth:kbd.implicitWidth+10;implicitHeight:20;radius:4;color:win.raised;border.color:win.edge
                                Small{id:kbd;anchors.centerIn:parent;text:"Ctrl+K";font.pixelSize:11}}
                        }
                        HoverHandler{id:searchHover;cursorShape:Qt.PointingHandCursor}
                        TapHandler{onTapped:commands.open()}
                    }
                    Item{implicitWidth:6}
                    AbstractButton{
                        id:runBtn;objectName:"runButton"
                        enabled:aRun.enabled;onClicked:aRun.trigger();hoverEnabled:true;focusPolicy:Qt.NoFocus
                        implicitHeight:32;implicitWidth:runRow.implicitWidth+28
                        opacity:enabled?1:0.45
                        ToolTip.visible:hovered;ToolTip.delay:400;ToolTip.text:core.running?"Cancel     F5 or Esc":"Run flight     F5"
                        background:Rectangle{
                            radius:8;opacity:runBtn.down?0.8:runBtn.hovered?0.92:1
                            gradient:Gradient{orientation:Gradient.Horizontal
                                GradientStop{position:0;color:core.running?win.danger:win.accent}
                                GradientStop{position:1;color:core.running?Qt.darker(win.danger,1.15):win.accent2}}
                        }
                        contentItem:Item{
                            RowLayout{id:runRow;anchors.centerIn:parent;spacing:8
                                Icon{name:core.running?"stop":"run";size:14;color:"#ffffff"}
                                Txt{text:core.running?"Cancel":"Run flight";color:"#ffffff";font.weight:Font.DemiBold;font.pixelSize:13}}
                        }
                    }
                }
            }
            // ---------- Ribbon: the commands of this workspace, in tabs and labelled groups ----------
            Rectangle{
                id:ribbon;objectName:"ribbon"
                Layout.fillWidth:true;implicitHeight:ribbonCol.implicitHeight;color:win.chrome;visible:!focusMode
                Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:win.edge}
                ColumnLayout{
                    id:ribbonCol;anchors.left:parent.left;anchors.right:parent.right;spacing:0
                    RowLayout{
                        Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:8;Layout.topMargin:4;Layout.preferredHeight:30;spacing:2
                        Repeater{
                            id:ribbonTabRepeater
                            model:ribbonTabs
                            AbstractButton{
                                id:rtab
                                required property string modelData
                                required property int index
                                objectName:"ribbonTab"+index
                                property bool on:ribbonTab===index
                                property bool usable:page!==2||[records.length>0,!!study,!!comparison,!!optimum][index]
                                enabled:usable;hoverEnabled:true;focusPolicy:Qt.NoFocus
                                padding:0;implicitHeight:28;implicitWidth:tabText.implicitWidth+24
                                opacity:enabled?1:0.4
                                onClicked:chooseRibbonTab(index)
                                background:Rectangle{
                                    radius:6
                                    color:rtab.on?win.selBg:rtab.hovered?win.raised:"transparent"
                                    border.width:rtab.on?1:0
                                    border.color:Qt.rgba(win.blue.r,win.blue.g,win.blue.b,0.34)
                                }
                                contentItem:Txt{id:tabText;text:rtab.modelData;horizontalAlignment:Text.AlignHCenter;font.pixelSize:13
                                    font.weight:rtab.on?Font.DemiBold:Font.Normal;color:rtab.on&&!win.studio?win.blue:win.ink}
                            }
                        }
                        Item{Layout.fillWidth:true}
                        IconBtn{
                            visible:ribbonOpen&&ribbonBody.interactive;enabled:ribbonBody.contentX>0
                            glyph:"chevronLeft";box:26;tip:"Scroll tools left"
                            onClicked:ribbonBody.contentX=Math.max(0,ribbonBody.contentX-ribbonBody.width*0.72)
                        }
                        IconBtn{
                            visible:ribbonOpen&&ribbonBody.interactive;enabled:ribbonBody.contentX<ribbonBody.contentWidth-ribbonBody.width-1
                            glyph:"chevronRight";box:26;tip:"Scroll tools right"
                            onClicked:ribbonBody.contentX=Math.min(ribbonBody.contentWidth-ribbonBody.width,ribbonBody.contentX+ribbonBody.width*0.72)
                        }
                        Small{text:["Design","Simulation","Results","Replay","Motor library"][page];font.pixelSize:11;font.letterSpacing:1.2;font.weight:Font.DemiBold;Layout.rightMargin:6}
                        IconBtn{objectName:"ribbonToggle";glyph:ribbonOpen?"chevronUp":"chevronDown";box:26;tip:(ribbonOpen?"Collapse":"Expand")+" the ribbon     Ctrl+F1";onClicked:setRibbonOpen(!ribbonOpen)}
                    }
                    Flickable{
                        id:ribbonBody;objectName:"ribbonBody"
                        Layout.fillWidth:true;Layout.preferredHeight:visible?96:0;visible:ribbonOpen
                        contentWidth:Math.max(width,ribbonRows.implicitWidth+24);contentHeight:height;clip:true
                        interactive:contentWidth>width;boundsBehavior:Flickable.StopAtBounds;flickableDirection:Flickable.HorizontalFlick
                        ScrollBar.horizontal:ScrollBar{policy:ribbonBody.interactive?ScrollBar.AsNeeded:ScrollBar.AlwaysOff}
                        RowLayout{
                            id:ribbonRows;x:10;height:ribbonBody.height;spacing:0
                            // Design · Model
                            RowLayout{
                                visible:page===0&&designTab===0;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Add parts"
                                    Repeater{
                                        model:[["NoseCone","Nose cone"],["BodyTube","Body tube"],["Transition","Transition"],["TrapezoidFinSet","Fins"],["LaunchLug","Launch lug"],["InnerTube","Inner tube"],["TvcMount","TVC mount"],["CenteringRing","Ring"],["Bulkhead","Bulkhead"],["Parachute","Parachute"],["Streamer","Streamer"],["MassComponent","Mass"]]
                                        RibbonButton{
                                            required property var modelData
                                            property var host:parentFor(modelData[0])
                                            objectName:"add"+modelData[0];part:modelData[0];label:modelData[1];enabled:!!host&&!core.running
                                            tip:host?"Add "+nameOf(modelData[0]).toLowerCase()+" to "+host.name:"Select a part that can hold "+nameOf(modelData[0]).toLowerCase()+" first"
                                            onClicked:tree("add",modelData[0])
                                        }
                                    }
                                    RibbonButton{objectName:"allParts";glyph:"more";label:"All parts";tip:"Every part type, with search";on:adding&&prefs.props&&!focusMode;onClicked:{adding=true;prefs.props=true;focusMode=false}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Edit"
                                    RibbonStack{RibbonButton{large:false;glyph:"cut";cmd:aCut} RibbonButton{large:false;glyph:"copy";cmd:aCopy} RibbonButton{large:false;glyph:"paste";cmd:aPaste}}
                                    RibbonStack{RibbonButton{large:false;glyph:"duplicate";cmd:aDuplicate} RibbonButton{large:false;glyph:"trash";cmd:aDelete} RibbonButton{large:false;glyph:"rename";cmd:aRename}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Arrange"
                                    RibbonStack{RibbonButton{large:false;glyph:"up";cmd:aUp} RibbonButton{large:false;glyph:"down";cmd:aDown}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Part"
                                    RibbonStack{RibbonButton{large:false;glyph:"preset";cmd:aPreset;label:"Preset"} RibbonButton{large:false;glyph:"reset";cmd:aResetPart;label:"Reset settings"}}
                                }
                            }
                            // Design · Stages
                            RowLayout{
                                visible:page===0&&designTab===1;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Build"
                                    RibbonButton{objectName:"openBuilder";glyph:"builder";cmd:aBuilder;label:"Stage builder";tip:"Add a complete lower stage: body, motor mount, fins and recovery"}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Add"
                                    Repeater{
                                        model:[["AxialStage","Stage"],["ParallelStage","Boosters"],["PodSet","Pods"]]
                                        RibbonButton{
                                            required property var modelData
                                            property var host:parentFor(modelData[0])
                                            part:modelData[0];label:modelData[1];enabled:!!host&&!core.running
                                            tip:host?"Add "+nameOf(modelData[0]).toLowerCase()+" to "+host.name:"Select a part that can hold "+nameOf(modelData[0]).toLowerCase()+" first"
                                            onClicked:tree("add",modelData[0])
                                        }
                                    }
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Flight"
                                    RibbonButton{glyph:"stage";cmd:aStaging;label:"Staging";tip:"Motors, ignition and separation of every stage, and the vehicle in each flight phase"}
                                }
                            }
                            // Design · View
                            RowLayout{
                                visible:page===0&&designTab===2;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"View"
                                    RibbonButton{glyph:"side";label:"Side";keys:"Ctrl+1";on:viewMode===0;onClicked:viewMode=0}
                                    RibbonButton{glyph:"rear";label:"Rear";keys:"Ctrl+2";on:viewMode===1;onClicked:viewMode=1}
                                    RibbonButton{glyph:"cube";label:"3D";keys:"Ctrl+3";on:viewMode===2;onClicked:viewMode=2}
                                    RibbonButton{glyph:"fit";cmd:aFit;label:"Fit"}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Show"
                                    RibbonStack{
                                        RibbonButton{large:false;glyph:"cgcp";label:"CG and CP";on:aMarkers.checked;onClicked:aMarkers.checked=!aMarkers.checked}
                                        RibbonButton{large:false;glyph:"mass";label:"Part masses";on:prefs.masses;onClicked:prefs.masses=!prefs.masses}
                                        RibbonButton{large:false;glyph:"xray";label:"X-ray (3D)";on:scene.inside;onClicked:scene.inside=!scene.inside}
                                    }
                                    RibbonStack{RibbonButton{large:false;glyph:"roll";cmd:aRoll}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Layout"
                                    RibbonStack{
                                        RibbonButton{large:false;glyph:"panelLeft";label:"Assembly";keys:"Ctrl+B";on:prefs.browser;onClicked:aBrowser.trigger()}
                                        RibbonButton{large:false;glyph:"panelRight";label:"Side panel";keys:"Ctrl+I";on:prefs.props;onClicked:aProps.trigger()}
                                        RibbonButton{large:false;glyph:"focus";label:"Focus mode";keys:"F11";on:focusMode;onClicked:aFocus.trigger()}
                                    }
                                }
                            }
                            // Simulation · Flight
                            RowLayout{
                                visible:page===1;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Setup"
                                    RibbonButton{objectName:"simTabSetup";glyph:"list";label:"Flight setup";on:simTab===0&&prefs.props;onClicked:{simTab=0;prefs.props=true;focusMode=false}}
                                    RibbonButton{glyph:"stage";label:"Staging";on:simTab===1&&prefs.props;onClicked:{simTab=1;prefs.props=true;focusMode=false}}
                                    RibbonButton{glyph:"wind";cmd:aConditions;label:"Conditions"}
                                    RibbonButton{glyph:"motor";cmd:aMotors}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Run"
                                    RibbonButton{glyph:core.running?"stop":"run";cmd:aRun;primary:!core.running;label:core.running?"Cancel":"Run flight"}
                                    RibbonButton{glyph:"runall";cmd:aRunAll;label:"Run all"}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Analysis"
                                    RibbonButton{glyph:"study";label:"Monte Carlo";tip:"Monte Carlo study: dispersion, landing ellipses, confidence intervals";on:simTab===2&&prefs.props;onClicked:{simTab=2;prefs.props=true;focusMode=false}}
                                    RibbonButton{glyph:"compare";label:"Compare motors";on:simTab===3&&prefs.props;onClicked:{simTab=3;prefs.props=true;focusMode=false}}
                                    RibbonButton{objectName:"ribbonOptimize";glyph:"optimize";label:"Optimize";keys:"Ctrl+Shift+O";tip:"Search design values for a goal: target apogee, highest flight, closest landing or lightest rocket";on:simTab===4&&prefs.props;onClicked:{simTab=4;prefs.props=true;focusMode=false}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Data"
                                    RibbonButton{glyph:"measured";cmd:aMeasured;label:"Measured log"}
                                }
                            }
                            // Results
                            RowLayout{
                                visible:page===2;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Flight"
                                    RibbonButton{glyph:"replay";label:"Replay";keys:"Alt+4";enabled:records.length>0;onClicked:go(3)}
                                    RibbonButton{glyph:"measured";cmd:aMeasured;label:"Measured log"}
                                    RibbonButton{glyph:"trash";cmd:aRemoveOthers;label:"Delete others"}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Export"
                                    RibbonButton{glyph:"file";cmd:aCsv;label:"CSV"}
                                    RibbonButton{glyph:"cube";cmd:aObj;label:"OBJ model"}
                                    RibbonButton{glyph:"print";cmd:aPrint;label:"Print / PDF"}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Studies"
                                    RibbonButton{glyph:"study";cmd:aStudy;label:"New study"}
                                    RibbonButton{glyph:"compare";cmd:aCompare;label:"Compare motors"}
                                    RibbonButton{glyph:"optimize";cmd:aOptimize;label:"Optimize"}
                                }
                            }
                            // Replay
                            RowLayout{
                                visible:page===3;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Playback"
                                    RibbonButton{objectName:"replayPlay";glyph:playing?"pause":"run";label:playing?"Pause":"Play";enabled:records.length>0;on:playing;onClicked:{if(clock>=last)clock=0;playing=!playing}}
                                    RibbonButton{glyph:"reset";label:"To launch";enabled:records.length>0;onClicked:{clock=0;playing=false}}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Flight"
                                    RibbonButton{glyph:"results";label:"Results";keys:"Alt+3";onClicked:go(2)}
                                    RibbonButton{glyph:"file";cmd:aCsv;label:"CSV"}
                                }
                            }
                            // Motor library
                            RowLayout{
                                visible:page===4;spacing:0;Layout.fillHeight:true
                                RibbonGroup{title:"Library"
                                    RibbonButton{objectName:"importMotor";glyph:"importfile";label:"Import motor";tip:"Add your own thrust curve: RASP .eng, RockSim .rse, or a .zip of them. Imported motors stay in the list and are saved inside projects that use them.";onClicked:motorFileDlg.open()}
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Find"
                                    Flow{
                                        width:600;spacing:6
                                        Field{id:search;placeholderText:"Search designation or maker";width:250}
                                        Combo{id:classFilter;width:130;model:["All classes"].concat(motorClasses)}
                                        Combo{id:sizeFilter;width:160;model:["All diameters","Fits the mount"].concat(motorSizes.map(d=>d+" mm"))}
                                        Combo{id:makerFilter;width:180;model:["All makers"].concat(motorMakers)}
                                        Combo{id:typeFilter;width:140;model:["All types","Single-use","Reloadable","Hybrid"]}
                                        Check{id:historical;text:"Include out of production";height:32}
                                    }
                                }
                                RibbonSep{}
                                RibbonGroup{title:"Use"
                                    RibbonButton{glyph:"compare";cmd:aCompare;label:"Compare motors"}
                                    RibbonButton{glyph:"simulation";label:"Flight setup";keys:"Alt+2";onClicked:go(1)}
                                }
                            }
                        }
                    }
                }
            }
            ColumnLayout{
                Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:10;spacing:10
        SplitView {
            Layout.fillWidth:true;Layout.fillHeight:true
            visible:page===0||page===1
            handle:Rectangle{implicitWidth:8;color:SplitHandle.hovered?edge:"transparent";radius:4}

            // Assembly tree
            Card {
                id:treeCard
                SplitView.preferredWidth:Math.max(230,Math.min(270,win.width*0.19));SplitView.minimumWidth:200
                visible:page===0&&prefs.browser&&!focusMode
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:10;spacing:8
                    RowLayout{
                        Layout.fillWidth:true;spacing:6
                        Icon{name:"stage";size:17;color:win.blue}
                        Txt{text:"Assembly";font.pixelSize:14;font.weight:Font.DemiBold}
                        Small{text:parts.filter(p=>p.depth>1).length+" parts";Layout.fillWidth:true;font.pixelSize:11}
                        IconBtn{objectName:"hideBrowser";glyph:"chevronLeft";box:26;tip:"Hide the assembly     Ctrl+B";onClicked:prefs.browser=false}
                    }
                    Field{
                        id:filter;Layout.fillWidth:true;placeholderText:"Filter parts";implicitHeight:32
                        leftPadding:30;rightPadding:28
                        Icon{anchors.left:parent.left;anchors.leftMargin:9;anchors.verticalCenter:parent.verticalCenter;name:"search";size:15;color:win.sub}
                        IconBtn{visible:filter.text!=="";anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;box:26;glyph:"close";tip:"Clear filter";onClicked:{filter.clear();filter.forceActiveFocus()}}
                        Keys.onEscapePressed:{clear();treeList.forceActiveFocus()}
                    }
                    Item{
                        id:treeBox;Layout.fillHeight:true;Layout.fillWidth:true
                        ListView {
                            id:treeList;anchors.fill:parent;clip:true;model:parts.length;spacing:1
                            boundsBehavior:Flickable.StopAtBounds;activeFocusOnTab:true;keyNavigationEnabled:false
                            ScrollBar.vertical:ScrollBar{}
                            Keys.onPressed:e=>{
                                if(renaming!==""||(e.modifiers&Qt.ControlModifier))return
                                if(e.key===Qt.Key_Down){moveSel(1);e.accepted=true}
                                else if(e.key===Qt.Key_Up){moveSel(-1);e.accepted=true}
                                else if(e.key===Qt.Key_Right){if(sel.children&&hiddenBranches[sel.key])toggle(sel);else if(sel.children)moveSel(1);e.accepted=true}
                                else if(e.key===Qt.Key_Left){if(sel.children&&!hiddenBranches[sel.key])toggle(sel);else if(sel.parent)selectKey(sel.parent);e.accepted=true}
                                else if(e.key===Qt.Key_Home){select(0);e.accepted=true}
                                else if(e.key===Qt.Key_End){select(parts.length-1);e.accepted=true}
                                else if(e.key===Qt.Key_Return||e.key===Qt.Key_Enter){adding=false;e.accepted=true}
                                else if(e.key===Qt.Key_Menu){treeMenu.popup(treeList,40,(treeList.itemAtIndex(active)?.y||0)-treeList.contentY+24);e.accepted=true}
                            }
                            delegate:Item{
                                id:row
                                required property int index
                                readonly property string mark:win.parts[index]?.print||""
                                property var p:mark&&win.store.get(mark)||({})
                                readonly property var now:win.live?.parts[index]||p   // masses follow a drag
                                property bool shown:p.key!==undefined&&(!folded(p)||!!filter.text)&&((p.name||"")+" "+nameOf(p.kind)).toLowerCase().includes(filter.text.toLowerCase())
                                property bool current:p.key===win.selKey
                                property bool target:dragKey!==""&&!!drop.inside&&drop.parent===p.key
                                width:ListView.view.width-10;height:shown?30:0;visible:shown
                                opacity:(board?.cut&&isWithin(board.key,p.key))||(dragKey!==""&&isWithin(dragKey,p.key))?0.45:1
                                Rectangle{
                                    anchors.fill:parent;radius:5
                                    color:row.target?Qt.rgba(win.accent.r,win.accent.g,win.accent.b,0.22):row.current?win.selBg:hover.hovered&&dragKey===""?win.raised:"transparent"
                                    border.width:row.target?2:row.current&&treeList.activeFocus?1.5:0
                                    border.color:row.target?win.accent:win.blue
                                    Rectangle{visible:row.current;anchors.left:parent.left;anchors.verticalCenter:parent.verticalCenter;width:3;height:parent.height-10;radius:2;color:win.blue}
                                }
                                HoverHandler{id:hover}
                                RowLayout{
                                    anchors.fill:parent;anchors.leftMargin:4+Math.max(0,row.p.depth-1)*14;anchors.rightMargin:6;spacing:5
                                    Txt{text:row.p.children?(hiddenBranches[row.p.key]?"▸":"▾"):"";font.family:win.markFont;color:sub;Layout.preferredWidth:12;horizontalAlignment:Text.AlignHCenter}
                                    PartIcon{kind:row.p.kind||"";ink:win.ink;fill:win.accent;Layout.preferredWidth:27;Layout.preferredHeight:18}
                                    Txt{visible:renaming!==row.p.key;text:row.p.name||"";Layout.fillWidth:true;font.pixelSize:13;font.weight:row.current?Font.DemiBold:Font.Normal}
                                    Field{
                                        id:renameBox;visible:renaming===row.p.key;Layout.fillWidth:true;implicitHeight:26
                                        onVisibleChanged:if(visible){text=row.p.name;selectAll();forceActiveFocus()}
                                        onAccepted:commit()
                                        Keys.onEscapePressed:{renaming="";treeList.forceActiveFocus()}
                                        onActiveFocusChanged:if(!activeFocus&&visible)commit()
                                        function commit(){
                                            let k=row.p.key,t=text.trim()
                                            renaming=""
                                            if(t&&t!==row.p.name){beginGesture(k+"/name");setField(k,"name",t,0)}
                                            treeList.forceActiveFocus()
                                        }
                                    }
                                    Rectangle{
                                        visible:!!row.p.tvc;radius:4;implicitWidth:tvcChip.implicitWidth+10;implicitHeight:16
                                        color:row.p.tvc?.enabled?Qt.rgba(win.good.r,win.good.g,win.good.b,0.2):Qt.rgba(win.sub.r,win.sub.g,win.sub.b,0.18)
                                        Txt{id:tvcChip;anchors.centerIn:parent;text:row.p.tvc?.enabled?"ON":"OFF";font.pixelSize:10;font.bold:true;color:row.p.tvc?.enabled?win.good:win.sub}
                                        ToolTip.visible:chipHover.hovered;ToolTip.text:row.p.tvc?.enabled?"Gimbal enabled: steered by the flight computer":"Gimbal disabled: nozzle locked straight, mass only"
                                        HoverHandler{id:chipHover}
                                    }
                                    Small{
                                        visible:showMasses&&row.p.depth>0&&typeof row.p.partMass==="number"&&treeList.width>230
                                        text:massText(["AxialStage","ParallelStage","PodSet"].includes(row.p.kind)||row.p.children&&hiddenBranches[row.p.key]?row.now.sectionMass:row.now.partMass)
                                        font.pixelSize:11;color:row.current?win.ink:win.sub
                                        HoverHandler{id:massHover}
                                        ToolTip.visible:massHover.hovered;ToolTip.delay:400
                                        ToolTip.text:row.p.children?"Own "+massText(row.now.partMass)+"   ·   with parts inside "+massText(row.now.sectionMass):"Mass of this part"
                                    }
                                    Small{text:win.edits[row.p.key]?"●":"";color:blue;ToolTip.text:"Changed from the original";ToolTip.visible:dot.hovered;HoverHandler{id:dot}}
                                }
                                MouseArea{
                                    anchors.fill:parent;acceptedButtons:Qt.LeftButton|Qt.RightButton;preventStealing:true
                                    enabled:renaming!==row.p.key
                                    property point start
                                    property bool armed:false
                                    onPressed:m=>{
                                        treeList.forceActiveFocus()
                                        let arrow=4+Math.max(0,row.p.depth-1)*14
                                        if(m.button===Qt.LeftButton&&row.p.children&&m.x>=arrow-4&&m.x<=arrow+16){toggle(row.p);return}
                                        selectKey(row.p.key)
                                        if(m.button===Qt.RightButton){treeMenu.popup();return}
                                        start=Qt.point(m.x,m.y);dragCancelled=false
                                        armed=!filter.text&&row.p.depth>0&&!core.busy
                                    }
                                    onPositionChanged:m=>{
                                        if(!armed||dragCancelled)return
                                        if(dragKey===""){
                                            if(Math.hypot(m.x-start.x,m.y-start.y)<6)return
                                            beginDrag(row.p.key)
                                        }
                                        let v=mapToItem(treeList,m.x,m.y)
                                        dragViewY=v.y
                                        ghost.x=v.x+14;ghost.y=v.y-ghost.height/2
                                        drop=computeDrop(v.y+treeList.contentY)
                                    }
                                    onReleased:{armed=false;if(dragKey!=="")finishDrag()}
                                    onCanceled:{armed=false;if(dragKey!=="")cancelDrag()}
                                    onDoubleClicked:m=>{if(m.button===Qt.LeftButton&&!row.p.children)adding=false;else if(m.button===Qt.LeftButton)toggle(row.p)}
                                }
                            }
                        }
                        Rectangle{
                            id:dropLine
                            visible:dragKey!==""&&drop.ok===true&&!drop.inside&&!drop.noop
                            x:8+Math.max(0,(drop.depth||1)-1)*14;width:treeList.width-x-14;height:2;radius:1;color:accent
                            y:(drop.lineY||0)-treeList.contentY-1
                            Rectangle{width:8;height:8;radius:4;anchors.verticalCenter:parent.verticalCenter;x:-4;color:accent}
                        }
                        Rectangle{
                            id:ghost
                            visible:dragKey!==""
                            width:ghostRow.implicitWidth+16;height:26;radius:5;color:win.pane;border.color:drop.ok===false?win.danger:win.accent;opacity:0.95
                            RowLayout{id:ghostRow;anchors.centerIn:parent;spacing:6
                                PartIcon{kind:byKey(dragKey)?.kind||"";ink:win.ink;fill:win.accent;Layout.preferredWidth:24;Layout.preferredHeight:16}
                                Small{text:drop.ok===false&&drop.reason?"Not here":drop.inside?"Into "+(byKey(drop.parent)?.name||""):(byKey(dragKey)?.name||"");color:drop.ok===false?win.danger:win.ink}
                            }
                        }
                        Timer{
                            interval:30;repeat:true
                            running:dragKey!==""&&(dragViewY<26||dragViewY>treeList.height-26)
                            onTriggered:{
                                let dy=dragViewY<26?-10:10
                                treeList.contentY=Math.max(0,Math.min(Math.max(0,treeList.contentHeight-treeList.height),treeList.contentY+dy))
                                drop=computeDrop(dragViewY+treeList.contentY)
                            }
                        }
                    }
                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;visible:parts.length>2&&parts.length<6;text:"Drag parts to reorder or nest them. Right-click for more."}
                }
            }

            // Drawing
            Card {
                id:viewCard;objectName:"viewCard"
                SplitView.fillWidth:true;SplitView.minimumWidth:300
                gradient: Gradient {GradientStop{position:0;color:studio?"#394553":dark?"#172033":"#ffffff"}GradientStop{position:1;color:studio?"#242b36":dark?"#0e131e":"#e9eef6"}}
                Canvas {
                    anchors.fill:parent
                    property color dot:Qt.rgba(win.sub.r,win.sub.g,win.sub.b,0.28)
                    onDotChanged:requestPaint()
                    onWidthChanged:requestPaint()
                    onHeightChanged:requestPaint()
                    onPaint:{let c=getContext("2d");c.reset();c.fillStyle=dot;for(let x=14;x<width;x+=28)for(let y=14;y<height;y+=28)c.fillRect(x,y,1.4,1.4)}
                }
                Scene {id:scene;objectName:"designScene";pointerZoom:true;anchors.fill:parent;studioLight:studioLamp.on;store:win.store;parts:viewMode===2&&page===0?win.drawParts:[];gimbals:viewMode===2&&page===0?win.designGimbals:[];selected:active;hold:win.sliding;visible:viewMode===2;onPicked:i=>{select(i);treeList.forceActiveFocus()}}
                Drawing {
                    id:drawing;anchors.fill:parent
                    visible:viewMode!==2;rear:viewMode===1;parts:win.drawParts;gimbals:win.designGimbals;selected:active;unit:win.lenScale;unitName:prefs.lengthUnit;hold:win.sliding
                    launchCg:figures.launchCg??NaN
                    summary:figures;markers:aMarkers.checked;onPicked:i=>{select(i);treeList.forceActiveFocus()}
                    ink:win.ink;paper:studio?"#2a323d":dark?"#111725":"#ffffff";faint:win.sub;grid:studio?"#3a4551":dark?"#1d2639":"#e3e8f0";highlight:studio?"#7fb0ff":dark?"#7ea6ff":"#2d56d8"
                }
                Column{
                    anchors.centerIn:parent;spacing:12;visible:parts.length<=2&&page===0
                    Heading{anchors.horizontalCenter:parent.horizontalCenter;text:"Start your assembly"}
                    Small{anchors.horizontalCenter:parent.horizontalCenter;text:"Add a first part, or open a design from the File menu."}
                    Row{anchors.horizontalCenter:parent.horizontalCenter;spacing:10
                        Repeater{
                            model:["NoseCone","BodyTube"]
                            Btn{
                                implicitWidth:120;implicitHeight:84;enabled:!core.running;onClicked:tree("add",modelData)
                                contentItem:ColumnLayout{
                                    PartIcon{kind:modelData;ink:win.ink;fill:win.accent;Layout.preferredWidth:60;Layout.preferredHeight:40;Layout.alignment:Qt.AlignHCenter}
                                    Txt{text:nameOf(modelData);Layout.alignment:Qt.AlignHCenter}
                                }
                            }
                        }
                    }
                }
                Rectangle{
                    visible:toastText!==""
                    anchors.horizontalCenter:parent.horizontalCenter;anchors.bottom:parent.bottom;anchors.bottomMargin:66
                    width:Math.min(parent.width-40,toastLabel.implicitWidth+32);height:36;radius:18
                    color:studio?"#1d1d1d":dark?"#2a3348":"#1f2a37"
                    Txt{id:toastLabel;anchors.centerIn:parent;text:toastText;color:"#ffffff";width:Math.min(implicitWidth,parent.parent.width-72)}
                }
                // The camera strip only overlays the 3D workspace, leaving the drawing and replay untouched.
                Rectangle{
                    id:cameraBar;objectName:"cameraBar";visible:viewMode===2&&page===0&&parts.length>2
                    anchors.top:parent.top;anchors.left:parent.left;anchors.margins:12
                    width:camRow.implicitWidth+10;height:40;radius:9;color:win.chrome;border.color:win.edge
                    RowLayout{
                        id:camRow;anchors.centerIn:parent;spacing:3
                        Combo{
                            objectName:"cameraPreset";Layout.preferredWidth:124;implicitHeight:30
                            model:["Angled","Upright","Horizontal","Nose","Tail"]
                            currentIndex:scene.cameraIndex
                            displayText:currentIndex<0?"Custom":currentText
                            Accessible.name:"Camera angle"
                            onActivated:i=>scene.chooseCamera(i)
                        }
                        IconBtn{id:studioLamp;objectName:"studioLamp";glyph:"sun";on:true;tip:"Studio lighting and shadows";onClicked:on=!on}
                        VSep{visible:viewCard.width>=400}
                        Repeater{
                            model:["−","100%","+"]
                            delegate:AbstractButton{
                                required property int index
                                objectName:"cameraZoom"+index
                                visible:viewCard.width>=400
                                implicitWidth:index===1?52:26;implicitHeight:28
                                enabled:index===0?scene.zoom>0.2:index===2?scene.zoom<12:true
                                opacity:enabled?1:0.45;hoverEnabled:true
                                Accessible.name:index===1?"Center at 100%":index===0?"Zoom out":"Zoom in"
                                ToolTip.visible:hovered;ToolTip.delay:350;ToolTip.text:Accessible.name
                                contentItem:Txt{text:index===1?Math.round(scene.zoom*100)+"%":index===0?"−":"+";horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter;font.pixelSize:index===1?12:18}
                                background:Rectangle{radius:5;color:parent.hovered?win.raised:"transparent"}
                                onClicked:index===1?scene.frameModel():scene.zoomAt(index===0?0.8:1.25,scene.width/2,scene.height/2)
                            }
                        }
                    }
                }
                // Floating view toolbar: view, fit, markers and roll. The key figures are in the status bar.
                Rectangle{
                    id:viewBar;objectName:"viewToolbar"
                    anchors.horizontalCenter:parent.horizontalCenter;anchors.bottom:parent.bottom;anchors.bottomMargin:12
                    width:Math.min(parent.width-24,viewRow.implicitWidth+14);height:42;radius:11
                    color:win.studio?win.chrome:win.dark?Qt.rgba(0.09,0.11,0.17,0.94):Qt.rgba(1,1,1,0.96);border.color:win.edge
                    RowLayout{
                        id:viewRow;anchors.centerIn:parent;spacing:2
                        IconBtn{objectName:"viewSide";glyph:"side";tip:"Side view     Ctrl+1";on:viewMode===0;onClicked:viewMode=0}
                        IconBtn{objectName:"viewRear";glyph:"rear";tip:"Rear view     Ctrl+2";on:viewMode===1;onClicked:viewMode=1}
                        IconBtn{objectName:"view3d";glyph:"cube";tip:"3D view     Ctrl+3";on:viewMode===2;onClicked:viewMode=2}
                        VSep{}
                        IconBtn{objectName:"viewFit";glyph:"fit";tip:"Fit to window     Ctrl+0";onClicked:aFit.trigger()}
                        IconBtn{glyph:"cgcp";tip:"Show CG and CP";visible:viewMode===0;on:aMarkers.checked;onClicked:aMarkers.checked=!aMarkers.checked}
                        IconBtn{glyph:"mass";tip:"Show part masses";visible:viewMode!==2;on:prefs.masses;onClicked:prefs.masses=!prefs.masses}
                        IconBtn{glyph:"xray";tip:"X-ray: see inside the 3D model";visible:viewMode===2;on:scene.inside;onClicked:scene.inside=!scene.inside}
                        VSep{visible:viewMode!==2}
                        IconBtn{glyph:"roll";tip:"Reset roll (double-click the slider too)";visible:viewMode!==2;onClicked:drawing.angle=0}
                        Slider{
                            id:rollSlider;objectName:"rollSlider";visible:viewMode!==2;Layout.preferredWidth:130;from:-180;to:180;stepSize:1;value:drawing.angle;onMoved:drawing.angle=value
                            ToolTip.visible:hovered||pressed;ToolTip.delay:300;ToolTip.text:"Roll "+Math.round(drawing.angle)+"°"
                            background:Rectangle{x:rollSlider.leftPadding;y:rollSlider.topPadding+rollSlider.availableHeight/2-2;width:rollSlider.availableWidth;height:4;radius:2;color:win.edge
                                Rectangle{width:rollSlider.visualPosition*parent.width;height:4;radius:2;color:win.accent;opacity:0.7}}
                            handle:Rectangle{x:rollSlider.leftPadding+rollSlider.visualPosition*(rollSlider.availableWidth-14);y:rollSlider.topPadding+rollSlider.availableHeight/2-7;width:14;height:14;radius:7;color:win.pane;border.width:2;border.color:win.accent}
                            TapHandler{onDoubleTapped:drawing.angle=0}
                        }
                        Txt{visible:viewMode!==2;text:Math.round(drawing.angle)+"°";font.pixelSize:12;Layout.preferredWidth:40;horizontalAlignment:Text.AlignRight;Layout.rightMargin:4}
                        VSep{}
                        IconBtn{glyph:"pan";tip:viewMode===2?"Drag to orbit · middle or Ctrl+drag to pan · wheel to zoom":"Middle or Ctrl+drag to pan · wheel to zoom · click a part to select it";enabled:true;hoverEnabled:true;down:false}
                    }
                }
                // Collapsed panels come back from these edge buttons (or Ctrl+B / Ctrl+I).
                IconBtn{objectName:"showBrowser";visible:page===0&&!treeCard.visible;anchors.left:parent.left;anchors.top:parent.top;anchors.margins:36;glyph:"panelLeft";tip:"Show the assembly     Ctrl+B";onClicked:{prefs.browser=true;focusMode=false}}
                IconBtn{objectName:"showSide";visible:!sideCard.visible;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:12;glyph:"panelRight";tip:(page===0?"Show properties":"Show the flight setup")+"     Ctrl+I";onClicked:{prefs.props=true;focusMode=false}}
            }

            // Parts gallery and properties
            Card {
                id:sideCard
                SplitView.preferredWidth:page===0?320:350;SplitView.minimumWidth:280
                visible:prefs.props&&!focusMode
                // Panel header: Properties or Add parts on Design; the four flight-setup tabs on Simulation.
                RowLayout{
                    anchors.top:parent.top;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:10;height:30;spacing:6
                    Icon{visible:page===0;name:adding?"plus":"rename";size:17;color:win.blue}
                    Txt{visible:page===0;text:adding?"Add parts":"Properties";font.pixelSize:14;font.weight:Font.DemiBold;Layout.fillWidth:true}
                    IconBtn{objectName:"showProperties";visible:page===0&&adding;glyph:"close";box:26;tip:"Back to properties";onClicked:adding=false}
                    Rectangle{
                        visible:page===1;Layout.fillWidth:true;implicitHeight:30;radius:8;color:win.raised;border.color:win.edge
                        RowLayout{
                            anchors.fill:parent;anchors.margins:2;spacing:2
                            Repeater{
                                model:["Setup","Staging","Study","Compare","Optimize"]
                                AbstractButton{
                                    id:stab
                                    required property string modelData
                                    required property int index
                                    objectName:"simTab"+index
                                    Layout.fillWidth:true;Layout.fillHeight:true;hoverEnabled:true;focusPolicy:Qt.NoFocus
                                    onClicked:simTab=index
                                    background:Rectangle{radius:6;color:simTab===stab.index?win.pane:stab.hovered?Qt.rgba(win.pane.r,win.pane.g,win.pane.b,0.5):"transparent";border.color:simTab===stab.index?win.edge:"transparent"}
                                    contentItem:Txt{text:stab.modelData;font.pixelSize:12;horizontalAlignment:Text.AlignHCenter;font.weight:simTab===stab.index?Font.DemiBold:Font.Normal;color:simTab===stab.index?win.ink:win.sub}
                                }
                            }
                        }
                    }
                    IconBtn{objectName:"hideSide";glyph:"chevronRight";box:26;tip:"Hide this panel     Ctrl+I";onClicked:prefs.props=false}
                }
                ScrollView{
                    id:paletteView
                    anchors.fill:parent;anchors.margins:12;anchors.topMargin:50;contentWidth:availableWidth;clip:true
                    visible:page===0&&adding
                    ColumnLayout{
                        width:paletteView.availableWidth;spacing:10
                        Field{id:partSearch;Layout.fillWidth:true;placeholderText:"Search parts"}
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Adds to the selected part ("+(sel.name||"—")+") or the nearest part that can hold it."}
                        Repeater{
                            model:groups
                            ColumnLayout{
                                id:group
                                required property var modelData
                                property var kinds:modelData[1].filter(k=>nameOf(k).toLowerCase().includes(partSearch.text.toLowerCase()))
                                visible:kinds.length>0
                                Layout.fillWidth:true;spacing:6
                                Tag{text:group.modelData[0].toUpperCase();Layout.topMargin:4}
                                GridLayout{
                                    columns:paletteView.availableWidth>330?4:3;Layout.fillWidth:true;columnSpacing:6;rowSpacing:6
                                    Repeater{
                                        model:group.kinds
                                        Rectangle{
                                            id:tile
                                            required property string modelData
                                            property var host:parentFor(modelData)
                                            property bool ok:!!host&&!core.running
                                            Layout.fillWidth:true;Layout.preferredWidth:70;implicitHeight:78;radius:7
                                            color:tileHover.hovered&&ok?win.raised:win.pane;border.color:tileHover.hovered&&ok?win.accent:win.edge
                                            opacity:ok?1:0.4
                                            ColumnLayout{
                                                anchors.fill:parent;anchors.margins:6;spacing:2
                                                PartIcon{kind:tile.modelData;ink:win.ink;fill:win.accent;Layout.preferredWidth:52;Layout.preferredHeight:34;Layout.alignment:Qt.AlignHCenter}
                                                Small{text:nameOf(tile.modelData);color:win.ink;wrapMode:Text.Wrap;maximumLineCount:2;horizontalAlignment:Text.AlignHCenter;Layout.fillWidth:true;font.pixelSize:11}
                                            }
                                            HoverHandler{id:tileHover;cursorShape:tile.ok?Qt.PointingHandCursor:Qt.ArrowCursor}
                                            TapHandler{enabled:tile.ok;onTapped:tree("add",tile.modelData)}
                                            ToolTip.visible:tileHover.hovered;ToolTip.delay:400
                                            ToolTip.text:tile.host?"Add to "+tile.host.name:"Select a part that can hold a "+nameOf(tile.modelData).toLowerCase()+" first"
                                            Accessible.role:Accessible.Button;Accessible.name:nameOf(tile.modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                ScrollView{
                    id:inspector
                    anchors.fill:parent;anchors.margins:12;anchors.topMargin:50;contentWidth:availableWidth;clip:true
                    visible:page===0&&!adding
                    ColumnLayout{
                        width:inspector.availableWidth-6;spacing:12
                        RowLayout{
                            spacing:10;Layout.fillWidth:true
                            Rectangle{
                                implicitWidth:54;implicitHeight:54;radius:8;color:win.selBg;border.color:win.edge
                                PartIcon{anchors.centerIn:parent;width:46;height:30;kind:sel.kind||"";ink:win.ink;fill:win.accent}
                            }
                            ColumnLayout{
                                Layout.fillWidth:true;spacing:3
                                RowLayout{
                                    Layout.fillWidth:true
                                    Tag{text:nameOf(sel.kind||"").toUpperCase();color:blue;Layout.fillWidth:true}
                                    Small{
                                        visible:typeof sel.partMass==="number"&&sel.kind!=="Rocket"
                                        readonly property var now:win.shown[active]||sel
                                        text:massText(now.partMass)+(sel.children?"   ·   with parts "+massText(now.sectionMass):"")
                                        color:win.ink
                                    }
                                }
                                Field{
                                    id:partName;Layout.fillWidth:true;enabled:!!sel.key;Accessible.name:"Part name"
                                    property string engineName:sel.name||""
                                    onEngineNameChanged:if(!activeFocus)text=engineName
                                    Component.onCompleted:text=engineName
                                    onActiveFocusChanged:{if(activeFocus)beginGesture(selKey+"/name");else{flushEdits();text=engineName}}
                                    onTextEdited:if(text.trim())setField(selKey,"name",text.trim(),500)
                                    onAccepted:flushEdits()
                                    Keys.onEscapePressed:{text=engineName;treeList.forceActiveFocus()}
                                }
                            }
                        }
                        Rectangle{
                            visible:liveError!=="";Layout.fillWidth:true;implicitHeight:errText.implicitHeight+14;radius:6
                            color:Qt.rgba(win.danger.r,win.danger.g,win.danger.b,0.12);border.color:win.danger
                            Small{id:errText;anchors.fill:parent;anchors.margins:7;text:liveError;color:win.danger;wrapMode:Text.Wrap}
                        }
                        RowLayout{
                            Layout.fillWidth:true;visible:!!sel.presetType||!!sel.material;spacing:6
                            Combo{
                                id:material;visible:!!sel.material;Layout.fillWidth:true
                                model:materialList
                                currentIndex:materialList.indexOf(sel.material||"")
                                displayText:"Material:  "+(sel.material||"")
                                onActivated:i=>{beginGesture(selKey+"/material");setField(selKey,"material",doc.materials[i],0)}
                            }
                            Btn{text:"Preset…";visible:!!sel.presetType;enabled:!core.running;onClicked:showPresets();ToolTip.visible:hovered;ToolTip.text:"Choose a manufacturer part"}
                        }
                        Section{
                            id:tvcPresetSection;objectName:"tvcPresetSection"
                            title:"TVC presets";visible:sel.kind==="TvcMount"
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.sub;text:"Typical gimbal hardware classes. A preset sets the actuator, gimbal limits and flight computer together and turns the TVC on, as one undo step; the housing, pivot and nozzle are left alone. Every value stays editable below."}
                            Repeater{
                                model:win.tvcPresets
                                delegate:Rectangle{
                                    required property var modelData
                                    property bool current:win.tvcPresetName(sel)===modelData.name
                                    Layout.fillWidth:true;radius:6;implicitHeight:presetCol.implicitHeight+12
                                    color:presetMouse.containsMouse?win.raised:"transparent"
                                    border.color:current?win.accent:win.line;border.width:current?2:1
                                    ColumnLayout{
                                        id:presetCol;anchors.fill:parent;anchors.margins:6;spacing:1
                                        RowLayout{
                                            Layout.fillWidth:true
                                            Label{text:modelData.name;color:win.ink;font.bold:true;font.pixelSize:12}
                                            Item{Layout.fillWidth:true}
                                            Small{text:current?"In use":modelData.tag;color:current?win.accent:win.sub}
                                        }
                                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:modelData.about;color:win.sub}
                                    }
                                    MouseArea{id:presetMouse;anchors.fill:parent;hoverEnabled:true;enabled:!core.running;cursorShape:Qt.PointingHandCursor
                                        onClicked:win.applyTvcPreset(modelData)}
                                }
                            }
                        }
                        Section{
                            id:gimbalSection;objectName:"gimbalSection"
                            title:"Gimbal preview";visible:sel.kind==="TvcMount"
                            property real limit:sel.tvc?.maxAngle||5
                            Rectangle{
                                Layout.fillWidth:true;radius:6;implicitHeight:stateText.implicitHeight+14
                                color:sel.tvc?.enabled?Qt.rgba(win.good.r,win.good.g,win.good.b,0.14):win.raised
                                Small{
                                    id:stateText;anchors.fill:parent;anchors.margins:7;wrapMode:Text.Wrap;color:win.ink
                                    text:sel.tvc?.enabled?"Enabled: the flight computer steers this gimbal while its motor burns. It can only correct the attitude while there is thrust, and a stable flight is not guaranteed.":"Disabled: the nozzle is locked straight and the mount counts only as mass. Turn on “Enabled” under TVC · Basic."
                                }
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Preview only: moves the nozzle in the 2D and 3D views. It is not a flight setting."}
                            GridLayout{
                                columns:3;Layout.fillWidth:true;columnSpacing:8;rowSpacing:2
                                Small{text:"Pitch";color:win.ink}
                                Slide{id:previewPitch;objectName:"previewPitch";Layout.fillWidth:true;from:-gimbalSection.limit;to:gimbalSection.limit;value:win.gimbalPitch;enabled:!win.gimbalSweep;onMoved:win.gimbalPitch=value}
                                Small{text:win.gimbalPitch.toFixed(1)+"°";Layout.preferredWidth:44;horizontalAlignment:Text.AlignRight}
                                Small{text:"Yaw";color:win.ink}
                                Slide{id:previewYaw;objectName:"previewYaw";Layout.fillWidth:true;from:-gimbalSection.limit;to:gimbalSection.limit;value:win.gimbalYaw;enabled:!win.gimbalSweep;onMoved:win.gimbalYaw=value}
                                Small{text:win.gimbalYaw.toFixed(1)+"°";Layout.preferredWidth:44;horizontalAlignment:Text.AlignRight}
                            }
                            RowLayout{
                                Layout.fillWidth:true
                                Check{text:"Sweep the range";checked:win.gimbalSweep;onToggled:win.gimbalSweep=checked;padding:0}
                                Check{text:"Show range";checked:win.gimbalRange;onToggled:win.gimbalRange=checked;padding:0}
                                Item{Layout.fillWidth:true}
                                Btn{text:"Centre";onClicked:{win.gimbalSweep=false;win.gimbalPitch=0;win.gimbalYaw=0}}
                            }
                            Small{
                                Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.sub
                                text:"Not modelled, so not offered as settings: jet damping, aerodynamic and plume hinge moments on the nozzle, lateral CG shift of the deflected motor, sensor noise and drift (sensing is ideal), roll control, structural flex and slosh."
                            }
                        }
                        Repeater{
                            model:groupList
                            Section{
                                required property string modelData
                                title:modelData
                                Small{
                                    visible:modelData==="Shoulder";Layout.fillWidth:true;wrapMode:Text.Wrap
                                    text:"The shoulder slides into the next tube. Set a length to add one; its diameter fits the tube automatically and you can change it. Length 0 removes it."
                                }
                                Small{
                                    visible:modelData==="Deployment";Layout.fillWidth:true;wrapMode:Text.Wrap
                                    text:"Choose what opens this device, then an optional delay after it. \"A set time after launch\" with a delay of 6 s opens it 6 s after lift-off. \"At an altitude\" opens it when the rocket falls past that height. Applies to every flight configuration."
                                }
                                Repeater{model:win.groupKeys(modelData);PropRow{}}
                            }
                        }
                        Section{
                            id:lookSection
                            title:"Appearance";visible:!!sel.key&&sel.kind!=="Rocket"&&!!(sel.profile||sel.outline)
                            property var look:lookOf(selKey)||({})
                            function patch(change,delay){
                                let next=Object.assign({},look,change)
                                for(let k in next)if(next[k]===undefined||next[k]===null||next[k]==="")delete next[k]
                                setField(selKey,"look",Object.keys(next).length?next:null,delay||0)
                            }
                            Flow{
                                Layout.fillWidth:true;spacing:6
                                Repeater{
                                    model:["","#f4f6f8","#c0c6cf","#2b2f36","#f47e45","#d63c3c","#f2c230","#2fb380","#2388c9","#1f4e9c","#7b5cd6","#8a5a3c"]
                                    Rectangle{
                                        required property string modelData
                                        width:26;height:26;radius:13
                                        color:modelData||win.field
                                        border.width:(lookSection.look.color||"")===modelData?3:1
                                        border.color:(lookSection.look.color||"")===modelData?win.blue:win.line
                                        Txt{anchors.centerIn:parent;text:"A";visible:parent.modelData==="";color:win.sub;font.pixelSize:11;font.bold:true}
                                        HoverHandler{id:swatchHover;cursorShape:Qt.PointingHandCursor}
                                        ToolTip.visible:swatchHover.hovered;ToolTip.text:modelData||"Automatic colour";ToolTip.delay:400
                                        TapHandler{onTapped:{beginGesture(selKey+"/look");lookSection.patch({color:parent.modelData})}}
                                    }
                                }
                            }
                            RowLayout{
                                Layout.fillWidth:true
                                Small{text:"Hex colour";color:win.ink;Layout.fillWidth:true}
                                Field{
                                    id:hexField;Layout.preferredWidth:110;placeholderText:"#rrggbb"
                                    property string current:lookSection.look.color||""
                                    onCurrentChanged:if(!activeFocus)text=current
                                    Component.onCompleted:text=current
                                    onActiveFocusChanged:{if(activeFocus)beginGesture(selKey+"/look");else{flushEdits();text=current;bad=false}}
                                    onTextEdited:{let t=text.trim();bad=t!==""&&!/^#[0-9a-fA-F]{6}$/.test(t);if(!bad)lookSection.patch({color:t.toLowerCase()},300)}
                                }
                            }
                            LookSlider{host:lookSection;label:"Opacity";key:"opacity";from:0.15;to:1;fallback:1}
                            LookSlider{host:lookSection;label:"Finish (matte → gloss)";key:"shine";from:0;to:1;fallback:0.6}
                            RowLayout{
                                Layout.fillWidth:true
                                Small{text:"2D outline";color:win.ink;Layout.fillWidth:true}
                                Combo{
                                    Layout.preferredWidth:130;model:["Solid","Dashed","Dotted"]
                                    currentIndex:Math.max(0,["solid","dashed","dotted"].indexOf(lookSection.look.line||"solid"))
                                    onActivated:i=>{beginGesture(selKey+"/look");lookSection.patch({line:i?["solid","dashed","dotted"][i]:""})}
                                }
                            }
                            Btn{text:"Reset appearance";flatStyle:true;enabled:Object.keys(lookSection.look).length>0;onClicked:{beginGesture(selKey+"/look");setField(selKey,"look",null,0)}}
                        }
                        Section{
                            title:"Fin outline";visible:sel.kind==="FreeformFinSet"
                            Small{text:"x, y in mm · one point per line · start at 0, 0 and end on the root line";Layout.fillWidth:true;wrapMode:Text.Wrap}
                            ScrollView{
                                Layout.fillWidth:true;Layout.preferredHeight:120;clip:true
                                TextArea{
                                    id:points
                                    property string original:(sel.outline||[]).map(p=>p.map(v=>Number((v*1000).toFixed(3))).join(", ")).join("\n")
                                    onOriginalChanged:if(!activeFocus)text=original
                                    Component.onCompleted:text=original
                                    selectByMouse:true;color:ink
                                    background:Rectangle{radius:5;color:win.field;border.color:parent.activeFocus?win.blue:win.line}
                                    onActiveFocusChanged:if(activeFocus)beginGesture(selKey+"/points");else{flushEdits();text=original}
                                    onTextChanged:{
                                        if(!activeFocus||text===original)return
                                        let pts=[]
                                        for(let ln of text.trim().split("\n")){
                                            let pair=ln.split(",")
                                            if(pair.length!==2||pair.some(n=>!n.trim()||!isFinite(Number(n)))){outlineProblem.text="Use one x, y pair per line.";return}
                                            pts.push(pair.map(Number))
                                        }
                                        if(pts.length<3){outlineProblem.text="Enter at least three points.";return}
                                        outlineProblem.text=""
                                        setField(selKey,"points",pts,600)
                                    }
                                }
                            }
                            Small{id:outlineProblem;visible:text!=="";color:win.danger;Layout.fillWidth:true;wrapMode:Text.Wrap}
                        }
                        Section{
                            title:"Notes";visible:!!sel.key
                            ScrollView{
                                Layout.fillWidth:true;Layout.preferredHeight:70;clip:true
                                TextArea{
                                    id:notes
                                    property string original:sel.comment||""
                                    onOriginalChanged:if(!activeFocus)text=original
                                    Component.onCompleted:text=original
                                    placeholderText:"Notes saved with the project";placeholderTextColor:win.sub
                                    wrapMode:TextEdit.Wrap;selectByMouse:true;color:ink
                                    background:Rectangle{radius:5;color:win.field;border.color:parent.activeFocus?win.blue:win.line}
                                    onActiveFocusChanged:if(activeFocus)beginGesture(selKey+"/comment");else flushEdits()
                                    onTextChanged:if(activeFocus&&text!==original)setField(selKey,"comment",text,700)
                                }
                            }
                        }
                        Small{
                            Layout.fillWidth:true;wrapMode:Text.Wrap
                            text:sel.kind==="Rocket"?"Select a part in the tree to edit it.":"Changes apply as you type or drag. Ctrl+Z undoes a whole drag. Esc restores a field."
                        }
                        Btn{text:"Reset part settings";flatStyle:true;Layout.alignment:Qt.AlignLeft;enabled:aResetPart.enabled;onClicked:resetPart()}
                    }
                }
                ScrollView{
                    id:simPanel
                    anchors.fill:parent;anchors.margins:14;anchors.topMargin:50;contentWidth:availableWidth;clip:true;visible:page===1&&simTab===0
                    ColumnLayout{
                        width:simPanel.availableWidth-6;spacing:10
                        RowLayout{
                            Layout.fillWidth:true
                            Heading{text:"Flight setup";Layout.fillWidth:true}
                            Combo{objectName:"setupPicker";removable:row=>row>0&&canRemoveRows;onRemoveRow:row=>askRemoval(true,row-1);Layout.preferredWidth:155;model:["New setup"].concat(setups.map(s=>s.name));pick:setupIndex+1;onActivated:chooseSetup(currentIndex-1)}
                            IconBtn{objectName:"deleteSetup";visible:setupIndex>=0;glyph:"trash";tip:aRemoveSetup.text;tint:win.danger;enabled:aRemoveSetup.enabled;onClicked:aRemoveSetup.trigger()}
                        }
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Work down the three steps, then press Run flight (F5). The checks in step 3 update as you change the design or the motor."}

                        StepHead{number:1;title:"Rocket and motor"}
                        RowLayout{
                            Layout.fillWidth:true;spacing:6
                            Combo{objectName:"configPicker";removable:row=>canRemoveRows&&canRemoveConfig;onRemoveRow:row=>askRemoval(false,row);Layout.fillWidth:true;Layout.minimumWidth:0;model:configs;textRole:"name";pick:configId;onActivated:{configId=currentIndex;extras={}}}
                            IconBtn{objectName:"deleteConfiguration";glyph:"trash";tip:aRemoveConfig.text;tint:win.danger;enabled:aRemoveConfig.enabled;onClicked:aRemoveConfig.trigger()}
                        }
                        Rectangle{
                            Layout.fillWidth:true;implicitHeight:motorCol.implicitHeight+20;radius:8;color:win.raised;border.color:activeMotor?win.edge:win.caution
                            ColumnLayout{
                                id:motorCol;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:10;spacing:6
                                RowLayout{
                                    Layout.fillWidth:true;spacing:8
                                    Txt{text:activeMotor?activeMotor.code:"No motor";font.pixelSize:17;font.weight:Font.DemiBold;color:activeMotor?win.ink:win.caution}
                                    Small{text:activeMotor?(activeMotor.maker||"")+(activeMotor.class?"  ·  class "+activeMotor.class:""):"";Layout.fillWidth:true}
                                }
                                Small{visible:!!activeMotor;text:(overrideMotor?"Chosen for this setup":"From the flight configuration")+(stagedMounts&&overrideMotor?"  ·  "+mountLabel(mount.currentValue):"");Layout.fillWidth:true;elide:Text.ElideRight}
                                MotorGlyph{
                                    visible:!!activeMotor&&activeMotor.length>0
                                    length:activeMotor?.length||0;diameter:activeMotor?.diameter||0;label:activeMotor?.code||""
                                    k:Math.min(2,(motorCol.width-4)/Math.max(1,activeMotor?.length||1))
                                }
                                Small{
                                    visible:!!activeMotor;Layout.fillWidth:true;wrapMode:Text.Wrap
                                    text:activeMotor?[activeMotor.impulse>0?fmt(activeMotor.impulse,1)+" Ns":"",activeMotor.avgThrust>0?fmt(activeMotor.avgThrust,1)+" N average":"",activeMotor.burn>0?fmt(activeMotor.burn,2)+" s burn":"",activeMotor.diameter>0?fmt(activeMotor.diameter,0)+" × "+fmt(activeMotor.length,0)+" mm":""].filter(x=>x).join("   ·   "):""
                                }
                                Small{visible:!activeMotor;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Pick a motor that fits the motor mount. The library sorts and filters by impulse, thrust and size."}
                                Btn{text:activeMotor?"Change motor…":"Choose motor…";primary:!activeMotor;Layout.fillWidth:true;onClicked:{stagingTarget="";go(4)}}
                                Btn{text:"Back to the configuration motor";flatStyle:true;visible:!!overrideMotor;Layout.fillWidth:true;onClicked:overrideMotor=null}
                            }
                        }
                        GridLayout{
                            visible:!!overrideMotor;columns:2;Layout.fillWidth:true;columnSpacing:10;rowSpacing:6
                            Small{text:"Motor mount";color:win.ink;visible:!stagedMounts}
                            Combo{id:mount;visible:!stagedMounts;Layout.fillWidth:true;textRole:"name";valueRole:"key";model:mountList;onCurrentIndexChanged:win.refreshVehicle()}
                            Small{text:"Ejection delay (s)";color:win.ink}
                            Field{id:delay;objectName:"ejectionDelay";Layout.fillWidth:true;placeholderText:"Blank: "+(ownDelay(activeMotor)<0?"plugged":fmt(ownDelay(activeMotor),1)+" s");onTextChanged:win.refreshVehicle()}
                            Small{Layout.columnSpan:2;Layout.fillWidth:true;wrapMode:Text.Wrap;text:(isFinite(delayValue())?overrideMotor?.code+": "+delayWords(delayValue()):"Enter seconds after burnout, or “plugged”")+(/^Best/.test(suggestDelay())?".  "+suggestDelay():".")}
                        }
                        // One row per stage's motor mount: every stage's motor is chosen here.
                        ColumnLayout{
                            objectName:"stageMotors";visible:stagedMounts;Layout.fillWidth:true;spacing:4
                            Small{text:"Motor of each stage";color:win.ink;font.weight:Font.DemiBold}
                            Repeater{
                                model:stagedMounts?mountRows:[]
                                Rectangle{
                                    id:stageMotor
                                    required property var modelData
                                    property var part:win.byKey(modelData.key)
                                    property var motor:part?win.motorFor(part):null
                                    property bool main:!!win.overrideMotor&&mount.currentValue===modelData.key
                                    Layout.fillWidth:true;implicitHeight:smCol.implicitHeight+12;radius:7;color:win.raised;border.color:motor?win.edge:win.caution
                                    ColumnLayout{
                                        id:smCol;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:6;spacing:0
                                        RowLayout{
                                            Layout.fillWidth:true;spacing:8
                                            Small{text:"Stage "+stageMotor.modelData.number+"  ·  "+stageMotor.modelData.stageName;color:win.ink;Layout.fillWidth:true;elide:Text.ElideRight}
                                            Txt{text:stageMotor.motor?stageMotor.motor.code:"no motor";font.weight:Font.DemiBold;color:stageMotor.motor?win.blue:win.caution}
                                            Btn{text:stageMotor.motor?"Change…":"Choose…";flatStyle:true;implicitHeight:26;onClicked:win.chooseForMount(stageMotor.modelData.key)}
                                        }
                                        Small{visible:win.motorExcess(stageMotor.part,stageMotor.motor)>0.5;color:win.caution;Layout.fillWidth:true;wrapMode:Text.Wrap
                                            text:fmt(win.motorExcess(stageMotor.part,stageMotor.motor),0)+" mm longer than its tube"}
                                    }
                                }
                            }
                        }
                        Small{text:"Select a tube and turn on “Use as motor mount” in Properties.";visible:!mount.count;color:caution;wrapMode:Text.Wrap;Layout.fillWidth:true}

                        StepHead{number:2;title:"Launch site and weather"}
                        Repeater{
                            id:settingsFields;model:["wind","elevation","step","seed"]
                            RowLayout{
                                required property int index
                                required property string modelData
                                property string key:modelData
                                property alias value:setting
                                visible:index<2||simAdvanced.checked
                                enabled:key!=="wind"||(extras.windType||config.windType)==="AVERAGE"
                                opacity:enabled?1:0.5
                                Layout.fillWidth:true
                                Small{text:["Average wind (m/s)","Launch elevation (m)","Time step (s)","Engine seed"][index];color:win.ink;Layout.fillWidth:true}
                                Field{id:setting;Layout.preferredWidth:120;horizontalAlignment:Text.AlignRight;placeholderText:String(config[modelData]??"default")}
                            }
                        }
                        Small{
                            Layout.fillWidth:true;wrapMode:Text.Wrap
                            text:"Rod "+fmt(extras.rodLength??config.rodLength,2)+" m at "+fmt(extras.rodAngle??config.rodAngle,1)+"°   ·   wind direction "+fmt(extras.direction??config.direction,0)+"°   ·   "+((extras.isa??config.isa)?"standard atmosphere":fmt(extras.temperature??config.temperature,1)+" °C")
                        }
                        RowLayout{
                            Layout.fillWidth:true
                            Btn{text:"Launch conditions & options…";Layout.fillWidth:true;onClicked:showConditions()}
                            Check{id:simAdvanced;text:"Advanced"}
                        }

                        StepHead{number:3;title:"Pre-flight check"}
                        // A count, not the checks: the rows stay and only their texts change while a value is dragged.
                        Repeater{model:preflight.length;CheckRow{required property int index;modelData:preflight[index]||({level:3,title:"",note:""})}}
                        Repeater{model:engineChecks(vehicleCurrent?vehicleInfo.checks:[],multiStage);CheckRow{}}


                        Rule{Layout.topMargin:6}
                        Tag{text:"SAVE THIS SETUP"}
                        Field{id:simName;Layout.fillWidth:true;placeholderText:"Setup name"}
                        RowLayout{
                            Btn{Layout.fillWidth:true;text:setupIndex<0?"Save setup":"Update setup";enabled:!core.running;onClicked:saveSetup(setupIndex<0)}
                            Btn{visible:setupIndex>=0;text:"Copy";enabled:!core.running;onClicked:saveSetup(true)}
                            Btn{visible:setupIndex>=0;text:"Delete";enabled:aRemoveSetup.enabled;onClicked:aRemoveSetup.trigger()}
                        }
                    }
                }
                ScrollView{
                    id:simStaging;objectName:"simStaging"
                    anchors.fill:parent;anchors.margins:14;anchors.topMargin:50;contentWidth:availableWidth;clip:true;visible:page===1&&simTab===1
                    ColumnLayout{
                        width:simStaging.availableWidth-6;spacing:10
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Stage-by-stage motors, ignition and separation, and the vehicle in each flight phase."}
                        Small{visible:!multiStage;Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.caution;text:"This design has one stage. Add a stage with Design › Stages › Stage builder."}
                        Section{
                            id:stagingBox;objectName:"stagingBox";title:"Staging";visible:multiStage
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Every stage from the top down: its motors, when each lights, and when the stage drops away. Blank fields keep the design's own values, shown in grey."}
                            Small{visible:!!vehicleInfo?.error;Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.danger;text:vehicleInfo?.error||""}
                            Repeater{
                                model:stagingView.filter(s=>s.active)
                                Rectangle{
                                    id:stageCard
                                    required property var modelData
                                    required property int index
                                    property string stageKey:win.parts[modelData.stage]?.key||""
                                    Layout.fillWidth:true;implicitHeight:stageCol.implicitHeight+16;radius:8;color:win.raised;border.color:win.edge
                                    ColumnLayout{
                                        id:stageCol;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:8;spacing:5
                                        RowLayout{
                                            Layout.fillWidth:true;spacing:6
                                            Txt{text:"Stage "+(stageCard.index+1)+"  ·  "+stageCard.modelData.name;font.weight:Font.DemiBold;Layout.fillWidth:true;elide:Text.ElideRight}
                                            Small{visible:stageCard.modelData.kind==="ParallelStage";text:"side boosters";color:win.blue}
                                            Small{visible:stageCard.modelData.launch;text:"lights at launch";color:win.good}
                                        }
                                        Small{visible:!stageCard.modelData.mounts.length;text:"No motor mount in this stage.";color:win.sub}
                                        Repeater{
                                            model:stageCard.modelData.mounts
                                            ColumnLayout{
                                                id:mrowS
                                                required property var modelData
                                                property string mountKey:win.parts[modelData.mount]?.key||""
                                                property bool primary:!!win.overrideMotor&&mount.currentValue===mountKey
                                                Layout.fillWidth:true;spacing:3
                                                RowLayout{
                                                    Layout.fillWidth:true;spacing:6
                                                    Small{text:mrowS.modelData.name+(mrowS.modelData.instances>1?"  ×"+mrowS.modelData.instances:"");color:win.ink;Layout.fillWidth:true;elide:Text.ElideRight}
                                                    Txt{text:mrowS.modelData.motor?mrowS.modelData.motor.code:"empty";font.weight:Font.DemiBold;color:mrowS.modelData.motor?win.blue:win.sub}
                                                    Btn{text:mrowS.modelData.motor?"Change…":"Choose…";flatStyle:true;implicitHeight:26;onClicked:win.chooseForMount(mrowS.mountKey)}
                                                }
                                                RowLayout{
                                                    Layout.fillWidth:true;spacing:6
                                                    Small{text:"Lights";Layout.preferredWidth:46}
                                                    Combo{Layout.fillWidth:true;implicitHeight:28;model:win.ignitionEvents.map(e=>e[1])
                                                        currentIndex:Math.max(0,win.ignitionEvents.findIndex(e=>e[0]===(win.draftValue("motors",mrowS.mountKey,["ignition","event"])||mrowS.modelData.ignition.event)))
                                                        onActivated:win.setDraft("motors",mrowS.mountKey,["ignition","event"],win.ignitionEvents[currentIndex][0])}
                                                    Field{Layout.preferredWidth:58;implicitHeight:28;horizontalAlignment:Text.AlignRight;placeholderText:"+"+mrowS.modelData.ignition.delay+" s"
                                                        text:win.draftValue("motors",mrowS.mountKey,["ignition","delay"])??"";ToolTip.visible:hovered;ToolTip.text:"Delay after the ignition event (s)"
                                                        onEditingFinished:{let v=text.trim();win.setDraft("motors",mrowS.mountKey,["ignition","delay"],v===""||!isFinite(Number(v))?"":Math.max(0,Number(v)))}}
                                                }
                                                RowLayout{
                                                    Layout.fillWidth:true;spacing:6
                                                    Small{text:"Ejection";Layout.preferredWidth:46}
                                                    Field{Layout.fillWidth:true;implicitHeight:28;horizontalAlignment:Text.AlignRight
                                                        placeholderText:mrowS.modelData.ejectionDelay<0?"plugged":mrowS.modelData.ejectionDelay+" s after burnout"
                                                        text:{if(mrowS.primary)return delay.text;let v=win.draftValue("motors",mrowS.mountKey,["ejectionDelay"]);return v===undefined?"":v<0?"plugged":String(v)}
                                                        ToolTip.visible:hovered;ToolTip.text:"Seconds after burnout, or “plugged” for no ejection charge"
                                                        onEditingFinished:{if(mrowS.primary){delay.text=text.trim();return}let v=text.trim().toLowerCase();win.setDraft("motors",mrowS.mountKey,["ejectionDelay"],v===""?"":v.startsWith("p")?-1:isFinite(Number(v))?Math.max(0,Number(v)):"")}}
                                                }
                                            }
                                        }
                                        RowLayout{
                                            visible:!!stageCard.modelData.separation;Layout.fillWidth:true;spacing:6
                                            Small{text:"Drops";Layout.preferredWidth:46}
                                            Combo{Layout.fillWidth:true;implicitHeight:28;model:win.separationEvents.map(e=>e[1])
                                                currentIndex:Math.max(0,win.separationEvents.findIndex(e=>e[0]===(win.draftValue("stages",stageCard.stageKey,["separation","event"])||stageCard.modelData.separation?.event)))
                                                onActivated:win.setDraft("stages",stageCard.stageKey,["separation","event"],win.separationEvents[currentIndex][0])}
                                            Field{Layout.preferredWidth:58;implicitHeight:28;horizontalAlignment:Text.AlignRight;placeholderText:"+"+(stageCard.modelData.separation?.delay??0)+" s"
                                                text:win.draftValue("stages",stageCard.stageKey,["separation","delay"])??"";ToolTip.visible:hovered;ToolTip.text:"Delay after the separation event (s)"
                                                onEditingFinished:{let v=text.trim();win.setDraft("stages",stageCard.stageKey,["separation","delay"],v===""||!isFinite(Number(v))?"":Math.max(0,Number(v)))}}
                                        }
                                        RowLayout{
                                            visible:/ALTITUDE/.test(win.draftValue("stages",stageCard.stageKey,["separation","event"])||stageCard.modelData.separation?.event||"");Layout.fillWidth:true;spacing:6
                                            Small{text:"At";Layout.preferredWidth:46}
                                            Field{Layout.fillWidth:true;implicitHeight:28;horizontalAlignment:Text.AlignRight;placeholderText:(stageCard.modelData.separation?.altitude??0)+" m"
                                                text:win.draftValue("stages",stageCard.stageKey,["separation","altitude"])??""
                                                onEditingFinished:{let v=text.trim();win.setDraft("stages",stageCard.stageKey,["separation","altitude"],v===""||!isFinite(Number(v))?"":Number(v))}}
                                        }
                                    }
                                }
                            }
                            RowLayout{
                                Layout.fillWidth:true;spacing:6
                                Check{id:tiltLock;text:"Tilt lockout";checked:(win.stagingDraft.tiltLimit||0)>0
                                    onToggled:{let d=win.clone(win.stagingDraft);if(checked)d.tiltLimit=Number(tiltDeg.text)||20;else delete d.tiltLimit;win.stagingDraft=d}
                                    ToolTip.visible:hovered;ToolTip.text:"Like a flight computer: an in-flight ignition is refused when the rocket is more than this far off vertical."}
                                Field{id:tiltDeg;Layout.preferredWidth:58;implicitHeight:28;horizontalAlignment:Text.AlignRight;text:String(win.stagingDraft.tiltLimit||20);enabled:tiltLock.checked
                                    onEditingFinished:{let v=Number(text);if(tiltLock.checked&&v>0&&v<=90){let d=win.clone(win.stagingDraft);d.tiltLimit=v;win.stagingDraft=d}}}
                                Small{text:"°";Layout.fillWidth:true}
                            }
                            RowLayout{Layout.fillWidth:true;spacing:6
                                Btn{text:"Add stage…";flatStyle:true;onClicked:stageBuilder.begin()}
                                Btn{text:"Reset staging to the design";flatStyle:true;visible:win.hasStaging(win.stagingDraft);onClicked:win.stagingDraft=({})}}
                        }
                        Section{
                            id:phaseBox;objectName:"phaseBox";title:"Vehicle by flight phase";visible:vehiclePhases.length>1
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Mass, CG, CP and stability of the stack in each phase, with that phase's motors loaded and after they burn out. CP from Barrowman at Mach 0.3."}
                            Repeater{
                                model:vehiclePhases
                                Rectangle{
                                    id:phaseCard
                                    required property var modelData
                                    Layout.fillWidth:true;implicitHeight:phaseCol.implicitHeight+14;radius:8;color:win.raised
                                    ColumnLayout{
                                        id:phaseCol;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:7;spacing:2
                                        Txt{text:phaseCard.modelData.name;font.weight:Font.DemiBold}
                                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:phaseCard.modelData.stages.join(" + ")+(phaseCard.modelData.lighting.length?"   ·   lights "+phaseCard.modelData.lighting.join(", "):"   ·   coasting")}
                                        Small{color:win.ink;text:"Mass "+massText(phaseCard.modelData.start.mass)+" → "+massText(phaseCard.modelData.burnout.mass)+"   ·   CG "+lenText(phaseCard.modelData.start.cg)+" → "+lenText(phaseCard.modelData.burnout.cg)}
                                        Small{color:win.ink;text:"CP "+lenText(phaseCard.modelData.cp)+"   ·   CNα "+fmt(phaseCard.modelData.cna,2)+"   ·   pitch inertia "+fmt(phaseCard.modelData.start.pitchInertia,3)+" kg·m²"}
                                        Txt{font.pixelSize:13;color:stabilityState(Math.min(phaseCard.modelData.start.margin??NaN,phaseCard.modelData.burnout.margin??NaN)).color
                                            text:"Stability "+fmt(phaseCard.modelData.start.margin,2)+" → "+fmt(phaseCard.modelData.burnout.margin,2)+" cal"}
                                    }
                                }
                            }
                        }
                    }
                }
                ScrollView{
                    id:simStudy;objectName:"simStudy"
                    anchors.fill:parent;anchors.margins:14;anchors.topMargin:50;contentWidth:availableWidth;clip:true;visible:page===1&&simTab===2
                    ColumnLayout{
                        width:simStudy.availableWidth-6;spacing:10
                        Section{
                            id:studyBox;title:"Monte Carlo study"
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Monte Carlo study: flies this setup many times with random wind, rod angle, thrust (each motor on its own), mass, drag and stage timing, to show where every stage may land, how much the results vary and how sure the numbers are. Spreads are one standard deviation; set one to 0 to keep it fixed."}
                            GridLayout{
                                columns:2;Layout.fillWidth:true;columnSpacing:10;rowSpacing:6
                                Small{text:"Flights";color:win.ink;Layout.fillWidth:true}
                                Field{id:stRuns;objectName:"studyRuns";text:"100";ToolTip.visible:hovered;ToolTip.text:"10 to 2000. More flights give narrower confidence intervals.";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Wind speed ± (m/s)";color:win.ink}
                                Field{id:stWind;text:"1.5";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Wind direction ± (°)";color:win.ink}
                                Field{id:stDir;text:"20";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Rod angle ± (°)";color:win.ink}
                                Field{id:stRod;text:"1";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Thrust ± (%)";color:win.ink}
                                Field{id:stThrust;text:"4";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Motor-to-motor spread. Certified motors usually stay within a few percent."}
                                Small{text:"Rocket mass ± (%)";color:win.ink}
                                Field{id:stMass;text:"2";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Built mass versus the design (motor excluded)."}
                                Small{text:"Drag ± (%)";color:win.ink}
                                Field{id:stDrag;text:"5";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Finish, fillets and launch lugs often change drag by 5–10 %."}
                                Small{text:"Ignition delay ± (s)";color:win.ink}
                                Field{id:stIgn;objectName:"studyIgnition";text:"0.2";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Upper-stage and air-start ignition timing (igniter and electronics). Motors that light at launch are not varied."}
                                Small{text:"Separation delay ± (s)";color:win.ink}
                                Field{id:stSep;objectName:"studySeparation";text:"0.1";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Timing spread of each stage separation."}
                                Small{text:"Study seed";color:win.ink}
                                Field{id:stSeed;objectName:"studySeed";text:"1";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"The same seed and inputs always give the same study, on any computer and with any number of threads."}
                                Small{text:"Threads (0 = automatic)";color:win.ink}
                                Field{id:stThreads;objectName:"studyThreads";text:"0";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"Flights run in parallel. Automatic uses all processor cores but one (at most 8)."}
                            }
                            Btn{objectName:"studyButton";primary:!studyRunning;text:studyRunning?(studyStopping?"Stopping…":"Stop study (keep finished flights)"):"Run Monte Carlo study";Layout.fillWidth:true;enabled:studyRunning&&!studyStopping||aRun.enabled&&!core.running;onClicked:studyRunning?stopStudy():runStudy()}
                            ColumnLayout{
                                visible:studyRunning&&!!studyProgress;Layout.fillWidth:true;spacing:4
                                Rectangle{
                                    Layout.fillWidth:true;implicitHeight:6;radius:3;color:win.raised
                                    Rectangle{objectName:"studyBar";height:parent.height;radius:3;color:win.blue;width:parent.width*Math.min(1,(studyProgress?.done||0)/Math.max(1,studyProgress?.total||1))}
                                }
                                Small{objectName:"studyProgressText";text:studyProgress?(studyProgress.done+" of "+studyProgress.total+" flights"+(studyProgress.threads?"   ·   "+studyProgress.threads+" threads":"")+"   ·   "+fmt(studyProgress.elapsed||0,0)+" s"+(studyProgress.failed?"   ·   "+studyProgress.failed+" aborted":"")):""}
                            }
                            Small{visible:!!study&&!studyRunning;text:"Last study: "+(study?.n||0)+" flights"+(study?.cancelled?" (stopped early)":"")+". See Results.";color:win.blue}
                        }
                    }
                }
                ScrollView{
                    id:simCompare;objectName:"simCompare"
                    anchors.fill:parent;anchors.margins:14;anchors.topMargin:50;contentWidth:availableWidth;clip:true;visible:page===1&&simTab===3
                    ColumnLayout{
                        width:simCompare.availableWidth-6;spacing:10
                        Section{
                            id:compareBox;title:"Compare motors"
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Flies this rocket on catalogue motors that fit "+(mountPart?.name||"the motor mount")+" and ranks them. Each motor uses its offered ejection delay closest to the best one."}
                            GridLayout{
                                columns:2;Layout.fillWidth:true;columnSpacing:10;rowSpacing:6
                                Small{text:"Impulse class";color:win.ink;Layout.fillWidth:true}
                                Combo{id:cmpClass;Layout.preferredWidth:120;model:["All classes"].concat(compareClasses)}
                                Small{text:"Motors to fly";color:win.ink}
                                Field{id:cmpCount;objectName:"compareCount";text:"8";Layout.preferredWidth:120;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"1 to 24. When more fit, picks are spread across the impulse range."}
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:!library.length?"The motor list loads when you start.":!mountPart?"No motor mount in the design.":compareCandidates.length+" motors fit "+mountPart.name+(compareCandidates.length?" ("+fmt(compareCandidates[0].diameter,0)+" mm)":"")}
                            Btn{primary:!compareRunning;text:compareRunning?"Cancel comparison":"Compare motors";Layout.fillWidth:true;enabled:compareRunning||aRun.enabled&&!core.running;onClicked:compareRunning?cancelRun():runCompare()}
                            Small{visible:!!comparison;text:"Last comparison: "+(comparison?.runs?.length||0)+" motors. See Results.";color:win.blue}
                        }
                    }
                }
                ScrollView{
                    id:simOptimize;objectName:"simOptimize"
                    anchors.fill:parent;anchors.margins:14;anchors.topMargin:50;contentWidth:availableWidth;clip:true;visible:page===1&&simTab===4
                    ColumnLayout{
                        width:simOptimize.availableWidth-6;spacing:10
                        Section{
                            title:"Goal"
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Searches the values you choose below for the best design. Every candidate is a full flight of that exact design in this setup; nothing is estimated."}
                            Combo{id:optGoal;objectName:"optGoal";Layout.fillWidth:true;model:optGoals.map(g=>g[1])}
                            RowLayout{
                                visible:optGoal.currentIndex===0||optGoal.currentIndex===3;Layout.fillWidth:true;spacing:8
                                Small{text:"Target apogee (m)";color:win.ink;Layout.fillWidth:true}
                                Field{id:optTarget;objectName:"optTarget";placeholderText:"e.g. 300";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                            }
                            RowLayout{
                                visible:optGoal.currentIndex===3;Layout.fillWidth:true;spacing:8
                                Small{text:"Apogee within ± (%)";color:win.ink;Layout.fillWidth:true}
                                Field{id:optTol;text:"2";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                            }
                        }
                        Section{
                            title:"Design values to vary"
                            Repeater{
                                model:optVars
                                ColumnLayout{
                                    id:ov
                                    required property var modelData
                                    required property int index
                                    Layout.fillWidth:true;spacing:4
                                    RowLayout{
                                        Layout.fillWidth:true
                                        Txt{text:ov.modelData.name+" · "+ov.modelData.label;font.weight:Font.Medium;elide:Text.ElideRight;Layout.fillWidth:true}
                                        IconBtn{glyph:"close";box:24;tip:"Remove";onClicked:removeOptVar(ov.index)}
                                    }
                                    RowLayout{
                                        Layout.fillWidth:true;spacing:6
                                        Small{text:"from"}
                                        Field{objectName:"optMin"+ov.index;text:String(ov.modelData.min);Layout.preferredWidth:70;horizontalAlignment:Text.AlignRight;onEditingFinished:if(Number(text)!==ov.modelData.min)setOptVar(ov.index,"min",Number(text))}
                                        Small{text:"to"}
                                        Field{objectName:"optMax"+ov.index;text:String(ov.modelData.max);Layout.preferredWidth:70;horizontalAlignment:Text.AlignRight;onEditingFinished:if(Number(text)!==ov.modelData.max)setOptVar(ov.index,"max",Number(text))}
                                        Small{text:ov.modelData.unit+"   now "+fmt(ov.modelData.value,2);Layout.fillWidth:true;elide:Text.ElideRight}
                                    }
                                }
                            }
                            Small{visible:!optVars.length;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Pick a part and one of its values, for example fin height, nose cone length or ballast mass. Up to 8."}
                            Combo{id:optPart;objectName:"optPart";Layout.fillWidth:true;model:optParts.map(p=>p.name)}
                            RowLayout{
                                Layout.fillWidth:true;spacing:6
                                Combo{id:optProp;objectName:"optProp";Layout.fillWidth:true;model:optSpec(optParts[optPart.currentIndex]).map(f=>f.label+(f.unit?" ("+f.unit+")":""))}
                                Btn{objectName:"optAdd";text:"Add";enabled:optVars.length<8;onClicked:addOptVar(optParts[optPart.currentIndex],optSpec(optParts[optPart.currentIndex])[optProp.currentIndex])}
                            }
                        }
                        Section{
                            title:"Motor"
                            Check{id:optMotors;objectName:"optMotors";text:"Also choose the motor";Layout.fillWidth:true}
                            GridLayout{
                                visible:optMotors.checked;columns:2;Layout.fillWidth:true;columnSpacing:10;rowSpacing:6
                                Small{text:"Impulse class";color:win.ink;Layout.fillWidth:true}
                                Combo{id:optClass;Layout.preferredWidth:120;model:["All classes"].concat(compareClasses)}
                                Small{text:"Motors to try";color:win.ink}
                                Field{id:optMotorCount;text:"4";Layout.preferredWidth:120;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"2 to 12, spread across the impulse range of the motors that fit. They share the flight budget."}
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:!optMotors.checked?"Keeps the motor chosen in Setup.":!library.length?"The motor list loads when you run.":!mountPart?"No motor mount in the design.":compareCandidates.length+" motors fit "+mountPart.name+"."}
                        }
                        Section{
                            title:"Limits"
                            Repeater{
                                model:optLimitDefs
                                RowLayout{
                                    id:ol
                                    required property var modelData
                                    Layout.fillWidth:true;spacing:8
                                    Check{objectName:"optLimit_"+ol.modelData[0];text:ol.modelData[1]+" ("+ol.modelData[2]+")";checked:optLimits[ol.modelData[0]].on;Layout.fillWidth:true;onToggled:setOptLimit(ol.modelData[0],"on",checked)}
                                    Field{text:String(optLimits[ol.modelData[0]].value);enabled:optLimits[ol.modelData[0]].on;Layout.preferredWidth:70;horizontalAlignment:Text.AlignRight;onEditingFinished:setOptLimit(ol.modelData[0],"value",Number(text))}
                                }
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"A design that breaks a limit never wins over one that keeps them all. Stability limits apply to the lowest stability in flight."}
                        }
                        Section{
                            title:"Run"
                            GridLayout{
                                columns:2;Layout.fillWidth:true;columnSpacing:10;rowSpacing:6
                                Small{text:"Flights (budget)";color:win.ink;Layout.fillWidth:true}
                                Field{id:optBudget;objectName:"optBudget";text:"200";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;ToolTip.visible:hovered;ToolTip.text:"10 to 2000. The search stops earlier once it has converged."}
                            }
                            Btn{objectName:"optimizeButton";primary:!optRunning;text:optRunning?(optStopping?"Stopping…":"Stop (keep the best so far)"):"Run optimization";Layout.fillWidth:true
                                enabled:optRunning&&!optStopping||aRun.enabled&&!core.running&&optVars.length>0;onClicked:optRunning?stopOptimize():runOptimize()}
                            ColumnLayout{
                                visible:optRunning&&!!optProgress;Layout.fillWidth:true;spacing:4
                                Rectangle{
                                    Layout.fillWidth:true;implicitHeight:6;radius:3;color:win.raised
                                    Rectangle{objectName:"optBar";height:parent.height;radius:3;color:win.blue;width:parent.width*Math.min(1,(optProgress?.done||0)/Math.max(1,optProgress?.total||1))}
                                }
                                Small{Layout.fillWidth:true;wrapMode:Text.Wrap
                                    text:optProgress?optProgress.done+" of up to "+optProgress.total+" flights   ·   "+fmt(optProgress.elapsed||0,0)+" s"+(typeof optProgress.best==="number"?"   ·   best so far "+optBestText(optProgress.best,optProgress.feasible,optGoals[optGoal.currentIndex][0]):""):""}
                            }
                            Small{visible:!!optimum&&!optRunning;text:"Last optimization: "+(optimum?.evaluations||0)+" flights. See Results.";color:win.blue}
                        }
                    }
                }
            }
        }

        Card {
            visible:page===4;Layout.fillWidth:true;Layout.fillHeight:true
            RowLayout{
                anchors.fill:parent;anchors.margins:16;spacing:14
                ColumnLayout{
                    Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
                    RowLayout{
                        Layout.fillWidth:true;spacing:12
                        Heading{text:"Motor library"}
                        Small{text:library.length?motorView.length+" of "+library.length+" motors":"Loading the motor database…"}
                        Small{visible:targetCombo.visible;text:"Motor for";color:win.ink}
                        Combo{
                            id:targetCombo;objectName:"targetCombo";visible:stagedMounts&&stagingTarget!=="__builder";Layout.preferredWidth:270
                            model:mountRows.map(r=>mountLabel(r.key));pick:mountRows.findIndex(r=>r.key===targetMount)
                            onActivated:i=>stagingTarget=mountRows[i].key
                        }
                        Rectangle{visible:!!stagingTarget&&!targetCombo.visible;implicitWidth:forRow.implicitWidth+16;implicitHeight:28;radius:14;color:Qt.rgba(win.blue.r,win.blue.g,win.blue.b,0.16)
                            Row{id:forRow;anchors.centerIn:parent;spacing:8
                                Small{text:"Choosing for "+(stagingTarget==="__builder"?"the new stage":byKey(stagingTarget)?.name||"")+"  ·  double-click a motor";color:win.ink;anchors.verticalCenter:parent.verticalCenter}
                                Small{text:"✕";font.family:win.markFont;color:win.blue;anchors.verticalCenter:parent.verticalCenter
                                    MouseArea{anchors.fill:parent;anchors.margins:-4;cursorShape:Qt.PointingHandCursor;onClicked:stagingTarget=""}}}}
                        Item{Layout.fillWidth:true}
                        Small{visible:!!mountPart&&mountPart.mountDiameter>0;color:win.ink;text:"Mount  "+(mountPart?.name||"")+"   ·   "+fmt(mountPart?.mountDiameter,1)+" mm inside"}
                    }
                    RowLayout{
                        Layout.fillWidth:true;Layout.leftMargin:8;Layout.rightMargin:22;spacing:8
                        Repeater{
                            model:[["Motor","code",104],["Class","impulse",50],["Impulse Ns","impulse",112],["Avg N","avgThrust",66],["Peak N","maxThrust",66],["Burn s","burn",58],["Ø × L mm","diameter",86],["Mass "+prefs.massUnit,"mass",64],["T/W","tw",52],["Size to scale","length",0]]
                            Rectangle{
                                id:headCell
                                required property var modelData
                                required property int index
                                property bool on:motorSort===modelData[1]&&index!==1
                                Layout.preferredWidth:modelData[2]||40;Layout.fillWidth:!modelData[2];implicitHeight:28;radius:4
                                color:headHover.hovered?win.raised:"transparent"
                                HoverHandler{id:headHover;cursorShape:Qt.PointingHandCursor}
                                TapHandler{onTapped:{if(motorSort===headCell.modelData[1])motorDesc=!motorDesc;else{motorSort=headCell.modelData[1];motorDesc=false}}}
                                Tag{
                                    anchors.fill:parent;anchors.leftMargin:3;anchors.rightMargin:3
                                    text:headCell.modelData[0].toUpperCase()+(headCell.on?(motorDesc?"  ▼":"  ▲"):"")
                                    color:headCell.on?win.blue:win.sub
                                    horizontalAlignment:headCell.index>=2&&headCell.index<=8?Text.AlignRight:Text.AlignLeft
                                }
                                ToolTip.visible:headHover.hovered;ToolTip.delay:500;ToolTip.text:"Sort by "+headCell.modelData[0].toLowerCase()+". Click again to reverse."
                            }
                        }
                    }
                    ListView{
                        id:motors
                        Layout.fillHeight:true;Layout.fillWidth:true;clip:true;spacing:1;model:motorView
                        ScrollBar.vertical:ScrollBar{}
                        delegate:Rectangle{
                            id:mrow
                            required property var modelData
                            required property int index
                            property bool picked:!!pickedMotor&&pickedMotor.key===modelData.key
                            width:ListView.view.width-14;height:38;radius:5
                            color:picked?win.selBg:rowHoverM.hovered?win.raised:index%2?"transparent":Qt.rgba(win.raised.r,win.raised.g,win.raised.b,0.5)
                            HoverHandler{id:rowHoverM}
                            TapHandler{onTapped:pickedMotor=mrow.modelData;onDoubleTapped:useMotor(mrow.modelData)}
                            RowLayout{
                                anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:8
                                Row{
                                    Layout.preferredWidth:104;spacing:5;clip:true
                                    Txt{text:mrow.modelData.code;font.weight:Font.DemiBold;color:win.blue;font.pixelSize:13}
                                    Rectangle{visible:!!mrow.modelData.imported;anchors.verticalCenter:parent.verticalCenter;width:impTag.implicitWidth+8;height:16;radius:8;color:Qt.rgba(win.blue.r,win.blue.g,win.blue.b,0.18)
                                        Small{id:impTag;anchors.centerIn:parent;text:"yours";font.pixelSize:10;color:win.blue}}
                                }
                                Txt{text:mrow.modelData.class||"—";Layout.preferredWidth:50;font.pixelSize:13;opacity:mrow.modelData.available?1:0.6}
                                Txt{text:fmt(mrow.modelData.impulse,1);Layout.preferredWidth:112;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{text:fmt(mrow.modelData.avgThrust,1);Layout.preferredWidth:66;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{text:fmt(mrow.modelData.maxThrust,1);Layout.preferredWidth:66;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{text:fmt(mrow.modelData.burn,2);Layout.preferredWidth:58;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{text:fmt(mrow.modelData.diameter,0)+" × "+fmt(mrow.modelData.length,0);Layout.preferredWidth:86;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{text:fmt((mrow.modelData.mass||NaN)/massScale,prefs.massUnit==="g"?1:3);Layout.preferredWidth:64;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                Txt{
                                    text:isFinite(mrow.modelData.tw)?fmt(mrow.modelData.tw,1):"—";Layout.preferredWidth:52;horizontalAlignment:Text.AlignRight;font.pixelSize:13;font.weight:Font.DemiBold
                                    color:!isFinite(mrow.modelData.tw)?win.sub:mrow.modelData.tw>=5?win.good:mrow.modelData.tw>=3?win.caution:win.danger
                                }
                                Item{
                                    Layout.fillWidth:true;Layout.fillHeight:true;clip:true
                                    MotorGlyph{
                                        x:6;anchors.verticalCenter:parent.verticalCenter
                                        length:mrow.modelData.length||0;diameter:mrow.modelData.diameter||0
                                        k:Math.min(1.2,(parent.width-12)/motorMaxLen)
                                        label:implicitWidth>60?mrow.modelData.code:""
                                    }
                                    Small{anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;visible:(mrow.modelData.length||0)*Math.min(1.2,(parent.width-12)/motorMaxLen)>parent.width-12;text:"»";color:win.ink;font.bold:true}
                                }
                            }
                        }
                        Small{anchors.centerIn:parent;visible:library.length>0&&motors.count===0;text:"No motors match these filters."}
                    }
                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Click a column heading to sort. Click a motor for details; double-click to use it. T/W is average thrust over lift-off weight with this motor; aim for 5 or more. Source: installed OpenRocket motor database, plus motor files you imported (marked “yours”)."}
                }
                Rectangle{
                    Layout.preferredWidth:360;Layout.fillHeight:true;radius:8;color:win.raised;border.color:win.edge
                    ScrollView{
                        id:motorDetail;anchors.fill:parent;anchors.margins:14;contentWidth:availableWidth;clip:true
                        ColumnLayout{
                            width:motorDetail.availableWidth-4;spacing:10
                            Small{visible:!pickedMotor;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Select a motor to see its thrust curve, its size next to your motor mount and whether it suits this rocket."}
                            ColumnLayout{
                                visible:!!pickedMotor;Layout.fillWidth:true;spacing:10
                                RowLayout{
                                    Layout.fillWidth:true;spacing:8
                                    Txt{text:pickedMotor?.code||"";font.pixelSize:22;font.weight:Font.DemiBold}
                                    Rectangle{implicitWidth:clsText.implicitWidth+14;implicitHeight:22;radius:11;color:win.accent
                                        Txt{id:clsText;anchors.centerIn:parent;text:"Class "+(pickedMotor?.class||"?");color:win.accentInk;font.pixelSize:12;font.bold:true}}
                                    Item{Layout.fillWidth:true}
                                }
                                Small{Layout.fillWidth:true;text:(pickedMotor?.maker||"")+"   ·   "+(pickedMotor?.type||"")+(pickedMotor&&!pickedMotor.available?"   ·   out of production":"")}
                                Item{
                                    id:fitView;Layout.fillWidth:true
                                    property real tube:mountPart?.mountDiameter>0?mountPart.mountDiameter:0
                                    property real tubeLength:tube>0?(mountPart?.mountLength||0):0
                                    property real fitK:Math.min(2.4,(width-4)/Math.max(1,pickedMotor?.length||1,tubeLength))
                                    implicitHeight:Math.max(pickedMotor?.diameter||0,tube)*fitK+10
                                    Rectangle{
                                        visible:fitView.tube>0;x:0;anchors.verticalCenter:parent.verticalCenter
                                        width:fitView.tubeLength*fitView.fitK;height:fitView.tube*fitView.fitK
                                        color:"transparent";border.color:win.sub;border.width:1.5;radius:2
                                    }
                                    MotorGlyph{
                                        anchors.verticalCenter:parent.verticalCenter
                                        x:fitView.tube>0?Math.max(0,(fitView.tubeLength+(mountPart?.overhang||0)-(pickedMotor?.length||0))*fitView.fitK):0
                                        length:pickedMotor?.length||0;diameter:pickedMotor?.diameter||0;k:fitView.fitK;label:pickedMotor?.code||""
                                    }
                                }
                                Small{visible:fitView.tube>0;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Grey outline: "+(mountPart?.name||"")+", "+fmt(fitView.tube,1)+" × "+fmt(fitView.tubeLength,0)+" mm, drawn to the same scale."}
                                Tag{text:"THRUST CURVE";Layout.topMargin:4}
                                ThrustCurve{Layout.fillWidth:true;Layout.preferredHeight:180;curve:pickedMotor?.curve||[];average:pickedMotor?.avgThrust??NaN;ink:win.sub;grid:win.edge;line:"#e8742c"}
                                Repeater{
                                    model:pickedMotor?[["Total impulse",fmt(pickedMotor.impulse,1)+" Ns"],["Average thrust",fmt(pickedMotor.avgThrust,1)+" N"],["Peak thrust",fmt(pickedMotor.maxThrust,1)+" N"],["Burn time",fmt(pickedMotor.burn,2)+" s"],["Propellant mass",massText(pickedMotor.prop)],["Launch mass",massText(pickedMotor.mass)],["Diameter × length",fmt(pickedMotor.diameter,1)+" × "+fmt(pickedMotor.length,1)+" mm"],["Ejection delays",delaysText(pickedMotor.delays)]]:[]
                                    RowLayout{
                                        required property var modelData
                                        Layout.fillWidth:true
                                        Small{text:modelData[0];Layout.fillWidth:true}
                                        Txt{text:modelData[1];font.pixelSize:13;font.weight:Font.Medium}
                                    }
                                }
                                Tag{text:"FOR THIS ROCKET";Layout.topMargin:4}
                                Repeater{model:motorChecks(pickedMotor);CheckRow{}}
                                Btn{text:"Use this motor";primary:true;Layout.fillWidth:true;implicitHeight:36;onClicked:useMotor(pickedMotor)}
                            }
                        }
                    }
                }
            }
        }
        Card {
            visible:page===2&&shownResult===1;Layout.fillWidth:true;Layout.fillHeight:true
            ColumnLayout{
                anchors.fill:parent;anchors.margins:18;spacing:12
                RowLayout{
                    Layout.fillWidth:true;spacing:10
                    Heading{text:"Monte Carlo study"}
                    Small{objectName:"studySummary";text:study?study.n+" flights   ·   "+study.name+"   ·   seed "+study.seed+"   ·   "+(study.threads||1)+" threads, "+fmt(study.seconds||0,1)+" s"+(study.failed?"   ·   "+study.failed+" aborted":"")+(study.cancelled?"   ·   stopped after "+study.attempted+" of "+study.requested:""):""}
                    Item{Layout.fillWidth:true}
                }
                GridLayout{
                    Layout.fillWidth:true;columns:width>1150?8:4;columnSpacing:10;rowSpacing:10
                    Stat{label:"Lowest speed off rod";value:fmt(study?.lowRod,1)+" m/s";note:study?.lowRod<15?"Below 15 m/s in some flights":"All flights 15 m/s or more"}
                    Stat{label:"Lowest stability";value:fmt(study?.lowStability,2)+" cal";note:study?.lowStability<1?"Below 1 cal in some flights":"All flights 1 cal or more"}
                    Stat{label:"Hardest landing";value:fmt(study?.highHit,1)+" m/s";note:(study?.branches||[]).length>1?"Any stage, any flight":"Any flight"}
                    Stat{label:"Apogee, mean";value:fmt(study?.apMean,1)+" m";note:"± "+fmt(study?.apSd,1)+" m (1 σ)"}
                    Stat{label:"Apogee, range";value:fmt(study?.apMin,1)+" – "+fmt(study?.apMax,1)+" m"}
                    Stat{label:"Landing, mean distance";value:fmt(study?.meanDist,0)+" m";note:"From the launch site"}
                    Stat{label:"Landing, farthest";value:fmt(study?.farthest,0)+" m"}
                    Stat{label:"95 % landing ellipse";value:study?.branches?.[0]?.ellipse?fmt(study.branches[0].ellipse.a,0)+" × "+fmt(study.branches[0].ellipse.b,0)+" m":"–";note:"Semi-axes, "+(study?.branches?.length>1?"top stage":"around the mean landing")}
                }
                RowLayout{
                    Layout.fillWidth:true;Layout.fillHeight:true;spacing:12
                    Rectangle{
                        Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumWidth:320;radius:8;color:win.raised
                        Tag{anchors.left:parent.left;anchors.top:parent.top;anchors.margins:12;text:"LANDING POINTS AND 95 % ELLIPSES   ·   LAUNCH SITE AT CENTRE, NORTH UP"}
                        Scatter{objectName:"studyScatter";anchors.fill:parent;anchors.margins:12;anchors.topMargin:34;sets:study?.sets||[];runs:(study?.runs||[]).filter(x=>!x.error);center:study?.center||[0,0];radius95:study?.r95??NaN;ink:win.sub;grid:win.edge;dot:win.blue;mark:win.danger}
                        Column{
                            anchors.right:parent.right;anchors.top:parent.top;anchors.margins:12;spacing:4;visible:(study?.sets||[]).length>1
                            Repeater{
                                model:study?.sets||[]
                                Row{
                                    required property var modelData
                                    spacing:6
                                    Rectangle{width:8;height:8;radius:4;anchors.verticalCenter:parent.verticalCenter;color:modelData.color}
                                    Small{text:modelData.name+"  ("+modelData.points.length+")"}
                                }
                            }
                        }
                    }
                    ScrollView{
                      Layout.preferredWidth:400;Layout.maximumWidth:400;Layout.fillWidth:false;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
                      ColumnLayout{
                        width:parent.width;spacing:8
                        Tag{text:"RESULTS WITH "+Math.round((study?.confidence||0.95)*100)+" % CONFIDENCE INTERVALS"}
                        Repeater{
                            objectName:"studyMetrics"
                            model:study?.metrics?["apogee","speed","duration","distance","rodSpeed","minStability","groundSpeed"].map(k=>study.metrics[k]).filter(m=>m&&m.n>0):[]
                            ColumnLayout{
                                required property var modelData
                                readonly property int dp:modelData.unit==="cal"?2:modelData.unit==="s"?1:modelData.unit==="m"?0:1
                                Layout.fillWidth:true;spacing:1
                                RowLayout{
                                    Layout.fillWidth:true
                                    Txt{text:modelData.label;font.pixelSize:13;Layout.fillWidth:true}
                                    Small{text:"mean "+fmt(modelData.mean,dp)+" "+modelData.unit+(modelData.meanCi?"  ["+fmt(modelData.meanCi[0],dp)+" – "+fmt(modelData.meanCi[1],dp)+"]":"");color:win.ink}
                                }
                                Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"P5 "+fmt(modelData.p5,dp)+(modelData.p5Ci?" ["+fmt(modelData.p5Ci[0],dp)+"–"+fmt(modelData.p5Ci[1],dp)+"]":"")+"   ·   P50 "+fmt(modelData.p50,dp)+(modelData.p50Ci?" ["+fmt(modelData.p50Ci[0],dp)+"–"+fmt(modelData.p50Ci[1],dp)+"]":"")+"   ·   P95 "+fmt(modelData.p95,dp)+(modelData.p95Ci?" ["+fmt(modelData.p95Ci[0],dp)+"–"+fmt(modelData.p95Ci[1],dp)+"]":"")+"   ·   σ "+fmt(modelData.sd,dp)}
                            }
                        }
                        Tag{text:"EACH STAGE";Layout.topMargin:8;visible:(study?.branches||[]).length>0}
                        Repeater{
                            model:study?.branches||[]
                            RowLayout{
                                required property var modelData
                                required property int index
                                Layout.fillWidth:true;spacing:8
                                Rectangle{Layout.preferredWidth:8;Layout.preferredHeight:8;radius:4;Layout.alignment:Qt.AlignTop;Layout.topMargin:5;color:index===0?win.blue:win.stageColors[(index-1)%win.stageColors.length]}
                                ColumnLayout{
                                    Layout.fillWidth:true;spacing:1
                                    Txt{text:modelData.name+(modelData.samples<(study?.n||0)?"  ("+modelData.samples+" flights)":"");font.pixelSize:13}
                                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Apogee P50 "+fmt(modelData.apogee?.p50,0)+" m (P5–P95 "+fmt(modelData.apogee?.p5,0)+"–"+fmt(modelData.apogee?.p95,0)+")   ·   lands P50 "+fmt(modelData.distance?.p50,0)+" m, P95 "+fmt(modelData.distance?.p95,0)+" m from the pad"+(modelData.ellipse?"   ·   95 % ellipse "+fmt(modelData.ellipse.a,0)+" × "+fmt(modelData.ellipse.b,0)+" m":"")+"   ·   hits at P95 "+fmt(modelData.landingSpeed?.p95,1)+" m/s   ·   recovery opened in "+modelData.recovered+" of "+modelData.samples}
                                }
                            }
                        }
                        Tag{text:"HOW OFTEN THINGS GO WRONG";Layout.topMargin:8;visible:(study?.modes||[]).length>0}
                        Repeater{
                            objectName:"studyModes"
                            model:study?.modes||[]
                            RowLayout{
                                required property var modelData
                                Layout.fillWidth:true;spacing:8
                                Small{text:modelData.label;color:modelData.count>0?win.ink:win.sub;wrapMode:Text.Wrap;Layout.fillWidth:true}
                                Small{text:modelData.count+"/"+modelData.of+"   "+fmt(modelData.rate*100,1)+" %  ["+fmt(modelData.ci[0]*100,1)+"–"+fmt(modelData.ci[1]*100,1)+" %]";color:modelData.count>0?win.caution:win.sub}
                            }
                        }
                        Tag{text:"APOGEE DISTRIBUTION"}
                        Histogram{Layout.fillWidth:true;Layout.preferredHeight:150;values:study?.apogees||[];unit:"m";ink:win.sub;bar:win.accent}
                        Tag{text:"WHAT MOVES APOGEE MOST";Layout.topMargin:8;visible:(study?.sensitivity||[]).length>0}
                        Repeater{
                            model:study?.sensitivity||[]
                            ColumnLayout{
                                required property var modelData
                                Layout.fillWidth:true;spacing:2
                                RowLayout{
                                    Layout.fillWidth:true
                                    Txt{text:modelData.name;font.pixelSize:13;Layout.fillWidth:true}
                                    Small{text:(modelData.effect>=0?"+":"−")+fmt(Math.abs(modelData.effect),1)+" m per +"+fmt(modelData.sigma,modelData.unit==="%"?1:1)+" "+modelData.unit;color:win.ink}
                                }
                                Rectangle{
                                    Layout.fillWidth:true;implicitHeight:6;radius:3;color:win.raised
                                    Rectangle{
                                        height:parent.height;radius:3;color:modelData.effect>=0?win.blue:win.caution
                                        width:parent.width*Math.min(1,Math.abs(modelData.effect)/Math.max(1e-9,Math.abs(study.sensitivity[0].effect)))
                                    }
                                }
                            }
                        }
                        Tag{text:"HOW TO READ IT";Layout.topMargin:8}
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Each dot is one simulated landing, coloured by stage. The large dot is a stage's average landing point and its dashed ellipse is expected to hold 95 % of its landings. Plan a recovery area at least this large for every stage. Brackets are "+Math.round((study?.confidence||0.95)*100)+" % confidence intervals: how sure the study is of each number with this many flights; run more flights to narrow them. P5 / P50 / P95: 5 % of flights are below, half are below, 95 % are below. The bars show how far apogee moves when one input changes by its spread (a straight-line fit over the study)."}
                        Tag{text:"ASSUMPTIONS";Layout.topMargin:8}
                        Repeater{model:study?.assumptionList||[];Small{required property var modelData;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"• "+modelData}}
                        Tag{text:"LIMITATIONS";Layout.topMargin:8;visible:(study?.limitations||[]).length>0}
                        Repeater{model:study?.limitations||[];Small{required property var modelData;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"• "+modelData}}
                      }
                    }
                }
            }
        }
        Card {
            visible:page===2&&shownResult===2;Layout.fillWidth:true;Layout.fillHeight:true
            ColumnLayout{
                anchors.fill:parent;anchors.margins:18;spacing:10
                RowLayout{
                    Layout.fillWidth:true;spacing:10
                    Heading{text:"Motor comparison"}
                    Small{text:comparison?(comparison.runs||[]).length+" motors   ·   "+comparison.name:""}
                    Item{Layout.fillWidth:true}
                }
                Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"The same rocket and launch setup on each motor. Click a heading to sort; hover a row for its checks. Speeds in m/s, stability in calibres. Off rod ≥ 15 m/s, stability ≥ 1 cal and descent 3.5–6.5 m/s are common guidelines."}
                Rectangle{
                    Layout.fillWidth:true;Layout.fillHeight:true;radius:8;color:win.raised;clip:true
                    ListView{
                        id:cmpList;anchors.fill:parent;anchors.margins:6;clip:true;model:compareRows;boundsBehavior:Flickable.StopAtBounds
                        contentWidth:compareColumns.reduce((t,c)=>t+c[2],0)+90;flickableDirection:Flickable.AutoFlickIfNeeded
                        ScrollBar.vertical:ScrollBar{}
                        ScrollBar.horizontal:ScrollBar{}
                        headerPositioning:ListView.OverlayHeader
                        header:Rectangle{
                            z:2;width:cmpList.contentWidth;height:34;color:win.raised
                            Row{
                                anchors.verticalCenter:parent.verticalCenter
                                Repeater{
                                    model:compareColumns
                                    Item{
                                        required property var modelData
                                        width:modelData[2];height:30
                                        Small{
                                            id:colName;anchors.verticalCenter:parent.verticalCenter;x:6
                                            text:parent.modelData[0]
                                            color:compareSort===parent.modelData[1]?win.ink:win.sub;font.weight:Font.Medium
                                        }
                                        Small{   // the sorted column's arrow, apart from the name because Segoe UI has no such mark
                                            visible:compareSort===parent.modelData[1];anchors.verticalCenter:parent.verticalCenter;x:colName.x+colName.width+7
                                            text:compareDesc?"▾":"▴";font.family:win.markFont;color:win.ink;font.weight:Font.Medium
                                        }
                                        TapHandler{onTapped:{if(compareSort===parent.modelData[1])compareDesc=!compareDesc;else{compareSort=parent.modelData[1];compareDesc=parent.modelData[1]!=="code"&&parent.modelData[1]!=="class"}}}
                                        HoverHandler{cursorShape:Qt.PointingHandCursor}
                                    }
                                }
                            }
                            Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:win.edge}
                        }
                        delegate:Rectangle{
                            id:cmpRow
                            required property var modelData
                            required property int index
                            width:cmpList.contentWidth;height:40
                            color:rowHover.hovered?win.selBg:index%2?"transparent":Qt.rgba(0.5,0.5,0.5,0.05)
                            HoverHandler{id:rowHover}
                            Loader{   // made when needed; marks and titles are apart because of their fonts (markFont)
                                active:rowHover.hovered&&(!!cmpRow.modelData.error||(cmpRow.modelData.checks||[]).length>0)
                                sourceComponent:ToolTip{
                                    id:cmpTip;parent:cmpRow;delay:500;visible:true
                                    contentItem:Column{
                                        Repeater{
                                            model:cmpRow.modelData.error?[{level:-1,title:"This flight failed: "+cmpRow.modelData.error}]:cmpRow.modelData.checks
                                            Row{
                                                required property var modelData
                                                Text{visible:text!=="";text:["✓","!","✕","?"][parent.modelData.level]||"";font.pixelSize:cmpTip.font.pixelSize;font.family:parent.modelData.level===0||parent.modelData.level===2?win.markFont:cmpTip.font.family;color:cmpTip.palette.toolTipText}
                                                Text{text:(parent.modelData.level<0?"":" ")+parent.modelData.title;width:Math.min(implicitWidth,win.width-60);wrapMode:Text.Wrap;textFormat:Text.PlainText;font:cmpTip.font;color:cmpTip.palette.toolTipText}
                                            }
                                        }
                                    }
                                }
                            }
                            Row{
                                anchors.verticalCenter:parent.verticalCenter
                                Repeater{
                                    model:compareColumns
                                    Item{
                                        required property var modelData
                                        width:modelData[2];height:36
                                        Rectangle{
                                            visible:parent.modelData[1]==="worst";anchors.verticalCenter:parent.verticalCenter;x:10;width:20;height:20;radius:10
                                            color:[win.good,win.caution,win.danger,win.sub][cmpRow.modelData.worst??3]
                                            Txt{anchors.centerIn:parent;text:["✓","!","✕","?"][cmpRow.modelData.worst??3];font.family:cmpRow.modelData.worst===0||cmpRow.modelData.worst===2?win.markFont:win.font.family;color:"#ffffff";font.pixelSize:11;font.bold:true}
                                        }
                                        Column{
                                            visible:parent.modelData[1]!=="worst";anchors.verticalCenter:parent.verticalCenter;x:6;width:parent.width-10
                                            Txt{
                                                width:parent.width;elide:Text.ElideRight;font.pixelSize:13
                                                font.weight:parent.parent.modelData[1]==="code"?Font.DemiBold:Font.Normal
                                                text:win.compareCell(cmpRow.modelData,parent.parent.modelData[1])
                                                color:{
                                                    let k=parent.parent.modelData[1], v=cmpRow.modelData[k]
                                                    if(typeof v!=="number")return win.ink
                                                    if(k==="rodSpeed")return v<12?win.danger:v<15?win.caution:win.ink
                                                    if(k==="minStability")return v<0.5?win.danger:v<1?win.caution:win.ink
                                                    if(k==="descentRate")return v>9?win.danger:v>6.5||v<3?win.caution:win.ink
                                                    if(k==="deploySpeed")return v>30?win.danger:v>15?win.caution:win.ink
                                                    return win.ink
                                                }
                                            }
                                            Small{
                                                visible:parent.parent.modelData[1]==="code";width:parent.width;elide:Text.ElideRight
                                                text:cmpRow.modelData.error?"Flight failed":(cmpRow.modelData.maker||"")
                                                color:cmpRow.modelData.error?win.danger:win.sub
                                            }
                                        }
                                    }
                                }
                                Btn{text:"Use";implicitHeight:28;enabled:!cmpRow.modelData.error;onClicked:useCompared(cmpRow.modelData)
                                    ToolTip.visible:hovered;ToolTip.text:"Use this motor and delay in the flight setup"}
                            }
                        }
                    }
                }
                Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:comparison?.assumptions||""}
            }
        }
        Card {
            objectName:"optResults"
            visible:page===2&&shownResult===3;Layout.fillWidth:true;Layout.fillHeight:true
            ScrollView{
                id:optScroll;anchors.fill:parent;anchors.margins:18;contentWidth:availableWidth;clip:true
                ColumnLayout{
                    width:optScroll.availableWidth-10;spacing:12
                    RowLayout{
                        Layout.fillWidth:true;spacing:10
                        Heading{text:"Design optimization"}
                        Small{Layout.fillWidth:true;elide:Text.ElideRight
                            text:optimum?(optGoals.find(g=>g[0]===optimum.goal)?.[1]||"")+(typeof optimum.target==="number"?" "+fmt(optimum.target,1)+" m":"")+"   ·   "+optimum.evaluations+" of "+optimum.budget+" flights"+(optimum.cancelled?" (stopped early)":"")+"   ·   "+optimum.threads+" threads   ·   "+fmt(optimum.elapsed,1)+" s":""}
                        Btn{objectName:"optApply";primary:true;text:"Apply to design";enabled:!!optimum&&!core.busy;onClicked:applyDesign(optimum.best)}
                        Btn{objectName:"optApplyFly";text:"Apply and fly";enabled:!!optimum&&!core.busy;onClicked:applyDesign(optimum.best,()=>{go(1);launch()})
                            ToolTip.visible:hovered;ToolTip.text:"Applies the design and flies your setup as usual. With gusts in the setup the apogee can differ slightly from the gust-free search."}
                        Btn{objectName:"optApplyStudy";text:"Check with Monte Carlo";enabled:!!optimum&&!core.busy;onClicked:applyDesign(optimum.best,()=>{go(1);simTab=2;prefs.props=true;focusMode=false})}
                    }
                    Rectangle{
                        visible:!!optimum?.message;Layout.fillWidth:true;implicitHeight:optMsg.implicitHeight+20;radius:8
                        color:Qt.rgba(win.danger.r,win.danger.g,win.danger.b,0.12);border.color:win.danger
                        Txt{id:optMsg;x:10;y:10;width:parent.width-20;wrapMode:Text.Wrap;text:optimum?.message||""}
                    }
                    RowLayout{
                        Layout.fillWidth:true;spacing:10
                        Stat{label:"Result";value:optimum?optBestText(optimum.best.objective,optimum.feasible,optimum.goal):"—"}
                        Stat{label:"Apogee";value:fmt(optimum?.best?.metrics?.apogee,1)+" m"}
                        Stat{label:"Lowest stability";value:fmt(optimum?.best?.metrics?.minStability,2)+" cal"}
                        Stat{label:"Off-rod speed";value:fmt(optimum?.best?.metrics?.rodSpeed,1)+" m/s"}
                        Stat{label:"Lift-off mass";value:fmt(optimum?.best?.metrics?.liftoffMass,1)+" g"}
                    }
                    Flow{
                        Layout.fillWidth:true;spacing:8;visible:(optimum?.constraints||[]).length>0
                        Repeater{
                            model:optimum?.constraints||[]
                            Rectangle{
                                required property var modelData
                                height:28;radius:14;width:chip.implicitWidth+24
                                color:Qt.rgba((modelData.ok?win.good:win.danger).r,(modelData.ok?win.good:win.danger).g,(modelData.ok?win.good:win.danger).b,0.14)
                                border.color:modelData.ok?win.good:win.danger
                                Row{
                                    id:chip;anchors.centerIn:parent;property var c:parent.modelData
                                    Small{text:chip.c.ok?"✓":"✕";font.family:win.markFont;color:win.ink;anchors.verticalCenter:parent.verticalCenter}
                                    Small{color:win.ink;anchors.verticalCenter:parent.verticalCenter
                                        text:" "+optLabel(chip.c.name)+" "+fmt(chip.c.limit,chip.c.limit%1?1:0)+":  "+fmt(chip.c.value,2)+(chip.c.ok&&chip.c.active?"  · at the limit":"")}
                                }
                            }
                        }
                    }
                    GridLayout{
                        Layout.fillWidth:true;columns:optScroll.width>980?2:1;columnSpacing:16;rowSpacing:12
                        ColumnLayout{
                            Layout.fillWidth:true;Layout.alignment:Qt.AlignTop;spacing:6
                            Tag{text:"DESIGN VALUES"}
                            RowLayout{
                                Layout.fillWidth:true;spacing:8
                                Small{text:"Value";Layout.fillWidth:true}
                                Small{text:"Range";Layout.preferredWidth:120}
                                Small{text:"Current";Layout.preferredWidth:72;horizontalAlignment:Text.AlignRight}
                                Small{text:"Optimized";Layout.preferredWidth:78;horizontalAlignment:Text.AlignRight}
                                Small{text:"Change";Layout.preferredWidth:72;horizontalAlignment:Text.AlignRight}
                            }
                            Repeater{
                                model:optimum?.variables||[]
                                RowLayout{
                                    required property var modelData
                                    Layout.fillWidth:true;spacing:8
                                    Txt{text:modelData.label+(modelData.unit?" ("+modelData.unit+")":"");Layout.fillWidth:true;elide:Text.ElideRight;font.pixelSize:13}
                                    Small{text:fmt(modelData.min,2)+" – "+fmt(modelData.max,2);Layout.preferredWidth:120}
                                    Txt{text:fmt(modelData.baseline,2);Layout.preferredWidth:72;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                    Txt{text:fmt(modelData.best,2);Layout.preferredWidth:78;horizontalAlignment:Text.AlignRight;font.pixelSize:13;font.weight:Font.DemiBold;color:modelData.atBound?win.caution:win.ink
                                        ToolTip.visible:modelData.atBound&&hh.hovered;ToolTip.text:"At the end of its range: a wider range may do better.";HoverHandler{id:hh}}
                                    Small{text:(modelData.best-modelData.baseline>=0?"+":"")+fmt(modelData.best-modelData.baseline,2);Layout.preferredWidth:72;horizontalAlignment:Text.AlignRight}
                                }
                            }
                            Small{visible:(optimum?.variables||[]).some(v=>v.atBound);text:"Orange: at the end of its range. A wider range may do better.";color:win.caution}
                            Tag{text:"FLIGHT";Layout.topMargin:8}
                            RowLayout{
                                Layout.fillWidth:true;spacing:8
                                Small{text:"Result";Layout.fillWidth:true}
                                Small{text:"Current";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Optimized";Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Small{text:"Change";Layout.preferredWidth:80;horizontalAlignment:Text.AlignRight}
                            }
                            Repeater{
                                model:optMetrics
                                RowLayout{
                                    required property var modelData
                                    property var a:optimum?.baseline?.metrics?.[modelData[0]]
                                    property var b:optimum?.best?.metrics?.[modelData[0]]
                                    Layout.fillWidth:true;spacing:8
                                    Txt{text:modelData[1]+(modelData[2]?" ("+modelData[2]+")":"");Layout.fillWidth:true;font.pixelSize:13}
                                    Txt{text:fmt(parent.a,modelData[3]);Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;font.pixelSize:13}
                                    Txt{text:fmt(parent.b,modelData[3]);Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight;font.pixelSize:13;font.weight:Font.DemiBold}
                                    Small{text:typeof parent.a==="number"&&typeof parent.b==="number"?(parent.b-parent.a>=0?"+":"")+fmt(parent.b-parent.a,modelData[3]):"—";Layout.preferredWidth:80;horizontalAlignment:Text.AlignRight}
                                }
                            }
                            Small{text:optimum?.baseline&&!optimum.baseline.feasible?"The current design breaks a limit"+(optimum.baseline.error?": "+optimum.baseline.error:"")+".":"";visible:text!=="";color:win.caution;Layout.fillWidth:true;wrapMode:Text.Wrap}
                        }
                        ColumnLayout{
                            Layout.fillWidth:true;Layout.alignment:Qt.AlignTop;spacing:6
                            Tag{text:"CONVERGENCE"}
                            Small{text:"Best design so far after each flight"+(optimum?.goal==="targetApogee"?", metres from the target":"")+". Red: no design kept every limit yet.";Layout.fillWidth:true;wrapMode:Text.Wrap}
                            Rectangle{
                                Layout.fillWidth:true;implicitHeight:170;radius:8;color:win.raised
                                Canvas{
                                    id:optChart;objectName:"optChart";anchors.fill:parent;anchors.margins:10
                                    property var hist:optimum?.history||[]
                                    property color lineGood:win.blue
                                    property color lineBad:win.danger
                                    property color axis:win.sub
                                    onHistChanged:requestPaint()
                                    onLineGoodChanged:requestPaint()
                                    onWidthChanged:requestPaint()
                                    onPaint:{
                                        let c=getContext("2d");c.reset()
                                        let h=hist.filter(r=>typeof r[1]==="number")
                                        if(h.length<1)return
                                        let tgt=optimum?.goal==="targetApogee"
                                        let ys=h.map(r=>tgt?Math.abs(r[1]):r[1]), xs=h.map(r=>r[0])
                                        let x0=Math.min(...xs),x1=Math.max(...xs,x0+1),y0=Math.min(...ys),y1=Math.max(...ys)
                                        if(y1-y0<1e-9){y0-=1;y1+=1}
                                        let L=44,B=height-18,W=width-L-4,T=4
                                        c.strokeStyle=axis;c.fillStyle=axis;c.lineWidth=1;c.font="11px Arial"
                                        c.beginPath();c.moveTo(L,T);c.lineTo(L,B);c.lineTo(L+W,B);c.stroke()
                                        c.fillText(y1.toFixed(1),2,T+10);c.fillText(y0.toFixed(1),2,B);c.fillText(String(x0),L,B+14);c.fillText(String(x1),L+W-24,B+14)
                                        c.lineWidth=2
                                        for(let i=1;i<h.length;i++){
                                            c.strokeStyle=h[i][2]?lineGood:lineBad
                                            c.beginPath()
                                            c.moveTo(L+(xs[i-1]-x0)/(x1-x0)*W,B-(ys[i-1]-y0)/(y1-y0)*(B-T))
                                            c.lineTo(L+(xs[i]-x0)/(x1-x0)*W,B-(ys[i]-y0)/(y1-y0)*(B-T))
                                            c.stroke()
                                        }
                                    }
                                }
                            }
                            Tag{visible:(optimum?.motors||[]).length>0;text:"MOTORS";Layout.topMargin:8}
                            Repeater{
                                model:optimum?.motors||[]
                                RowLayout{
                                    required property var modelData
                                    required property int index
                                    Layout.fillWidth:true;spacing:8
                                    Txt{text:(index+1)+".";color:win.sub;Layout.preferredWidth:22;font.pixelSize:13}
                                    Txt{text:modelData.code;font.weight:Font.DemiBold;Layout.preferredWidth:90;font.pixelSize:13}
                                    Small{text:modelData.best?optBestText(modelData.best.objective,modelData.best.feasible,optimum.goal):"stopped";Layout.fillWidth:true;elide:Text.ElideRight;color:modelData.best&&!modelData.best.feasible?win.danger:win.sub}
                                    Btn{text:"Apply";implicitHeight:26;enabled:!!modelData.best&&!core.busy;onClicked:applyDesign(modelData.best)}
                                }
                            }
                            Tag{text:"BEST DESIGNS";Layout.topMargin:8}
                            Repeater{
                                model:(optimum?.top||[]).slice(0,6)
                                RowLayout{
                                    required property var modelData
                                    Layout.fillWidth:true;spacing:8
                                    Small{text:"#"+modelData.n;Layout.preferredWidth:40}
                                    Small{text:(modelData.code?modelData.code+"  ·  ":"")+modelData.values.map((v,i)=>fmt(v,2)+(optimum.variables[i].unit?" "+optimum.variables[i].unit:"")).join("  ·  ");Layout.fillWidth:true;elide:Text.ElideRight;color:win.ink}
                                    Small{text:optBestText(modelData.objective,modelData.feasible,optimum.goal);Layout.preferredWidth:170;elide:Text.ElideRight;color:modelData.feasible?win.sub:win.danger}
                                    Btn{text:"Apply";implicitHeight:26;enabled:!core.busy&&!modelData.error;onClicked:applyDesign(modelData)}
                                }
                            }
                        }
                    }
                    Tag{text:"ASSUMPTIONS AND LIMITS";Layout.topMargin:4}
                    Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(optimum?.assumptions||"")+"\n• "+(optimum?.limitations||[]).join("\n• ")}
                }
            }
        }
        Card {
            visible:(page===2||page===3)&&!records.length&&!(page===2&&shownResult>0);Layout.fillWidth:true;Layout.fillHeight:true
            Column {anchors.centerIn:parent;spacing:16
                Heading{text:"No flights recorded yet"}
                Btn{text:"Choose configuration";onClicked:go(1);primary:true}
            }
        }
        RowLayout {
            visible:(page===3||page===2&&shownResult===0)&&!!records.length;Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
            Card {
                Layout.fillWidth:true;Layout.fillHeight:true
                ColumnLayout {
                    anchors.fill:parent;anchors.margins:18;spacing:12
                    RowLayout{
                        Heading{text:page===2?"Flight results":"Flight replay"}
                        Item{Layout.fillWidth:true}
                        Combo{objectName:"flightPicker";removable:row=>canRemoveRows;onRemoveRow:row=>askFlights(row,false);Layout.preferredWidth:230;model:records.map((r,i)=>"#"+(i+1)+"   "+r.name);pick:runId;onActivated:selectRun(currentIndex)}
                        IconBtn{objectName:"deleteFlight";glyph:"trash";tip:aRemoveFlight.text;tint:win.danger;enabled:aRemoveFlight.enabled;onClicked:aRemoveFlight.trigger()}
                    }
                    GridLayout{
                        Layout.fillWidth:true;columns:page===2?(width>740?7:4):3;columnSpacing:10;rowSpacing:10
                        Repeater{
                            model:page===2?[["Apogee",fmt(flight.apogee,1)+" m"],["Peak speed",fmt(flight.speed,1)+" m/s"],["Peak Mach",fmt(flightStats.mach,2)],["Peak acceleration",fmt(flightStats.accel/9.80665,1)+" g"],["Flight time",fmt(flight.duration,1)+" s"],["Landing distance",fmt(flightStats.range,0)+" m"],["Ground-hit speed",fmt(flightStats.hit,1)+" m/s"]]
                                :[["Altitude",fmt(sample[1])+" m"],["Speed",fmt(sample[2])+" m/s"],["Elapsed",fmt(clock)+" s"]]
                            Stat{required property var modelData;label:modelData[0];value:modelData[1]}
                        }
                    }
                    // Every flying piece after staging: pick one for the graph; all of them are in the 3D path.
                    Flow{
                        objectName:"stageChips";visible:page===2&&(flight.stages||[]).length>1;Layout.fillWidth:true;spacing:6
                        Small{text:"Stage";height:26;verticalAlignment:Text.AlignVCenter}
                        Repeater{
                            model:page===2?(flight.stages||[]).map(s=>s.apogee):[]
                            Rectangle{
                                required property var modelData
                                required property int index
                                property bool on:win.branchView===index
                                implicitWidth:stRow.implicitWidth+18;implicitHeight:26;radius:13
                                color:on?Qt.rgba(win.blue.r,win.blue.g,win.blue.b,0.16):"transparent";border.color:on?win.blue:win.edge
                                Row{id:stRow;anchors.centerIn:parent;spacing:6
                                    Rectangle{width:8;height:8;radius:4;anchors.verticalCenter:parent.verticalCenter;color:index===0?win.blue:win.stageColors[(index-1)%win.stageColors.length]}
                                    Small{text:win.branchName(index)+"  ·  "+fmt(modelData,0)+" m";color:parent.parent.on?win.ink:win.sub}}
                                MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:{win.branchView=index;win.pinTime=-1}}
                            }
                        }
                    }
                    GridLayout{
                        visible:page===2&&(flight.stages||[]).length>1;Layout.fillWidth:true;columns:6;columnSpacing:12;rowSpacing:2
                        Repeater{
                            model:page===2&&(flight.stages||[]).length>1?["Stage","Separates","Apogee","Peak speed","Lands","Landing"].concat((flight.stages||[]).reduce((t,b,i)=>t.concat([win.branchName(i),
                                b.separation?fmt(b.separation.time,2)+" s · "+fmt(b.separation.altitude,0)+" m · "+fmt(b.separation.speed,0)+" m/s":"—",fmt(b.apogee,1)+" m",fmt(b.maxSpeed,1)+" m/s",
                                fmt(Math.hypot(b.landing?.east||0,b.landing?.north||0),0)+" m from pad",fmt(b.landing?.speed,1)+" m/s"+(b.recovered?"":" (no recovery)")]),[])):[]
                            Small{required property var modelData;required property int index;text:modelData;color:index<6?win.sub:win.ink;font.bold:index<6;Layout.fillWidth:index%6===5}
                        }
                    }
                    Rectangle{
                        visible:page===3;Layout.fillWidth:true;Layout.preferredHeight:prefs.replayScene;Layout.minimumHeight:135
                        Layout.maximumHeight:Math.max(135,parent.height-430);color:studio?"#242b36":dark?"#111725":"#eef2f7";radius:8;clip:true
                        Scene{
                            id:replay;anchors.fill:parent;anchors.leftMargin:stageRail.visible?stageRail.width+8:0;anchors.rightMargin:telemetry.visible?telemetry.width+16:0;parts:page===3&&!flight.measured&&runId>=0&&core.matches(runId)?win.replayParts:[]
                            gimbals:replay.parts.length?win.replayGimbals:[]
                            plumes:win.replayPlumes;effects:win.effects;clock:win.clock;plumeOver:dark?0.25:1
                            tail:effects>0&&win.replayPlumes.length?Math.max(...win.replayPlumes.map(x=>1000*x.radius*30+(x.gimbal>=0?40:10))):0
                            tilt:attitude.tilt;chute:attitude.chute
                            yaw:Number(sample[7]||0)*180/Math.PI
                            enabled:false
                        }
                        Small{anchors.left:replay.left;anchors.right:replay.right;anchors.top:parent.top;anchors.margins:10;text:replay.parts.length?(attitude.illustrated?"Under parachute   /   attitude illustrated, the engine does not simulate it after deployment":"Attitude from the engine   /   pitch "+fmt(sampleAt(6)*180/Math.PI,0)+"°   ·   angle of attack "+fmt((sampleAt(13)??NaN)*180/Math.PI,1)+"°   /   roll unavailable"):flight.measured?"Measured altitude   /   orientation unavailable":"Design changed   /   recorded samples only"}
                        Small{anchors.left:replay.left;anchors.bottom:parent.bottom;anchors.margins:10;text:"E  "+fmt(sample[4])+" m     N  "+fmt(sample[5])+" m"}
                        ListView {
                            id:stageRail;objectName:"separatedStages"
                            visible:win.showSeparated&&count>0
                            anchors.left:parent.left;anchors.top:parent.top;anchors.bottom:parent.bottom
                            anchors.margins:6;orientation:ListView.Horizontal;spacing:6;clip:true
                            width:Math.min(parent.width*0.45,count*174)
                            model:win.showSeparated?win.separatedViews:[]
                            ScrollBar.horizontal:ScrollBar {policy:stageRail.contentWidth>stageRail.width?ScrollBar.AlwaysOn:ScrollBar.AlwaysOff}
                            delegate:Rectangle {
                                id:tile
                                required property var modelData
                                readonly property int branchId:modelData.i
                                readonly property var branch:win.flight.stages?.[branchId]||({})
                                readonly property var dataTable:branch.table||Flights.none
                                readonly property real atTime:Math.min(win.clock,branch.landing?.time??dataTable.end)
                                readonly property bool landed:!!branch.landing?.landed&&win.clock>=branch.landing.time
                                readonly property real deploy:branch.analysis?.deployTime??-1
                                readonly property bool canopy:deploy>=0&&atTime>=deploy&&!landed
                                readonly property var pitchAngle:dataTable.mix(6,atTime)
                                readonly property var altitude:dataTable.mix(1,atTime)
                                width:168;height:stageRail.height;radius:7;color:win.pane;border.color:win.edge;clip:true
                                Small {
                                    anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:9
                                    color:win.stageColors[(tile.branchId-1)%win.stageColors.length];font.bold:true
                                    text:win.branchName(tile.branchId)
                                }
                                Scene {
                                    objectName:"detachedStage"+tile.branchId
                                    anchors.fill:parent;anchors.topMargin:25;anchors.bottomMargin:36
                                    fitStage:true;enabled:false;parts:tile.modelData.parts
                                    tilt:tile.landed||tile.canopy?90:tile.pitchAngle===null?0:90-tile.pitchAngle*180/Math.PI
                                    yaw:(tile.dataTable.mix(7,tile.atTime)??0)*180/Math.PI
                                    chute:tile.canopy?Math.min(1,(tile.atTime-tile.deploy)/0.75):0
                                }
                                Small {
                                    anchors.bottom:parent.bottom;anchors.bottomMargin:10;anchors.horizontalCenter:parent.horizontalCenter
                                    text:tile.landed?"Landed  ·  "+fmt(tile.atTime,2)+" s":(tile.canopy?"Chute · ":"Altitude  ")+(tile.altitude===null?"—":fmt(tile.altitude,1)+" m")
                                }
                            }
                        }
                        // Plot recorded simulation channels on a labelled, symmetric scale.
                        Rectangle {
                            id:tvcDial;objectName:"tvcReplayDial"
                            visible:win.tvcFlight&&replay.parts.length>0&&parent.height>=135&&replay.width>215
                            anchors.left:replay.left;anchors.leftMargin:10;anchors.verticalCenter:parent.verticalCenter
                            width:88;height:88;radius:9;color:win.pane;border.color:win.edge
                            readonly property var pitchRad:win.tvcFlight?win.sampleAt(17):null
                            readonly property var yawRad:win.tvcFlight?win.sampleAt(18):null
                            readonly property real scaleDeg:Math.max(1,...win.replayGimbals.map(g=>g.maxAngle||0),Math.ceil(Math.max(Math.abs(pitchRad||0),Math.abs(yawRad||0))*180/Math.PI))
                            Small {anchors.horizontalCenter:parent.horizontalCenter;y:3;text:"TVC  ±"+fmt(tvcDial.scaleDeg,1)+"°";font.pixelSize:10}
                            Rectangle {
                                x:17;y:20;width:54;height:54;radius:27;color:win.bg;border.color:win.line
                                Rectangle {width:1;height:parent.height;anchors.centerIn:parent;color:win.line}
                                Rectangle {height:1;width:parent.width;anchors.centerIn:parent;color:win.line}
                                Rectangle {
                                    objectName:"gimbalPoint";width:7;height:7;radius:4;color:win.blue
                                    visible:tvcDial.pitchRad!==null&&tvcDial.yawRad!==null
                                    x:23.5+25*(tvcDial.yawRad||0)*180/Math.PI/tvcDial.scaleDeg
                                    y:23.5-25*(tvcDial.pitchRad||0)*180/Math.PI/tvcDial.scaleDeg
                                }
                            }
                            Small {anchors.horizontalCenter:parent.horizontalCenter;y:74;text:"Yaw →   Pitch ↑";font.pixelSize:10}
                        }
                        // Live telemetry at the replay clock, interpolated from the recorded rows.
                        Rectangle{
                            id:telemetry;objectName:"telemetry";visible:replay.parts.length>0
                            anchors.right:parent.right;anchors.top:parent.top;anchors.margins:10
                            width:telemetryGrid.implicitWidth+20;height:telemetryGrid.implicitHeight+14;radius:8
                            color:Qt.rgba(win.pane.r,win.pane.g,win.pane.b,0.82);border.color:win.edge
                            GridLayout{
                                id:telemetryGrid;anchors.centerIn:parent;columns:2;columnSpacing:12;rowSpacing:1
                                Repeater{
                                    model:{
                                        let d=x=>x===null?"–":fmt(x*180/Math.PI,1)+"°"
                                        let rows=[["Time",fmt(clock,2)+" s"],["Thrust",fmt(sampleAt(15)??0,1)+" N"],["Tilt",fmt(attitude.tilt,1)+"°"]]
                                        if(tvcFlight&&flight.tvc?.gimbals)rows.push(["Steering",steeringNow])
                                        if(tvcFlight)rows=rows.concat([["Gimbal pitch",d(sampleAt(17))],["Gimbal yaw",d(sampleAt(18))],["Attitude error",d(sampleAt(20))],["TVC moment",fmt(sampleAt(19)??0,3)+" N·m"]])
                                        return rows.reduce((t,x)=>t.concat(x),[])
                                    }
                                    Small{required property var modelData;required property int index;text:modelData;color:index%2?win.ink:win.sub;font.pixelSize:11;font.family:index%2?"Consolas":font.family;Layout.alignment:index%2?Qt.AlignRight:Qt.AlignLeft}
                                }
                            }
                        }
                        Small{
                            anchors.right:parent.right;anchors.bottom:parent.bottom;anchors.margins:14;font.pixelSize:11
                            visible:replay.parts.length>0&&win.effects>0&&win.shownThrust.length>0
                            text:"Exhaust: visualization of recorded thrust, not CFD"
                        }
                    }
                    Item{
                        id:splitHandle;objectName:"replaySplit"
                        visible:page===3;Layout.fillWidth:true;implicitHeight:12
                        Rectangle{anchors.centerIn:parent;width:54;height:4;radius:2;color:splitArea.containsMouse||splitArea.pressed?win.blue:win.edge}
                        MouseArea{
                            id:splitArea;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.SizeVerCursor
                            property real startY;property real startH
                            onPressed:mouse=>{startY=mapToItem(null,0,mouse.y).y;startH=Math.min(prefs.replayScene,Math.max(135,splitHandle.parent.height-430))}
                            onPositionChanged:mouse=>{if(pressed)prefs.replayScene=Math.max(135,Math.min(splitHandle.parent.height-430,startH+(mapToItem(null,0,mouse.y).y-startY)))}
                            onDoubleClicked:prefs.replayScene=330
                        }
                        ToolTip.visible:splitArea.containsMouse&&!splitArea.pressed;ToolTip.delay:600;ToolTip.text:"Drag to resize the replay and the graph · double-click to reset"
                    }
                    RowLayout{
                        spacing:4
                        Btn{text:"2D graph";primary:!plot3d;flatStyle:plot3d;onClicked:plot3d=false}
                        Btn{text:"3D path";primary:plot3d;flatStyle:!plot3d;onClicked:plot3d=true}
                        Btn{visible:page===3&&(flight.stages||[]).length>1;text:"Stage views";primary:showSeparated;onClicked:showSeparated=!showSeparated}
                        Small{Layout.leftMargin:10;Layout.fillWidth:true;elide:Text.ElideRight
                            text:plot3d?"Drag to orbit  ·  Shift-drag or right-drag to read a point  ·  wheel to zoom  ·  double-click to reset":(page===3?"Drag on the graph to move the replay":"Press and hold to read values")+"  ·  wheel to zoom  ·  Ctrl, middle or right drag to pan  ·  double-click to reset"}
                        Small{text:"Compare";visible:records.length>1;color:caution}
                        Combo{id:other;objectName:"flightCompare";visible:records.length>1;model:["None"].concat(records.map((r,i)=>"#"+(i+1)+"   "+r.name));Layout.preferredWidth:190}
                    }
                    Small{visible:other.currentIndex>0;Layout.fillWidth:true;text:compareAltitude(table,compared)}
                    Flow{
                        visible:!plot3d;Layout.fillWidth:true;spacing:6
                        Repeater{
                            model:channelSpecs.filter(s=>recordedColumns>s.i)
                            Rectangle{
                                required property var modelData
                                property bool on:plotChannels.includes(modelData.i)
                                objectName:"chip"+modelData.i
                                implicitWidth:chipRow.implicitWidth+18;implicitHeight:26;radius:13
                                color:on?Qt.rgba(win.blue.r,win.blue.g,win.blue.b,0.16):"transparent";border.color:on?modelData.color:win.edge
                                Row{id:chipRow;anchors.centerIn:parent;spacing:6
                                    Rectangle{width:8;height:8;radius:4;color:modelData.color;anchors.verticalCenter:parent.verticalCenter;opacity:parent.parent.on?1:0.35}
                                    Small{text:modelData.name;color:parent.parent.on?win.ink:win.sub}}
                                MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:togglePlot(modelData.i)}
                            }
                        }
                    }
                    Item{
                        Layout.fillWidth:true;Layout.fillHeight:true;Layout.preferredHeight:page===3?150:260;Layout.minimumHeight:page===3?90:200
                        Trace{
                            id:trace;objectName:"flightChart";anchors.fill:parent;visible:!plot3d
                            ink:win.sub;grid:win.edge;panel:win.pane;table:win.table;time:page===3?win.clock:-1
                            compare:win.compared
                            series:plotSeries;events:shownEvents
                            pin:page===2?pinTime:-1;seekable:page===3
                            onSeek:t=>{win.clock=Math.min(last,t)}
                            onUnpin:pinTime=-1
                        }
                        Plot3D{
                            id:path3d;objectName:"flightPath";anchors.fill:parent;visible:plot3d
                            ink:win.sub;grid:win.edge;line:win.blue;panel:win.pane
                            table:flight.table||Flights.none;compare:win.compared;events:flight.events||[]
                            paths:(flight.stages||[]).slice(1).map((b,i)=>({table:b.table,name:win.branchName(i+1),from:b.separation?.time||0,color:win.stageColors[i%win.stageColors.length]}))
                            time:page===3?win.clock:-1;pin:page===2?pinTime:-1
                        }
                    }
                    Rectangle{
                        objectName:"transport";visible:page===3;Layout.fillWidth:true;implicitHeight:44;radius:10;color:win.raised;border.color:win.edge
                        RowLayout{
                            anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:6
                            IconBtn{objectName:"transportPlay";glyph:playing?"pause":"run";tip:playing?"Pause":"Play";on:playing;onClicked:{if(clock>=last)clock=0;playing=!playing}}
                            IconBtn{glyph:"reset";tip:"Back to launch";onClicked:{clock=0;playing=false}}
                            IconBtn{objectName:"stepBack";glyph:"chevronLeft";tip:"Previous recorded sample   ←  (Shift: 10)";onClicked:stepSample(-1)}
                            IconBtn{objectName:"stepForward";glyph:"chevronRight";tip:"Next recorded sample   →  (Shift: 10)";onClicked:stepSample(1)}
                            Txt{text:fmt(clock,1)+" s";font.pixelSize:12;font.weight:Font.DemiBold;Layout.preferredWidth:58;horizontalAlignment:Text.AlignRight}
                            Slide{Layout.fillWidth:true;from:0;to:last;value:clock;onMoved:clock=value}
                            Small{text:fmt(last,1)+" s";Layout.preferredWidth:52}
                            Combo{id:rate;model:["0.25×","0.5×","1×","2×","4×"];currentIndex:2;Layout.preferredWidth:84;ToolTip.visible:hovered;ToolTip.delay:500;ToolTip.text:"Playback speed"}
                            FrameAnimation{
                            running:playing&&page===3
                            onTriggered:{
                                win.clock=Math.min(last,win.clock+frameTime*[0.25,0.5,1,2,4][rate.currentIndex])
                                if(win.clock>=last)playing=false
                                // Adaptive effects: below 50 frames per second for 2 s lowers the plume quality one step.
                                if(prefs.plumeAdaptive&&win.effects>0&&win.replayPlumes.some(x=>x.intensity>0.002)){
                                    var ft=Math.min(frameTime,0.1)
                                    win.frameAvg+=(ft-win.frameAvg)*0.1
                                    win.slowFor=win.frameAvg>1/50?win.slowFor+ft:0
                                    if(win.slowFor>2){win.effectsCap=win.effects-1;win.slowFor=0;toast("Replay running slowly: exhaust effects lowered to "+["off","low","medium","high"][win.effectsCap])}
                                }
                            }
                        }
                        }
                    }
                }
            }
            Card{
                Layout.preferredWidth:320;Layout.fillHeight:true
                ScrollView{
                    anchors.fill:parent;anchors.margins:16;contentWidth:availableWidth;clip:true
                    ColumnLayout {
                        width:parent.width;spacing:12
                        Heading{visible:!!flight.analysis;text:"Flight check"}
                        Small{visible:!!flight.analysis;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"Measured from this flight against common hobby-rocketry guidelines, not certification limits."}
                        Repeater{model:flightChecks(flight.analysis).concat(engineChecks(flight.checks,(flight.stages||[]).length>1));CheckRow{}}
                        GridLayout{
                            visible:!!flight.analysis;columns:2;Layout.fillWidth:true;columnSpacing:8;rowSpacing:3
                            Repeater{
                                model:flight.analysis?[["Max dynamic pressure",fmt((flight.analysis.maxQ||0)/1000,2)+" kPa"],["Deployment altitude",fmt(flight.analysis.deployAltitude,1)+" m"],
                                    ["Drift from pad",fmt(flight.analysis.drift,0)+" m"],["Landing energy",fmt(flight.analysis.landingEnergy,1)+" J"]].reduce((t,x)=>t.concat(x),[]):[]
                                Small{required property var modelData;required property int index;text:modelData;color:index%2?win.ink:win.sub;Layout.fillWidth:index%2===0}
                            }
                        }
                        // Thrust vector control: what the gimbal did, what went wrong, and what the model leaves out.
                        ColumnLayout{
                            id:tvcBox;objectName:"tvcCard";visible:!!flight.tvc;Layout.fillWidth:true;spacing:8
                            property var all:flight.tvc?.gimbals||(flight.tvc?[flight.tvc]:[])
                            property int pick:0
                            onAllChanged:pick=0
                            property var tv:all[Math.min(pick,all.length-1)]||({})
                            Rule{}
                            Heading{text:"Thrust vector control"}
                            RowLayout{
                                objectName:"tvcPick";visible:tvcBox.all.length>1;Layout.fillWidth:true;spacing:6
                                Repeater{model:tvcBox.all.length>1?tvcBox.all:[]
                                    Btn{required property var modelData;required property int index;text:modelData.stage;primary:tvcBox.pick===index;implicitHeight:28;onClicked:tvcBox.pick=index}}
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(tvcBox.tv.name||"Gimbal")+"   ·   "+(tvcBox.tv.control||"")+"   ·   "+fmt(tvcBox.tv.rate,0)+" Hz"}
                            Repeater{
                                model:(tvcBox.tv.warnings||[]).map(x=>({level:x.level==="danger"?2:x.level==="warning"?1:4,title:checkTitles[x.code]||x.code,note:x.message}))
                                CheckRow{}
                            }
                            CheckRow{visible:!!flight.tvc&&!(tvcBox.tv.warnings||[]).some(x=>x.level!=="info");modelData:({level:0,title:"Held the attitude while active",note:"No loss of control, saturation or authority shortfall in this flight. A different wind or motor can change that: try a Monte Carlo study."})}
                            GridLayout{
                                columns:2;Layout.fillWidth:true;columnSpacing:8;rowSpacing:3
                                Repeater{
                                    model:{
                                        let t=tvcBox.tv;if(!t.enabled)return []
                                        let deg=(v,n)=>typeof v==="number"?fmt(v,n??2)+"°":"—"
                                        return [["Active",t.active?fmt(t.start,2)+" to "+fmt(t.end,2)+" s":"never"],["Largest gimbal angle",deg(t.maxAngle)+" of "+deg(t.limit,1)],
                                            ["Fastest gimbal rate",fmt(t.maxRate,0)+" of "+fmt(t.maxRateLimit,0)+" °/s"],["At the limit",fmt((t.saturated||0)*100,0)+" % of the controlled burn"],
                                            ["Largest attitude error",deg(t.maxError)],["RMS attitude error",deg(t.rmsError)],["Error at burnout",deg(t.errorAtBurnout)],
                                            ["Drift after burnout",deg(t.coastError,0)],["Least control margin",typeof t.minMargin==="number"?fmt(t.minMargin,2)+"× at "+fmt(t.minMarginTime,2)+" s":"—"]].reduce((a,x)=>a.concat(x),[])
                                    }
                                    Small{required property var modelData;required property int index;text:modelData;color:index%2?win.ink:win.sub;Layout.fillWidth:index%2===0;wrapMode:Text.Wrap}
                                }
                            }
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;color:win.sub;text:"Control margin is the largest moment the gimbal can make (thrust × sin limit × lever arm) over the aerodynamic moment, while thrust is at least 20 % of its peak."}
                            Tag{text:"ASSUMPTIONS"}
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(tvcBox.tv.assumptions||[]).map(x=>"•  "+x).join("\n")}
                            Tag{text:"NOT MODELLED"}
                            Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(tvcBox.tv.unsupported||[]).join("  ·  ")}
                        }
                        Rule{visible:!!flight.analysis}
                        Heading{text:"Flight events"}
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(flight.engine||"")+"   /   "+(flight.branches||0)+" branch(es)"}
                        Txt{visible:runId>=0&&!core.matches(runId);color:caution;text:"Earlier design revision"}
                        Small{visible:!!shownBranch;color:win.blue;text:shownBranch?"Showing "+branchName(branchView):""}
                        Repeater {
                            model:shownEvents
                            Item{
                                Layout.fillWidth:true;implicitHeight:24
                                RowLayout{
                                    anchors.fill:parent
                                    Small{Layout.preferredWidth:53;text:fmt(modelData.time)+" s";color:blue}
                                    Txt{Layout.fillWidth:true;text:modelData.name;font.pixelSize:13}
                                }
                                TapHandler{onTapped:{if(page===3)win.clock=Math.min(last,modelData.time);else pinTime=modelData.time}}
                            }
                        }
                        Rule{}
                        Tag{text:"ENGINE WARNINGS"}
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:(flight.warnings||[]).join("\n")||"None reported";color:flight.warnings?.length?caution:sub}
                        Rule{}
                        Tag{text:"RUN DETAILS"}
                        Small{Layout.fillWidth:true;wrapMode:Text.Wrap;text:flight.measured?flight.assumptions:(flight.inputs?.config?.name||"")+"\n"+(flight.utc||"")+"\nStep   "+fmt(flight.step,4)+" s\nElevation   "+fmt(flight.elevation)+" m\nSeed   "+(flight.seed||0)+"\n"+(flight.assumptions||"")}
                    }
                }
            }
        }
            }
            // ---------- Status bar: state, file, key figures, units ----------
            Rectangle{
                id:statusBar;objectName:"statusBar"
                Layout.fillWidth:true;implicitHeight:28;color:win.chrome
                Rectangle{anchors.top:parent.top;width:parent.width;height:1;color:win.edge}
                RowLayout{
                    anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:8;spacing:8
                    Timer{id:slowTimer;interval:700;running:core.busy&&!core.running;onTriggered:slowUpdate=true}
                    Connections{target:core;function onState(){if(!core.busy)slowUpdate=false}}
                    Rectangle{implicitWidth:7;implicitHeight:7;radius:4;color:core.running||slowUpdate||core.dirty?win.caution:win.good}
                    Small{objectName:"statusText";color:core.dirty&&!core.running&&!core.saving?win.caution:win.ink;font.weight:Font.Medium;text:core.running?(optRunning?"Optimizing "+(optProgress?.done||0)+" / "+(optProgress?.total||0)+" flights…":studyRunning?"Monte Carlo study "+(studyProgress?.done||0)+" / "+(studyProgress?.total||0)+"…":compareRunning?"Comparing motors…":batchNext>=0?"Configuration "+batchNext+" of "+(setups.length||configs.length):"Flight running…"):core.saving?"Saving…":slowUpdate?"Updating design…":core.dirty?"Unsaved changes":"Ready"}
                    Small{text:"·   "+(core.path||"Working copy");elide:Text.ElideMiddle;Layout.fillWidth:true;Layout.minimumWidth:40}
                    Row{
                        id:keyRow;objectName:"keyFigures";spacing:16;visible:(page===0||page===1)&&parts.length>2
                        readonly property var rows:[
                            ["Length",lenText(drawing.bounds.span),""],
                            [figures.launchMass?"Mass":"Mass, no motor",massText(figures.launchMass??figures.mass),figures.launchMass?"With motor. Without motor "+massText(figures.mass):"Without motor"],
                            ["CG",lenText(figures.launchCg??figures.cg),"From the nose tip"+(figures.launchCg?", with motor":"")],
                            ["CP",lenText(figures.cp),"From the nose tip, at Mach 0.3"]]
                        Repeater{
                            model:4   // a count, not the figures: the labels stay and only their texts change during a drag
                            Row{
                                required property int index
                                readonly property var fig:keyRow.rows[index]
                                spacing:5
                                Small{text:fig[0];font.pixelSize:11}
                                Txt{text:fig[1];font.pixelSize:12;font.weight:Font.DemiBold}
                                HoverHandler{id:figHover}
                                ToolTip.visible:figHover.hovered&&fig[2]!=="";ToolTip.text:fig[2];ToolTip.delay:400
                            }
                        }
                    }
                    Rectangle{
                        objectName:"stabilityBadge"
                        property var st:stabilityState(flyStability)
                        visible:(page===0||page===1)&&parts.length>2
                        implicitWidth:stabRow.implicitWidth+16;implicitHeight:20;radius:10
                        color:Qt.rgba(st.color.r,st.color.g,st.color.b,0.16);border.color:st.color
                        Row{id:stabRow;anchors.centerIn:parent;spacing:5
                            Txt{text:"Stability";font.pixelSize:11;color:parent.parent.st.color}
                            Txt{text:fmt(flyStability,2)+" cal · "+parent.parent.st.text;font.pixelSize:12;font.weight:Font.DemiBold;color:parent.parent.st.color}}
                        HoverHandler{id:stabHover}
                        ToolTip.visible:stabHover.hovered;ToolTip.delay:300
                        ToolTip.text:st.note+(loaded?"\nWith "+loaded.code+" loaded: CG "+lenText(loaded.cg)+", mass "+massText(loaded.mass):"")+"\n(CP − CG) ÷ reference diameter "+lenText(figures.diameter)+(figures.dryStability!==undefined?"\nWithout motor: "+fmt(figures.dryStability,2)+" cal":"")
                    }
                    VSep{}
                    AbstractButton{
                        objectName:"unitsButton";hoverEnabled:true;focusPolicy:Qt.NoFocus
                        implicitWidth:unitText.implicitWidth+14;implicitHeight:22
                        ToolTip.visible:hovered;ToolTip.delay:400;ToolTip.text:"Units. Click for preferences."
                        background:Rectangle{radius:5;color:parent.hovered?win.raised:"transparent"}
                        contentItem:Small{id:unitText;text:prefs.lengthUnit+" · "+prefs.massUnit;horizontalAlignment:Text.AlignHCenter}
                        onClicked:settings.open()
                    }
                    Small{text:records.length+" run"+(records.length===1?"":"s")+"   ·   Offline   ·   0.5.0"}
                }
            }
        }
    }
    // Shown while a project with many flights is being read.
    Rectangle{
        objectName:"openingCard";visible:!!core.opening;z:101;anchors.centerIn:parent
        width:Math.max(260,openingLabel.implicitWidth+56);height:64;radius:8;color:win.pane;border.color:win.line
        Txt{id:openingLabel;anchors.centerIn:parent;text:core.opening||"";font.pixelSize:14}
    }
    // Welcome window: shown at startup (File > Home… reopens it). New, open, examples and recent projects.
    Rectangle{
        id:welcomePage;objectName:"welcome";anchors.fill:parent;z:100;visible:win.welcomeOpen;color:win.bg
        MouseArea{anchors.fill:parent;hoverEnabled:true;acceptedButtons:Qt.AllButtons;onWheel:w=>w.accepted=true}
        Shortcut{sequence:"Esc";enabled:win.welcomeOpen;onActivated:win.welcomeOpen=false}
        Rectangle{
            id:welcomeTop;anchors.left:parent.left;anchors.right:parent.right;height:76;color:win.chrome
            Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:win.edge}
            Image{id:welcomeLogo;source:win.dark?"logo-mark-dark.png":"logo-mark.png";width:44;height:44;fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true;anchors.left:parent.left;anchors.leftMargin:26;anchors.verticalCenter:parent.verticalCenter}
            Txt{text:"APOGEE";font.pixelSize:20;font.weight:Font.DemiBold;font.letterSpacing:5;anchors.left:welcomeLogo.right;anchors.leftMargin:14;anchors.verticalCenter:parent.verticalCenter}
            Btn{objectName:"welcomeClose";text:"Go to workspace";anchors.right:parent.right;anchors.rightMargin:24;anchors.verticalCenter:parent.verticalCenter;onClicked:win.welcomeOpen=false}
        }
        Item{
            anchors.top:welcomeTop.bottom;anchors.bottom:parent.bottom;anchors.left:parent.left;anchors.right:parent.right
            ColumnLayout{
                id:welcomeSide;anchors.left:parent.left;anchors.top:parent.top;anchors.bottom:parent.bottom;anchors.margins:26;width:240;spacing:6
                Btn{objectName:"welcomeNew";primary:true;text:"New project";implicitHeight:42;font.pixelSize:15;Layout.preferredWidth:160;onClicked:{win.welcomeOpen=false;newDesign()}}
                Btn{objectName:"welcomeOpenFile";flatStyle:true;text:"Open project…";implicitHeight:38;font.pixelSize:15;onClicked:{win.welcomeOpen=false;aOpen.trigger()}}
                Btn{flatStyle:true;text:"Open example…";implicitHeight:38;font.pixelSize:15;onClicked:{win.welcomeOpen=false;aExamples.trigger()}}
                Rectangle{Layout.fillWidth:true;Layout.topMargin:14;Layout.bottomMargin:14;height:1;color:win.edge}
                Rectangle{
                    Layout.fillWidth:true;implicitHeight:42;radius:8;color:win.raised
                    RowLayout{anchors.fill:parent;anchors.leftMargin:14;spacing:12
                        Icon{name:"design";size:18;color:win.ink}
                        Txt{text:"Home";font.pixelSize:15;Layout.fillWidth:true}
                    }
                }
                Item{Layout.fillHeight:true}
                Check{objectName:"welcomeAtStart";text:"Show this window at startup";checked:prefs.welcome;onToggled:prefs.welcome=checked;padding:0}
            }
            ColumnLayout{
                anchors.left:welcomeSide.right;anchors.right:parent.right;anchors.top:parent.top;anchors.bottom:parent.bottom
                anchors.leftMargin:80;anchors.rightMargin:60;anchors.topMargin:56;anchors.bottomMargin:30;spacing:0
                Txt{text:"Welcome to APOGEE";font.pixelSize:34;font.weight:Font.Light;Layout.alignment:Qt.AlignHCenter}
                Small{text:"Design a rocket, fly it and study the flight.";font.pixelSize:14;Layout.alignment:Qt.AlignHCenter;Layout.topMargin:8}
                RowLayout{
                    Layout.fillWidth:true;Layout.topMargin:44;spacing:10
                    Txt{text:"Recent";font.pixelSize:21;font.weight:Font.DemiBold;Layout.fillWidth:true}
                    Small{text:"Filter";font.pixelSize:14}
                    Field{id:recentFilter;objectName:"recentFilter";placeholderText:"Filter recent files";Layout.preferredWidth:240}
                }
                RowLayout{
                    Layout.fillWidth:true;Layout.topMargin:22;Layout.leftMargin:22;Layout.rightMargin:22;spacing:0
                    Small{text:"NAME";font.pixelSize:12;font.letterSpacing:0.6;Layout.fillWidth:true}
                    Small{text:"RECENT  ↓";font.pixelSize:12;font.letterSpacing:0.6;Layout.preferredWidth:200}
                    Small{text:"SIZE";font.pixelSize:12;font.letterSpacing:0.6;Layout.preferredWidth:100;horizontalAlignment:Text.AlignRight}
                    Small{text:"KIND";font.pixelSize:12;font.letterSpacing:0.6;Layout.preferredWidth:110;leftPadding:34}
                }
                Rectangle{Layout.fillWidth:true;Layout.topMargin:10;height:1;color:win.edge}
                ListView{
                    id:recentList;objectName:"recentList";Layout.fillWidth:true;Layout.fillHeight:true;clip:true
                    model:win.recentRows.filter(r=>!recentFilter.text||r.name.toLowerCase().includes(recentFilter.text.toLowerCase()))
                    ScrollBar.vertical:ScrollBar{}
                    delegate:Rectangle{
                        id:recentRow
                        required property var modelData
                        width:recentList.width;height:62;color:rowHover.hovered?win.raised:"transparent";radius:4
                        Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:win.edge}
                        HoverHandler{id:rowHover;cursorShape:Qt.PointingHandCursor}
                        TapHandler{onTapped:win.openRecent(recentRow.modelData)}
                        ToolTip.visible:rowHover.hovered;ToolTip.delay:700;ToolTip.text:recentRow.modelData.path
                        RowLayout{
                            anchors.fill:parent;anchors.leftMargin:22;anchors.rightMargin:22;spacing:0
                            Txt{text:recentRow.modelData.name;font.pixelSize:15;elide:Text.ElideMiddle;Layout.fillWidth:true;opacity:recentRow.modelData.exists?1:0.5}
                            Small{text:recentRow.modelData.exists?win.ago(recentRow.modelData.opened):"Missing";font.pixelSize:14;Layout.preferredWidth:200;color:recentRow.modelData.exists?win.sub:win.caution}
                            Small{text:recentRow.modelData.exists?win.sizeText(recentRow.modelData.size):"—";font.pixelSize:14;Layout.preferredWidth:100;horizontalAlignment:Text.AlignRight}
                            Txt{text:recentRow.modelData.kind;font.pixelSize:14;Layout.preferredWidth:110;leftPadding:34}
                        }
                    }
                    Small{
                        anchors.top:parent.top;anchors.topMargin:30;anchors.horizontalCenter:parent.horizontalCenter;visible:recentList.count===0;font.pixelSize:14
                        text:win.recentRows.length?"No recent file matches the filter.":"No recent projects yet. Start a new project or open one; it will be listed here."
                    }
                }
            }
        }
    }
}
