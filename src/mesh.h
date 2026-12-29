#pragma once
#include <QtQuick3D/QQuick3DGeometry>
#include <QtGui/QVector3D>
#include <QtCore/QJsonObject>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QTextStream>
#include <numbers>
#include <cmath>

// Coordinates are millimetres in the viewport. The OpenRocket axial direction maps to -Y.
class PartMesh : public QQuick3DGeometry {
    Q_OBJECT
    Q_PROPERTY(QJsonObject part READ part WRITE setPart NOTIFY partChanged)
    // The same geometry as JSON text. The 3D view uses this: text that did not change never leaves the interface.
    Q_PROPERTY(QString shape READ shape WRITE setShape NOTIFY partChanged)
    QJsonObject data;
    QString key;
    using V=QVector3D;
public:
    QJsonObject part() const { return data; }
    QString shape() const { return key; }
    void setShape(const QString &text) {
        if(text==key)return;
        key=text;
        build(text.isEmpty()?QJsonObject():QJsonDocument::fromJson(text.toUtf8()).object());
    }
    static QVector<V> triangles(const QJsonObject &item) {
        QVector<V> result;
        auto profile=item["profile"].toArray(), outline=item["outline"].toArray();
        for(auto instance:item["instances"].toArray()) {
            auto p=instance.toArray();
            V origin(p[1].toDouble(),-p[0].toDouble(),p[2].toDouble());
            auto point=[&](QJsonArray pair,double angle,double z=0.0) {
                double r=pair[1].toDouble();
                return 1000*(origin + V(r*cos(angle)-z*sin(angle),-pair[0].toDouble(),r*sin(angle)+z*cos(angle)));
            };
            auto quad=[&](V a,V b,V c,V d){result<<a<<b<<c<<a<<c<<d;};
            constexpr int slices=48;
            for (int i=1;i<profile.size();i++) {
                auto a=profile[i-1].toArray(), b=profile[i].toArray();
                for(int k=0;k<slices;k++) {
                    double step=2*std::numbers::pi/slices, t=k*step;
                    quad(point(a,t),point(a,t+step),point(b,t+step),point(b,t));
                }
            }
            double angle=p[3].toDouble(), w=item["width"].toDouble()/2;
            auto at=[&](int i,double side){return point(outline[i].toArray(),angle,w*side);};
            for(int i=0;i<outline.size();i++){
                int j=(i+1)%outline.size();
                quad(at(i,1),at(j,1),at(j,-1),at(i,-1));
                if(i>0 && j>0) result<<at(0,1)<<at(i,1)<<at(j,1)<<at(0,-1)<<at(j,-1)<<at(i,-1);
            }
        }
        return result;
    }
    // Rings of a revolved profile with smooth normals (Aerion.pyw does the same). Edges sharper than about 30 degrees stay sharp.
    template<class Put,class Count> static void revolve(const QJsonArray &profile,const QJsonArray &at,Put put,Count count,QList<quint32> &index){
        struct Ring{double u,r,nr,na;};
        QList<Ring> rings;
        bool have=false;double pr=0,pa=0;
        const quint32 first=count();
        for(int k=1;k<profile.size();k++){
            auto a=profile[k-1].toArray(),b=profile[k].toArray();
            double u0=a[0].toDouble(),r0=a[1].toDouble(),u1=b[0].toDouble(),r1=b[1].toDouble();
            double nr=u1-u0,na=r1-r0,len=std::hypot(nr,na);
            if(len<=1e-12)continue;
            nr/=len;na/=len;
            if(have&&pr*nr+pa*na>0.87){
                double mr=pr+nr,ma=pa+na,l=std::hypot(mr,ma);
                rings.last().nr=mr/l;rings.last().na=ma/l;
            }else rings<<Ring{u0,r0,nr,na};
            quint32 base=first+quint32(rings.size()-1)*49;
            rings<<Ring{u1,r1,nr,na};
            have=true;pr=nr;pa=na;
            for(quint32 i=base;i<base+48;i++)index<<i<<i+1<<i+50<<i<<i+50<<i+49;
        }
        double x=at[0].toDouble(),y=at[1].toDouble(),z=at[2].toDouble();
        for(auto &g:rings)for(int i=0;i<49;i++){
            double t=2*std::numbers::pi*i/48,c=std::cos(t),s=std::sin(t);
            put(V(1000*(y+g.r*c),-1000*(x+g.u),1000*(z+g.r*s)),V(g.nr*c,g.na,g.nr*s));
        }
    }
    void setPart(const QJsonObject &item) {
        if (item==data) return;
        key=item.isEmpty()?QString():QString::fromUtf8(QJsonDocument(item).toJson(QJsonDocument::Compact));
        build(item);
    }
    void build(const QJsonObject &item) {
        data=item;
        clear();
        QByteArray bytes;
        QList<quint32> index;
        V low(1e9,1e9,1e9),high=-low;
        auto put=[&](V v,V n){
            for(int axis=0;axis<3;axis++){low[axis]=qMin(low[axis],v[axis]);high[axis]=qMax(high[axis],v[axis]);}
            float buf[]={v.x(),v.y(),v.z(),n.x(),n.y(),n.z()};
            bytes.append(reinterpret_cast<const char*>(buf),sizeof(buf));
        };
        auto count=[&]{return quint32(bytes.size()/(6*sizeof(float)));};
        auto profile=item["profile"].toArray();
        if(profile.size()>1)for(auto instance:item["instances"].toArray())revolve(profile,instance.toArray(),put,count,index);
        if(!item["outline"].toArray().isEmpty()){
            auto flat=item;flat.remove("profile");
            auto vertices=triangles(flat);
            for(int i=0;i<vertices.size();i+=3){
                auto normal=V::normal(vertices[i],vertices[i+1],vertices[i+2]);
                if(normal.isNull())continue;
                for(int j=i;j<i+3;j++){index<<count();put(vertices[j],normal);}
            }
        }
        if(!index.isEmpty()){
            setStride(6*sizeof(float));
            setVertexData(bytes);
            setIndexData(QByteArray(reinterpret_cast<const char*>(index.constData()),index.size()*sizeof(quint32)));
            setPrimitiveType(PrimitiveType::Triangles);
            addAttribute(Attribute::PositionSemantic,0,Attribute::F32Type);
            addAttribute(Attribute::NormalSemantic,12,Attribute::F32Type);
            addAttribute(Attribute::IndexSemantic,0,Attribute::U32Type);
            setBounds(low,high);
        }
        update();
        emit partChanged();
    }
signals:
    void partChanged();
};
