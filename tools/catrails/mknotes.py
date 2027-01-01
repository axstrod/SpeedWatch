import json
S=lambda n,u:dict(name=n,url=u)
B=[39.6,-121.95,40.25,-121.2];M=[37.58,-119.1,37.72,-118.93];G=[34.15,-117.1,34.29,-116.8]
velo=S('Chico Velo','https://www.chicovelo.org/colby-mountain-trails.html');st=S('Singletracks','https://www.singletracks.com/mtb-trails/chico-californias-new-humboldt-drop-trail-offers-5-miles-of-must-ride-downhill-flow/')
mp=S('MTB Project','https://mtbproject.com/directory/8011939/upper-bidwell-park');ub=S('Singletracks riders','https://www.singletracks.com/bike-trails/upper-bidwell-park.html')
eb=S('Explore Butte County','https://www.explorebuttecounty.com/stories/why-butte-county-is-great-for-all-cyclists')
mm=S('Mammoth Mountain','https://www.mammothmountain.com/things-to-do/activities/bike-park/bike-park-first-timers-guide');bb=S('Big Bear Mountain Resort','https://www.bigbearmountainresort.com/mountain-biking/mtb-trails')
demo=S('Singletracks','https://www.singletracks.com/mtb-trails/the-iconic-demo-forest-flow-trail-near-santa-cruz-ca-is-being-rebuilt-this-spring/');tf=S('Trailforks','https://trailforks.com/region/placer-county')
T={}
def a(n,box,note,src,styles=(),tech=None,**k): T[n]=dict(box=box,note=note,noteSource=src,styles=list(styles),**({'tech':tech} if tech else {}),**k)
a('Humboldt Drop',B,'Purpose-built one-way downhill on Colby Mountain, about five miles, for experienced riders. Everything that isn\'t signed DROP can be rolled or ridden around. No e-bikes or motors.',st,['jumps','flow','enduro'],4,features=['Tabletops and big jumps','Drops','Berms','Rock gardens'],oneWay=True)
a('Escape Trail',B,'Nine miles of two-way cross-country singletrack from the Colby Mountain Lookout. Mostly pedaling, and the features can be avoided. No e-bikes or motors.',velo)
a('Lookout Trail',B,'About two miles of two-way singletrack that links with Escape for a loop of about 10 miles. Clockwise is the harder climb. No e-bikes or motors.',velo)
a('B Trail',B,'A very technical descent to the park road. Lava rock all the way.',ub,[],4,features=['Lava rock','Switchback'])
a('Guardians Trail',B,'Hard, rocky and technical. Riders call it one for experienced hands only.',ub,[],4,features=['Rock gardens'])
T['Guardian Trail']=T.pop('Guardians Trail')
a('Upper Trail',B,'Rocky and rated difficult.',mp,[],4)
a('Middle Trail',B,'Rocky the whole way. Challenging for a first-timer, but doable.',ub,[],3)
a('Lower Trail',B,'Runs beside the park road, the easy way out of the canyon.',ub,[],3)
a('North Rim Trail',B,'Climbs the park\'s north edge on lava rock, with the best views in the park.',ub,[],3)
a('South Rim Trail',B,'Very rocky, with a long climb.',ub)
a('Bloody Pin Trail',B,'Tight, twisting singletrack on lava rock.',ub)
a('Annie Bidwell Trail',B,'More moderate than the north side, still rocky in places.',eb)
a('Brad Freeman Trail',[39.4,-121.75,39.62,-121.35],'The 41-mile loop around the Oroville lakes: pavement, dirt road, old railbed and singletrack.',eb)
for n,note,sty,f in [('Pipeline','Jump line with almost 20 jumps, off Flow. Expert.',['jumps'],None),('Twilight Zone','More than 20 jumps. Expert.',['jumps'],None),("Jill's Jumps",'Expert jump line off Velocity, best in the morning.',['jumps'],None),('Smooth Operator','Freestyle trail with a jump line. Expert.',['jumps'],None),('Boomerang','Jumps and a wall ride. Advanced.',['jumps'],None),('White Bark','A couple of jumps and flowy berms. Advanced.',['jumps','flow'],None),('Juniper','Flow with a touch of tech. Intermediate.',['flow'],None),('Manzanita','Flowy singletrack. Intermediate.',['flow'],None),('Off the Top','Known for great flow. Intermediate.',['flow'],None)]:
    a(n,M,note+' In Mammoth Bike Park: needs a park ticket, and summer only.',mm,sty)
for n,note,sty in [('Miracle Mile Trail','Tabletops of 10 to 30 ft, rock gardens and wood features. Advanced.',['jumps']),('Party Wave','Fast, with tabletops, rock drops and a 30 ft step-up. Advanced.',['jumps','flow']),('Westridge','Larger jumps, wall rides and fast berms. Advanced.',['jumps','flow']),('Blue Steel','Medium machine-built jumps, fun and flowy. Intermediate.',['jumps','flow']),('Turtle Trail','Small jumps and big berms. Intermediate.',['jumps','flow'])]:
    a(n,G,note+' At Snow Summit Bike Park: needs a lift ticket, and summer only.',bb,sty)
for n,note,sty in [('Winchester','A rock jump into six jumps and tabletops. Intermediate.',['jumps','flow']),('Sundance','Small jumps and some tabletops. Intermediate.',['jumps']),('Quick Draw','Bush gap jump and a big rock drop. Advanced.',['jumps']),('Gun Smoke','Rocky, loose and very technical. Expert.',[])]:
    a(n,[34.15,-117.1,34.29,-116.98],note+' At Snow Valley Bike Park: needs a lift ticket, and summer only.',bb,sty)
for i in range(1,7): a(f'Flow Trail Segment {i}',[37.03,-121.95,37.12,-121.82],'Part of the Demo Forest flow trail, built in 2015 with jumps and berms up to six feet tall, and rebuilt in 2025. No e-bikes.',demo,['jumps','flow'])
a('Culvert Trail',[38.85,-121.1,39.0,-120.9],'Jumps, berms, drops and rocky sections above Auburn.',tf,['jumps','flow'])
a('Livewire',[39.2,-120.2,39.32,-120.05],'Northstar\'s signature jump trail: berms, bridges, drops and jumps for about two miles. Black diamond. At Northstar Bike Park: needs a lift ticket, and summer only.',S('Trailforks','https://trailforks.com/trails/livewire'),['jumps','flow'])
for n in('Humboldt Drop','Escape Trail','Lookout Trail'): T[n]['bike']='open';T[n]['src']=['builder']
for v in T.values():
    if 'Bike Park: needs' in v['note']: v['bike']='open';v['src']=['builder']
T['Yahi Trail']=dict(box=B,drop=True)
json.dump(dict(trails=T,bidwellStatus=S('Open today? City trail status','https://chicoca.gov/__catapult_pages/80cf00fa-f1a4-4738-be73-086a58dd846c/Trail-Gate--Facility-Status-and-Hours.html')),open('scripts/notes.json','w'),indent=1)
