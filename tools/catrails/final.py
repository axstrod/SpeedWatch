"""Measure trails, tag riding types, apply the hand-checked notes, write the app file."""
import pickle,json,math,re,sys,collections as C,datetime
import numpy as np
from shapely.geometry import LineString
from pyproj import Transformer
W='/home/user/work/';inv=Transformer.from_crs(3310,4326,always_xy=True)
T=pickle.load(open(W+'out/stage3.pkl','rb'));N=json.load(open(W+'scripts/notes.json'))
def enc(pts):
    o=[];pl=pg=0
    for la,lo in pts:
        a,b=round(la*1e5),round(lo*1e5)
        for v in(a-pl,b-pg):
            v=~(v<<1) if v<0 else v<<1
            while v>=0x20: o.append(chr((0x20|(v&0x1f))+63));v>>=5
            o.append(chr(v+63))
        pl,pg=a,b
    return ''.join(o)
def smooth(e,k):
    if len(e)<3: return e
    w=np.ones(k)/k;p=np.pad(e,k//2,mode='edge');return np.convolve(p,w,'valid')[:len(e)]
def hairpins(p):
    """turn-backs: heading swings 135 degrees or more within 45 m, and it really comes back"""
    n=int(p.length/7.5);
    if n<8: return 0
    q=np.array([p.interpolate(i*7.5).coords[0][:2] for i in range(n+1)])
    v=np.diff(q,axis=0);h=np.unwrap(np.arctan2(v[:,1],v[:,0]));k=6;c=0;i=0
    while i+k<len(h):
        if abs(h[i+k]-h[i])>=math.radians(135): c+=1;i+=k+2
        else: i+=1
    return c
MSC={0:1,1:2,2:3,3:4,4:5,5:5,6:5}
rows=[];st=C.Counter()
for t in T:
    # hand-checked rules first
    r=N['trails'].get(t['name']);
    if r and 'box' in r and not(r['box'][0]<=t['lat']<=r['box'][2] and r['box'][1]<=t['lng']<=r['box'][3]): r=None
    if r and r.get('drop'): st['noted out']+=1;continue
    if 36.955<t['lat']<37.065 and -122.115<t['lng']<-122.010 and not t['moto']: st['ucsc']+=1;continue
    s,q,e=t['samp'][0];main=t['parts'][0];ok=np.isfinite(e).all() and len(e)>4
    drop=climb=avg=steep=None;prof=None;flip=False
    if ok:
        z=smooth(e.astype(float),5);step=s[1]-s[0]
        if z[-1]-z[0]>3: z=z[::-1];flip=True
        dz=[];ref=z[0];up=dn=0
        for x in z[1:]:
            if x-ref>=4: up+=x-ref;ref=x
            elif ref-x>=4: dn+=ref-x;ref=x
        w=max(1,round(100/step))
        if len(z)>w: steep=float(np.max(np.abs(z[w:]-z[:-w]))/(w*step)*100)
        drop,climb=round(dn*3.28084),round(up*3.28084);avg=round((up+dn)/main.length*100,1)
        if steep and steep>55: steep=None;st['steep outlier']+=1       # cliff edge in the terrain model, not a trail
        m=min(40,max(8,int(main.length/60)));prof=[round(float(v)*3.28084) for v in np.interp(np.linspace(0,len(z)-1,m),range(len(z)),z)]
    hp=sum(hairpins(p) for p in t['parts']);mi=t['len']/1609.344
    tech=MSC.get(t['mtb']) or (t['imba']+1 if t['imba'] is not None and t['imba']<=4 else None)
    if r and r.get('tech'): tech=r['tech']
    words=(t['name']+' '+' '.join(t['alt'])+' '+t['desc']+' '+(t['mtype'] or '')).lower()
    sty=set()
    if re.search(r'\bjumps?\b|jump ?line|tabletop|slopestyle',words) and not re.search(r'jump (off|lagoon|access|creek|rock)|bevans',words): sty.add('jumps')
    if re.search(r'\bflow\b(?! creek| ditch)|flowy',words) and not re.search('glass flow|lava flow|overflow',words): sty.add('flow')
    if not t['road']:
        net=(dn-up)*3.28084 if ok else 0
        if t['bike'] and ok and net>=600 and dn/(up+dn+.1)>=.85 and 5<=(avg or 0)<=22 and mi>=.8: sty.add('enduro')
        if t['mtype'] in('enduro','downhill','freeride') : sty.add('enduro')
        if t['moto'] and t['single'] and ((steep or 0)>=25 or (t['dirt'] or 0)>=4): sty.add('hard')
    if hp>=4 and hp/mi>=2: sty.add('twisty')
    if ok and (steep or 99)<=10 and (tech or 1)<=2: sty.add('easy')
    if r: sty|=set(r.get('styles',[]));sty-=set(r.get('notStyles',[]))
    parts=t['parts'] if not flip else [LineString(list(main.coords)[::-1])]+t['parts'][1:]
    L=[]
    for p in parts[:40]:
        c=np.array(p.simplify(2.5).coords)[:,:2];lo,la=inv.transform(c[:,0],c[:,1]);L.append(enc(zip(la,lo)))
    src=list(t['srcs'])
    if r and r.get('src'): src=r['src']+src
    ad=lambda d:None if not d or d.startswith('01/01-12/31') else d
    park=t['park']
    if park=='City of Chico': park='Bidwell Park'
    o=dict(id=t['id'],name=t['name'],alt=t['alt'] or None,park=park,town=re.split('[;/]',t['town'])[0].strip(),bike=(r or {}).get('bike',t['bike']),moto=t['moto'] or None,atv=t['atv'] or None,road=t['road'] or None,
        miles=round(mi,2),drop=drop,climb=climb,avg=avg,steep=round(steep,1) if steep else None,tech=tech,hairpins=hp,styles=sorted(sty),bikeDates=ad(t['bdates']) if t['bike'] else None,motoDates=ad(t['dates']),
        oneWay=True if t['oneway']=='yes' else None,surface=t['surface'] if t['surface'] not in(None,'unpaved') else None,lines=L,ele=prof,src=src)
    if r:
        for k in('note','features','noteSource','oneWay'): 
            if r.get(k): o[k]=r[k]
    if park and 'Bidwell Park' in park: o['status']=N['bidwellStatus']
    rows.append({k:v for k,v in o.items() if v is not None})
print(len(rows),st,C.Counter(x for r in rows for x in r['styles']))
used={r['name'] for r in rows};print('notes not matched:',[k for k,v in N['trails'].items() if not v.get('drop') and k not in used])
parks=json.load(open(W+'out/parks.json'))
json.dump(dict(version=1,built='December 30, 2026',trails=rows,parks=parks),open(W+'out/trails.california.json','w'),separators=(',',':'),ensure_ascii=False)
import os,gzip;b=open(W+'out/trails.california.json','rb').read();print(len(b)/1e6,'MB',len(gzip.compress(b))/1e6,'zipped')
