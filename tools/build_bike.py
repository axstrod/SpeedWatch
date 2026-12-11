#!/usr/bin/env python3
"""Build SpeedWatch/Resources/bike.ucsc.json from the OpenStreetMap dumps that
tools/fetch_trails.py (OSMDUMP) and tools/fetch_bounds.py (BOUNDSDUMP) print in CI.

    python3 tools/build_bike.py osm.json bounds.json SpeedWatch/Resources/bike.ucsc.json

Classification, land manager and bike access follow the research doc
"UCSC mountain bike trails: master inventory". Nothing here is invented: lines,
names and tags come from OpenStreetMap; access comes from the land managers'
published rules (sources listed per trail); unrated values stay null.
"""
import collections, json, math, re, sys, time

osm = json.load(open(sys.argv[1]))
bnd = json.load(open(sys.argv[2]))
OUT = sys.argv[3]

def R(x, n=5): return round(x, n)

# ---- land managers (ray casting over the outer member segments) ----
els = {e["id"]: e for e in bnd["elements"]}
def segs_of(e):
    S = []
    geoms = [e["geometry"]] if e["type"] == "way" else \
        [m["geometry"] for m in e.get("members", []) if m.get("role", "outer") in ("outer", "") and "geometry" in m]
    for g in geoms:
        S += [((g[i]["lat"], g[i]["lon"]), (g[i + 1]["lat"], g[i + 1]["lon"])) for i in range(len(g) - 1)]
    return S
MAN = {"ucsc": 670613089, "wilder": 7087507, "cowell": 7091570, "pogonip": 9493107}
POLY = {k: segs_of(els[v]) for k, v in MAN.items() if v in els}
def inside(S, p):
    c = False
    for a, b in S:
        if (a[0] > p[0]) != (b[0] > p[0]) and p[1] < (b[1] - a[1]) * (p[0] - a[0]) / (b[0] - a[0]) + a[1]:
            c = not c
    return c
def manager(p):
    for k, S in POLY.items():
        if inside(S, p): return k
    return "other"

def dist(a, b):
    return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * math.cos(math.radians(37)))

def simplify(pts, tol=2.5):
    if len(pts) < 3: return pts
    a, b = pts[0], pts[-1]
    best, idx = 0, 0
    for i in range(1, len(pts) - 1):
        p = pts[i]
        # distance from p to segment ab in metres (local projection)
        ax, ay = 0, 0
        bx, by = (b[1] - a[1]) * 111320 * math.cos(math.radians(37)), (b[0] - a[0]) * 111320
        px, py = (p[1] - a[1]) * 111320 * math.cos(math.radians(37)), (p[0] - a[0]) * 111320
        L2 = bx * bx + by * by
        t = 0 if L2 == 0 else max(0, min(1, (px * bx + py * by) / L2))
        d = math.hypot(px - t * bx, py - t * by)
        if d > best: best, idx = d, i
    if best <= tol: return [a, b]
    return simplify(pts[:idx + 1], tol)[:-1] + simplify(pts[idx:], tol)

ways = [w for w in osm["ways"] if w["tags"].get("highway") in ("path", "track", "bridleway", "cycleway", "footway")]
for w in ways:
    w["pts"] = [tuple(p) for p in w["pts"]]
    w["mid"] = w["pts"][len(w["pts"]) // 2]
    w["man"] = manager(w["mid"])

def inscope(w):
    la, lo = w["mid"]
    if w["man"] in ("ucsc", "pogonip"): return True
    return w["man"] in ("wilder", "cowell") and 36.975 < la < 37.045 and -122.105 < lo < -122.03

EXCL = {'CLM Path', 'LMC Path', 'Crown Nine Path', 'Trail from Woods Cove Park to Ocean Street Extension', 'Rail Trail',
        'Golf Club Drive', 'Dos Puentes Trail', 'DuBois Trail', 'Harvey West Trail', 'Limestone Path', 'Pond Path',
        'Quarry Path', 'Old Stage Trail', 'Steeple Trail', 'Wagner Grove Trail', 'Scenic Drive', 'Nature Trail',
        'Indian Creek Trail', 'Shrine Way', 'Seep Zone Interpretive Trail', 'Pogonip Creek Nature Loop',
        'Redwood Grove Loop Trail', 'Picnic Loop', 'Majors Creek Vista', 'Bear Mountain Trail', 'Meadow Trail',
        'Zayante Trail', 'Columbine Trail', 'Diversion Dam Trail', 'River Trail', 'Highway 9 to Train Tracks',
        'broken tail', 'Cardiff House-High Street Path', 'OPERS Cycleway', 'The Webster Way',
        'The Webster Way (downhill)', 'The Webster Way (uphill)', 'Farm Road', 'Sycamore Grove Nature Trail',
        'To Graham Hill Equestrian', 'To Powder Mill Trail'}
SEG = {'Upper Magic Carpet': 'Magic Carpet', 'Upper Magic Carpet (Alt Line)': 'Magic Carpet',
       'Lower Magic Carpet': 'Magic Carpet', 'Magic Carpet Return': 'Magic Carpet',
       'Lower Pipeline / Pipe Dream': 'Pipeline / Pipe Dream', 'Lower Broncos': 'Broncos', 'Upper Ballz': 'Ballz',
       'Sidewinder/15 Turns': 'Sidewinder', 'Doopa Loopa': 'Doopa Loompa', 'Bottom of the Low Road': 'an unnamed "Low Road"',
       'Airberms': 'Airborne', 'North Fuel Break Road': 'Fuel Break Road', 'South Fuel Break Road': 'Fuel Break Road',
       'Fern Trail (faint, fragmented, indistinct)': 'Fern Trail', 'Eucalyptus cutoff': 'Eucalyptus Loop',
       'Lizard Cutoff': 'Lizard'}
CONN = {'Carpet Connector', 'Airborne-Chupacabra', 'Chupacabra-Airborne', 'Chupa Cut', 'Spring Box Shortcut',
        'Down to Railway', 'UCSC Connector/Cave Gulch', 'Rincon Connector Trail', 'East Road', 'Fun Dip', 'Airside',
        'Carpet Knife', 'Dark Antlers', 'Deer Monster', 'Sicky Sweet', 'Side Saddle', 'Fenceline', 'Bus Stop', 'West Loop'}
ALT = {'U-Con Trail': ['University Connector'], 'Rincon Trail': ['Rincon Road'],
       'Pipeline / Pipe Dream': ['Pipeline', 'Pipe Dream'], 'Mushroom Hunter / 420': ['Mushroom Hunter', '420'],
       'Sidewinder': ['15 Turns'], 'Engelsman Loop Trail': ['Englesmans'], 'Rock and Roll': ['Rock & Roll'],
       'Doopa Loompa': ['Doopa Loopa'], 'Seltzer': ['Seltzer Connector']}
S_OSM = {"name": "OpenStreetMap", "url": "https://www.openstreetmap.org/copyright"}
S_TFU = {"name": "Trailforks: UCSC trails", "url": "https://www.trailforks.com/region/ucsc/trails/"}
S_TFU2 = {"name": "Trailforks: UCSC region", "url": "https://www.trailforks.com/region/ucsc/"}
S_TFS = {"name": "Trailforks: Santa Cruz trails", "url": "https://www.trailforks.com/region/santa-cruz/trails/"}
S_MTBP = {"name": "MTB Project: UCSC Route", "url": "https://www.mtbproject.com/trail/7074647/ucsc-route"}
S_SCTP = {"name": "Santa Cruz Trails: Pogonip", "url": "https://santacruztrails.org/trails/pogonip/"}
S_SCTU = {"name": "Santa Cruz Trails: UCSC", "url": "https://santacruztrails.org/trails/ucsc/"}
S_HC = {"name": "CA State Parks: Henry Cowell", "url": "https://www.parks.ca.gov/?page_id=546"}
S_MBOSC = {"name": "MBoSC: trails", "url": "https://www.mbosc.org/trails"}
S_CHP = {"name": "City on a Hill Press (2016)", "url": "https://cityonahillpress.com/2016/04/27/the-uncertain-future-of-biking-in-upper-campus/"}
NAMED = {  # independent sources that name the trail (pages actually opened)
    S_TFU["name"]: {'44 Logs', 'Across Campus', 'Camper Park', 'Rock and Roll', 'Star Wars'},
    S_TFU2["name"]: {'Chinquapin Road', 'Red Hill Road', 'Spring Road', 'Fuel Break Road', 'West Road', 'Sweetness'},
    S_TFS["name"]: {'Emma McCrary Trail', 'Rincon Connector Trail', 'U-Con Trail', 'Old Cabin Trail', 'Twin Oaks Trail',
                    'Wild Boar Trail', 'Wilder Ridge Loop', 'Lizard', 'Engelsman Loop Trail', 'Eucalyptus Loop',
                    'Zane Gray Cutoff', 'Enchanted Loop', 'Seltzer'},
    S_MTBP["name"]: {'Chinquapin Trail', 'Sweetness', 'Mailboxes', 'Rock and Roll', 'Upper Magic Carpet', 'Lower Magic Carpet'},
    S_SCTP["name"]: {'Rincon Connector Trail', 'Rincon Trail', 'U-Con Trail', 'Emma McCrary Trail', 'Fern Trail', 'Ohlone Trail'},
    S_HC["name"]: {'Pipeline Road', 'Rincon Fire Road', 'Ridge Fire Road', 'Powder Mill Fire Road'},
}
SRCMAP = {s["name"]: s for s in (S_TFU, S_TFU2, S_TFS, S_MTBP, S_SCTP, S_HC)}
HC_OPEN = {'Pipeline Road', 'Rincon Fire Road', 'Ridge Fire Road', 'Powder Mill Fire Road'}
POG_OPEN = {'Rincon Connector Trail', 'Rincon Trail', 'U-Con Trail', 'Emma McCrary Trail'}
AREA_NAME = {"ucsc": "UCSC campus", "cowell": "Henry Cowell Redwoods SP", "pogonip": "Pogonip (City of Santa Cruz)",
             "wilder": "Wilder Ranch SP", "other": "Land owner not mapped"}

sc = [w for w in ways if inscope(w)]
named = collections.defaultdict(list)
unnamed = []
for w in sc:
    n = w["tags"].get("name")
    if n and w["tags"]["highway"] != "footway" and n not in EXCL:
        named[n].append(w)
    elif not n and w["tags"]["highway"] in ("path", "track"):
        unnamed.append(w)

def slug(n): return "b-" + re.sub(r"[^a-z0-9]+", "-", n.lower()).strip("-")

nodeidx = collections.defaultdict(set)
for n, ws in named.items():
    for w in ws:
        for p in w["pts"]:
            nodeidx[p].add(n)

def chain(ws):
    """Longest run of ways joined end to end (for the elevation profile)."""
    segs = [list(w["pts"]) for w in ws]
    best = []
    for start in range(len(segs)):
        path, used = list(segs[start]), {start}
        grew = True
        while grew:
            grew = False
            for i, s in enumerate(segs):
                if i in used: continue
                if s[0] == path[-1]: path += s[1:]
                elif s[-1] == path[-1]: path += s[::-1][1:]
                elif s[-1] == path[0]: path = s[:-1] + path
                elif s[0] == path[0]: path = s[::-1][:-1] + path
                else: continue
                used.add(i); grew = True
        if sum(dist(path[i - 1], path[i]) for i in range(1, len(path))) > \
           sum(dist(best[i - 1], best[i]) for i in range(1, len(best))): best = path
    return best

trails = []
for n, ws in sorted(named.items()):
    L = sum(w["len"] for w in ws)
    mi = L / 1609.34
    mans = collections.Counter()
    for w in ws: mans[w["man"]] += w["len"]
    man = mans.most_common(1)[0][0]
    tg = collections.Counter()
    for w in ws:
        for k in ("bicycle", "highway", "mtb:scale", "surface"):
            if k in w["tags"]: tg[(k, w["tags"][k])] += w["len"]
    def share(k, vals):
        tot = sum(x for (kk, _), x in tg.items() if kk == k)
        return sum(x for (kk, v), x in tg.items() if kk == k and v in vals) / tot if tot else 0
    yes, no = share("bicycle", ("yes", "designated", "permissive")), share("bicycle", ("no",))
    track = share("highway", ("track",)) > 0.5
    if n in SEG: kind, parent = "segment", SEG[n]
    elif n in CONN or mi < 0.12: kind, parent = "connector", None
    elif track or re.search(r"Road", n): kind, parent = "road", None
    else: kind, parent = "trail", None

    note = ""
    if man == "pogonip":
        access = "open" if n in POG_OPEN else "closed"
        note = "City of Santa Cruz: open to bikes." if access == "open" else "City of Santa Cruz: hiking only."
        if n == "Rincon Trail": note = "Open to bikes from Highway 9 to the U-Con / Emma McCrary junction only."
    elif man == "ucsc":
        if (track or n == "U-Con Trail") and yes > 0.5: access, note = "open", "UCSC: bikes allowed on fire and access roads."
        elif track and no <= 0.5: access, note = "unknown", "UCSC fire road without a mapped bike rule: check signs."
        else: access, note = "unsanctioned", "UCSC bans bikes on singletrack (code 24). Riding is tolerated but not permitted; possible ticket."
    elif man == "cowell":
        if n in HC_OPEN: access, note = "open", "Henry Cowell lists this fire road as open to bikes."
        elif track and yes <= 0.5 and no <= 0.5: access, note = "unknown", "Henry Cowell road not on the park's bike list: check signs."
        else: access, note = "unsanctioned", "Henry Cowell allows bikes only on four fire roads. Riding here is tolerated but not permitted; possible ticket."
    elif man == "wilder":
        if yes > 0.5: access, note = "open", "Wilder Ranch: open to bikes (OpenStreetMap bike tag)."
        elif no > 0.5: access, note = "closed", "Wilder Ranch: closed to bikes (OpenStreetMap bike tag)."
        else: access, note = "unknown", "Wilder Ranch: no bike rule mapped. Check the park map before riding."
    else:
        access, note = "unknown", "Land owner not mapped."
    if 0.2 < yes < 0.8 and 0.2 < no < 0.8 and n not in HC_OPEN:
        access, note = "disputed", "OpenStreetMap marks bikes allowed on some pieces and not on others."

    srcs = [k for k, v in NAMED.items() if n in v]
    ver = "verified" if srcs else "probable"
    if n in ("Doopa Loompa", "Doopa Loopa", "Sidewinder", "Sidewinder/15 Turns"): ver = "disputed"
    if n.startswith("Fern Trail (faint"): ver = "unverified"
    sources = [S_OSM] + [SRCMAP[k] for k in srcs]
    if man == "ucsc": sources += [S_SCTU, S_CHP]
    if man == "cowell" and S_HC not in sources: sources.append(S_HC)
    if man == "pogonip" and S_SCTP not in sources: sources.append(S_SCTP)

    scales = [int(v) for (k, v) in tg if k == "mtb:scale" and v.isdigit()]
    tech = None if not scales else {0: 1, 1: 2, 2: 3, 3: 4}.get(max(scales), 5)
    surf = collections.Counter({v: x for (k, v), x in tg.items() if k == "surface"}).most_common(1)
    conn = sorted({slug(m) for w in ws for p in w["pts"] for m in nodeidx[p] if m != n})
    lines = [[[R(p[0]), R(p[1])] for p in simplify(w["pts"])] for w in ws]
    prof = chain(ws)
    cnt = collections.Counter(p for w in ws for p in (w["pts"][0], w["pts"][-1]))
    ends = [p for p, c in cnt.items() if c == 1] or [ws[0]["pts"][0], ws[-1]["pts"][-1]]
    trails.append({
        "id": slug(n), "name": n, "alt": ALT.get(n, []), "kind": kind, "parent": parent,
        "area": AREA_NAME[man], "access": access, "accessNote": note, "verification": ver,
        "lengthMi": round(mi, 2), "tech": tech, "techSource": "OpenStreetMap mtb:scale" if tech else None,
        "surface": surf[0][0] if surf else None,
        "start": [R(ends[0][0]), R(ends[0][1])], "end": [R(ends[-1][0]), R(ends[-1][1])],
        "connects": conn, "sources": sources, "lines": lines,
        "profileLine": [[R(p[0]), R(p[1])] for p in simplify(prof, 4)],
        "elevationFt": None, "gainFt": None, "lossFt": None, "avgGradePct": None, "maxGradePct": None,
        "steepness": None, "osmWays": [w["id"] for w in ws],
    })

for t in trails:  # connector ids that point at excluded names drop out
    ids = {x["id"] for x in trails}
    t["connects"] = [c for c in t["connects"] if c in ids]

out = {
    "version": 1,
    "built": time.strftime("%Y-%m-%d", time.gmtime()),
    "attribution": "Trail lines © OpenStreetMap contributors (ODbL). Access rules from the land managers listed per trail.",
    "accessPoints": [
        {"id": "ap-twin-gates", "name": "Twin Gates", "lat": 37.01777, "lng": -122.07931, "verification": "verified",
         "note": "Empire Grade at the northwest corner of campus. Chinquapin Road (open) and Chinquapin Trail (open) start here; the singletrack around it is unsanctioned."},
        {"id": "ap-rincon-hwy9", "name": "Rincon trailhead (Highway 9)", "lat": 37.009313, "lng": -122.049236, "verification": "probable",
         "note": "Gated gravel Rincon Road climbs from here to the Rincon Connector and U-Con into UCSC, all open to bikes. Matches your description; the 20 MPH sign isn't in the map data."},
    ],
    "routes": [
        {"id": "r-legal-campus", "name": "Legal campus climb", "kind": "legal",
         "trails": ["b-rincon-trail", "b-rincon-connector-trail", "b-u-con-trail", "b-fuel-break-road", "b-chinquapin-road"],
         "note": "Every piece is open to bikes. Distance is the sum of the trails' mapped lengths."},
        {"id": "r-mtbp-ucsc", "name": "UCSC Route (MTB Project)", "kind": "published",
         "trails": ["b-chinquapin-trail", "b-sweetness", "b-upper-magic-carpet", "b-lower-magic-carpet", "b-mailboxes", "b-rock-and-roll"],
         "note": "12.9 mi, 2,272 ft up and down, 90% singletrack per MTB Project; mostly unsanctioned. Rated 3.0/5 from 2 votes.",
         "url": "https://www.mtbproject.com/trail/7074647/ucsc-route"},
    ],
    "reviews": [
        {"target": "r-mtbp-ucsc", "platform": "MTB Project", "rating": 3.0, "votes": 2,
         "summary": "Difficulty votes: 67% Very Difficult, 33% Difficult.", "url": "https://www.mtbproject.com/trail/7074647/ucsc-route"},
    ],
    "gaps": [
        "590 unnamed mapped path pieces (about 53 mi) aren't named in the map data; they show as thin grey lines.",
        "Trailforks lists Dusty's and Wizard in Pogonip, but no mapped line carries those names.",
        "Trailforks shows only 5 of the 18 UCSC trails it counts.",
        "Jumps, drops and other features: no reliable source found, so none are listed.",
        "Rider reviews: only one route has a platform rating.",
    ],
    "trails": trails,
    "unnamed": [[[R(p[0]), R(p[1])] for p in simplify(w["pts"], 4)] for w in unnamed],
}
json.dump(out, open(OUT, "w"), separators=(",", ":"))
c = collections.Counter(t["kind"] for t in trails)
print(len(trails), dict(c), collections.Counter(t["access"] for t in trails), len(unnamed), "unnamed")
