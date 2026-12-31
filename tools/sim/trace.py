import numpy as np, sys
from PIL import Image,ImageDraw
P=[(700,290),(725,255),(760,238),(790,255),(810,300),(840,370),(875,430),(910,510),(950,590),(990,660),(1030,685),(1080,690),(1150,675),(1200,660),(1295,625),(1400,590),(1450,593),(1500,620),(1540,670),(1562,740),(1568,800),(1563,870),(1565,940),(1585,985),(1630,1005),(1665,1030),(1670,1070),(1655,1130),(1640,1190),(1637,1250),(1630,1350),(1635,1450),(1637,1550),(1630,1650),(1615,1730),(1590,1820),(1550,1895),(1510,1935),(1440,1955),(1340,1975),(1200,1995),(1050,2025),(940,2042),(880,2035),(830,2010),(800,1965),(790,1910),(797,1850),(822,1770),(850,1680),(880,1590),(900,1490),(907,1380),(900,1250),(890,1160),(860,1110),(800,1078),(700,1058),(600,1030),(500,1020),(450,1013),(400,1025),(368,1065),(355,1120),(350,1200),(355,1300),(375,1370),(382,1430),(360,1475),(310,1495),(255,1475),(235,1420),(233,1350),(235,1250),(237,1150),(245,1100),(260,1020),(290,940),(325,870),(355,800),(388,740),(445,660),(490,600),(560,500),(635,400)]
P=np.array(P[::-1],float)
def dense(P,step=6):
    n=len(P);out=[]
    for i in range(n):
        a,b,c,d=(P[(i+k)%n] for k in(-1,0,1,2));m=max(2,int(np.hypot(*(c-b))/step))
        for t in np.arange(m)/m: out.append(.5*((2*b)+(c-a)*t+(2*a-5*b+4*c-d)*t*t+(3*b-a-3*c+d)*t**3))
    return np.array(out)
def smooth(Q,s):
    n=len(Q);k=np.fft.fftfreq(n)*2*np.pi;g=np.exp(-(k*s)**2/2)
    return np.stack([np.fft.ifft(np.fft.fft(Q[:,i])*g).real for i in(0,1)],1)
def resample(Q,step):
    R=np.vstack([Q,Q[:1]]);d=np.r_[0,np.cumsum(np.hypot(*np.diff(R,axis=0).T))];m=int(d[-1]/step);t=np.arange(m)*d[-1]/m
    return np.stack([np.interp(t,d,R[:,i]) for i in(0,1)],1),d[-1]
im=Image.open('hi.jpg').convert('RGB');A=np.asarray(im).astype(float)
from scipy.ndimage import gaussian_filter as G
A=np.stack([G(A[...,i],1.5) for i in range(3)],2)
warm=A[...,0]-A[...,2]   # dirt is warm, asphalt is neutral
Q,_=resample(dense(P),6)
def bil(x,y):
    x=np.clip(x,0,A.shape[1]-1).astype(int);y=np.clip(y,0,A.shape[0]-1).astype(int);return warm[y,x]
off=np.arange(-26,27)
for it in range(4):
    T=np.roll(Q,-1,0)-np.roll(Q,1,0);T/=np.hypot(*T.T)[:,None];N=np.stack([-T[:,1],T[:,0]],1)
    S=np.stack([bil(Q[:,0]+N[:,0]*o,Q[:,1]+N[:,1]*o) for o in off],1)
    # average along the track, then best 24px window: neutral inside, warm just outside
    S=np.stack([G(S[:,j],2,mode='wrap') for j in range(S.shape[1])],1)
    best=np.zeros(len(Q));w=12
    R=14-4*min(it,2)
    for i in range(len(Q)):
        c=[(S[i][abs(off-o)<=w].mean()-.5*(np.mean(S[i][abs(off-o-w-3)<=2]) if o+w+5<=26 else 0)-.5*(np.mean(S[i][abs(off-o+w+3)<=2]) if o-w-5>=-26 else 0)+.06*abs(o),o) for o in range(-R,R+1)]
        best[i]=min(c)[1]
    # paddock side of the straight has asphalt both sides: leave as traced
    paved=((Q[:,0]>380)&(Q[:,0]<700)&(Q[:,1]<745)); best[paved]=0
    Q=smooth(Q+N*best[:,None]*.7,2.2);Q,L=resample(Q,6)
mpp=1224.515/1800*np.cos(np.radians(36.58445))
print('length m',L*mpp,len(Q));np.save('Q.npy',Q)
k=3
def view(box,name):
    c=im.crop(box);c=c.resize((c.width*2,c.height*2));d=ImageDraw.Draw(c)
    q=[((x-box[0])*2,(y-box[1])*2) for x,y in np.vstack([Q,Q[:1]])];d.line(q,fill=(255,0,255),width=2);c.save(name)
view((180,700,680,1540),'v1.png');view((360,180,1000,760),'v2.png');view((900,480,1720,1220),'v3.png');view((740,1000,1000,2080),'v4.png');view((900,1200,1720,2080),'v5.png')
