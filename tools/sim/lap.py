import re,json,numpy as np
src=open('trace.py').read().split("k=3\n")[0]
exec(src)
Q=smooth(Q,2.5)
cphi=np.cos(np.radians(36.58445)); mpp=1224.515/1800*cphi
W,H=im.size
XY=(Q-np.array([W/2,H/2]))*mpp           # x east, z south, ground metres
XY=np.stack([XY[:,0],XY[:,1]],1)
i0=np.argmin(np.hypot(*(Q-np.array([560,500])).T)); XY=np.roll(XY,-i0,0)
XY,L=resample(XY,2.0); n=len(XY); ds=L/n
def curv(P):
    a=np.roll(P,-1,0)-P; h=np.unwrap(np.arctan2(a[:,1],a[:,0])); d=(np.roll(h,-1)-h); d=(d+np.pi)%(2*np.pi)-np.pi
    return d/ds
k=smooth(np.stack([curv(XY)]*2,1),4)[:,0]
g=9.81; v=np.minimum(np.sqrt(1.15*g/np.maximum(np.abs(k),1e-5)),66)
for _ in range(3):
    for i in range(2*n):                 # power-limited acceleration
        j=i%n; a=min(.55*g,330/max(v[j],8)*1.0-0.0009*v[j]**2); v[(j+1)%n]=min(v[(j+1)%n],np.sqrt(v[j]**2+2*max(a,.05)*ds))
    for i in range(2*n,0,-1):
        j=i%n; v[j-1]=min(v[j-1],np.sqrt(v[j]**2+2*1.05*g*ds))
v=smooth(np.stack([v]*2,1),5)[:,0]
t=np.r_[0,np.cumsum(ds/v)]; T=round(t[-1],1); t*=T/t[-1]; m=int(round(T*10)); tt=np.arange(m)/10
s=np.interp(tt,t,np.arange(n+1)*ds); R=np.vstack([XY,XY[:1]]); ss=np.arange(n+1)*ds
x=np.interp(s,ss,R[:,0]);z=np.interp(s,ss,R[:,1])
sp=np.hypot(np.roll(x,-1)-np.roll(x,1),np.roll(z,-1)-np.roll(z,1))/.2
ac=(np.roll(sp,-1)-np.roll(sp,1))/.2; ac=smooth(np.stack([ac]*2,1),1.5)[:,0]
gas=np.clip((ac+.5)/(.72*np.minimum(.55*g,330/np.maximum(sp,20))),0,1);gas[ac<-1]=0;brake=np.clip(-(ac+1)/9.5,0,1)
R=6378137; bb=[-13554172.143396355,4380586.155675247,-13552947.628997628,4382097.256289567]
cx=(bb[0]+bb[2])/2; cy=(bb[1]+bb[3])/2
lng=np.degrees(cx/R);lat=np.degrees(2*np.arctan(np.exp(cy/R))-np.pi/2)
out={"note":"One made-up lap at ten points a second: x east, z south (meters from origin), mph, throttle, brake. Traced from USGS/USDA NAIP aerial imagery (public domain).","origin":[round(lat,6),round(lng,6)],"points":[[round(a,1),round(b,1),round(c*2.23694,1),round(d,2),round(e,2)] for a,b,c,d,e in zip(x,z,sp,gas,brake)]}
json.dump(out,open('sim.demo.json','w'),separators=(',',':'))
print('L',L,'T',T,'mph',sp.min()*2.237,sp.max()*2.237,'full gas',(gas>.95).mean(),'brake',(brake>.05).mean(),lat,lng)
from PIL import Image,ImageDraw
c=im.copy();d=ImageDraw.Draw(c);px=np.stack([x,z],1)/mpp+np.array([W/2,H/2])
for i in range(m):
    f=(sp[i]-sp.min())/(sp.max()-sp.min());d.line([tuple(px[i]),tuple(px[(i+1)%m])],fill=(int(255*min(1,2-2*f)),int(255*min(1,2*f)),60),width=6)
c.resize((900,1110)).save('lap.jpg')  # look at this one
