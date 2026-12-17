"""Traces the Bay Area road-finder roads that have endpoints (no catalog line yet).

Runs in CI (the cloud sandbox can't reach OSRM or Open-Meteo). For each road it
routes from -> via -> to on the public OSRM demo server, prints the street
names the route used (so a wrong endpoint shows up), samples elevation from
Open-Meteo, and prints the result as BAYDUMP base64-gzip chunks.
Usage: python3 tools/trace_bayarea.py [id ...]
"""
import base64, gzip, json, sys, time, urllib.request
sys.path.insert(0, "tools/data")
from bayarea_input import ROADS

UA = {"User-Agent": "SpeedWatch-roads/1.0 (github.com/axstrod/speedwatch CI)"}

def get(url, tries=2):
    for k in range(tries):
        try:
            return json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=20))
        except Exception as ex:
            print("  retry", k, str(ex)[:120], flush=True); time.sleep(2 + 3 * k)
    return None

SERVERS = ["https://routing.openstreetmap.de/routed-car", "https://router.project-osrm.org"]

def route(pts):
    coords = ";".join(f"{p[1]:.5f},{p[0]:.5f}" for p in pts)
    j = None
    for base in SERVERS:
        j = get(f"{base}/route/v1/driving/{coords}?overview=full&geometries=geojson&steps=true")
        if j and j.get("code") == "Ok": break
    if not j or j.get("code") != "Ok": return None
    r = j["routes"][0]
    names = {}
    for leg in r["legs"]:
        for s in leg["steps"]:
            n = s.get("name") or s.get("ref") or "?"
            if s.get("ref") and s.get("name"): n = f'{s["name"]} ({s["ref"]})'
            names[n] = names.get(n, 0) + s["distance"]
    return [[round(c[1], 6), round(c[0], 6)] for c in r["geometry"]["coordinates"]], r["distance"], names

def elev(line, n=80):
    if len(line) < 2: return []
    step = max(1, len(line) // n)
    pts = line[::step][:100]
    lat = ",".join(f"{p[0]:.5f}" for p in pts); lng = ",".join(f"{p[1]:.5f}" for p in pts)
    j = get(f"https://api.open-meteo.com/v1/elevation?latitude={lat}&longitude={lng}")
    return (j or {}).get("elevation", []), pts

import os
want = set(sys.argv[1:])
OUT = "tools/data/bayarea.trace.json"
out = json.load(open(OUT)) if os.path.exists(OUT) else {}
for r in ROADS:
    if "frm" not in r or (want and r["id"] not in want) or (not want and r["id"] in out): continue
    pts = [r["frm"][:2]] + r.get("via", []) + [r["to"][:2]]
    res = route(pts)
    time.sleep(1.1)
    if not res:
        print(f"BAYROAD {r['id']} FAILED", flush=True); continue
    line, dist, names = res
    top = sorted(names.items(), key=lambda kv: -kv[1])[:5]
    print(f"BAYROAD {r['id']} {dist/1609.344:.1f}mi pts={len(line)} :: " + " | ".join(f"{n} {d/1609.344:.1f}" for n, d in top), flush=True)
    e = elev(line)
    time.sleep(1.1)
    out[r["id"]] = {"points": line, "elev": e[0] if e else [], "names": top}
    json.dump(out, open(OUT, "w"), separators=(",", ":"))
print("BAYDONE", len(out), flush=True)
sys.exit()
blob = base64.b64encode(gzip.compress(json.dumps(out, separators=(",", ":")).encode())).decode()
for n in range(0, len(blob), 30000):
    print(f"BAYDUMP {n // 30000} {blob[n:n + 30000]}", flush=True)
print("BAYDONE", len(out), flush=True)
