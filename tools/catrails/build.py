"""Merge OpenStreetMap + Forest Service + BLM trails for California into named trails.
build.py  ->  out/merged.pkl   (no elevations yet)"""
import json,re,math,pickle,collections as C,zipfile,io,datetime
import numpy as np, shapefile
from shapely.geometry import shape,LineString,MultiLineString,Point,box
from shapely.ops import linemerge,transform,unary_union
from shapely.strtree import STRtree
from shapely import prepared
import shapely
from pyproj import Transformer
W='/home/user/work/'
T=Transformer.from_crs(4326,3310,always_xy=True)
def proj(g): return shapely.transform(g,lambda a:np.column_stack(T.transform(a[:,0],a[:,1])))
z=zipfile.ZipFile(W+'census/st.zip');n='cb_2024_us_state_500k'
r=shapefile.Reader(shp=io.BytesIO(z.read(n+'.shp')),dbf=io.BytesIO(z.read(n+'.dbf')),shx=io.BytesIO(z.read(n+'.shx')))
ca=next(shape(s.shape.__geo_interface__) for s in r.shapeRecords() if s.record['STUSPS']=='CA');cap=proj(ca);shapely.prepare(cap)

# ---- areas, wilderness, places, parks
areas=[];wild=[];natp=[];places=[];parks=[]
PARK=re.compile(r'bike park|pump ?track|\bbmx\b|dirt jump|jump park|bike skills|skills park|velo ?park',re.I)
for l in open(W+'osm/areas.geojsonl'):
    f=json.loads(l);p=f['properties'];nm=p.get('name')
    g=f['geometry']
    if p.get('place') in('city','town','village') and g['type']=='Point':
        if nm: places.append((nm,p['place'],int(re.sub(r'\D','',p.get('population','0')) or 0),*g['coordinates']))
        continue
    sp=(p.get('sport') or '')+';'+(p.get('cycling') or '')
    if (re.search(r'\bbmx\b|\bmtb\b|pump_?track|mountain_bik|dirt_?jump',sp) or p.get('cycling')=='pump_track' or PARK.search(nm or '')) and p.get('access') not in('private','no') and not p.get('disused') and not p.get('highway'):
        c=shape(g).representative_point();parks.append((nm,c.x,c.y,p))
    if re.search('motocross|motor(cycle)?;|motorcycl|karting',sp) and nm: parks.append((nm,*shape(g).representative_point().coords[0],{**p,'_moto':1}))
    if g['type'] in('Polygon','MultiPolygon') and nm:
        s=shape(g)
        if not s.is_valid: s=s.buffer(0)
        s=proj(s)
        if p.get('protect_class') in('1b','1a','1') or re.search(r'\bWilderness\b(?! (Park|Preserve|Area Park))',nm) and p.get('boundary')=='protected_area': wild.append((nm,s,p))
        if p.get('boundary')=='national_park' or re.search(r'National (Park|Monument)\b',nm): natp.append((nm,s,p))
        if p.get('leisure') in('park','nature_reserve','recreation_ground') or p.get('boundary') in('protected_area','national_park') or p.get('landuse')=='recreation_ground':
            if s.area>2e4: areas.append((nm,s))
print('areas',len(areas),'wild',len(wild),'natp',len(natp),'places',len(places),'parks',len(parks))
at=STRtree([a[1] for a in areas]);wt=STRtree([a[1] for a in wild])

# ---- OSM ways
YES={'yes','designated','permissive','official'};NO={'no','private','dismount','use_sidepath','discouraged'}
PAVED={'paved','asphalt','concrete','concrete:plates','paving_stones','chipseal','concrete:lanes'}
segs=[]   # dict name, g(projected), bike, moto, tags
cnt=C.Counter()
for l in open(W+'osm/ways.geojsonl'):
    f=json.loads(l);p=f['properties'];hw=p['highway'];cs=f['geometry']['coordinates']
    if len(cs)<2: continue
    acc=p.get('access');b=p.get('bicycle');mtbk=[k for k in p if k.startswith('mtb')]
    mt=p.get('motorcycle') or p.get('ohv') or p.get('dirtbike') or p.get('atv')
    mot=mt in YES and p.get('motorcycle') not in NO and acc not in('private','no')
    if b in NO or p.get('mtb')=='no': bike='no'
    elif b in YES or p.get('mtb') in YES: bike='open'
    elif acc in('private','no'): bike='no'
    elif any(k in p for k in('mtb:scale','mtb:scale:imba','mtb:type','mtb:scale:uphill')): bike='maybe'
    else: bike=None
    if p.get('informal')=='yes' and bike in('open','maybe'): cnt['informal']+=1;bike='no' if b not in('designated',) else bike
    if p.get('surface') in PAVED: cnt['paved']+=1;continue
    if p.get('abandoned') or p.get('disused')=='yes' or p.get('trail_visibility') in('no','horrible'): continue
    if hw=='cycleway' and not p.get('surface') and not mtbk and p.get('name')!='Brad Freeman Trail': cnt['cycleway-unk']+=1;continue
    segs.append(dict(id=p['@id'],name=(p.get('name') or p.get('mtb:name') or '').strip(),g=LineString(cs),bike=bike,moto=mot,hw=hw,t=p))
print(len(segs),C.Counter((s['bike'],s['moto']) for s in segs),cnt)
keep=[s for s in segs if s['bike'] or s['moto'] or s['name']]
gs=proj(np.array([s['g'] for s in keep]))
inside=shapely.intersects(cap,gs)
osm=[]
for s,g,i in zip(keep,gs,inside):
    if i: s['p']=g;osm.append(s)
print('in CA',len(osm))
wl=wt.query([s['p'] for s in osm],predicate='intersects')
for i,j in zip(*wl):
    a=osm[i]['p'].intersection(wild[j][1]).length
    if a>0.3*osm[i]['p'].length: osm[i]['wild']=wild[j][0]
print('in wilderness',sum('wild' in s for s in osm))

# ---- government lines
def lines(f):
    out=[LineString([q[:2] for q in p]) for p in (f.get('geometry') or {}).get('paths',[]) if len(p)>1]
    return out
gov=[]
allyear=lambda d:(d or '').strip().replace(' ','')
CODE=re.compile(r'^[\dA-Z]*\d[\dA-Z.\-]*$')
def nice(n,code):
    n=re.sub(r'\s+',' ',(n or '').strip())
    if not n or CODE.match(n) or n.upper() in('NONE','N/A','UNNAMED','NO NAME','UNKNOWN'): return f'Trail {code}' if code else ''
    if n==n.upper(): n=' '.join(w.capitalize() if not re.match(r'^(OHV|ATV|MX|MC|SVRA|II|III|IV|\d.*)$',w) else w for w in n.split())
    n=re.sub(r'\b(Tr|Trl)\.?$','Trail',n);n=re.sub(r'\bMtn\b','Mountain',n);n=re.sub(r'\bCk\b|\bCr\b','Creek',n)
    return n
for f in json.load(open(W+'gov/mvum_trails.json')):
    a=f['attributes']
    if a['motorcycle']!='open': continue
    for g in lines(f): gov.append(dict(src='mvum',name=nice(a['name'],a['id']),code=a['id'],moto=True,dates=allyear(a['motorcycle_datesopen']),atv=a['atv']=='open',four=a['fourwd_gt50inches']=='open' or a['highclearancevehicle']=='open',org=a['forestname'],bike=None,g=g))
for f in json.load(open(W+'gov/fs_trails.json')):
    a=f['attributes'];u=a['allowed_terra_use'] or ''
    if a['trail_type']!='TERRA': continue
    full=lambda d:(d or '').strip()
    man=full(a['bicycle_managed']);ac=full(a['bicycle_accpt']) or full(a['bicycle_accpt_disc']);res=full(a['bicycle_restricted'])
    man,ac,res=['' if x=='N/A' else x for x in(man,ac,res)]
    b='no' if res else 'open' if man or ac or ('3' in u and a['attributesubset']!='TrailNFS_Centerline') else 'no' if u and u!='N/A' else None
    if a['national_trail_designation'] and 'PACIFIC CREST' in (a['trail_name'] or '').upper(): b='no'
    if b is None: continue
    for g in lines(f): gov.append(dict(src='fs',name=nice(a['trail_name'],a['trail_no']),code=a['trail_no'],moto=False,dates=man or ac,managed=bool(man),org=(a['admin_org'] or '')[:4],bike=b,cls=a['trail_class'],g=g))
for l in 2,3,4,5,7:
    for f in json.load(open(W+f'gov/blm_{l}.json')):
        a=f['attributes'];m=a.get('PLAN_ALLOW_MODE_TRNSPRT') or '';o=a.get('PLAN_OHV_ROUTE_DSGNTN') or '';cl=a.get('OBSRVE_ROUTE_USE_CLASS') or '';ex=(a.get('OHV_DSGNTN_LIM_EXPLAIN') or '')
        nm=nice(a.get('ROUTE_PRMRY_NM'),a.get('ROUTE_SCNDRY_SPCL_DSGNTN_NM') or '')
        nm=re.sub(r'^\d+: ','',nm)
        moto=l==2 and o=='Open'
        md=a.get('PLAN_MODE_TRNSPRT') or ''
        bike='no' if md=='NON-MECHANIZED' or m in('HIK_ONLY','EQU_HIK_ONLY') or 'Pacific Crest' in nm else 'open' if md=='NON-MOTORIZED' and m in('NON_MOTO_SHARED','BIKE_HIK_ONLY','BIKE_ONLY') else None
        if not(moto or bike): continue
        for g in lines(f): gov.append(dict(src='blm',name=nm,code='',moto=moto,dates='',atv='SINGLE TRACK' not in cl,four='4WD' in cl,org='BLM',bike=bike,g=g))
gp=proj(np.array([s['g'] for s in gov]));ins=shapely.intersects(cap,gp)
for s,g in zip(gov,gp): s['p']=g
gov=[s for s,i in zip(gov,ins) if i and s['p'].length>5]
print('gov',C.Counter((s['src'],s['bike'],s['moto']) for s in gov))
wl=wt.query([s['p'] for s in gov],predicate='intersects')
for i,j in zip(*wl):
    if gov[i]['p'].intersection(wild[j][1]).length>0.3*gov[i]['p'].length: gov[i]['wild']=wild[j][0]

pickle.dump(dict(osm=osm,gov=gov,areas=areas,places=places,parks=parks,natp=natp),open(W+'out/stage1.pkl','wb'))
