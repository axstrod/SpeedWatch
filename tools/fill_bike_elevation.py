#!/usr/bin/env python3
"""Fill elevation profiles in SpeedWatch/Resources/bike.ucsc.json (runs in CI;
the cloud sandbox can't reach the elevation services).

Elevations: USGS 3DEP Elevation Point Query Service (1–10 m lidar-based DEM),
falling back to Open-Meteo (Copernicus 90 m) per point when USGS fails.
Prints BIKEDUMP chunks (base64 gzip of the filled JSON).
"""
import base64, gzip, json, math, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor

PATH = "SpeedWatch/Resources/bike.ucsc.json"
data = json.load(open(PATH))
UA = {"User-Agent": "SpeedWatch-trails/1.0 (CI build)"}

def dist(a, b):
    return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * math.cos(math.radians(37)))

def sample(line, step=25.0, cap=90):
    total = sum(dist(line[i - 1], line[i]) for i in range(1, len(line)))
    if total == 0: return [(0.0, line[0])]
    step = max(step, total / cap)
    out, d, i, pos = [(0.0, tuple(line[0]))], 0.0, 1, step
    acc = 0.0
    while i < len(line):
        seg = dist(line[i - 1], line[i])
        while seg > 0 and acc + seg >= pos:
            t = (pos - acc) / seg
            p = (line[i - 1][0] + t * (line[i][0] - line[i - 1][0]), line[i - 1][1] + t * (line[i][1] - line[i - 1][1]))
            out.append((pos, p)); pos += step
        acc += seg; i += 1
    if total - out[-1][0] > step * 0.3: out.append((total, tuple(line[-1])))
    return out

T0 = time.time()
BUDGET = 24 * 60   # seconds for USGS; whatever is left falls back to Open-Meteo

def usgs(p):
    if time.time() - T0 > BUDGET: return None, None
    url = f"https://epqs.nationalmap.gov/v1/json?x={p[1]}&y={p[0]}&units=Feet&wkid=4326&includeDate=false"
    for attempt in range(2):
        try:
            v = json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=8)).get("value")
            v = float(v)
            if v > -1000: return v, "usgs"
        except Exception:
            time.sleep(1 + attempt)
    return None, None

pts = {}
plan = {}
for t in data["trails"]:
    s = sample(t["profileLine"])
    plan[t["id"]] = s
    for _, p in s: pts[(round(p[0], 6), round(p[1], 6))] = None
keys = list(pts)
print(f"{len(data['trails'])} trails, {len(keys)} sample points", file=sys.stderr, flush=True)
src = {}
with ThreadPoolExecutor(24) as ex:
    for k, (v, s) in zip(keys, ex.map(usgs, keys)):
        pts[k], src[k] = v, s
missing = [k for k in keys if pts[k] is None]
print(f"usgs ok {len(keys) - len(missing)}, missing {len(missing)}", file=sys.stderr, flush=True)
for i in range(0, len(missing), 100):
    chunk = missing[i:i + 100]
    url = "https://api.open-meteo.com/v1/elevation?latitude=" + ",".join(str(p[0]) for p in chunk) + \
          "&longitude=" + ",".join(str(p[1]) for p in chunk)
    for attempt in range(4):
        try:
            ev = json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30))["elevation"]
            for k, e in zip(chunk, ev): pts[k], src[k] = e * 3.28084, "open-meteo"
            break
        except Exception as e:
            print(f"open-meteo chunk {i} attempt {attempt}: {e}", file=sys.stderr, flush=True)
            time.sleep(8 + attempt * 8)
    time.sleep(2.5)

def steep(maxg):
    if maxg is None: return None
    return 1 if maxg < 8 else 2 if maxg < 12 else 3 if maxg < 18 else 4 if maxg < 25 else 5

for t in data["trails"]:
    s = plan[t["id"]]
    prof = [(d, pts.get((round(p[0], 6), round(p[1], 6)))) for d, p in s]
    if any(e is None for _, e in prof) or len(prof) < 2:
        continue
    gain = loss = 0.0
    for i in range(1, len(prof)):
        dz = prof[i][1] - prof[i - 1][1]
        if dz > 0: gain += dz
        else: loss -= dz
    lenft = prof[-1][0] * 3.28084
    # steepest sustained grade over >= 50 m
    maxg = 0.0
    for i in range(len(prof)):
        for j in range(i + 1, len(prof)):
            run = prof[j][0] - prof[i][0]
            if run >= 50:
                # never measure a grade across two different elevation sources (their datums differ)
                if src.get((round(s[i][1][0], 6), round(s[i][1][1], 6))) != src.get((round(s[j][1][0], 6), round(s[j][1][1], 6))):
                    break
                maxg = max(maxg, abs(prof[j][1] - prof[i][1]) / (run * 3.28084) * 100)
                break
    avg = (gain + loss) / lenft * 100 if lenft > 0 else None
    t["elevationFt"] = [[round(d / 1609.34, 3), round(e)] for d, e in prof]
    t["gainFt"], t["lossFt"] = round(gain), round(loss)
    t["avgGradePct"] = round(avg, 1) if avg is not None else None
    t["maxGradePct"] = round(maxg, 1) if lenft >= 50 * 3.28084 else None
    t["steepness"] = steep(t["maxGradePct"])
    srcs = {src.get((round(p[0], 6), round(p[1], 6))) for _, p in s}
    t["elevationSource"] = "USGS 3DEP" if srcs == {"usgs"} else ("Open-Meteo 90 m" if srcs == {"open-meteo"} else "USGS 3DEP + Open-Meteo")
filled = sum(1 for t in data["trails"] if t["elevationFt"])
print(f"filled {filled}/{len(data['trails'])}", file=sys.stderr, flush=True)
blob = base64.b64encode(gzip.compress(json.dumps(data, separators=(",", ":")).encode())).decode()
for n in range(0, len(blob), 30000):
    print(f"BIKEDUMP {n // 30000} {blob[n:n + 30000]}", flush=True)
