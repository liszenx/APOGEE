import java.util.*;

/** Statistics for the Monte Carlo study: summaries, confidence intervals and landing ellipses. Pure functions. */
final class Stats {
    private Stats(){}

    /** Standard normal quantile (Acklam's rational approximation, refined by one Halley step; |error| < 1e-12). */
    static double zQuantile(double p){
        if(!(p>0&&p<1))throw new IllegalArgumentException("p must be in (0,1)");
        double[] a={-3.969683028665376e+01,2.209460984245205e+02,-2.759285104469687e+02,1.383577518672690e+02,-3.066479806614716e+01,2.506628277459239e+00};
        double[] b={-5.447609879822406e+01,1.615858368580409e+02,-1.556989798598866e+02,6.680131188771972e+01,-1.328068155288572e+01};
        double[] c={-7.784894002430293e-03,-3.223964580411365e-01,-2.400758277161838e+00,-2.549732539343734e+00,4.374664141464968e+00,2.938163982698783e+00};
        double[] d={7.784695709041462e-03,3.224671290700398e-01,2.445134137142996e+00,3.754408661907416e+00};
        double q,r,x;
        if(p<0.02425){q=Math.sqrt(-2*Math.log(p));x=(((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5])/((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1);}
        else if(p>1-0.02425){q=Math.sqrt(-2*Math.log(1-p));x=-(((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5])/((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1);}
        else{q=p-0.5;r=q*q;x=(((((a[0]*r+a[1])*r+a[2])*r+a[3])*r+a[4])*r+a[5])*q/(((((b[0]*r+b[1])*r+b[2])*r+b[3])*r+b[4])*r+1);}
        double e=0.5*erfc(-x/Math.sqrt(2))-p,u=e*Math.sqrt(2*Math.PI)*Math.exp(x*x/2);
        return x-u/(1+x*u/2);
    }
    /** Complementary error function (Numerical Recipes erfcc, relative error < 1.2e-7), used only to refine zQuantile. */
    static double erfc(double x){
        double z=Math.abs(x),t=1/(1+0.5*z);
        double r=t*Math.exp(-z*z-1.26551223+t*(1.00002368+t*(0.37409196+t*(0.09678418+t*(-0.18628806+t*(0.27886807+t*(-1.13520398+t*(1.48851587+t*(-0.82215223+t*0.17087277)))))))));
        return x>=0?r:2-r;
    }
    static double lnGamma(double x){
        double[] g={76.18009172947146,-86.50532032941677,24.01409824083091,-1.231739572450155,0.1208650973866179e-2,-0.5395239384953e-5};
        double y=x,t=x+5.5;t-=(x+0.5)*Math.log(t);double s=1.000000000190015;
        for(double v:g)s+=v/++y;
        return -t+Math.log(2.5066282746310005*s/x);
    }
    /** Regularized incomplete beta I_x(a,b) by Lentz's continued fraction. */
    static double betaI(double a,double b,double x){
        if(x<=0)return 0;if(x>=1)return 1;
        double front=Math.exp(lnGamma(a+b)-lnGamma(a)-lnGamma(b)+a*Math.log(x)+b*Math.log(1-x));
        if(x>(a+1)/(a+b+2))return 1-betaI(b,a,1-x);
        double f=1,c=1,d=1-(a+b)*x/(a+1);if(Math.abs(d)<1e-300)d=1e-300;d=1/d;f=d;
        for(int m=1;m<=300;m++){
            double num=m*(b-m)*x/((a+2*m-1)*(a+2*m));
            d=1+num*d;if(Math.abs(d)<1e-300)d=1e-300;c=1+num/c;if(Math.abs(c)<1e-300)c=1e-300;d=1/d;f*=d*c;
            num=-(a+m)*(a+b+m)*x/((a+2*m)*(a+2*m+1));
            d=1+num*d;if(Math.abs(d)<1e-300)d=1e-300;c=1+num/c;if(Math.abs(c)<1e-300)c=1e-300;d=1/d;double del=d*c;f*=del;
            if(Math.abs(del-1)<1e-14)break;
        }
        return front*f/a;
    }
    /** Student t cumulative distribution. */
    static double tCdf(double t,double df){
        double x=df/(df+t*t),tail=0.5*betaI(df/2,0.5,x);
        return t>=0?1-tail:tail;
    }
    /** Student t quantile by bisection on the CDF (to 1e-10). */
    static double tQuantile(double p,double df){
        double lo=-1e3,hi=1e3;
        for(int i=0;i<200;i++){double mid=(lo+hi)/2;if(tCdf(mid,df)<p)lo=mid;else hi=mid;if(hi-lo<1e-10)break;}
        return (lo+hi)/2;
    }
    /** Sample quantile, type 7 (linear interpolation between order statistics, as R and NumPy default). */
    static double quantile(double[] sorted,double p){
        int n=sorted.length;if(n==0)return Double.NaN;
        double h=(n-1)*p;int lo=(int)Math.floor(h);int hi=Math.min(n-1,lo+1);
        return sorted[lo]+(h-lo)*(sorted[hi]-sorted[lo]);
    }
    /** Distribution-free confidence interval for a quantile from order statistics (exact binomial coverage ≥ conf);
     *  null when there are too few samples to reach the coverage. */
    static double[] quantileCi(double[] sorted,double p,double conf){
        int n=sorted.length;if(n<2)return null;
        double a=(1-conf)/2;
        double[] cdf=new double[n+1];   // cdf[k] = P(B <= k), B ~ Binomial(n,p)
        double lp=Math.log(p),lq=Math.log1p(-p),acc=0;
        for(int k=0;k<=n;k++){
            double lpmf=lnGamma(n+1)-lnGamma(k+1)-lnGamma(n-k+1)+k*lp+(n-k)*lq;
            acc+=Math.exp(lpmf);cdf[k]=Math.min(1,acc);
        }
        // Interval [x_(l), x_(u)] (1-based) covers the quantile with probability P(l <= B < u) = cdf[u-1]-cdf[l-1].
        int l=0;for(int k=1;k<=n;k++)if(cdf[k-1]<=a)l=k;
        int u=0;for(int k=n;k>=1;k--)if(1-cdf[k-1]<=a)u=k;
        if(l<1||u<1||u>n||l>=u)return null;
        double cover=cdf[u-1]-cdf[l-1];
        if(cover<conf-1e-12)return null;
        return new double[]{sorted[l-1],sorted[u-1],cover};
    }
    /** Wilson score interval for a proportion. */
    static double[] wilson(int k,int n,double conf){
        if(n<=0)return new double[]{0,1};
        double z=zQuantile(1-(1-conf)/2),ph=(double)k/n,z2=z*z;
        double centre=(ph+z2/(2*n))/(1+z2/n),half=z*Math.sqrt(ph*(1-ph)/n+z2/(4.0*n*n))/(1+z2/n);
        return new double[]{Math.max(0,centre-half),Math.min(1,centre+half)};
    }
    /** Mean, SD, extremes, P5/P50/P95 with order-statistic CIs, and the t interval for the mean. */
    static Map<String,Object> summary(List<Double> values,double conf){
        double[] v=values.stream().filter(x->x!=null&&Double.isFinite(x)).mapToDouble(Double::doubleValue).sorted().toArray();
        int n=v.length;
        var out=new LinkedHashMap<String,Object>();
        out.put("n",n);
        if(n==0)return out;
        double mean=0;for(double x:v)mean+=x;mean/=n;
        double ss=0;for(double x:v)ss+=(x-mean)*(x-mean);
        double sd=n>1?Math.sqrt(ss/(n-1)):0;
        out.put("mean",mean);out.put("sd",sd);out.put("min",v[0]);out.put("max",v[n-1]);
        if(n>1){double h=tQuantile(1-(1-conf)/2,n-1)*sd/Math.sqrt(n);out.put("meanCi",new double[]{mean-h,mean+h});}
        for(double p:new double[]{0.05,0.5,0.95}){
            String k="p"+Math.round(p*100);
            out.put(k,quantile(v,p));
            var ci=quantileCi(v,p,conf);
            out.put(k+"Ci",ci==null?null:new double[]{ci[0],ci[1]});
        }
        return out;
    }
    /** Mean landing point, covariance, and the 1-sigma and conf-level ellipses (bivariate normal assumption). */
    static Map<String,Object> ellipse(List<double[]> points,double conf){
        int n=points.size();
        if(n<3)return null;
        double me=0,mn=0;for(var p:points){me+=p[0];mn+=p[1];}me/=n;mn/=n;
        double see=0,snn=0,sen=0;
        for(var p:points){double de=p[0]-me,dn=p[1]-mn;see+=de*de;snn+=dn*dn;sen+=de*dn;}
        see/=n-1;snn/=n-1;sen/=n-1;
        double tr=see+snn,det=see*snn-sen*sen,disc=Math.sqrt(Math.max(0,tr*tr/4-det));
        double l1=tr/2+disc,l2=Math.max(0,tr/2-disc);
        double angle=Math.toDegrees(Math.atan2(l1-see,sen==0?1e-300:sen));
        if(Math.abs(sen)<1e-12)angle=see>=snn?0:90;
        double k=Math.sqrt(-2*Math.log(1-conf));   // chi-square, 2 degrees of freedom
        return Engine.map("center",new double[]{me,mn},"cov",new double[]{see,sen,snn},"angle",angle,
            "a1",Math.sqrt(l1),"b1",Math.sqrt(l2),"a",k*Math.sqrt(l1),"b",k*Math.sqrt(l2),"scale",k,"n",n);
    }

    /** Validation: coverage of the interval methods on synthetic data with known answers (normal and skewed samples). */
    static Map<String,Object> coverage(long seed,int trials){
        var r=new SplittableRandom(seed);
        int tHit=0,tHitSkew=0,medHit=0,p95Hit=0,p95Given=0,wHit=0;
        double conf=0.95;
        double trueP95=1.6448536269514722;           // N(0,1)
        double trueSkewMean=1.0;                       // Exp(1)
        for(int i=0;i<trials;i++){
            var v=new ArrayList<Double>();var e=new ArrayList<Double>();
            for(int k=0;k<30;k++){v.add(r.nextGaussian());e.add(-Math.log(1-r.nextDouble()));}
            var s=summary(v,conf);double[] ci=(double[])s.get("meanCi");if(ci[0]<=0&&0<=ci[1])tHit++;
            var se=summary(e,conf);double[] ce=(double[])se.get("meanCi");if(ce[0]<=trueSkewMean&&trueSkewMean<=ce[1])tHitSkew++;
            double[] m=(double[])s.get("p50Ci");if(m!=null&&m[0]<=0&&0<=m[1])medHit++;
            var big=new ArrayList<Double>();for(int k=0;k<200;k++)big.add(r.nextGaussian());
            double[] q=(double[])summary(big,conf).get("p95Ci");if(q!=null){p95Given++;if(q[0]<=trueP95&&trueP95<=q[1])p95Hit++;}
            int hits=0;for(int k=0;k<50;k++)if(r.nextDouble()<0.1)hits++;
            double[] w=wilson(hits,50,conf);if(w[0]<=0.1&&0.1<=w[1])wHit++;
        }
        return Engine.map("trials",trials,"meanNormal",(double)tHit/trials,"meanSkewed",(double)tHitSkew/trials,"median",(double)medHit/trials,
            "p95",p95Given>0?(double)p95Hit/p95Given:Double.NaN,"wilson",(double)wHit/trials);
    }
}
