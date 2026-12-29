"""Axisymmetric body-only drag with SU2 (RANS, Spalart-Allmaras, fully turbulent, smooth adiabatic wall).

Writes a structured mesh of quads around a body of revolution with a flat base, and the SU2 settings for it.
x runs along the body from the nose, y is the radius. The body is given as a function radius(x) and a length."""
import math

def cluster(n,first,last=None):
    """n intervals over 0..1 starting with one of size first (and, if given, ending with one of size last)."""
    if last is None:
        lo,hi=1e-9,5.0                                   # geometric growth: find the ratio
        f=lambda g:first*(math.expm1(n*math.log1p(g))/g)
        if first*n>=1:return [i/n for i in range(n+1)]
        for _ in range(200):
            g=(lo+hi)/2
            if f(g)<1:lo=g
            else:hi=g
        s=[0.0];d=first
        for _ in range(n):s.append(s[-1]+d);d*=1+g
        return [v/s[-1] for v in s]
    # Vinokur's two-sided stretching
    a=math.sqrt(last/first);b=1/(n*math.sqrt(first*last))
    if b<=1.0001:return [i/n for i in range(n+1)]
    lo,hi=1e-6,60.0
    for _ in range(200):
        d=(lo+hi)/2
        if math.sinh(d)/d<b:lo=d
        else:hi=d
    out=[]
    for i in range(n+1):
        u=0.5*(1+math.tanh(d*(i/n-0.5))/math.tanh(d/2));out.append(u/(a+(1-a)*u))
    return out

def span(a,b,n,first,last=None):
    """n intervals from a to b with the first (and last) size given in the units of a and b."""
    w=b-a;return [a+w*s for s in cluster(n,first/w,None if last is None else last/w)]

def mesh(path,radius,length,wall,scale=1.0,front=0.3,back=2.0,top=1.3,sting=0.0):
    """Mesh in units of the body length used by the caller. wall = height of the first cell. scale = cells per direction.
    sting = radius of a straight support rod behind the base, as in a wind tunnel (0: none)."""
    k=lambda n:max(4,round(n*scale))
    rb=radius(length)
    fine=1e-3/scale;edge=2.5e-4/scale
    xs=[-v for v in reversed(span(0,front,k(28),fine))]             # nose at the end
    nose=len(xs)-1
    xs+=span(0,length,k(130),fine,edge)[1:];base=len(xs)-1
    xs+=span(length,length+back,k(90),edge)[1:]
    # The thin cells of the wall open up smoothly away from it, or needle-thin cells in the wake never settle.
    wide=2e-3/scale
    def height(x):
        away=(x-length)/1.0 if x>length else -x/front if x<0 else 0
        return wall*math.exp(min(1,away)*math.log(wide/wall))
    ups=[span(0,1,k(90),height(x)/top) for x in xs]                # 0 at the body, 1 at the outer edge
    def inner(x):                                                  # axis to the base's edge
        gap=rb-sting;c=[rb-v for v in reversed(span(0,gap,k(44),min(height(x)*2,gap/k(44)),wall if sting else gap/k(14)))]
        c[0]=sting;c[-1]=rb;return c
    P=[];main={};wake={}
    for i,x in enumerate(xs):
        r=radius(x) if nose<=i<=base else (0.0 if i<nose else rb)
        if i==nose:r=0.0
        for j,s in enumerate(ups[i]):main[i,j]=len(P);P.append((x,r+(top-r)*s))
    for i in range(base,len(xs)):
        core=inner(xs[i])
        for j,y in enumerate(core[:-1]):wake[i,j]=len(P);P.append((xs[i],y))
        wake[i,len(core)-1]=main[i,0]
    Q=[];M=dict(axis=[],body=[],base=[],inflow=[],outer=[],outflow=[])
    if sting:M['sting']=[]
    nx,ny,nc=len(xs)-1,len(ups[0])-1,len(core)-1
    for i in range(nx):
        for j in range(ny):Q.append((main[i,j],main[i+1,j],main[i+1,j+1],main[i,j+1]))
        M['outer'].append((main[i,ny],main[i+1,ny]))
        if i<nose:M['axis'].append((main[i,0],main[i+1,0]))
        elif i<base:M['body'].append((main[i,0],main[i+1,0]))
    for i in range(base,nx):
        for j in range(nc):Q.append((wake[i,j],wake[i+1,j],wake[i+1,j+1],wake[i,j+1]))
        M['sting' if sting else 'axis'].append((wake[i,0],wake[i+1,0]))
    for j in range(ny):M['inflow'].append((main[0,j],main[0,j+1]));M['outflow'].append((main[nx,j],main[nx,j+1]))
    for j in range(nc):M['base'].append((wake[base,j],wake[base,j+1]));M['outflow'].append((wake[nx,j],wake[nx,j+1]))
    for q in Q:
        A=sum(P[q[a]][0]*P[q[(a+1)%4]][1]-P[q[(a+1)%4]][0]*P[q[a]][1] for a in range(4))
        assert A>0,('cell turned inside out',[P[a] for a in q])
    with open(path,'w') as f:
        f.write(f'NDIME= 2\nNELEM= {len(Q)}\n');f.writelines(f'9 {a} {b} {c} {d} {n}\n' for n,(a,b,c,d) in enumerate(Q))
        f.write(f'NPOIN= {len(P)}\n');f.writelines(f'{x:.16g} {y:.16g} {n}\n' for n,(x,y) in enumerate(P))
        f.write(f'NMARK= {len(M)}\n')
        for name,e in M.items():f.write(f'MARKER_TAG= {name}\nMARKER_ELEMS= {len(e)}\n');f.writelines(f'3 {a} {b}\n' for a,b in e)
    return len(Q)

def settings(path,mach,reynolds,length,area,temperature,iterations,cfl=50,restart=False,sting=False,extra=''):
    """SU2 settings. reynolds is per body length given."""
    open(path,'w').write(f"""SOLVER= RANS
KIND_TURB_MODEL= SA
MATH_PROBLEM= DIRECT
AXISYMMETRIC= YES
RESTART_SOL= {'YES' if restart else 'NO'}
MACH_NUMBER= {mach}
AOA= 0.0
INIT_OPTION= REYNOLDS
FREESTREAM_OPTION= TEMPERATURE_FS
FREESTREAM_TEMPERATURE= {temperature}
REYNOLDS_NUMBER= {reynolds}
REYNOLDS_LENGTH= {length}
REF_LENGTH= {length}
REF_AREA= {area:.12g}
REF_DIMENSIONALIZATION= FREESTREAM_VEL_EQ_MACH
FLUID_MODEL= STANDARD_AIR
VISCOSITY_MODEL= SUTHERLAND
MARKER_HEATFLUX= ( body, 0.0, base, 0.0{', sting, 0.0' if sting else ''} )
MARKER_SYM= ( axis )
MARKER_FAR= ( inflow, outer )
MARKER_SUPERSONIC_OUTLET= ( outflow )
MARKER_PLOTTING= ( body, base )
MARKER_MONITORING= ( body, base )
NUM_METHOD_GRAD= WEIGHTED_LEAST_SQUARES
CONV_NUM_METHOD_FLOW= ROE
MUSCL_FLOW= YES
SLOPE_LIMITER_FLOW= VENKATAKRISHNAN
VENKAT_LIMITER_COEFF= 0.05
CONV_NUM_METHOD_TURB= SCALAR_UPWIND
MUSCL_TURB= NO
TIME_DISCRE_FLOW= EULER_IMPLICIT
TIME_DISCRE_TURB= EULER_IMPLICIT
CFL_NUMBER= {cfl}
CFL_ADAPT= NO
LINEAR_SOLVER= FGMRES
LINEAR_SOLVER_PREC= ILU
LINEAR_SOLVER_ERROR= 0.05
LINEAR_SOLVER_ITER= 10
ITER= {iterations}
CONV_FIELD= DRAG
CONV_STARTITER= 500
CONV_CAUCHY_ELEMS= 300
CONV_CAUCHY_EPS= 1E-6
MESH_FILENAME= mesh.su2
SOLUTION_FILENAME= restart_flow
OUTPUT_FILES= ( RESTART, SURFACE_CSV, PARAVIEW )
OUTPUT_WRT_FREQ= 100000
WRT_FORCES_BREAKDOWN= YES
WRT_RESTART_COMPACT= NO
SCREEN_OUTPUT= ( INNER_ITER, WALL_TIME, RMS_DENSITY, RMS_NU_TILDE, DRAG, AVG_CFL )
HISTORY_OUTPUT= ( ITER, RMS_RES, AERO_COEFF, AERO_COEFF_SURF, CFL_NUMBER )
SCREEN_WRT_FREQ_INNER= 50
{extra}""")
