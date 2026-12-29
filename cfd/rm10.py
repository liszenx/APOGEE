"""NACA RM-10 body alone: SU2 against the wind-tunnel values of NACA Report 1160.
   rm10.py <point name> <mesh scale> <threads> [iterations] [sting = rod/base diameter]"""
import json,math,os,subprocess,sys,time
from pathlib import Path
root=Path(__file__).resolve().parents[1];sys.path.insert(0,str(root/'cfd'))
import axibody
CUT=0.8133;TOTAL_T=316.0                                   # tunnel air at about 110 F
radius=lambda x:x/7.5*(1-x)                                # basic length 1; the largest radius is 1/30
name,scale,threads=sys.argv[1],float(sys.argv[2]),int(sys.argv[3])
iterations=int(sys.argv[4]) if len(sys.argv)>4 else 4000
sting=float(sys.argv[5]) if len(sys.argv)>5 else 0.0
ref=next(p for p in json.load(open(root/'cfd/reference_rm10.json'))['points'] if p['name']==name)
case=root/(f'build/cfd/{name}_x{scale:g}'+('_sting' if sting else ''));case.mkdir(parents=True,exist_ok=True)
M,R=ref['mach'],ref['reynolds']
wall=0.7*CUT/(R*math.sqrt(0.0025/2))                       # first cell under one wall unit
print('cells',axibody.mesh(case/'mesh.su2',radius,CUT,wall,scale,sting=sting*radius(CUT)))
axibody.settings(case/'case.cfg',M,R,CUT,math.pi/900,TOTAL_T/(1+0.2*M*M),iterations,sting=bool(sting))
t=time.time()
with open(case/'log.txt','w') as log:
    p=subprocess.run([str(root/'.tools/su2/bin/SU2_CFD.exe'),'-t',str(threads),'case.cfg'],cwd=case,stdout=log,stderr=subprocess.STDOUT,env=dict(os.environ,OMP_NUM_THREADS=str(threads)))
print(name,'exit',p.returncode,'%.0f s'%(time.time()-t))
