import csv,pyarrow.parquet as pq,pyarrow.compute as pc,numpy as np,shapely,math,collections,pickle,os
R=111195
CLS=['trunk','primary','secondary','tertiary','residential','unclassified','living_street','unknown']; RANK={c:i for i,c in enumerate(['trunk','primary','secondary','tertiary','unclassified','residential','living_street','unknown'])}
f=pq.ParquetFile('seg.pq'); T=[]
for i in range(f.num_row_groups):
    r=f.read_row_group(i,columns=['class','geometry','connectors','id']); r=r.filter(pc.field('class').isin(CLS)); 
    g=shapely.from_wkb(r['geometry'].to_numpy(zero_copy_only=False)); b=shapely.bounds(g)
    m=np.where((b[:,0]>-122.1)&(b[:,2]<-121.6)&(b[:,1]>37.1)&(b[:,3]<37.5))[0]
    if len(m):
        s=r.take(m).to_pylist(); T+=[(g[j],q['class'],[(c['connector_id'],c['at']) for c in q['connectors']]) for j,q in zip(m,s)]
print('segs',len(T))
arm=collections.defaultdict(list); P={}
for g,c,cs in T:
    lat=g.coords[0][1]; k=math.cos(math.radians(lat)); L=shapely.LineString((shapely.get_coordinates(g)-[0,0])*[R*k,R]); n=L.length
    for cid,at in cs:
        s=at*n; p=L.interpolate(s); P[cid]=(p.x/(R*k),p.y/R)
        for sg in(1,-1):
            if (sg==1 and s<.5) or (sg==-1 and s>n-.5): continue
            u=L.interpolate(max(0,min(n,s-sg*20))); arm[cid].append((math.degrees(math.atan2(p.x-u.x,p.y-u.y))%360,c))
J=[c for c in arm if len(arm[c])>=3]; tree=shapely.STRtree([shapely.Point(P[c]) for c in J])
dif=lambda a,b:abs((a-b+180)%360-180)
rows=list(csv.DictReader(open('/mnt/project-files/CurveCrew-stop-signs/san-jose-street-intersections-2026-12-29.csv',encoding='utf-8-sig')))
S=collections.Counter(); out=[]
for r in rows:
    t=r['TRAFFICCONTROLTYPE'].strip()
    if 'Stop' not in t: continue
    try: x,y=float(r['LONGITUDE']),float(r['LATITUDE'])
    except: continue
    if (r.get('INCORPORATED') or '').startswith('N') and False: continue
    q=tree.query(shapely.Point(x,y),predicate='dwithin',distance=25/R)
    if not len(q): S[t,'no junction']+=1; continue
    c=min((J[i] for i in q),key=lambda c:math.hypot((P[c][0]-x)*.795,P[c][1]-y)); A=arm[c]; n=int(t[0]); legs=(r['INTERSECTIONTYPE'] or '')[:1]
    if len([1 for i in q])>1 and n<3: S[t,'several junctions']+=1; continue
    if n==len(A) and n>=3: H=[a[0] for a in A]; k='all'
    elif n==1 and len(A)==3:
        # the leg with no straight-on partner
        pairs=sorted((abs(180-dif(A[i][0],A[j][0])),i,j) for i in range(3) for j in range(i))
        if pairs[0][0]>30 or pairs[1][0]<45: S[t,'no clear stem']+=1; continue
        H=[A[({0,1,2}-set(pairs[0][1:])).pop()][0]]; k='stem'
    elif n==2 and len(A)==4:
        ps=min(([(0,1),(2,3)],[(0,2),(1,3)],[(0,3),(1,2)]),key=lambda z:sum(abs(180-dif(A[i][0],A[j][0])) for i,j in z))
        if any(abs(180-dif(A[i][0],A[j][0]))>40 for i,j in ps): S[t,'odd shape']+=1; continue
        rk=[min(RANK[A[i][1]] for i in z) for z in ps]
        if rk[0]==rk[1]: S[t,'streets alike']+=1; continue
        z=ps[0] if rk[0]>rk[1] else ps[1]; H=[A[i][0] for i in z]; k='minor'
    else: S[t,'legs differ']+=1; continue
    S[t,'used '+k]+=1
    for h in H: out.append((P[c][1],P[c][0],h,k,[a[0] for a in A]))
for k,v in sorted(S.items()): print(k,v)
osm=pickle.load(open('out_us.pkl','rb')); O=[o for o in osm if 37.1<o[0]<37.5 and -122.1<o[1]<-121.6]
G=collections.defaultdict(list)
for o in O: G[round(o[0]*1000),round(o[1]*1000)].append(o)
def nr(a,b,m=32):
    u,v=round(a*1000),round(b*1000)
    return [o for i in(-1,0,1) for j in(-1,0,1) for o in G.get((u+i,v+j),()) if math.hypot((o[0]-a)*R,(o[1]-b)*R*.795)<m]
C=collections.Counter(); final=[]; seen=set()
for a,b,h,k,arms_ in out:
    o=nr(a,b); hit=[z for z in o if dif(z[2],h)<=35]
    C[k,'same' if hit else ('OSM has it on another leg' if o else 'new')]+=1
    if hit or (o and k!='all'): continue
    r=math.radians(h); final.append((a-math.cos(r)*10/R,b-math.sin(r)*10/(R*math.cos(math.radians(a))),h))
print(C); print('new approaches',len(final),'OSM in box',len(O)); pickle.dump(final,open('sj_out.pkl','wb'))
