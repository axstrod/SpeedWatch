"""Fetches every OSM road (incl. driveways) in the Milpitas foothills and prints it as
MILPDUMP base64-gzip chunks. Run in CI (the sandbox can't reach Overpass)."""
import base64, gzip, json, time, urllib.parse, urllib.request
BBOX = "37.36,-121.92,37.56,-121.72"
q = f'[out:json][timeout:150];(way({BBOX})[highway~"^(primary|secondary|tertiary|unclassified|residential|road|service|living_street|track)$"];);out body geom;'
els = []
for url in ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass.kumi.systems/api/interpreter", "https://overpass.private.coffee/api/interpreter"] * 3:
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(), headers={"User-Agent": "SpeedWatch-roads/1.0"}), timeout=180)
        els = json.load(r)["elements"]
        print("ways", len(els), flush=True)
        if els: break
    except Exception as ex:
        print("retry", url, ex, flush=True); time.sleep(6)
out = [{"id": e["id"], "t": e.get("tags", {}), "n": e.get("nodes", []), "p": [[round(g["lat"], 6), round(g["lon"], 6)] for g in e.get("geometry", [])]} for e in els]
blob = base64.b64encode(gzip.compress(json.dumps(out, separators=(",", ":")).encode())).decode()
for n in range(0, len(blob), 30000):
    print(f"MILPDUMP {n // 30000} {blob[n:n + 30000]}", flush=True)
print("MILPDONE", flush=True)
