import pickle,re,math,collections as C,hashlib
import numpy as np, shapely
from shapely.ops import linemerge
from shapely.geometry import MultiLineString,Point,LineString
from shapely.strtree import STRtree
from pyproj import Transformer
W='/home/user/work/'
T=Transformer.from_crs(4326,3310,always_xy=True)
d=pickle.load(open(W+'out/stage1.pkl','rb'));osm,gov=d['osm'],d['gov']
norm=lambda n:re.sub(r'[^a-z0-9]','',re.sub(r'\b(the|trail|trl|tr|path|mtb)\b','',n.lower()))or re.sub(r'[^a-z0-9]','',n.lower())
def cluster(items,gap):
    """connected components of lines within gap metres"""
    g=[s['p'] for s in items];n=len(g)
    if n==1: return [items]
    par=list(range(n))
    def f(x):
        while par[x]!=x: par[x]=par[par[x]];x=par[x]
        return x
    t=STRtree(g);a,b=t.query(g,predicate='dwithin',distance=gap)
    for i,j in zip(a,b): par[f(i)]=f(j)
    o=C.defaultdict(list)
    for i in range(n): o[f(i)].append(items[i])
    return list(o.values())
gopen=[s for s in gov if s['bike']=='open' and 'wild' not in s];gno=[s for s in gov if s['bike']=='no'];gmoto=[s for s in gov if s['moto'] and 'wild' not in s]
class Cover:
    def __init__(s,L): s.L=L;s.b=[x['p'].buffer(30,quad_segs=2) for x in L];s.t=STRtree(s.b)
    def frac(s,g):
        ix=s.t.query(g,predicate='intersects')
        if not len(ix): return 0,[]
        u=shapely.union_all([s.b[i] for i in ix]);return g.intersection(u).length/g.length,[s.L[i] for i in ix]
cO,cN,cM=Cover(gopen),Cover(gno),Cover(gmoto)
nf=[a for a in d['areas'] if re.search('National Forest',a[0])];nft=STRtree([a[1] for a in nf])
npt=STRtree([a[1] for a in d['natp']])
# City of Chico: every trail in Bidwell Park is open to bikes except the Yahi Trail (city Mountain Biking page).
bid=shapely.union_all([a[1] for a in d['areas'] if 'Bidwell Park' in a[0]]);print('Bidwell km2',bid.area/1e6)
for s in osm:
    if s['name'] and s['hw'] in('path','track') and 'yahi' not in s['name'].lower() and s['bike'] in(None,'maybe','open') and bid.intersects(s['p']): s['bike']='open';s['city']=1
    if 'yahi' in s['name'].lower(): s['bike']='no'
by=C.defaultdict(list)
for s in osm:
    if s['name'] and 'wild' not in s: by[norm(s['name'])].append(s)
trails=[];drop=C.Counter()
for k,v in by.items():
    if not k: continue
    for c in cluster(v,250):
        T0=dict(names=C.Counter(),src=set());use=[]
        for s in c:
            L=s['p'].length
            if L<1: continue
            fo,go=cO.frac(s['p']);fn,_=cN.frac(s['p']);fm,gm=cM.frac(s['p'])
            bike=s['bike'];moto=s['moto'] if not len(nft.query(s['p'],predicate='intersects')) else False
            mv=fm>.6
            if mv: moto=True
            if s['bike']!='no':
                if fo>.5 and fo>=fn: bike='open'
                elif fn>.5 : bike='no'
                elif bike=='maybe' and len(npt.query(s['p'],predicate='intersects')): bike='no'
            elif fo>.5: drop['osm-no fs-open']+=1
            if bike in('open','maybe') or moto: use.append((s,bike if bike in('open','maybe') else None,moto,go if fo>.5 else [],gm if mv else []))
        if not use: continue
        nm=C.Counter()
        for s,*_ in use: nm[s['name']]+=s['p'].length
        trails.append(dict(name=nm.most_common(1)[0][0],use=use))
print('osm trails',len(trails),drop)
# gov lines not already covered by a kept OSM trail
kept=[dict(p=s['p']) for t in trails for s,*_ in t['use']];cK=Cover(kept)
left=[s for s in gopen+[m for m in gmoto if m['bike']!='open'] if cK.frac(s['p'])[0]<.6 and cN.frac(s['p'])[0]<(.6 if s['bike'] else 2)]
# bike-open FS lines on top of MVUM lines describe the same trail: keep the MVUM one, mark it open to bikes
mv=[s for s in left if s['src'] =='mvum'];cMv=Cover(mv) if mv else None
bo=[s for s in left if s['bike']=='open'];cBo=Cover(bo)
for s in mv:
    if cBo.frac(s['p'])[0]>.6: s['bike2']='open'
left=mv+[s for s in left if s['src']!='mvum' and not(cMv and cMv.frac(s['p'])[0]>.6)]
by=C.defaultdict(list)
for s in left:
    if s['name']: by[(norm(s['name']),s['src'] if s['src']=='blm' else 'fs')].append(s)
n0=len(trails)
for k,v in by.items():
    for c in cluster(v,500):
        nm=C.Counter()
        for s in c: nm[s['name']]+=s['p'].length
        trails.append(dict(name=nm.most_common(1)[0][0],use=[(s,'open' if (s['bike'] or s.get('bike2'))=='open' else None,s['moto'],[s] if s['bike']=='open' else [],[s] if s['moto'] else []) for s in c]))
print('gov-only trails',len(trails)-n0)
# ---- assemble
ar=sorted(d['areas'],key=lambda a:a[1].area);at=STRtree([a[1] for a in ar])
pl=d['places'];px=np.column_stack(T.transform([p[3] for p in pl],[p[4] for p in pl]));w=np.array([{'city':0,'town':3000,'village':9000}[p[1]] for p in pl])
inv=Transformer.from_crs(3310,4326,always_xy=True)
ORG={'0501':'Angeles National Forest','0502':'Cleveland National Forest','0503':'Eldorado National Forest','0504':'Inyo National Forest','0505':'Klamath National Forest','0506':'Lassen National Forest','0507':'Los Padres National Forest','0508':'Mendocino National Forest','0509':'Modoc National Forest','0510':'Six Rivers National Forest','0511':'Plumas National Forest','0512':'San Bernardino National Forest','0513':'Sequoia National Forest','0514':'Shasta-Trinity National Forest','0515':'Sierra National Forest','0516':'Stanislaus National Forest','0517':'Tahoe National Forest','0519':'Lake Tahoe Basin','0417':'Humboldt-Toiyabe National Forest','0610':'Rogue River-Siskiyou National Forest'}
# the closed rest of a trail, by name: a short legal stub of a wilderness trail isn't a ride
shut=C.defaultdict(list)
for s in gov+osm:
    if s['name'] and ('wild' in s or s['bike']=='no') and not s['moto']: shut[norm(s['name'])].append(s['p'])
ROADY=re.compile(r'\b(road|rd|route|way|drive|dr|avenue|ave|lane|ln|street|st|highway|boulevard|driveway|canal|levee|ditch|subdivision|railroad row)\.?$',re.I)
BAD=re.compile(r'pacific crest|\bpct\b|\?|subdivision|norco horse|chico canyon road|nature trail|interpretive|boardwalk|\bsidewalk',re.I)
out=[];seen=set();skip=C.Counter()
MT=re.compile(r'\b(downhill|dh)\b',re.I)
for t in trails:
    u=t['use'];tot=sum(s['p'].length for s,*_ in u);
    if tot<320: skip['short']+=1;continue
    n=t['name']
    if BAD.search(n): skip['name']+=1;continue
    if any(s['bike']=='open' or s.get('bike2') for s,*_ in u) and not any(x[2] for x in u):
        g=shapely.union_all([s['p'] for s,*_ in u]);z=[x for x in shut.get(norm(n),[]) if x.distance(g)<400]
        if sum(x.length for x in z)>1.5*tot and tot<3200: skip['stub of closed']+=1;continue
    m=linemerge(MultiLineString([list(s['p'].coords) for s,*_ in u if s['p'].length>1])) if len(u)>1 else u[0][0]['p']
    parts=sorted(getattr(m,'geoms',[m]),key=lambda x:-x.length);parts=[p for p in parts if p.length>25] or parts[:1]
    f=lambda c:sum(s['p'].length for s,b,mo,go,gm in u if c(s,b,mo,go,gm))/tot
    bo=f(lambda s,b,mo,go,gm:b=='open');bm=f(lambda s,b,mo,go,gm:b=='maybe');mo=f(lambda s,b,m,go,gm:bool(m))
    bike='open' if bo>=.5 else 'unknown' if bo+bm>=.5 else None;moto=mo>=.5
    if not(bike or moto): skip['mixed']+=1;continue
    tags=[s['t'] for s,*_ in u if 't' in s];G=[g for *_,go,gm in u for g in go+gm]
    def top(key):
        c=C.Counter()
        for s,*_ in u:
            x=s.get('t',{}).get(key)
            if x: c[x]+=s['p'].length
        return c.most_common(1)[0][0] if c else None
    def hi(key):
        v=[int(re.match(r'\d',x[key])[0]) for x in tags if re.match(r'\d',x.get(key,''))]
        return max(v) if v else None
    isroad=sum(s['p'].length for s,*_ in u if s.get('hw')=='track')>.5*tot
    if re.match(r'^(\d[\w\-]{0,8}|\w{1,2})$',n):
        if isroad: skip['numbered road']+=1;continue
        t['name']='Trail '+n
    c=parts[0].interpolate(.5,normalized=True)
    hit=[i for i in at.query(c,predicate='within')]
    hit=sorted(hit);park=ar[hit[0]][0] if hit else None
    # a tiny neighbourhood park inside a big one is still the right answer; a national forest is the fallback
    org=C.Counter(g['org'] for g in G if g.get('org')).most_common(1)
    if not park and org: park=ORG.get(org[0][0],org[0][0]);park='BLM land' if park=='BLM' else park
    if isroad and not mo and (tot>32000 or ROADY.search(n) and not re.search(r'fire (road|rd)|truck',n,re.I) and (not park or re.search('National|BLM|Wildlife|Desert|Monument',park))): skip['road']+=1;continue
    if isroad and mo and not any(x[4] for x in u) and (ROADY.search(n) or tot>32000): skip['moto road']+=1;continue
    j=int(np.argmin(np.hypot(px[:,0]-c.x,px[:,1]-c.y)+w));town=pl[j][0]
    srcs=set()
    if tags: srcs.add('osm')
    if any(s.get('city') for s,*_ in u): srcs.add('city')
    srcs|={'mvum' if g['src']=='mvum' else g['src'] for g in G}
    mv=[g for g in G if g['src']=='mvum'];dates=C.Counter(g['dates'] for g in mv if g['dates']).most_common(1)
    bd=C.Counter(g['dates'] for g in G if g['bike']=='open' and g['dates']).most_common(1)
    lon,lat=inv.transform(c.x,c.y)
    base='ca-'+re.sub(r'[^a-z0-9]+','-',t['name'].lower()).strip('-')[:44]+f'-{round(lat*20):d}{round(-lon*20):d}';i=base;n=2
    while i in seen: i=f'{base}-{n}';n+=1
    seen.add(i)
    hw=C.Counter()
    for s,*_ in u: hw[s.get('hw','path')]+=s['p'].length
    alt=set()
    for x in tags:
        for k in('alt_name','old_name','mtb:name','loc_name'):
            if x.get(k) and x[k]!=t['name']: alt|=set(q.strip() for q in x[k].split(';'))
    out.append(dict(id=i,name=t['name'],alt=sorted(alt)[:3],parts=parts,len=sum(p.length for p in parts),bike=bike,moto=moto,park=park,town=town,lat=lat,lng=lon,srcs=sorted(srcs),
        dates=dates[0][0] if dates else None,bdates=bd[0][0] if bd else None,forest=ORG.get(org[0][0],org[0][0]) if org else None,
        single=bool(moto and mv and not any(g['atv'] or g['four'] for g in mv)) or bool(moto and not mv and (top('atv') in('no',) or hw.most_common(1)[0][0]=='path')),atv=any(g['atv'] for g in mv),four=any(g['four'] for g in mv),
        road=hw.most_common(1)[0][0]=='track',mtb=hi('mtb:scale'),imba=hi('mtb:scale:imba'),dirt=hi('dirtbike:scale') or hi('motorcycle:scale'),mtype=top('mtb:type'),oneway=top('oneway:bicycle') or top('oneway'),surface=top('surface'),desc=' '.join({x.get('description','')+' '+x.get('note','') for x in tags}).strip()[:300],
        cls=C.Counter(g.get('cls') for g in G if g.get('cls')).most_common(1)[0][0] if any(g.get('cls') for g in G) else None,visit=top('trail_visibility'),osmids=sorted({int(re.sub(r'\D','',str(s['id']))) for s,*_ in u if 't' in s})))
print(len(out),skip,C.Counter((t['bike'],t['moto']) for t in out))
pickle.dump(out,open(W+'out/stage2.pkl','wb'))
