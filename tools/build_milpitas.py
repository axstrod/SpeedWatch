"""Builds SpeedWatch/Resources/milpitas.roads.json + milpitas.geometry.json from
tools/data/milpitas.{lines,elev,side}.json (OSM road lines, Open-Meteo elevations,
side-road counts) plus the write-ups below."""
import json, datetime
D = "tools/data/"
lines = json.load(open(D + "milpitas.lines.json"))
elev = json.load(open(D + "milpitas.elev.json"))
side = json.load(open(D + "milpitas.side.json"))
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

BEST = "Jay's Essential Bike Rides (bestrides.org)"
BBR = "bestbikingroads.com riders"
ICLUB = "i-Club (Subaru forum)"
MCR = "motorcycleroads.com"
BARF = "Bay Area Riders Forum"
PJAMM = "PJAMM Cycling"
RR = "Recycled and Recounted (local rider blog)"
roads = [
 dict(id="mp-calaveras-reservoir", name="Calaveras Road", segment="Felter Rd to Welch Creek Rd (reservoir run)",
      types=["tight", "flowing"], traffic=3,
      traffic_note="Few driveways. Weekday commuters use it to skip 680 traffic, and weekends bring lots of cyclists.",
      notes="The main event. Climbs over the ridge from Ed Levin, then runs along Calaveras Reservoir. Narrows to one lane with no center line in spots, and most corners are blind.",
      cautions=["One-lane sections", "Blind corners", "Cyclists both ways", "Dirt on the road after rain"],
      says=[dict(text="Narrow, no center line, mostly blind turns. Fun, but there are a lot of cyclists.", src=BBR),
            dict(text="Tight hairpins and blind corners. Stay in third until the straights.", src=BBR),
            dict(text="Goes down to one lane in places. Don't send it here.", src=ICLUB),
            dict(text="Becomes a 680 bypass on weekdays. Weekends are better, but some drivers get reckless.", src=BEST),
            dict(text="Basically one lane for a lot of it. Oncoming cars and trucks cut blind corners, so keep right and stay on your side.", src=BARF),
            dict(text="Google Maps sends trucks and RVs through here when 680 backs up. Commuters head south in the morning and north in the evening.", src=BARF),
            dict(text="Fresh double yellow lines on many of the corners as of October 2025.", src=BARF),
            dict(text="Quietest window locals mention: early (around 8 AM) or weekdays 11 AM to 1 PM.", src=BARF)]),
 dict(id="mp-calaveras-climb", name="Calaveras Road", segment="Evans Rd to Felter Rd (Milpitas climb)",
      types=["sweepers", "climb"], traffic=4,
      traffic_note="Two lanes, 35 mph. Ed Levin Park traffic and a steady stream of cyclists.",
      notes="The climb out of town. Wide two-lane sweepers with valley views, up past Ed Levin to the Felter Rd split.",
      cautions=["35 mph", "Park traffic at Downing Rd", "Cyclists"],
      says=[dict(text="Repaved and smooth on the Milpitas side.", src=BEST),
            dict(text="The steep top before Felter is \"The Wall\" (it's painted on the road). Traffic passes close on the lower part.", src=RR)]),
 dict(id="mp-calaveras-sunol", name="Calaveras Road", segment="Welch Creek Rd to I-680 (Sunol end)",
      types=["cruise"], traffic=4,
      traffic_note="Flatter valley stretch. Quarry trucks on work days.",
      notes="Mellow valley run past the quarry to 680. Good way in or out, not the fun part.",
      cautions=["Gravel trucks on weekdays"],
      says=[dict(text="Heavy trucks from the aggregate plant during working hours.", src=BEST)]),
 dict(id="mp-felter", name="Felter Road", segment="Calaveras Rd to the Sierra Rd summit",
      types=["tight", "climb"], traffic=2,
      traffic_note="Ranch road. Driveways and gates, but very little through traffic.",
      notes="Back way over the ridge between Calaveras and Sierra. 25 mph, narrow, with steep pitches and a steep, demanding descent.",
      cautions=["25 mph", "Narrow", "Steep pitches (8-14%)", "Ranch driveways"],
      says=[dict(text="Steep pitches up to 11-14%.", src=BEST),
            dict(text="Good pavement and long sightlines. Fast with few sharp turns, plus some short rollers.", src=BEST),
            dict(text="Calaveras to Felter is fun, but go easy. Bikes and horses come around blind corners.", src=ICLUB)]),
 dict(id="mp-sierra", name="Sierra Road", segment="Piedmont Rd to the Felter Rd summit",
      types=["tight", "flowing", "climb"], traffic=4,
      traffic_note="Houses on the lower mile, then open ridge. One of the best-known bike climbs in the Bay Area, so expect cyclists.",
      notes="Brutal first mile up from Piedmont, then the ridge opens up with a vista point about 5 miles in. Big views of San Jose and Mt Hamilton.",
      cautions=["25 mph", "Potholes on the climb", "One-lane stretch", "Lots of cyclists"],
      says=[dict(text="Many fun twisties and a couple of sweepers. Potholes on the climb, and a short one-lane section, so slow down there.", src=MCR),
            dict(text="Possibly more cops than usual around Sierra Rd.", src=ICLUB),
            dict(text="Steepest climb around San Jose: 3.6 mi at about 9.5%, steepest quarter mile 13.4%. Excellent pavement as of 2019.", src=PJAMM),
            dict(text="Busier since the summit parking lot and trails opened. Lots of cars and no shoulders on a Sunday. Sketchy in the rain.", src=BEST)]),
 dict(id="mp-welch", name="Welch Creek Road", segment="Calaveras Rd up the canyon (paved part)",
      types=["tight", "climb"], traffic=1,
      traffic_note="Dead end, usually empty. A few cars for the Sunol trailheads.",
      notes="Single lane up a steep canyon, about 10% average with short bits near 20%. Pavement ends at private ranch land, so turn around there.",
      cautions=["Single lane", "Dead end", "Private beyond the pavement", "Parking permits"],
      says=[dict(text="Narrow, single lane, blind corners. Traffic is usually light.", src=BEST)]),
 dict(id="mp-evans-oldcal", name="Evans + Old Calaveras", segment="Park Victoria Dr to Downing Rd",
      types=["tight", "climb"], traffic=4,
      traffic_note="Neighborhood road with side streets and driveways.",
      notes="Short neighborhood hill: about 1.2 miles of climbing with pitches up to around 20%.",
      cautions=["Homes and side streets", "Very steep"],
      says=[dict(text="Evans + Old Calaveras: 1.2 mi, 468 ft, 7.4% average, 20% max.", src="bikeclimbs.com")]),
 dict(id="mp-downing", name="Downing Road", segment="Calaveras Rd into Ed Levin Park",
      types=["cruise"], traffic=5,
      traffic_note="Park road. Hikers, families, parking lots and an entry fee.",
      notes="Short park road up to Sandy Wool Lake. Nice views, but it's for parking, not driving.",
      cautions=["Pedestrians", "Park entry fee", "Parking lots"],
      says=[dict(text="Detour route when Calaveras was closed in 2017, and it's narrow and winding.", src="Patch Milpitas")]),
 dict(id="mp-piedmont", name="Piedmont Road", segment="Calaveras Rd to Sierra Rd",
      types=["cruise"], traffic=5,
      traffic_note="Foothill boulevard. Houses, side streets, schools and signals.",
      notes="The connector along the foot of the hills between the Calaveras and Sierra climbs. Mostly straight.",
      cautions=["Signals", "Schools", "Side streets"], says=[]),
 dict(id="mp-calaveras-full", name="Calaveras Road (all of it)", segment="Milpitas to I-680 at Sunol",
      types=["tight", "flowing", "climb"], traffic=3,
      traffic_note="Long stretches with no driveways at all. Commuters use it as a 680 bypass, and weekends bring lots of cyclists.",
      notes="The whole road in one go: the climb out of Milpitas, the ridge, the reservoir run with its one-lane blind corners, then the valley out to 680.",
      cautions=["One-lane sections", "Blind corners", "Commute traffic", "Cyclists", "Quarry trucks near Sunol"],
      says=[dict(text="Narrow, no center line, mostly blind turns. Fun, but there are a lot of cyclists.", src=BBR),
            dict(text="Fresh double yellow lines on many of the corners as of October 2025.", src=BARF)]),
 dict(id="mp-loop", name="Calaveras, Felter, Sierra loop", segment="Up Calaveras, over Felter, down Sierra, back on Piedmont",
      types=["tight", "flowing", "climb"], traffic=3,
      traffic_note="Mix of quiet ranch road on top and neighborhood streets at both ends.",
      notes="The Milpitas classic. Climb Calaveras past Ed Levin, take Felter over the top, drop down Sierra and roll back along Piedmont. Takes in the best views in the East Bay foothills.",
      cautions=["25 mph on Felter and Sierra", "Steep Sierra descent", "Cyclists", "Houses at the bottom of Sierra"],
      says=[dict(text="Many fun twisties and a couple of sweepers. Potholes on the Sierra climb and a short one-lane section.", src=MCR),
            dict(text="About 18 miles around from Milpitas.", src="Go Milpitas")]),
 dict(id="mp-old-piedmont", name="Old Piedmont Road", segment="Piedmont Rd up the hill (public part)",
      types=["tight"], traffic=4,
      traffic_note="Old neighborhood road. Homes and side streets the whole way.",
      notes="Narrow old road climbing above Piedmont Rd. Short and slow, and the far end is closed to cars.",
      cautions=["Homes", "Narrow", "Closed to cars at the north end"], says=[]),
 dict(id="mp-sweigert", name="Sweigert Road", segment="Canyon View Dr up the hill (public part)",
      types=["tight"], traffic=4,
      traffic_note="Short, narrow, with homes along it.",
      notes="Tiny steep hill road off the foothill neighborhoods. Public for less than a mile, then private drives.",
      cautions=["Homes", "Dead end", "Private beyond"], says=[]),
 dict(id="mp-marsh", name="Marsh Road", segment="Felter Rd to the gate",
      types=["climb"], traffic=1,
      traffic_note="Dead end off Felter. Almost nobody.",
      notes="Paved side road off Felter that climbs toward the ridge and stops at a locked ranch gate. Past the gate is private, no cars.",
      cautions=["Dead end at a gate", "Private beyond the gate", "Narrow"],
      says=[dict(text="Turn off Felter onto Marsh and it ends at a gate about 1.9 miles in.", src=BARF)]),
 dict(id="mp-geary", name="Pat Geary + Geary Road", segment="Calaveras Rd to Sunol Regional Wilderness",
      types=["flowing"], traffic=2,
      traffic_note="Quiet country road. Park visitors heading for the Sunol trailheads on weekends.",
      notes="Side road off the south end of Calaveras down the valley to the Sunol Regional Wilderness entrance.",
      cautions=["Park traffic on weekends", "Dead end at the park"], says=[]),
]
pullouts = {
 "mp-calaveras-climb": [dict(name="Ed Levin Park", lat=37.4577, lng=-121.8633, note="Sandy Wool Lake, restrooms")],
}
for r in roads:
    r["pullouts"] = pullouts.get(r["id"], [])
    r["combo"] = r["id"] in ("mp-calaveras-full", "mp-loop")
    s = side[r["id"]]
    r["access_points_per_mi"] = s["per_mi"]
area = dict(as_of=now[:10], name="Milpitas hills", center=[37.45, -121.84],
    roads=roads,
    status="Calaveras Rd is open. Santa Clara County lists a slip-out repair on it as pending (road open), and Milpitas closes the lower part for maintenance now and then, so check conditions before you go.",
    not_included=["Vista Ridge Dr, Country Club Dr, Weller Rd, Oakridge Rd (private)",
                  "Monument Peak Rd, Arroyo Hondo Rd and the park fire roads (dirt, no cars)",
                  "Marsh Rd past the gate (private)",
                  "Mt Hamilton Rd and Clayton Rd (San Jose side, Mt Hamilton is in The Twisties)"])
json.dump(area, open("SpeedWatch/Resources/milpitas.roads.json", "w"), indent=1, ensure_ascii=False)
geo = dict(source="OpenStreetMap", as_of=now, roads={
    k: dict(points=[[round(a, 6), round(b, 6)] for a, b in v], elevations=elev[k], source="OpenStreetMap + Open-Meteo elevation", derived_at=now)
    for k, v in lines.items()})
json.dump(geo, open("SpeedWatch/Resources/milpitas.geometry.json", "w"), separators=(",", ":"))
print(len(roads), "roads")
