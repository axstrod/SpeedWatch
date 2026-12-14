"""Samples 100 evenly spaced elevations (Open-Meteo, Copernicus DEM) along each Milpitas road line
in tools/data/milpitas.lines.json and prints them as one MILPELEV json line. Run in CI."""
import json, math, time, urllib.request
L = json.load(open("tools/data/milpitas.lines.json"))
def hav(a, b):
    R = 6371000; p1, p2 = math.radians(a[0]), math.radians(b[0]); dp = p2 - p1; dl = math.radians(b[1] - a[1])
    return 2 * R * math.asin(math.sqrt(math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2))
def sample(pts, n=100):
    cum = [0.0]
    for i in range(1, len(pts)): cum.append(cum[-1] + hav(pts[i - 1], pts[i]))
    out, j = [], 0
    for k in range(n):
        t = cum[-1] * k / (n - 1)
        while j < len(pts) - 2 and cum[j + 1] < t: j += 1
        seg = max(cum[j + 1] - cum[j], 1e-9); f = min(1, max(0, (t - cum[j]) / seg))
        out.append([pts[j][0] + (pts[j + 1][0] - pts[j][0]) * f, pts[j][1] + (pts[j + 1][1] - pts[j][1]) * f])
    return out
res = {}
for k, pts in L.items():
    s = sample(pts)
    for attempt in range(5):
        try:
            url = "https://api.open-meteo.com/v1/elevation?latitude=" + ",".join(f"{p[0]:.5f}" for p in s) + "&longitude=" + ",".join(f"{p[1]:.5f}" for p in s)
            res[k] = json.load(urllib.request.urlopen(url, timeout=60))["elevation"]
            print(k, "ok", min(res[k]), max(res[k]), flush=True); break
        except Exception as ex:
            print(k, "retry", ex, flush=True); time.sleep(8)
    time.sleep(1.5)
print("MILPELEV " + json.dumps(res), flush=True)
