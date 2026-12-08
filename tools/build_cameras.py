#!/usr/bin/env python3
import json, math, sys, time, urllib.parse, urllib.request

ARCGIS = ("https://geo.sanjoseca.gov/server/rest/services/DOT/"
          "DOT_TrafficSignalsParkingOpsLayers/MapServer/26/query")
OVERPASS = "https://overpass-api.de/api/interpreter"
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

def fetch_ways(street):
    q = f'[out:json][timeout:60];way["name"="{street}"]({BBOX});out geom;'
    req = urllib.request.Request(OVERPASS, data=q.encode())
    with urllib.request.urlopen(req, timeout=90) as r:
        return json.load(r)["elements"]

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

def trim(way, cam):
    lat0, lng0 = cam
    pts = [to_m(p["lat"], p["lon"], lat0, lng0) for p in way["geometry"]]
    best = min((project((0,0), pts[i], pts[i+1])[1], i,
                project((0,0), pts[i], pts[i+1])[0])
               for i in range(len(pts)-1))
    _, i, closest = best
    # walk outwards TRIM_M in both directions along the polyline
    out, acc = [closest], 0.0
    for j in range(i, len(pts)-1):
        seg = math.dist(pts[j], pts[j+1]); acc += seg
        out.append(pts[j+1])
        if acc >= TRIM_M: break
    acc = 0.0
    for j in range(i, 0, -1):
        seg = math.dist(pts[j], pts[j-1]); acc += seg
        out.insert(0, pts[j-1])
        if acc >= TRIM_M: break
    return [to_ll(x, y, lat0, lng0) for x, y in out]

def headings(td):
    h = []
    if "EB" in td: h.append(90)
    if "WB" in td: h.append(270)
    if "NB" in td: h.append(0)
    if "SB" in td: h.append(180)
    return h or [0, 90, 180, 270]

def main():
    cams = []
    for f in fetch_cameras():
        p, lng, lat = f["properties"], *f["geometry"]["coordinates"]
        street = p["NAME"].split(" - ", 1)[-1].strip()
        ways = fetch_ways(street)
        if not ways:
            print(f"  ! no OSM way for {street}", file=sys.stderr); continue
        ways.sort(key=lambda w: min(project((0,0),
            to_m(g["lat"], g["lon"], lat, lng),
            to_m(h["lat"], h["lon"], lat, lng))[1]
            for g, h in zip(w["geometry"], w["geometry"][1:])))
        cams.append({
            "id": p["GlobalID"], "street": street,
            "segment": p["LOCATION"], "district": p["COUNCILDISTRICT"],
            "headings": headings(p["TRAVELDIRECTION"]),
            "speedLimitMph": None,          # joined in step 1.5
            "lat": lat, "lng": lng,
            "line": trim(ways[0], (lat, lng)),
            "source": "City of San Jose DOT",
        })
        time.sleep(1.5)                      # be polite to Overpass
    json.dump({"version": time.strftime("%Y-%m-%d"), "cameras": cams},
              open("SpeedWatch/Resources/cameras.json", "w"), indent=1)
    print(f"wrote {len(cams)} cameras")

main()
