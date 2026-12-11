#!/usr/bin/env python3
"""Fetch UCSC-area trail geometry from OpenStreetMap (Overpass) plus terrain
elevations (Open-Meteo, ~90 m DEM) and print a compressed dump to stdout.

Runs on the CI runner (the cloud sandbox can't reach Overpass). Output:
    TRAILSDUMP <n> <base64 chunk>   (concatenate chunks, base64-decode, gunzip → JSON)
"""
import base64, gzip, json, math, sys, time, urllib.parse, urllib.request

BBOX = (36.955, -122.115, 37.065, -122.010)   # S, W, N, E: UCSC, Pogonip, Wilder Ranch, Henry Cowell edge
MIRRORS = ["https://overpass-api.de/api/interpreter",
           "https://overpass.kumi.systems/api/interpreter",
           "https://overpass.private.coffee/api/interpreter",
           "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]
UA = {"User-Agent": "SpeedWatch-trails/1.0 (CI build)"}

q = f"""[out:json][timeout:120];
(
  way["highway"~"^(path|track|footway|cycleway|bridleway)$"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  node["barrier"="gate"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  relation["route"~"^(mtb|bicycle|hiking)$"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["boundary"="protected_area"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["leisure"="nature_reserve"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
);
out tags geom;"""

data = None
for rnd in range(4):
    for url in MIRRORS:
        try:
            req = urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(), headers=UA)
            raw = urllib.request.urlopen(req, timeout=180).read()
            try:
                data = json.loads(raw)
            except ValueError:
                print(f"overpass {url}: non-JSON reply: {raw[:200]!r}", file=sys.stderr)
                continue
            print(f"overpass ok from {url}: {len(data.get('elements', []))} elements", file=sys.stderr)
            break
        except Exception as e:
            print(f"overpass {url} failed: {e}", file=sys.stderr)
    if data is not None:
        break
    time.sleep(20 + rnd * 20)
if data is None:
    sys.exit("no overpass mirror answered")

def hav(a, b):
    R = 6371000.0
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp, dl = p2 - p1, math.radians(b[1] - a[1])
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.asin(math.sqrt(h))

ways = []
for el in data["elements"]:
    if el["type"] == "way" and "geometry" in el and "highway" in el.get("tags", {}):
        pts = [(round(g["lat"], 6), round(g["lon"], 6)) for g in el["geometry"]]
        ways.append({"id": el["id"], "tags": el["tags"], "pts": pts,
                     "len": round(sum(hav(pts[i - 1], pts[i]) for i in range(1, len(pts))), 1)})
gates = [{"id": e["id"], "lat": e["lat"], "lon": e["lon"], "tags": e.get("tags", {})}
         for e in data["elements"] if e["type"] == "node"]
rels = [{"id": e["id"], "tags": e.get("tags", {}),
         "members": [m["ref"] for m in e.get("members", []) if m["type"] == "way"]}
        for e in data["elements"] if e["type"] == "relation"]
areas = [{"id": e["id"], "tags": e.get("tags", {}),
          "pts": [(round(g["lat"], 5), round(g["lon"], 5)) for g in e.get("geometry", [])][::3]}
         for e in data["elements"] if e["type"] == "way" and "highway" not in e.get("tags", {})]

def dump(tag, obj):
    blob = base64.b64encode(gzip.compress(json.dumps(obj, separators=(",", ":")).encode())).decode()
    for n in range(0, len(blob), 30000):
        print(f"{tag} {n // 30000} {blob[n:n + 30000]}", flush=True)
    print(f"{tag}DONE {len(blob)}", file=sys.stderr, flush=True)

dump("OSMDUMP", {"bbox": BBOX, "ways": ways, "gates": gates, "relations": rels, "areas": areas})

# Elevations for every vertex of named / tracked ways, sampled ≤ every ~25 m.
need = {}
for w in ways:
    for p in w["pts"]:
        need[p] = None
keys = list(need)
print(f"{len(ways)} ways, {len(keys)} vertices; fetching elevations", file=sys.stderr)
for i in range(0, len(keys), 100):
    chunk = keys[i:i + 100]
    url = "https://api.open-meteo.com/v1/elevation?latitude=" + ",".join(str(p[0]) for p in chunk) + \
          "&longitude=" + ",".join(str(p[1]) for p in chunk)
    for attempt in range(2):
        try:
            ev = json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=20))["elevation"]
            for p, e in zip(chunk, ev):
                need[p] = e
            break
        except Exception as e:
            print(f"elev chunk {i} attempt {attempt}: {e}", file=sys.stderr)
            time.sleep(2)
    time.sleep(0.25)
for w in ways:
    w["ele"] = [need.get(p) for p in w["pts"]]

out = {"bbox": BBOX, "fetched": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
       "source": "OpenStreetMap contributors (ODbL) via Overpass; elevations Open-Meteo (Copernicus 90 m DEM)",
       "ways": ways, "gates": gates, "relations": rels, "areas": areas}
dump("TRAILSDUMP", out)
