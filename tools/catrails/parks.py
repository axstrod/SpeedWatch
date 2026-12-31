import pickle,json,re,math,collections as C
W='/home/user/work/';d=pickle.load(open(W+'out/stage1.pkl','rb'));pl=d['places']
def near(lo,la): return min(pl,key=lambda p:math.hypot((p[3]-lo)*math.cos(math.radians(la)),p[4]-la)+({'city':0,'town':.02,'village':.06}[p[1]]))
import io,zipfile,shapefile;from shapely.geometry import shape,Point;import shapely
z=zipfile.ZipFile(W+'census/st.zip');n='cb_2024_us_state_500k';r=shapefile.Reader(shp=io.BytesIO(z.read(n+'.shp')),dbf=io.BytesIO(z.read(n+'.dbf')),shx=io.BytesIO(z.read(n+'.shx')))
ca=next(shape(s.shape.__geo_interface__) for s in r.shapeRecords() if s.record['STUSPS']=='CA');shapely.prepare(ca)
R=[dict(id='pk-chico-bike-park',name='Chico Bike Park',town='Chico',kinds=['pump','jumps','skills'],lat=None,note='Pump track, slope-style jump lines, skinnies and a cross-country loop on Humboldt Road beside Marsh Junior High. Being built, with opening planned for 2027. No e-bikes.',url='https://www.chicovelo.org/chicobikepark.html',soon=True)]
hand=[('Wildwood Pump Park','Chico',39.7650,-121.8050,'Dirt pump track with a beginner and an advanced loop, in the north corner of Wildwood Park beside Upper Bidwell Park.','https://chicorec.gov/wildwood-park',['pump']),
('Sweetwater Bike Park','Bonita',None,None,None,None,['park']),
('Trek Bike Park of Santa Clarita','Santa Clarita',None,None,None,'https://santaclarita.gov/recreation/trek-bike-park-of-santa-clarita/',['park']),
('Lake Cunningham Action Sports Park','San Jose',37.33675,-121.80912,None,None,['park']),
('Flood Park Pump Track','Menlo Park',37.47496,-122.17149,None,'https://www.smcgov.org/parks/flood-park-pump-track',['pump']),
('Pinto Lake Pump Track','Watsonville',36.9529,-121.76961,None,None,['pump']),
('Ramsay Park Pump Track','Watsonville',36.91484,-121.77148,None,None,['pump']),
('Sapwi Bike Park','Thousand Oaks',34.20903,-118.83204,None,None,['pump']),
('Bijou Bike Park','South Lake Tahoe',38.9308,-119.9686,None,None,['pump']),
('Ronald Reagan Sports Park Pump Track','Temecula',33.49967,-117.12177,None,None,['pump']),
('Woodward Mountain Bike Skills Park','Fresno',36.86754,-119.78548,None,None,['skills']),
('Polo Grounds Dirt Jump Park','Aptos',36.98119,-121.87751,None,None,['jumps']),
('Caldwell Bike Park','Redding',40.59431,-122.39475,None,None,['pump']),
('Pacific Highlands Ranch Pump Track','San Diego',32.96044,-117.18599,None,None,['pump']),
('Mammoth Bike Park','Mammoth Lakes',37.6512,-119.0372,'Lift and shuttle park with jump lines such as Pipeline and Twilight Zone. Summer only.','https://www.mammothmountain.com/things-to-do/activities/bike-park/bike-park-tickets',['resort','jumps']),
('Snow Summit Bike Park','Big Bear Lake',34.2366,-116.8892,'Lift park with trails from beginner to 30 ft tabletops. Summer only.','https://www.bigbearmountainresort.com/mountain-biking',['resort','jumps']),
('Snow Valley Bike Park','Running Springs',34.2247,-117.0372,'Lift park with Jumpline and rocky expert descents. Summer only.','https://www.bigbearmountainresort.com/mountain-biking',['resort','jumps']),
('Northstar Bike Park','Truckee',39.2746,-120.1211,'Lift park known for its jump trail Livewire and for technical descents. Summer only.','https://www.sierrasun.com/news/northstar-bike-park-opens-for-summer-season-friday/',['resort','jumps'])]
osmp=[(q[2],q[1]) for q in d['parks'] if q[0] and not q[3].get('_moto')]
for n_,t,la,lo,no,u,k in hand:
    if la is None: print('no position, left out:',n_,[q[:3] for q in d['parks'] if q[0] and n_.split()[0] in q[0]]);continue
    if k!=['resort','jumps'] and any(math.hypot((b-lo)*.8,a-la)<.012 for a,b in osmp): print('mapped already:',n_);continue
    R.append({kk:v for kk,v in dict(id='pk-'+re.sub('[^a-z]+','-',n_.lower()),name=n_,town=t,lat=la,lng=lo,kinds=k,note=no or 'Pin is the middle of the park, so look around once you are there.',url=u).items() if v})
seen=[(x['lng'],x['lat']) for x in R if x['lat']]
SK=re.compile('skate|velodrome|roller',re.I);out=[]
for nm,lo,la,p in sorted(d['parks'],key=lambda x:x[0] is None):
    if p.get('_moto') or not ca.contains(Point(lo,la)): continue
    sp=(p.get('sport') or '')+(p.get('cycling') or '');k=set();t=(nm or '')
    if 'bmx' in sp or re.search('bmx',t,re.I): k.add('bmx')
    if re.search('pump',sp+t,re.I): k.add('pump')
    if re.search('jump',sp+t,re.I): k.add('jumps')
    if re.search('skills',t,re.I): k.add('skills')
    if re.search('bike park',t,re.I) and not k: k.add('park')
    if not k: 
        if 'mtb' in sp or 'mountain_bik' in sp: k.add('skills')
        else: continue
    if SK.search(t) and not re.search('bmx|bike|pump',t,re.I): continue
    if any(math.hypot((a-lo)*.8,b-la)<.0045 for a,b in seen): continue
    if nm and any(nm==o[0] and math.hypot((o[1]-lo)*.8,o[2]-la)<.03 for o in out): continue
    out.append((nm,lo,la,p,k));seen.append((lo,la))
unn=0;TOWN={'McLaren Bike Park':'San Francisco','Calabazas BMX Park':'San Jose','Santa Clara PAL BMX':'Santa Clara','Gloria Jean Tate Park Pump Track':'Marina','Greg Cox Bike Park':'San Diego','Sweetwater Bike Park':'Bonita'}
for nm,lo,la,p,k in out:
    tn=TOWN.get(nm) or near(lo,la)[0].split(';')[0]
    if not nm:
        lab={'pump':'Pump track','bmx':'BMX track','jumps':'Dirt jumps'}.get(sorted(k,key=['pump','bmx','jumps','skills','park'].index)[0],'Bike skills area');nm=f'{tn} {lab[0].lower()+lab[1:] if lab[1].islower() else lab}';unn+=1
    u=p.get('website') or p.get('contact:website')
    R.append(dict(id='pk-osm-'+re.sub(r'\D','',str(p['@id'])),name=nm,town=tn,lat=round(la,5),lng=round(lo,5),kinds=sorted(k),**({'url':u} if u and u.startswith('http') else {})))
for x in R:
    if x['lat'] is None:
        c=[q for q in d['parks'] if 'Chico Bike Park' in (q[0] or '')]
        if c: x['lat'],x['lng']=round(c[0][2],5),round(c[0][1],5)
        else: x['lat'],x['lng']=39.7382,-121.8020
json.dump(R,open(W+'out/parks.json','w'),ensure_ascii=False);print(len(R),unn)
for x in sorted(R,key=lambda x:math.hypot(x['lat']-39.73,x['lng']+121.83))[:200]: print(x['name'],'|',x['town'],x['kinds'],x['lat'],x['lng'])
