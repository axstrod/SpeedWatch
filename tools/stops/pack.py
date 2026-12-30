import pickle,math,array,sys,glob,collections,pyarrow.parquet as pq,shapely,numpy as np,csv
R=111195; D=sys.argv[1]
def pack(rows,name):
    rows=sorted(rows); la=array.array('i',[round(r[0]*1e5) for r in rows]); lo=array.array('i',[round(r[1]*1e5) for r in rows])
    open(f'{D}/{name}.bin','wb').write(array.array('I',[len(rows)]).tobytes()+la.tobytes()+lo.tobytes()+bytes(round(r[2]/360*256)%256 for r in rows)); print(name,len(rows))
def dedupe(rows,m,ang):
    G={};out=[]
    for a,b,h in rows:
        u,v=int(a*2500),int(b*2500); k=math.cos(math.radians(a))
        if any(math.hypot((o[0]-a)*R,(o[1]-b)*R*k)<m and (not ang or abs((o[2]-h+180)%360-180)<ang) for i in(-1,0,1) for j in(-1,0,1) for o in G.get((u+i,v+j),())): continue
        G.setdefault((u,v),[]).append((a,b,h)); out.append((a,b,h))
    return out
if sys.argv[2]=='us':
    S=collections.Counter(); al=[]
    fs=glob.glob('strip*.pkl'); assert len(fs)==48,len(fs)
    for f in fs: s,o=pickle.load(open(f,'rb')); S+=s; al+=o
    print(S); al=dedupe([tuple(map(float,o)) for o in al],18,40); pickle.dump(al,open('out_us.pkl','wb')); pack(al,'stops.us')
else:
    pack(pickle.load(open('sj_out.pkl','rb')),'stops.sanjose')
    ok={'Existing','Existing-To be Modified'}; r=csv.DictReader(open('/mnt/project-files/CurveCrew-stop-signs/san-jose-traffic-signals-2026-12-29.csv',encoding='utf-8-sig'))
    pack([(float(x['LATITUDE']),float(x['LONGITUDE']),0) for x in r if x['STATUS'] in ok and x['SHOPTYPE'].startswith('Traffic Signal') and x['LATITUDE']],'signals.sanjose')
