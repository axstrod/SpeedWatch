# Real-place photos (Poly Haven, CC0) -> small files for the Garage 3D view.
# usage: python scenes.py <folder with *_8k.hdr> <out folder>
import bpy,sys,json,numpy as np
from PIL import Image
S={'mountain':('red_hill_curve',.60,[.42,3.2],1.6,60,.2),'rooftop':('rooftop_night',.55,[.5,0],1.6,60,.1),
   'track':('zwartkops_straight_sunset',.60,[.5,0],1.6,100,-.9),'shop':('autoshop_01',.10,[.5,0],1.6,16,0)}
def load(p):
    b=bpy.data.images.load(p); w,h=b.size; a=np.empty(w*h*4,'f4'); b.pixels.foreach_get(a); a=a.reshape(h,w,4)[::-1,:,:3].copy(); bpy.data.images.remove(b); return a
def shrink(a,w):
    k=a.shape[1]//w; return a.reshape(a.shape[0]//k,k,w,k,3).mean((1,3))
def srgb(L): L=np.clip(L,0,1); return np.where(L<.0031308,L*12.92,1.055*L**(1/2.4)-.055)
def save(a,p,q): Image.fromarray((np.clip(a,0,1)*255+.5).astype('uint8')).save(p,quality=q,optimize=True,subsampling=0 if q>85 else 2); 
out={}
for n,(f,look,off,ph,R,ev) in S.items():
    E=load(f'{sys.argv[1]}/{f}_8k.hdr'); o=sys.argv[2]+'/car3d.'+n
    B=E*2**ev; B=srgb((B*(2.51*B+.03))/(B*(2.43*B+.59)+.14))
    h=E.shape[0]; y0,y1=int(h*(.5-13/180)),int(h*(.5+32/180)); y0-=y0%16; y1-=y1%16
    save(B[y0:y1],o+'.band.jpg',82); save(shrink(B,4096),o+'.all.jpg',80)
    L=shrink(E,2048); save(srgb(L),o+'.light.jpg',90)
    l=shrink(E,1024); save((np.log2(np.maximum(l,2**-4))+4)/20,o+'.sun.jpg',90)
    # light directions for the shadows: even over the sphere, plus the brightest spot on its own
    e=shrink(E,512); H,W=e.shape[:2]; v=(np.arange(H)+.5)/H; u=(np.arange(W)+.5)/W; el=(.5-v)*np.pi; az=(u-.5)*2*np.pi
    D=np.stack([np.cos(el)[:,None]*np.cos(az),np.sin(el)[:,None]*np.ones(W),np.cos(el)[:,None]*np.sin(az)],-1); dw=np.cos(el)[:,None]*np.ones(W)*(np.pi/H)*(2*np.pi/W)
    lum=e@[.2126,.7152,.0722]; cap=np.percentile(lum[:H//2],97)*4; hot=lum>cap
    rng=np.random.default_rng(3); dirs=[]
    N=176; i=np.arange(N)+.5; yy=1-2*i/N; r=np.sqrt(1-yy*yy); t=np.pi*(1+5**.5)*i; F=np.stack([r*np.cos(t),yy,r*np.sin(t)],-1)
    soft=np.where(hot[...,None],e*(cap/np.maximum(lum,1e-6))[...,None],e); near=np.argmax(D.reshape(-1,3)@F.T,1)
    P=(soft*dw[...,None]).reshape(-1,3)
    for k in range(N): c=P[near==k].sum(0); dirs.append([*F[k],*c])
    if hot.any():
        X=((e-soft)*dw[...,None]); pw=X.sum(-1).ravel(); tot=X.reshape(-1,3).sum(0); M=48; pick=rng.choice(pw.size,M,p=pw/pw.sum())
        for q in pick: d=D.reshape(-1,3)[q]+rng.normal(0,.012,3); d/=np.linalg.norm(d); dirs.append([*d,*(tot/M)])
    out[n]=dict(look=look,off=off,ph=ph,R=R,ev=ev,y0=y0/h,y1=y1/h,dirs=[[round(float(x),4) for x in d] for d in dirs]); print(n,hot.sum(),len(dirs))
json.dump(out,open(sys.argv[2]+'/car3d.scenes.json','w'),separators=(',',':'))
