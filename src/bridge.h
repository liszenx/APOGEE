#pragma once
#include "mesh.h"
#include <QtCore/QtCore>
#include <QtGui/QGuiApplication>
#include <QtGui/QWindow>
#include <QtGui/QScreen>
#include <functional>
#include <limits>
#include <utility>

class Bridge : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY state)
    Q_PROPERTY(bool running READ running NOTIFY state)
    Q_PROPERTY(bool changing READ changing NOTIFY state)
    Q_PROPERTY(bool dirty READ dirty NOTIFY state)
    Q_PROPERTY(bool saving READ saving NOTIFY state)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY state)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY state)
    Q_PROPERTY(bool canRestoreRuns READ canRestoreRuns NOTIFY state)
    Q_PROPERTY(QString path READ path NOTIFY state)
    Q_PROPERTY(QStringList recoveryLabels READ recoveryLabels CONSTANT)
    Q_PROPERTY(bool recoverable READ recoverable NOTIFY state)
    Q_PROPERTY(QJsonObject design READ design NOTIFY loaded)
    Q_PROPERTY(QJsonArray runs READ runs NOTIFY results)
    // The interface lists runList and unpacks only the flight it shows, with flight(i).
    Q_PROPERTY(QJsonArray runList READ runList NOTIFY results)
    Q_PROPERTY(QString opening READ opening NOTIFY state)
    Q_PROPERTY(QJsonObject edits READ edits NOTIFY loaded)
    QProcess child;
    QByteArray buffer,diagnostic;
    bool liveOut=false;
    QJsonObject project,pending,model,request;
    QList<QJsonObject> undoList,redoList;
    QString current,op,action,nextPath,merge,lastMerge;
    bool modified=false;
    QTimer timeout;
    QTimer saver;
    QString folder=QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    QString recovery;
    QStringList copies, labels;
    std::unique_ptr<QLockFile> recoveryLock;
    void newRecovery(QString name={}){
        recoveryLock.reset();
        auto label=QFileInfo(name).completeBaseName().replace(QRegularExpression("[^a-zA-Z0-9 ._-]"),"_").left(56).trimmed();
        if(label.isEmpty())label="Untitled";
        recovery=folder+"/recovery-"+QUuid::createUuid().toString(QUuid::WithoutBraces)+"-"+label+".apogee";
    }
    static std::unique_ptr<QLockFile> tryLock(const QString &path){
        auto lock=std::make_unique<QLockFile>(path+".lock");
        lock->setStaleLockTime(0);
        if(!lock->tryLock(0))return {};
        return lock;
    }
    void findCopies(){
        for(auto f:QDir(folder).entryInfoList({"recovery.apogee","recovery.aerion","recovery-*.apogee"},QDir::Files|QDir::NoSymLinks,QDir::Time)){
            if(!tryLock(f.absoluteFilePath()))continue;
            copies.append(f.absoluteFilePath());
            auto label=f.completeBaseName().mid(46);
            labels.append(f.lastModified().toString("yyyy-MM-dd HH:mm:ss  ·  ")+(label.isEmpty()?QString("Previous session"):label));
        }
    }
    // Files are written by one background thread at a time, so the window never waits for the disk.
    std::unique_ptr<QThread> writer;
    std::function<void()> writerDone;
    int writerNumber=0;
    bool recoverAgain=false,savingNow=false,lastSaveOk=false;
    QString nextSave;
    int revision=0;   // counts changes to the project, to know what a save has missed
    void startWriter(std::function<QString()> work,std::function<void(QString)> done){
        auto error=std::make_shared<QString>();
        writer.reset(QThread::create([work,error]{*error=work();}));
        int number=++writerNumber;
        writerDone=[this,done,error]{
            writer->wait();writer.reset();writerDone=nullptr;
            done(*error);
            if(writer)return;
            if(!nextSave.isEmpty())beginSave(std::exchange(nextSave,QString()));
            else if(recoverAgain){recoverAgain=false;autosave();}
        };
        connect(writer.get(),&QThread::finished,this,[this,number]{if(writer&&number==writerNumber)finishWriter();});
        writer->start();
    }
    // Waits for every file still to be written.
    void settleWriter(){while(writer)finishWriter();}
    void finishWriter(){auto done=writerDone;done();}   // a copy: it replaces itself when another write follows
    static QString digest(const QByteArray &b){return QCryptographicHash::hash(b,QCryptographicHash::Sha256).toHex();}
    static QString writeFile(const QString &name,const QByteArray &content) {
        QSaveFile out(name);
        if(!out.open(QIODevice::WriteOnly)||out.write(content)!=content.size()||!out.commit())return "Write failed: "+out.errorString();
        return {};
    }
    bool write(const QString &name,const QByteArray &content) {
        auto error=writeFile(name,content);
        if(!error.isEmpty())emit problem(error);
        return error.isEmpty();
    }
    void autosave(){
        if(modified){
            QDir().mkpath(QFileInfo(recovery).absolutePath());
            if(!recoveryLock)recoveryLock=tryLock(recovery);
            if(!recoveryLock){emit problem("Cannot lock recovery file.");return;}
            if(writer){recoverAgain=true;return;}
            startWriter([path=recovery,copy=project]{return writeFile(path,QJsonDocument(copy).toJson(QJsonDocument::Compact));},
                [this](QString error){if(!error.isEmpty())emit problem(error);});
        }
    }
    void beginSave(QString filename){
        savingNow=true;
        startWriter([filename,copy=project]()->QString{
            auto bytes=QJsonDocument(copy).toJson(QJsonDocument::Compact);
            if(bytes.size()>256*1024*1024)return "Project exceeds 256 MiB.";
            if(QFile::exists(filename)){
                QFile original(filename);
                if(!original.open(QIODevice::ReadOnly))return original.errorString();
                auto error=writeFile(filename+".bak",original.readAll());
                if(!error.isEmpty())return error;
            }
            return writeFile(filename,bytes);
        },[this,filename,at=revision,from=document](QString error){
            savingNow=false;lastSaveOk=error.isEmpty();
            if(!lastSaveOk)emit problem(error);
            else if(from==document){
                current=filename;
                if(at==revision){
                    modified=false;recoverAgain=false;
                    discardRecovery();
                    newRecovery(filename);
                }else saver.start();   // changed while it was written: still unsaved, and the recovery copy stays
            }
            emit state();
            emit saved(lastSaveOk,filename);
        });
        emit state();
    }
    void fail(QString reason) {
        timeout.stop();
        op.clear();
        emit state();
        emit problem(reason.left(1500));
    }
    // Starts the engine if it is not running. Called at startup too, so Java loads while the window does.
    void warm() {
        if(child.state()==QProcess::NotRunning){
            buffer.clear();diagnostic.clear();liveOut=false;
            auto base=QCoreApplication::applicationDirPath();
            child.setWorkingDirectory(base);
            child.start(base+"/runtime/bin/java.exe",{"-Xmx768m","-XX:SharedArchiveFile=worker/aerion.jsa","-XX:G1PeriodicGCInterval=15000","-Xlog:disable","-Xlog:all=warning:stderr","-Djava.awt.headless=true","-cp","worker/*","Engine"});
        }
    }
    void send(QString command,QJsonObject q={}) {
        if(busy()) return;
        warm();
        op=command;
        q["v"]=1;
        q["op"]=op;
        timeout.start(op=="dispersion"||op=="sweep"||op=="optimize"?900000:op=="run"?180000:60000);
        child.write(QJsonDocument(q).toJson(QJsonDocument::Compact)+"\n");
        emit state();
    }
    void inspect(QString mode,QJsonObject next,QString path={}) {
        pending=next; action=mode; nextPath=path;
        send("inspect",{{"source",next["source"]},{"edits",next["edits"]}});
    }
    QJsonObject fresh(QString filename, QByteArray raw){
        return {{"schema",1},{"filename",filename},{"source",QString::fromLatin1(raw.toBase64())},
                {"sha256",digest(raw)},{"edits",QJsonObject{}},{"runs",QJsonArray{}}};
    }
    void receive() {
        buffer+=child.readAllStandardOutput();
        // Long operations stream {"v":1,"progress":...} lines before their reply.
        // Live previews answer {"v":1,"live":...} and always come before the reply of an operation sent after them.
        while(buffer.contains('\n')){
            if(buffer.left(16).contains("\"live\"")){
                int at=buffer.indexOf('\n');
                auto line=QString::fromUtf8(buffer.left(at));
                buffer.remove(0,at+1);liveOut=false;
                emit liveReady(line);
                continue;
            }
            if(!busy()||!buffer.left(24).contains("\"progress\""))break;
            int at=buffer.indexOf('\n');
            auto line=QJsonDocument::fromJson(buffer.left(at)).object();
            buffer.remove(0,at+1);
            emit auxiliary("progress",line["progress"].toVariant());
            timeout.start(900000);
        }
        if(!buffer.contains('\n')||!busy()) return;
        auto reply=QJsonDocument::fromJson(buffer).object();
        buffer.clear();
        timeout.stop();
        if(reply["v"].toInt()!=1) return fail("Invalid worker response");
        if(reply.contains("error")) return fail(reply["error"].toString());
        auto data=reply["data"].toVariant();
        auto command=op;
        op.clear();
        if(command=="example"){
            inspect("open",fresh(nextPath,QByteArray::fromBase64(data.toByteArray())));
            return;
        }
        if(command=="inspect"){
            if(action=="open"||action=="recover"){
                if(action=="open"){
                    if(modified)discardRecovery();
                    newRecovery(nextPath.isEmpty()?pending["filename"].toString():nextPath);
                }
                undoList.clear();redoList.clear();current=nextPath;document++;
            }else if(action=="undo"){
                redoList.append(edits());undoList.removeLast();
            }else{
                // One slider drag or typing session (same merge tag) is one undo step.
                if(!(action=="edit"&&!merge.isEmpty()&&merge==lastMerge&&!undoList.isEmpty())){
                    undoList.append(edits());
                    if (undoList.size()>100) undoList.removeFirst();
                }
                if(action=="redo") redoList.removeLast(); else redoList.clear();
            }
            lastMerge=action=="edit"?merge:QString();
            project=std::exchange(pending,{});revision++;dropped.clear();   // no second hold on flights deleted later
            model=reply["data"].toObject();
            modified=action!="open";
            saver.start();
            emit loaded();
            // Edits, undo and redo keep the same flights: only a new document changes them.
            if(action=="open"||action=="recover")emit results();
            emit opened(action=="open"||action=="recover");
        }else if(command=="run"||command=="measured"){
            auto run=reply["data"].toObject();
            run["inputs"]=request;
            run["utc"]=QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
            auto list=runs();   // flights deleted before can still come back: a new one goes to the end
            list.append(run);
            project["runs"]=list;revision++;
            modified=true;
            autosave();
            emit results();
            emit finished();
        }else if(command=="vehicle")emit vehicleReady(data);
        else emit auxiliary(command,data);
        emit state();
    }
public:
    Bridge(){
        connect(&child,&QProcess::readyReadStandardOutput,this,&Bridge::receive);
        connect(&child,&QProcess::readyReadStandardError,this,[this]{
            diagnostic=(diagnostic+child.readAllStandardError()).right(1200);
        });
        connect(&child,&QProcess::errorOccurred,this,[this](QProcess::ProcessError e){
            if(busy() && e==QProcess::FailedToStart) fail(child.errorString());
        });
        connect(&child,&QProcess::finished,this,[this]{
            dropLive();
            if(busy()) fail("Worker stopped. Retry the operation.\n"+QString::fromUtf8(diagnostic));
        });
        timeout.setSingleShot(true);
        // Design edits save the recovery copy once editing pauses; flights save it at once.
        saver.setSingleShot(true);saver.setInterval(1500);
        connect(&saver,&QTimer::timeout,this,[this]{autosave();});
        connect(&timeout,&QTimer::timeout,this,[this]{cancel();emit problem("Engine time limit exceeded.");});
        warm();
        newRecovery();
        if(!QCoreApplication::arguments().contains("--smoke"))findCopies();
    }
    ~Bridge(){settleWriter();cancel();}
    bool busy() const {return !op.isEmpty();}
    // A change to the open project is in the engine: it counts as unsaved once the answer is here.
    bool changing() const {return op=="inspect"&&action!="open"&&action!="recover";}
    bool running() const {return op=="run"||op=="dispersion"||op=="sweep"||op=="measured"||op=="optimize";}
    bool dirty() const {return modified;}
    bool saving() const {return savingNow||!nextSave.isEmpty();}
    bool canUndo()const{return !undoList.empty()||!dropped.isEmpty();}
    bool canRestoreRuns()const{return !dropped.isEmpty();}   // undo() means the deleted flights now
    bool canRedo()const{return !redoList.empty();}
    bool recoverable()const{return !copies.isEmpty();}
    QStringList recoveryLabels()const{return labels;}
    QString path()const{return current;}
    QJsonObject design()const{return model;}
    QJsonObject edits()const{return project["edits"].toObject();}
    QJsonArray runs()const{return project["runs"].toArray();}
    QString opening()const{return {};}   // this host reads a project in one go
    int document=0;
    // A number per flight of the document, in the order of runs(); new flights get the next one, deleted ones take theirs along.
    mutable QList<int> runNumbers;
    mutable int nextRun=0,numbered=-1;   // numbered: the document they belong to
    QJsonArray runList()const{
        QJsonArray out;int i=0;
        if(numbered!=document){runNumbers.clear();numbered=document;}
        const auto list=runs();
        while(runNumbers.size()<list.size())runNumbers.append(nextRun++);
        for(auto r:list)out.append(QJsonObject{{"id",QString::number(document)+"/"+QString::number(runNumbers.at(i++))},{"name",r.toObject()["name"]}});
        return out;
    }
    // The flights deleted last, with their place and number: undo() brings them back until the design changes.
    struct Dropped{int place,number;QJsonValue run;};
    QList<Dropped> dropped;
    // Deletes the flights in these places.
    Q_INVOKABLE void removeRuns(QVariantList rows){
        if(busy())return;
        runList();   // numbers for all
        const auto list=runs();QList<Dropped> gone;QJsonArray rest;QList<int> numbers;
        for(int i=0;i<list.size();i++){
            bool out=false;
            for(auto &r:rows)out|=r.toInt()==i;
            if(out)gone.append({i,runNumbers.at(i),list.at(i)});else{rest.append(list.at(i));numbers.append(runNumbers.at(i));}
        }
        if(gone.isEmpty())return;
        dropped=gone;runNumbers=numbers;keepRuns(rest);
    }
    void restoreRuns(){
        runList();   // numbers for flights that came since
        auto list=runs();
        for(auto &d:dropped){list.insert(d.place,d.run);runNumbers.insert(d.place,d.number);}
        dropped.clear();keepRuns(list);
    }
    void keepRuns(const QJsonArray &list){
        project["runs"]=list;revision++;modified=true;packedFlights.clear();   // those are kept by place
        emit results();saver.start();emit state();
    }
    Q_INVOKABLE QString flight(int i)const{
        auto list=runs();
        return i>=0&&i<list.size()?QString::fromUtf8(QJsonDocument(list.at(i).toObject()).toJson(QJsonDocument::Compact)):QString();
    }
    // A flight for the interface: flightInfo is its JSON without the numbers per sample, flightTable those numbers as
    // Float64, column after column (see packBranch). The last few flights stay packed.
    struct Packed{int document=-1,index=-1;QString info;QList<QByteArray> tables;};
    mutable QList<Packed> packedFlights;
    static QJsonObject packBranch(QJsonObject b,QByteArray &table){
        const auto rows=b.take("rows").toArray();
        const qsizetype n=rows.size();
        qsizetype cols=0;
        for(const auto &r:rows)cols=qMax(cols,r.toArray().size());
        QList<QJsonArray> extra;
        // Adds a series with one number per row as another column; -1 when the lengths differ.
        auto column=[&](const QJsonArray &a)->int{if(a.size()!=n)return -1;extra.append(a);return int(cols+extra.size()-1);};
        if(b.value("motorThrust").isArray()){
            QJsonArray out;
            for(auto v:b.value("motorThrust").toArray()){
                auto m=v.toObject();auto a=m.take("thrust").toArray();
                double peak=0;for(auto t:a)peak=qMax(peak,t.toDouble());
                m["col"]=column(a);m["peak"]=peak;out.append(m);
            }
            b["motorThrust"]=out;
        }
        if(b.value("gimbals").isArray()){
            QJsonArray out;
            for(auto v:b.value("gimbals").toArray()){
                auto g=v.toObject();
                for(auto axis:{"e","n","u"})g[axis]=column(g[axis].toArray());
                out.append(g);
            }
            b["gimbals"]=out;
        }
        const qsizetype width=cols+extra.size();
        table=QByteArray(n*width*qsizetype(sizeof(double)),Qt::Uninitialized);
        auto to=reinterpret_cast<double*>(table.data());
        auto number=[](const QJsonValue &v){return v.isDouble()?v.toDouble():std::numeric_limits<double>::quiet_NaN();};
        for(qsizetype r=0;r<n;r++){
            const auto a=rows.at(r).toArray();
            for(qsizetype c=0;c<cols;c++)to[c*n+r]=number(a.at(c));
        }
        for(qsizetype c=0;c<extra.size();c++)for(qsizetype r=0;r<n;r++)to[(cols+c)*n+r]=number(extra[c].at(r));
        b["table"]=QJsonObject{{"n",n},{"cols",cols},{"width",width}};
        return b;
    }
    const Packed *packed(int i)const{
        for(auto &p:packedFlights)if(p.document==document&&p.index==i)return &p;
        auto list=runs();
        if(i<0||i>=list.size())return nullptr;
        Packed p;p.document=document;p.index=i;p.tables.resize(1);
        auto info=packBranch(list.at(i).toObject(),p.tables[0]);
        QJsonArray stages;
        for(auto s:info.value("stages").toArray()){
            QByteArray t;stages.append(packBranch(s.toObject(),t));
            p.tables.append(t==p.tables[0]?p.tables[0]:t);   // the first stage repeats the flight's own rows
        }
        if(info.value("stages").isArray())info["stages"]=stages;
        p.info=QString::fromUtf8(QJsonDocument(info).toJson(QJsonDocument::Compact));
        packedFlights.removeIf([this](const Packed &q){return q.document!=document;});
        if(packedFlights.size()>2)packedFlights.removeFirst();
        packedFlights.append(p);
        return &packedFlights.last();
    }
    Q_INVOKABLE QString flightInfo(int i)const{auto p=packed(i);return p?p->info:QString();}
    Q_INVOKABLE QByteArray flightTable(int i,int branch)const{
        auto p=packed(i);
        return p&&branch>=-1&&branch+1<p->tables.size()?p->tables[branch+1]:QByteArray("");   // not a null array: the interface reads it as numbers
    }
    void dropLive(){if(liveOut){liveOut=false;emit liveReady(QString());}}
    // Preview of a value being dragged. One at a time, never while an operation runs; it changes no state here.
    Q_INVOKABLE bool live(QJsonObject edits,int index,QJsonObject settings){
        if(busy()||liveOut||child.state()!=QProcess::Running)return false;
        liveOut=true;
        child.write(QJsonDocument(QJsonObject{{"v",1},{"op","live"},{"index",index},{"settings",settings},{"edits",edits}}).toJson(QJsonDocument::Compact)+"\n");
        return true;
    }
    Q_INVOKABLE void cancel(){
        op.clear();timeout.stop();
        if(child.state()!=QProcess::NotRunning){ child.kill();child.waitForFinished(1000); }
        dropLive();
        emit state();
    }
    Q_INVOKABLE void cancelStudy(){
        if((op=="dispersion"||op=="optimize")&&child.state()!=QProcess::NotRunning) child.write("{\"v\":1,\"op\":\"cancel\"}\n");
        else cancel();
    }
    Q_INVOKABLE void presets(QString type){send("presets",{{"type",type}});}
    Q_INVOKABLE void revise(QJsonObject values,QString tag=QString()){if(!busy() && values!=edits())change("edit",values,tag);}
    Q_INVOKABLE void catalog(){send("catalog");}
    Q_INVOKABLE void examples(){send("examples");}
    Q_INVOKABLE void example(QString name){if(busy())return;nextPath=name;send("example",{{"file",name}});}
    // Name, kind, size and date of each recent file, and whether it is still there (welcome window, Open recent).
    Q_INVOKABLE QVariantList fileInfo(QVariantList paths){
        QVariantList out;
        for(auto&v:paths){
            QFileInfo fi(v.toString());bool ok=fi.isFile();
            out.append(QVariantMap{{"path",QDir::toNativeSeparators(fi.absoluteFilePath())},{"name",fi.completeBaseName()},{"kind",fi.suffix().toUpper()},
                {"size",ok?fi.size():0},{"modified",ok?double(fi.lastModified().toMSecsSinceEpoch()):0.0},{"exists",ok}});
        }
        return out;
    }
    Q_INVOKABLE void recoverAt(int index){
        if(busy()||!project.isEmpty()||index<0||index>=copies.size())return;
        auto lock=tryLock(copies[index]);
        if(!lock)return fail("This recovery copy is in use or cannot be locked.");
        recoveryLock=std::move(lock);
        recovery=copies[index];
        open(QUrl::fromLocalFile(recovery));
    }
    Q_INVOKABLE bool discardRecovery(){
        saver.stop();
        recoverAgain=false;
        settleWriter();   // a copy still being written would come back after the removal
        if(recoveryLock && QFile::exists(recovery) && !QFile::remove(recovery)){
            emit problem("Could not remove the recovery copy.");
            return false;
        }
        recoveryLock.reset();
        return true;
    }
    // APOGEE projects; .aerion is the name used before 0.3.1 and still opens and saves.
    static bool isProject(QString suffix){suffix=suffix.toLower();return suffix=="apogee"||suffix=="aerion";}
    Q_INVOKABLE void open(QUrl url){
        if(busy())return;
        auto path=url.toLocalFile();
        QFile f(path);
        if(!f.open(QIODevice::ReadOnly))return fail(f.errorString());
        auto fi=QFileInfo(f);
        if(!isProject(fi.suffix())){
            if(f.size()>32*1024*1024)return fail("Maximum source size is 32 MiB.");
            return inspect("open",fresh(fi.fileName(),f.readAll()));
        }
        if(f.size()>256*1024*1024)return fail("Project exceeds 256 MiB.");
        auto next=QJsonDocument::fromJson(f.readAll()).object();
        auto raw=QByteArray::fromBase64(next["source"].toString().toLatin1(),QByteArray::AbortOnBase64DecodingErrors);
        if(next["schema"].toInt()!=1||raw.isEmpty()||digest(raw)!=next["sha256"].toString()
            ||!next["edits"].isObject()||!next["runs"].isArray())return fail("Invalid project, source checksum or schema.");
        for(auto value:next["runs"].toArray()){
            auto rows=value.toObject()["rows"].toArray();
            if(rows.size()<2)return fail("Missing flight samples.");
            for(auto r:rows) if(r.toArray().size()<12||r.toArray().size()>64||!r.toArray()[0].isDouble())return fail("Invalid sample.");
        }
        if(path==recovery)inspect("recover",next);else inspect("open",next,path);
    }
    // Starts saving in the background; saved(ok,path) tells the end. True when it started (or waits for a write that is running).
    Q_INVOKABLE bool saveFile(QString filename){
        if(busy()||project.isEmpty()||!isProject(QFileInfo(filename).suffix()))return false;
        // Compared as text: Qt calls two files equal when neither exists yet.
        if(!QFileInfo(filename).absoluteFilePath().compare(QFileInfo(recovery).absoluteFilePath(),Qt::CaseInsensitive)){emit problem("Choose a file outside recovery storage.");return false;}
        if(writer){nextSave=filename;emit state();}else beginSave(filename);
        return true;
    }
    Q_INVOKABLE bool saveFileAs(QUrl url){return saveFile(url.toLocalFile());}
    // The same, but waits for the end.
    Q_INVOKABLE bool save(QString filename){
        if(!saveFile(filename))return false;
        settleWriter();
        return lastSaveOk;
    }
    Q_INVOKABLE bool saveAs(QUrl url){return save(url.toLocalFile());}
    void change(QString mode,QJsonObject values,QString tag=QString()){
        merge=tag;
        auto next=project;next["edits"]=values;inspect(mode,next);
    }
    Q_INVOKABLE void edit(int i,QJsonObject values){
        if(busy())return;
        auto changes=edits();
        if(values.isEmpty()) changes.remove(QString::number(i)); else changes[QString::number(i)]=values;
        if(changes!=edits()) change("edit",changes);
    }
    Q_INVOKABLE void undo(){if(busy())return;if(!dropped.isEmpty())restoreRuns();else if(!undoList.empty())change("undo",undoList.last());}
    Q_INVOKABLE void redo(){if(!busy()&&canRedo())change("redo",redoList.last());}
    Q_INVOKABLE void run(int i,QJsonObject settings){
        if(busy())return;
        request={{"index",i},{"settings",settings},{"edits",edits()},{"sourceHash",project["sha256"]},
            {"config",model["configs"].toArray().at(i)}};
        auto q=request;q["source"]=project["source"];send("run",q);
    }
    Q_INVOKABLE void study(int i,QJsonObject settings,QJsonObject spread){
        if(busy())return;
        send("dispersion",{{"index",i},{"settings",settings},{"spread",spread},{"edits",edits()},{"source",project["source"]}});
    }
    // Searches design values for a goal; every candidate is a real flight (worker/Optimizer.java).
    Q_INVOKABLE void optimize(int i,QJsonObject settings,QJsonObject problem){
        if(busy())return;
        send("optimize",{{"index",i},{"settings",settings},{"problem",problem},{"edits",edits()},{"source",project["source"]}});
    }
    // Reads a small user file (a motor curve) so QML can import it and keep a copy.
    Q_INVOKABLE QVariantMap readFile(QUrl url){
        QFile f(url.toLocalFile());
        if(f.size()>4*1024*1024){emit problem(QFileInfo(f).fileName()+" is larger than 4 MiB");return {};}
        if(!f.open(QIODevice::ReadOnly)){emit problem(f.errorString());return {};}
        return {{"name",QFileInfo(f).fileName()},{"source",QString::fromLatin1(f.readAll().toBase64())}};
    }
    Q_INVOKABLE void vehicle(int i,QJsonObject settings){
        if(busy())return;
        send("vehicle",{{"index",i},{"settings",settings},{"edits",edits()},{"source",project["source"]}});
    }
    // Printable design (report, parts, 1:1 templates, marking guide), written by the engine.
    Q_INVOKABLE void printPdf(QUrl url,QJsonObject options){
        if(busy())return;
        if(!url.toLocalFile().endsWith(".pdf",Qt::CaseInsensitive))return fail("Use a .pdf filename.");
        options["path"]=url.toLocalFile();
        options["logo"]=QCoreApplication::applicationDirPath()+"/ui/logo.png";
        send("print",{{"options",options},{"edits",edits()},{"source",project["source"]}});
    }
    Q_INVOKABLE void motorFiles(QJsonArray files){send("motorfile",{{"files",files}});}
    Q_INVOKABLE void compare(int i,QJsonObject settings,QJsonArray motors){
        if(busy())return;
        send("sweep",{{"index",i},{"settings",settings},{"motors",motors},{"edits",edits()},{"source",project["source"]}});
    }
    Q_INVOKABLE void telemetry(QUrl url,QJsonObject options){
        if(busy())return;
        QFile f(url.toLocalFile());
        if(!f.open(QIODevice::ReadOnly)||f.size()>8*1024*1024)return fail("Cannot read CSV (8 MiB limit)");
        request=options;
        request["name"]=QFileInfo(f).fileName();
        request["source"]=QString::fromLatin1(f.readAll().toBase64());
        request["edits"]=edits();
        send("measured",request);
    }
    Q_INVOKABLE bool matches(int i)const{return runs().at(i).toObject()["inputs"].toObject()["edits"]==edits();}
    // The file holds the sustainer; each separated stage of a staged flight goes in its own file beside it.
    Q_INVOKABLE void csv(QUrl url,int index){
        if(!url.toLocalFile().endsWith(".csv",Qt::CaseInsensitive)){emit problem("Use a .csv filename.");return;}   // not fail(): the engine may be at work
        auto run=runs().at(index).toObject();
        writeCsv(url.toLocalFile(),run["rows"].toArray());
        auto stages=run["stages"].toArray();
        QString base=url.toLocalFile().chopped(4);
        for(int k=1;k<stages.size();k++){
            auto b=stages.at(k).toObject();
            QString name=b["name"].toString();
            name.replace(QRegularExpression("[^A-Za-z0-9_-]+"),"_");
            writeCsv(base+"-"+QString::number(k+1)+"-"+name+".csv",b["rows"].toArray());
        }
    }
    void writeCsv(QString path,QJsonArray rows){
        auto names=QByteArray("time_s,altitude_m,speed_m_s,acceleration_m_s2,east_m,north_m,theta_rad,phi_rad,mach,mass_kg,cg_m,cp_m,vertical_speed_m_s,aoa_rad,stability_cal,thrust_n,drag_n,gimbal_pitch_rad,gimbal_yaw_rad,tvc_moment_nm,attitude_error_rad,thrust_dir_e,thrust_dir_n,thrust_dir_u").split(',');
        QByteArray text=names.mid(0,rows.isEmpty()?12:rows.at(0).toArray().size()).join(',')+"\r\n";
        for(auto row:rows){
            auto a=row.toArray();
            for(int i=0;i<a.size();i++){
                if(i)text+=',';
                if(a[i].isDouble())text+=QByteArray::number(a[i].toDouble(),'g',15);
            }
            text+="\r\n";
        }
        write(path,text);
    }
    // FBX or OBJ of the parts as drawn (named, coloured), written by the engine (worker/Export.java).
    Q_INVOKABLE void exportModel(QUrl url,QVariantList parts){
        if(busy())return;
        auto path=url.toLocalFile();auto fmt=QFileInfo(path).suffix().toLower();
        if(fmt!="fbx"&&fmt!="obj")return fail("Use an .fbx or .obj filename.");
        QJsonArray out;
        for(auto&v:parts){
            auto c=QJsonObject::fromVariantMap(v.toMap());
            auto tri=PartMesh::triangles(c);
            if(tri.isEmpty())continue;
            QJsonArray t;for(auto&p:tri){t.append(p.x());t.append(p.y());t.append(p.z());}
            QString name=c["name"].toString();if(name.isEmpty())name=c["kind"].toString();
            out.append(QJsonObject{{"name",name},{"colour",c.contains("colour")?c.value("colour"):QJsonValue(QJsonArray{0.85,0.88,0.94})},{"opacity",c.contains("opacity")?c["opacity"].toDouble():1.0},{"tris",t}});
        }
        send("export3d",{{"path",path},{"format",fmt},{"parts",out}});
    }
    Q_INVOKABLE void obj(QUrl url){
        if(!url.toLocalFile().endsWith(".obj",Qt::CaseInsensitive)){emit problem("Use a .obj filename.");return;}
        QByteArray bytes;
        QTextStream out(&bytes);
        out<<"# APOGEE exterior preview, metres, Y up\n";
        int index=1,part=0;
        for(auto item:model["components"].toArray()){
            auto c=item.toObject();
            if(c["inside"].toBool())continue;
            auto vertices=PartMesh::triangles(c);
            if(vertices.isEmpty())continue;
            out<<"o "<<c["kind"].toString()<<++part<<"\n";
            for(auto v:vertices)out<<"v "<<v.x()/1000<<" "<<v.y()/1000<<" "<<v.z()/1000<<"\n";
            for(int i=0;i<vertices.size();i+=3,index+=3)out<<"f "<<index<<" "<<index+1<<" "<<index+2<<"\n";
        }
        out.flush();write(url.toLocalFile(),bytes);
    }
signals:
    void state();
    void loaded();
    void results();
    void problem(QString message);
    void saved(bool ok,QString path);
    void opened(bool reset);
    void finished();
    void auxiliary(QString kind,QVariant data);
    void vehicleReady(QVariant data);
    // Live preview reply as JSON text; empty when the preview was lost (engine stopped).
    void liveReady(QString json);
};
