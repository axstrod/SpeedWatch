"""Builds Resources/bayarea.roads.json and bayarea.geometry.json for the Bay Area
road finder from tools/data/bayarea_input.py plus the CI trace
(tools/data/bayarea.trace.json, decoded from the BAYDUMP log lines).

  python3 tools/build_bayarea.py --decode job.log   # log -> bayarea.trace.json
  python3 tools/build_bayarea.py                    # -> Resources
"""
import base64, gzip, json, math, re, sys
sys.path.insert(0, "tools/data")
from bayarea_input import ROADS, NAMES

RES = "SpeedWatch/Resources/"
TRACE = "tools/data/bayarea.trace.json"
MOODS = ["calm", "views", "twisty", "coast", "redwoods", "flowing", "wine", "quiet", "lights"]

if len(sys.argv) > 2 and sys.argv[1] == "--decode":
    chunks = {}
    for line in open(sys.argv[2], encoding="utf-8", errors="ignore"):
        m = re.search(r"BAYDUMP (\d+) (\S+)", line)
        if m: chunks[int(m.group(1))] = m.group(2)
    data = json.loads(gzip.decompress(base64.b64decode("".join(chunks[k] for k in sorted(chunks)))))
    old = json.load(open(TRACE)) if __import__("os").path.exists(TRACE) else {}
    old.update(data)
    json.dump(old, open(TRACE, "w"), separators=(",", ":"))
    print("decoded", len(data), "roads; trace now", len(old))
    sys.exit()

def dist(a, b):
    k = math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * k)

def simplify(pts, tol=3.0):
    if len(pts) < 3: return pts
    def perp(p, a, b):
        k = math.cos(math.radians(a[0]))
        ax, ay, bx, by, px, py = a[1]*k, a[0], b[1]*k, b[0], p[1]*k, p[0]
        dx, dy = bx - ax, by - ay
        if dx == 0 and dy == 0: return dist(p, a)
        t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
        return dist(p, [ay + t * dy, (ax + t * dx) / k])
    keep = [False] * len(pts); keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        i, j = stack.pop()
        best, idx = 0, -1
        for x in range(i + 1, j):
            d = perp(pts[x], pts[i], pts[j])
            if d > best: best, idx = d, x
        if best > tol:
            keep[idx] = True; stack += [(i, idx), (idx, j)]
    return [p for p, k in zip(pts, keep) if k]

def length_mi(pts): return sum(dist(pts[i], pts[i + 1]) for i in range(len(pts) - 1)) / 1609.344

catalog = {d["id"]: d for d in json.load(open(RES + "drives.catalog.json"))["drives"]}
lines = {}
for f in ["roads.geometry.json", "drives.geometry.json"]:
    lines.update(json.load(open(RES + f))["roads"])
trace = json.load(open(TRACE)) if __import__("os").path.exists(TRACE) else {}

roads, geo, missing = [], {}, []
for r in ROADS:
    tw, fl, vw, tr, pd, bk, rm = r["t"]
    if "drive" in r:
        d = catalog[r["drive"]]
        name, seg, key = d["name"], d["segment"], d["survey"]
        pts = lines[key]["points"]
    else:
        name, seg = NAMES[r["id"]]
        key = "ba-" + r["id"]
        t = trace.get(r["id"])
        if not t:
            missing.append(r["id"]); continue
        pts = simplify(t["points"])
        geo[key] = {"points": pts, "elevations": [round(e, 1) for e in t.get("elev", [])],
                    "source": t.get("source", "OSRM (OpenStreetMap) route between hand-placed endpoints"), "derived_at": "2026-12-17T00:00:00Z"}
    assert all(m in MOODS for m in r["moods"]), r["id"]
    roads.append({
        "id": r["id"], "name": name, "segment": seg, "region": r["region"], "moods": r["moods"],
        "twisty": tw, "flow": fl, "views": vw, "traffic": tr, "peds": pd, "bikes": bk, "remote": rm,
        "night": r["night"], "note": r["note"], "cautions": r["cautions"], "best": r["best"],
        "line": key, "length_mi": round(length_mi(pts), 1), "drive": r.get("drive"),
    })

json.dump({"as_of": "2026-12-17", "source": "Hand-rated by SpeedWatch from maps, road data and local knowledge; lines from the traced catalog or OSRM.",
           "roads": roads}, open(RES + "bayarea.roads.json", "w"), indent=0, ensure_ascii=False)
json.dump({"source": "OSRM routes over OpenStreetMap between hand-placed endpoints, six roads from US Census TIGER/Line 2026; elevation Open-Meteo (Copernicus DEM 90 m)",
           "as_of": "2026-12-17", "roads": geo}, open(RES + "bayarea.geometry.json", "w"), separators=(",", ":"))
from collections import Counter
print(len(roads), "roads,", len(geo), "new lines; missing:", missing)
print(Counter(m for r in roads for m in r["moods"]))
