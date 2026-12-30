import pyarrow.fs as fs, pyarrow.dataset as ds, pyarrow.parquet as pq, pyarrow.compute as pc
import numpy as np, shapely, math, collections, pickle, sys, os, time
R=111195; CLS=['trunk','primary','secondary','tertiary','residential','unclassified','living_street','unknown']
def tag(t,k):
    return dict(t or []).get(k)
def run(a):
    i,W,E=a; t0=time.time()
    st=pickle.load(open('us_stops.pkl','rb')); m=(st['x']>=W)&(st['x']<E)
    X,Y,D,A=(st[k][m] for k in('x','y','d','all')); n=len(X); P0=shapely.points(X,Y); tree=shapely.STRtree(P0)
    s3=fs.S3FileSystem(anonymous=True,region='us-west-2',proxy_options=os.environ['HTTPS_PROXY'],tls_ca_file_path=os.path.expanduser('~/.ccr/ca-bundle.crt'))
    d=ds.dataset('overturemaps-us-west-2/release/2026-12-16.0/theme=transportation/type=segment/',filesystem=s3,format='parquet')
    b=lambda k:pc.field('bbox',k)
    f=(b('xmin')<E+.01)&(b('xmax')>W-.01)&(b('ymin')<Y.max()+.01)&(b('ymax')>Y.min()-.01)&pc.field('class').isin(CLS)
    arms=collections.Counter(); by=collections.defaultdict(list)
    for r in d.to_batches(columns=['geometry','connectors'],filter=f,batch_size=100000):
        if not r.num_rows: continue
        gg=shapely.from_wkb(r['geometry'].to_numpy(zero_copy_only=False)); con=r['connectors']
        off=con.offsets.to_numpy(); fl=con.flatten(); c=fl.field('connector_id').to_pylist(); at=fl.field('at').to_numpy(); off=off-off[0]
        for k,z in zip(c,at): arms[k]+=1 if z<1e-9 or z>1-1e-9 else 2
        for s,p in zip(*tree.query(gg,predicate='dwithin',distance=1.5e-5)):
            by[int(p)].append((shapely.get_coordinates(gg[s]),[(c[k],float(at[k])) for k in range(off[s],off[s+1])]))
    S=collections.Counter(); out=[]
    for p in range(n):
        segs=by.get(p)
        if not segs: S['noroad']+=1; continue
        lat=Y[p]; k=math.cos(math.radians(lat)); opts=[]
        pt=shapely.Point(0,0)
        for g,cs in segs:
            ls=shapely.LineString((g-[X[p],lat])*[R*k,R]); s=ls.project(pt); T=ls.length
            js=[z*T for q,z in cs if arms[q]>=3]
            for sg in(1,-1):
                if (sg==1 and s<.5) or (sg==-1 and s>T-.5): continue
                u=ls.interpolate(max(0,min(T,s-sg*12))); v=ls.interpolate(s)
                h=math.degrees(math.atan2(v.x-u.x,v.y-u.y))%360
                ah=[(j-s)*sg for j in js if (j-s)*sg>-.6]
                opts.append((h,min(ah) if ah else 1e9,sg))
        near=[o for o in opts if o[1]<=45]
        if any(o[1]<.6 for o in opts):
            if not A[p]: S['at junction, unclear']+=1; continue
            heads=[o[0] for o in opts]; back=10; S['all-way at junction']+=1
        else:
            back=0; w={'forward':1,'backward':-1}.get(D[p])
            if w:
                c=[o for o in opts if o[2]==w]
                if len(c)!=1 or c[0][1]>45: S['conflict' if any(o[2]==-w for o in near) else 'far']+=1; continue
                heads=[c[0][0]]; S['tag ok']+=1
            else:
                if len(near)!=1 or near[0][1]>25 and D[p]!='both': S['untagged unclear']+=1; continue
                heads=[near[0][0]]; S['untagged ok']+=1
        for h in heads:
            r=math.radians(h); out.append((lat-math.cos(r)*back/R,X[p]-math.sin(r)*back/(R*k),h))
    pickle.dump((S,out),open(f'strip{i}.pkl','wb')); print(i,round(W,2),n,len(out),round(time.time()-t0),dict(S),flush=True)
if __name__=='__main__':
    import multiprocessing as mp
    if not os.path.exists('us_stops.pkl'):
        t=pq.read_table('us_stops.pq'); g=shapely.from_wkb(t['geometry'].to_numpy(zero_copy_only=False))
        us=pq.read_table('us.pq').to_pylist(); us=[shapely.from_wkb(u['geometry']) for u in us if u['country']=='US' and u['is_land']]
        big=max(us,key=lambda q:q.area); print('US shapes',len(us),big.bounds)
        parts=shapely.STRtree(shapely.get_parts(shapely.union_all([shapely.simplify(u,.0005) for u in us])))
        ok=np.zeros(len(g),bool); ok[parts.query(g,predicate='within')[0]]=1
        tg=t['source_tags'].to_pylist()
        pickle.dump(dict(x=shapely.get_x(g)[ok],y=shapely.get_y(g)[ok],d=np.array([tag(q,'direction') or '' for q in tg],dtype=object)[ok],all=np.array([tag(q,'stop')=='all' for q in tg])[ok]),open('us_stops.pkl','wb'))
    x=pickle.load(open('us_stops.pkl','rb'))['x']; print('US stops',len(x),flush=True)
    N=48; q=list(np.quantile(x,np.linspace(0,1,N+1))); q[-1]+=1
    jobs=[(i,q[i],q[i+1]) for i in range(N) if not os.path.exists(f'strip{i}.pkl')]
    with mp.Pool(3) as p:
        for _ in p.imap_unordered(run,jobs): pass
