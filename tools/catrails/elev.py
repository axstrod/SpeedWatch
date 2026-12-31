"""Sample USGS 3DEP 1/3 arc-second along each trail every 15 m. One worker per degree tile."""
import pickle,math,sys,os,urllib.request,collections as C,time
import numpy as np,rasterio
from concurrent.futures import ProcessPoolExecutor
from pyproj import Transformer
W='/home/user/work/';inv=Transformer.from_crs(3310,4326,always_xy=True)
import hashlib
def tile(a):
    k,pts=a;f=W+f'dem/{k}-{hashlib.md5(pts.tobytes()).hexdigest()[:10]}.npz'
    if os.path.exists(f):
        z=np.load(f)
        if len(z['e'])==len(pts): return k,z['e']
    p=W+f'dem/{k}.tif'
    for n in range(0 if os.path.exists(p) else 5):
        r=os.system(f'curl -sf --retry 3 -o {p}.part https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/13/TIFF/current/{k}/USGS_13_{k}.tif && mv {p}.part {p}')
        if r==0: break
    else:
        if not os.path.exists(p): return k,np.full(len(pts),np.nan)
    with rasterio.open(p) as d:
        A=d.read(1);t=~d.transform;c=t.a*pts[:,0]+t.c-.5;r=t.e*pts[:,1]+t.f-.5
        c=np.clip(c,0,A.shape[1]-1.001);r=np.clip(r,0,A.shape[0]-1.001);c0=c.astype(int);r0=r.astype(int);fc=c-c0;fr=r-r0
        e=(A[r0,c0]*(1-fc)+A[r0,c0+1]*fc)*(1-fr)+(A[r0+1,c0]*(1-fc)+A[r0+1,c0+1]*fc)*fr
    e=np.where(e<-500,np.nan,e).astype('f4');np.savez(f,e=e);return k,e
if __name__=='__main__':
    os.makedirs(W+'dem',exist_ok=True);T=pickle.load(open(W+'out/stage2.pkl','rb'));xy=[];idx=[]
    for i,t in enumerate(T):
        t['samp']=[]
        for p in t['parts']:
            n=max(2,int(p.length/15)+1);s=np.linspace(0,p.length,n)
            q=np.array([p.interpolate(x).coords[0][:2] for x in s]);t['samp'].append((s,q,len(xy),n));xy.extend(map(tuple,q))
    xy=np.array(xy);lon,lat=inv.transform(xy[:,0],xy[:,1]);P=np.column_stack([lon,lat]);print(len(P),flush=True)
    key=np.array([f'n{int(math.floor(b))+1:02d}w{int(math.ceil(-a)):03d}' for a,b in P]);E=np.full(len(P),np.nan)
    jobs=[(k,P[key==k]) for k in np.unique(key)];print(len(jobs),'tiles',flush=True);t0=time.time()
    with ProcessPoolExecutor(6) as ex:
        for k,e in ex.map(tile,jobs): E[key==k]=e;print(k,len(e),int(np.isnan(e).sum()),round(time.time()-t0),flush=True)
    for t in T: t['samp']=[(s,q,E[a:a+n]) for s,q,a,n in t['samp']]
    pickle.dump(T,open(W+'out/stage3.pkl','wb'))
