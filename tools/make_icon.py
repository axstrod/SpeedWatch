import math, numpy as np
from PIL import Image, ImageDraw, ImageFilter
S=3072; rng=np.random.default_rng(7)
H=S*0.47  # horizon y
# sky: deep navy to warm dusk at horizon
y=np.linspace(0,1,S)[:,None]
top=np.array([10,12,26]); mid=np.array([34,30,62]); hz=np.array([150,80,70])
t=np.clip(y/(H/S),0,1)
sky=np.where(t<0.75, top+(mid-top)*(t/0.75), mid+(hz-mid)*((t-0.75)/0.25))
img=np.broadcast_to(sky[:,None,:],(S,S,3)).copy()
ground=np.array([16,20,18])
img[int(H):]=(ground+np.linspace(0,1,S-int(H))[:,None]*np.array([6,10,6]))[:,None,:]
im=Image.fromarray(img.astype(np.uint8))
d=ImageDraw.Draw(im)
# sun glow (radial, additive)
xx=np.arange(S)[None,:]; yy0=np.arange(S)[:,None]
g=np.exp(-(((xx-S/2)/(S*0.30))**2+((yy0-H)/(S*0.16))**2))
g=np.where(yy0>H, g*np.exp(-(yy0-H)/(S*0.025))*0.6, g)
arr=np.array(im,dtype=float)+g[:,:,None]*np.array([150,80,20])
im=Image.fromarray(np.clip(arr,0,255).astype(np.uint8))
d=ImageDraw.Draw(im)
# mountains (two layers)
def ridge(base,amp,seed,col):
    r=np.random.default_rng(seed); xs=np.linspace(0,S,240)
    ph=r.random(4)*6
    h=0.5+0.25*np.sin(xs/S*5+ph[0])+0.15*np.sin(xs/S*13+ph[1])+0.07*np.sin(xs/S*31+ph[2])+0.03*np.sin(xs/S*71+ph[3])
    ys=base-amp*h
    d.polygon([(0,H+2)]+list(zip(xs,ys))+[(S,H+2)],fill=col)
ridge(H-S*0.02,S*0.10,3,(38,32,52))
ridge(H+2,S*0.05,9,(22,22,30))
# road geometry in perspective
cx=S/2; K=S*0.53; W=S*0.42
ds=np.linspace(1.0,30,1400)
def lat(dd): return 0.55*np.sin(dd*0.42-0.3)*np.minimum(1,dd/2.5)
X=cx+(lat(ds)*S*0.9)/ds; Y=H+K/ds; Wd=W/ds
# tangent normal in screen space
dx=np.gradient(X); dy=np.gradient(Y); n=np.hypot(dx,dy); nx=-dy/n; ny=dx/n
def band(o1,o2):   # offsets as fraction of half width (-1..1)
    L=[(X[i]+nx[i]*Wd[i]*o1/2*2, Y[i]+ny[i]*Wd[i]*o1/2*2) for i in range(len(ds))]
    R=[(X[i]+nx[i]*Wd[i]*o2/2*2, Y[i]+ny[i]*Wd[i]*o2/2*2) for i in range(len(ds))]
    return L+R[::-1]
# horizontal offsets are better than normal offsets for perspective roads
def hband(o1,o2,i0=0,i1=None):
    i1=i1 or len(ds)
    L=[(X[i]+Wd[i]*o1, Y[i]) for i in range(i0,i1)]
    R=[(X[i]+Wd[i]*o2, Y[i]) for i in range(i0,i1)]
    return L+R[::-1]
# shoulder / dirt
d.polygon(hband(-0.72,0.72),fill=(58,52,44))
# asphalt with texture
mask=Image.new('L',(S,S),0); ImageDraw.Draw(mask).polygon(hband(-0.6,0.6),fill=255)
noise=rng.normal(0,1,(S//2,S//2)); 
asp=np.clip(52+noise*9,0,255).astype(np.uint8)
asp=Image.fromarray(asp).resize((S,S),Image.BILINEAR)
# darken with distance (fog) and tint to horizon
yy=np.linspace(0,1,S)[:,None]
shade=np.clip((yy*S-H)/(S-H),0,1)
a=np.array(asp,dtype=float)[:,:,None]*np.array([0.95,0.97,1.05])
fogc=np.array([120,90,80])
f=(1-shade)**3
a=a*(1-f*0.85)+fogc*f*0.85
# light falloff: brighter near viewer centre
asphalt=Image.fromarray(np.clip(a,0,255).astype(np.uint8))
im.paste(asphalt,(0,0),mask)
d=ImageDraw.Draw(im)
# white edge lines
for o in (-0.56,0.52):
    d.polygon(hband(o,o+0.04),fill=(232,232,226))
# yellow centre dashes: world dash length in d units
dash=0.55; gap=0.55
i=0; pos=ds[0]
yellow=(255,196,40)
while pos<ds[-1]:
    i0=np.searchsorted(ds,pos); i1=np.searchsorted(ds,pos+dash)
    if i1-i0>=2: d.polygon(hband(-0.025,0.025,i0,i1),fill=yellow)
    pos+=dash+gap
# vignette (numpy radial)
rr=np.hypot((np.arange(S)[None,:]-S/2)/(S*0.5),(np.arange(S)[:,None]-S*0.5)/(S*0.5))
vf=np.clip(1-0.55*np.clip(rr-0.55,0,1)**1.4,0,1)
im=Image.fromarray((np.array(im,dtype=float)*vf[:,:,None]).astype(np.uint8))
d=ImageDraw.Draw(im)
# gauge arc around the top
amber=(255,170,30); R=S*0.40; gy=S*0.47
box=[cx-R,gy-R,cx+R,gy+R]
gl=Image.new('RGB',(S,S),(0,0,0)); ImageDraw.Draw(gl).arc(box,150,390,fill=amber,width=int(S*0.035))
gl=gl.filter(ImageFilter.GaussianBlur(S*0.02))
d=ImageDraw.Draw(im)
d.arc(box,150,390,fill=(70,70,80),width=int(S*0.028))
d.arc(box,150,330,fill=amber,width=int(S*0.028))
for k in range(9):
    an=math.radians(150+30*k); r1=R*0.90; r2=R*(0.80 if k%2==0 else 0.85)
    d.line([(cx+r1*math.cos(an),gy+r1*math.sin(an)),(cx+r2*math.cos(an),gy+r2*math.sin(an))],fill=(240,240,240),width=int(S*(0.012 if k%2==0 else 0.007)))
im.resize((1024,1024),Image.LANCZOS).save('AppIcon2.png')
