#!/usr/bin/env python3
import hashlib, json, math, os, re, sys, time, urllib.parse, urllib.request

ARCGIS = ("https://geo.sanjoseca.gov/server/rest/services/DOT/"
          "DOT_TrafficSignalsParkingOpsLayers/MapServer/26/query")
# overpass-api.de has banned this machine; tried in order, with retries.
OVERPASS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]
UA = "SpeedWatch-databuild/1.0 (one-off offline data build)"
CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".overpass_cache")
ABBR = {  # city abbreviation -> OSM full word
    "Ave": "Avenue", "Av": "Avenue", "Rd": "Road", "Ln": "Lane", "St": "Street",
    "Blvd": "Boulevard", "Dr": "Drive", "Expy": "Expressway",
    "Pkwy": "Parkway", "Ct": "Court", "Hwy": "Highway", "Wy": "Way",
    "N": "North", "S": "South", "E": "East", "W": "West",
}
BBOX = "37.12,-122.05,37.47,-121.63"   # San Jose
TRIM_M = 120
R = 6378137.0

def fetch_cameras():
    q = urllib.parse.urlencode({
        "where": "CAMERATYPE='Speed'",
        "outFields": "GlobalID,NAME,LOCATION,TRAVELDIRECTION,COUNCILDISTRICT",
        "outSR": "4326", "f": "geojson",
    })
    with urllib.request.urlopen(f"{ARCGIS}?{q}", timeout=30) as r:
        return json.load(r)["features"]

def clean_street(name):
    """'#3 - Blossom Hill Rd - 1' -> 'Blossom Hill Rd'"""
    s = re.sub(r"^\s*#\s*\w+\s*-\s*", "", name)
    s = re.sub(r"\s*-\s*\d+\s*$", "", s)
    return s.strip()

def name_regex(street):
    """Case-insensitive OSM name pattern accepting abbreviated or full words."""
    parts = []
    for tok in street.split():
        t = tok.rstrip(".")
        if t in ABBR:
            parts.append(f"({re.escape(t)}\\.?|{ABBR[t]})")
        else:
            parts.append(re.escape(t))
    # OSM often adds a direction the city omits ("South White Road").
    lead = "" if street.split()[0].rstrip(".") in "N S E W".split() else \
        r"((N|S|E|W|North|South|East|West)\.? )?"
    return "^" + lead + " ".join(parts) + "$"

def overpass(q):
    key = hashlib.sha1(q.encode()).hexdigest()[:16]
    cache = os.path.join(CACHE, key + ".json")
    if os.path.exists(cache):
        with open(cache) as f:
            return json.load(f)
    els = _overpass(q)
    time.sleep(1.5)                          # be polite to Overpass
    os.makedirs(CACHE, exist_ok=True)
    with open(cache, "w") as f:
        json.dump(els, f)
    return els

def _overpass(q):
    body = urllib.parse.urlencode({"data": q}).encode()
    last = None
    for attempt in range(6):
        for url in OVERPASS:
            try:
                req = urllib.request.Request(url, data=body,
                                             headers={"User-Agent": UA})
                with urllib.request.urlopen(req, timeout=90) as r:
                    d = json.loads(r.read().decode())
            except Exception as e:
                last = f"{url}: {e}"
                print(f"  . {last}", file=sys.stderr); continue
            if "elements" not in d:
                last = f"{url}: {d.get('error') or d.get('remark') or d}"
                continue
            if not d["elements"] and d.get("remark"):
                last = f"{url}: remark: {d['remark']}"; continue
            return d["elements"]
        time.sleep(10 * (attempt + 1))
    raise RuntimeError(f"all Overpass mirrors failed; last error: {last}")

def fetch_ways(street, lat, lng, radius=300):
    # One small spatial query per camera (cheap for the mirror), then match
    # the name locally, accepting abbreviated or spelled-out forms.
    q = (f'[out:json][timeout:60];'
         f'way["highway"](around:{radius},{lat:.6f},{lng:.6f});out geom;')
    rx = re.compile(name_regex(street), re.I)
    return [w for w in overpass(q)
            if rx.match(w.get("tags", {}).get("name", ""))]

def to_m(lat, lng, lat0, lng0):
    return (math.radians(lng - lng0) * R * math.cos(math.radians(lat0)),
            math.radians(lat - lat0) * R)

def to_ll(x, y, lat0, lng0):
    return (lat0 + math.degrees(y / R),
            lng0 + math.degrees(x / (R * math.cos(math.radians(lat0)))))

def project(p, a, b):
    """Closest point on segment a-b to p, plus distance. Local metres."""
    ax, ay = a; bx, by = b; px, py = p
    dx, dy = bx - ax, by - ay
    L2 = dx * dx + dy * dy
    t = 0.0 if L2 == 0 else max(0.0, min(1.0, ((px-ax)*dx + (py-ay)*dy) / L2))
    cx, cy = ax + t*dx, ay + t*dy
    return (cx, cy), math.hypot(px-cx, py-cy)

DRIVABLE = {"motorway", "trunk", "primary", "secondary", "tertiary",
            "unclassified", "residential"}   # no busway/service/footway/links
SNAP_MAX_M = 40        # furthest a zone's road may be from the camera point
HEADING_TOL = 75       # carriageway must run within this of the heading
TURN_MAX = 60          # largest bend followed when joining OSM pieces

def bearing_m(a, b):
    return (math.degrees(math.atan2(b[0] - a[0], b[1] - a[1])) + 360) % 360

def ang(a, b):
    return abs((a - b + 180) % 360 - 180)

def graph(ways, cam):
    """Directed edges (u, v) between OSM nodes, in local metres around cam.
    One-way roads give one direction (reversed for oneway=-1), others both."""
    lat0, lng0 = cam
    xy, edges, owner = {}, set(), {}
    for w in ways:
        t = w.get("tags", {})
        if t.get("highway") not in DRIVABLE:
            continue
        for nid, g in zip(w["nodes"], w["geometry"]):
            xy[nid] = to_m(g["lat"], g["lon"], lat0, lng0)
        ow = t.get("oneway", "no")
        if t.get("junction") == "roundabout" and ow == "no":
            ow = "yes"
        for u, v in zip(w["nodes"], w["nodes"][1:]):
            if u == v: continue
            if ow in ("yes", "true", "1"): edges.add((u, v))
            elif ow == "-1": edges.add((v, u))
            else: edges.add((u, v)); edges.add((v, u))
            owner.setdefault((u, v), (t, True))    # travel along way order
            owner.setdefault((v, u), (t, False))   # travel against it
    return xy, edges, owner

def zone(xy, edges, heading):
    """Line of travel for one heading: snap to the nearest edge running that
    way, then follow the road TRIM_M forward and back, ordered with traffic."""
    best = None
    for u, v in edges:
        brg = bearing_m(xy[u], xy[v])
        if ang(brg, heading) > HEADING_TOL: continue
        c, d = project((0, 0), xy[u], xy[v])
        if d <= SNAP_MAX_M and (best is None or d < best[0]):
            best = (d, u, v, c)
    if best is None:
        return None
    _, u0, v0, closest = best
    succ, pred = {}, {}
    for u, v in edges:
        succ.setdefault(u, []).append(v); pred.setdefault(v, []).append(u)

    def walk(prev_node, node, nbrs, forward):
        """From closest, through node, continuing along the straightest
        neighbour each time, clipped at exactly TRIM_M."""
        out, acc, prev, seen = [], 0.0, closest, {prev_node, node}
        cur_from = prev_node
        path.append((prev_node, node) if forward else (node, prev_node))
        while True:
            q = xy[node]; seg = math.dist(prev, q)
            if acc + seg >= TRIM_M:
                f = (TRIM_M - acc) / seg if seg else 0
                out.append((prev[0] + f*(q[0]-prev[0]), prev[1] + f*(q[1]-prev[1])))
                return out
            out.append(q); acc += seg; prev = q
            here = bearing_m(xy[cur_from], q) if forward else bearing_m(q, xy[cur_from])
            nxt = None
            for n in nbrs.get(node, []):
                if n in seen: continue
                b = bearing_m(q, xy[n]) if forward else bearing_m(xy[n], q)
                turn = ang(b, here)
                if turn <= TURN_MAX and (nxt is None or turn < nxt[0]):
                    nxt = (turn, n)
            if nxt is None:
                return out               # road ends (or splits sharply)
            cur_from, node = node, nxt[1]; seen.add(node)
            path.append((cur_from, node) if forward else (node, cur_from))

    path = []
    fwd = walk(u0, v0, succ, True)
    back = walk(v0, u0, pred, False)
    out = back[::-1] + [closest] + fwd
    out = [q for k, q in enumerate(out) if k == 0 or math.dist(q, out[k-1]) > 0.01]
    return out, bearing_m(xy[u0], xy[v0]), (u0, v0), path

MPH_PER_KMH = 0.621371

def parse_mph(v):
    """OSM maxspeed -> int mph. '30 mph', bare '30' (mph in the US),
    '50 km/h' / '50 kmh' (converted, rounded). None if absent/unparseable."""
    if v is None: return None, None
    s = v.strip().lower()
    m = re.fullmatch(r"(\d+(?:\.\d+)?)\s*(mph|km/h|kmh|kph)?", s)
    if not m: return None, f"unparsed {v!r}"
    n, unit = float(m.group(1)), m.group(2)
    if unit in ("km/h", "kmh", "kph"): return round(n * MPH_PER_KMH), f"km/h {v!r}"
    return round(n), (None if unit == "mph" else f"bare {v!r} read as mph")

def way_limit(tags, along):
    """Limit for travel along (True) or against (False) the way's node order:
    maxspeed:forward/backward first, then maxspeed. -> (mph, tag, note)"""
    for k in (("maxspeed:forward" if along else "maxspeed:backward"), "maxspeed"):
        if k in tags:
            mph, note = parse_mph(tags[k])
            return mph, f"{k}={tags[k]}", note
    return None, None, None

def headings(td):
    h = []
    if "EB" in td: h.append(90)
    if "WB" in td: h.append(270)
    if "NB" in td: h.append(0)
    if "SB" in td: h.append(180)
    return h or [0, 90, 180, 270]

SPEED_LOG = []

def main():
    cams = []
    for f in fetch_cameras():
        p, lng, lat = f["properties"], *f["geometry"]["coordinates"]
        street = clean_street(p["NAME"])
        ways = fetch_ways(street, lat, lng)
        if not ways:
            print(f"  ! no OSM way for {street}", file=sys.stderr); continue
        xy, edges, owner = graph(ways, (lat, lng))
        hs = headings(p["TRAVELDIRECTION"])
        zones = []
        for h in hs:
            z = zone(xy, edges, h)
            if z is None:
                print(f"  ! {p['LOCATION']}: no carriageway for heading {h}",
                      file=sys.stderr); continue
            line, brg, snap, path = z
            st, along = owner[snap]
            mph, tag, note = way_limit(st, along)
            seen = {way_limit(*owner[e])[0] for e in path} - {None}
            if mph is None and len(seen) == 1:   # snapped piece untagged
                mph = seen.pop(); tag = "(adjacent way in zone) maxspeed"
            if len(seen | ({mph} - {None})) > 1:
                note = (note + "; " if note else "") +                     f"zone crosses ways with limits {sorted(seen | {mph} - {None})}"
            SPEED_LOG.append((p["LOCATION"], h, mph, tag, note,
                              st.get("name"), st.get("highway")))
            zones.append({"heading": h, "bearing": round(brg, 1),
                          "speedLimitMph": mph,
                          "line": [[round(a, 7), round(b, 7)] for a, b in
                                   (to_ll(x, y, lat, lng) for x, y in line)]})
        if not zones:
            print(f"  ! no zones for {p['LOCATION']}", file=sys.stderr); continue
        cams.append({
            "id": p["GlobalID"], "street": street,
            "segment": p["LOCATION"], "district": p["COUNCILDISTRICT"],
            "headings": hs,
            # lower of the zone limits if directions disagree (zones keep theirs)
            "speedLimitMph": min((z["speedLimitMph"] for z in zones
                                  if z["speedLimitMph"] is not None), default=None),
            "lat": lat, "lng": lng,
            "zones": zones,
            "source": "City of San Jose DOT",
        })
    json.dump({"version": time.strftime("%Y-%m-%d"), "cameras": cams},
              open("SpeedWatch/Resources/cameras.json", "w"), indent=1)
    print(f"wrote {len(cams)} cameras")
    json.dump(SPEED_LOG, open(os.path.join(CACHE, "..", "validation",
              "speed_join.json"), "w"), indent=1)

main()
