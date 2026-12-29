#include "bridge.h"
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QImage>
#include <QIcon>

int main(int argc,char** argv){
    QGuiApplication app(argc,argv);
    app.setApplicationDisplayName("APOGEE");
    app.setOrganizationName("Aerion");
    app.setApplicationName(app.arguments().contains("--smoke")?"AerionTestNative":"Aerion");
    app.setWindowIcon(QIcon(QCoreApplication::applicationDirPath()+"/ui/icon.png"));
    QQuickStyle::setStyle("Basic");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Direct3D11);
    qmlRegisterType<PartMesh>("Aerion",1,0,"PartMesh");
    Bridge bridge;
    QQmlApplicationEngine engine;
    auto args=app.arguments();
    bool smoke=args.contains("--smoke");
    engine.rootContext()->setContextProperty("core",&bridge);
    engine.rootContext()->setContextProperty("smoke",smoke);
    engine.rootContext()->setContextProperty("welcomeOnStart",!smoke);
    engine.rootContext()->setContextProperty("initialFile",args.size()>1&&!smoke?QUrl::fromLocalFile(QFileInfo(args.at(1)).absoluteFilePath()):QUrl());
    engine.load(QUrl::fromLocalFile(app.applicationDirPath()+"/ui/Main.qml"));
    if(engine.rootObjects().isEmpty()) return 1;
    if(smoke){
        auto window=qobject_cast<QQuickWindow*>(engine.rootObjects().first());
        QObject::connect(&bridge,&Bridge::problem,&app,[&](QString s){qWarning()<<s;app.exit(2);});
        QObject::connect(&bridge,&Bridge::opened,&app,[&,window](bool reset){
            if(reset && !bridge.runs().isEmpty()){
                app.exit(bridge.edits()["3"].toObject()["length"].toInt()==350?0:5);
                return;
            }
            if(reset){
                QTimer::singleShot(0,&app,[&]{bridge.edit(3,{{"name","Test tube"},{"length",350}});});
                return;
            }
            QTimer::singleShot(1300,&app,[&,window]{
                window->grabWindow().save("build/design.png");
                bridge.run(0,{});
            });
        });
        QObject::connect(&bridge,&Bridge::finished,&app,[&,window]{
            QTimer::singleShot(1200,&app,[&,window]{
                bool ok=bridge.save(QDir::current().absoluteFilePath("build/smoke.apogee"));
                bridge.csv(QUrl::fromLocalFile(QDir::current().absoluteFilePath("build/smoke.csv")),0);
                bridge.obj(QUrl::fromLocalFile(QDir::current().absoluteFilePath("build/smoke.obj")));
                if(!ok || !window->grabWindow().save("build/results.png")){app.exit(3);return;}
                // Replay mid-burn: renders the exhaust plume (shader and particles) in the native host.
                window->setProperty("page",3);
                window->setProperty("clock",0.5);
                QTimer::singleShot(1500,&app,[&,window]{
                    if(!window->grabWindow().save("build/replay.png")){app.exit(3);return;}
                    bridge.open(QUrl::fromLocalFile(QDir::current().absoluteFilePath("build/smoke.apogee")));
                });
            });
        });
        QTimer::singleShot(45000,&app,[&]{app.exit(4);});
    }
    return app.exec();
}
