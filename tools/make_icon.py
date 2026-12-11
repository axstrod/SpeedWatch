from PIL import Image, ImageDraw, ImageFilter
import math
S=4096
img=Image.new('RGB',(S,S))
d=ImageDraw.Draw(img)
# vertical gradient background
for y in range(S):
    t=y/S
    c=(int(28-14*t),int(30-16*t),int(36-18*t))
    d.line([(0,y),(S,y)],fill=c)
amber=(255,170,30)
cx,cy=S/2,S*0.54
R=S*0.36
# glow layer
glow=Image.new('RGB',(S,S),(0,0,0)); g=ImageDraw.Draw(glow)
box=[cx-R,cy-R,cx+R,cy+R]
g.arc(box,start=135,end=405,fill=amber,width=int(S*0.06))
glow=glow.filter(ImageFilter.GaussianBlur(S*0.03))
img=Image.blend(img,Image.composite(glow,img,glow.convert('L')),0.55)
d=ImageDraw.Draw(img)
# gauge track
d.arc(box,start=135,end=405,fill=(60,62,70),width=int(S*0.05))
d.arc(box,start=135,end=330,fill=amber,width=int(S*0.05))
# ticks
for i in range(11):
    a=math.radians(135+27*i)
    r1=R*0.80; r2=R*(0.68 if i%5==0 else 0.73)
    d.line([(cx+r1*math.cos(a),cy+r1*math.sin(a)),(cx+r2*math.cos(a),cy+r2*math.sin(a))],fill=(230,230,235),width=int(S*(0.018 if i%5==0 else 0.011)))
# winding road ribbon (S curve) from bottom to centre
pts=[]
for k in range(200):
    t=k/199
    y=cy+R*1.05 - t*R*1.05
    x=cx+math.sin(t*math.pi*2.0)*R*0.28*(1-t*0.6)
    pts.append((x,y))
w0=S*0.11
def poly(extra):
    L=[];Rr=[]
    for k in range(len(pts)):
        t=k/199; w=(w0*(1-t*0.75)+extra)/2
        p0=pts[max(k-1,0)]; p1=pts[min(k+1,len(pts)-1)]
        dx,dy=p1[0]-p0[0],p1[1]-p0[1]; n=math.hypot(dx,dy) or 1
        nx,ny=-dy/n,dx/n
        L.append((pts[k][0]+nx*w,pts[k][1]+ny*w)); Rr.append((pts[k][0]-nx*w,pts[k][1]-ny*w))
    return L+Rr[::-1]
d.polygon(poly(S*0.02),fill=(18,18,22))
d.polygon(poly(0),fill=(70,72,80))
for k in range(0,len(pts)-1,12):
    t=k/199
    d.line([pts[k],pts[min(k+6,len(pts)-1)]],fill=amber,width=max(8,int(S*0.012*(1-t*0.7))))
# needle
a=math.radians(330)
nl=R*0.78
d.line([(cx,cy),(cx+nl*math.cos(a),cy+nl*math.sin(a))],fill=(255,80,60),width=int(S*0.022))
d.ellipse([cx-S*0.035,cy-S*0.035,cx+S*0.035,cy+S*0.035],fill=(240,240,245))
img=img.resize((1024,1024),Image.LANCZOS)
img.save('AppIcon.png')
