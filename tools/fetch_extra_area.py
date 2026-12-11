"""Fetches named paths/tracks inside Wilder Ranch SP in the Jugs / Crankcase area (west of the first
build's scope) and prints them as EXTRADUMP base64-gzip chunks."""
import base64, gzip, json, time, urllib.parse, urllib.request
BBOX = "37.010,-122.130,37.065,-122.095"
q = f'[out:json][timeout:120];area["name"="Wilder Ranch State Park"]["boundary"="protected_area"]->.w;(way(area.w)({BBOX})[highway~"^(path|track|bridleway|cycleway)$"];way({BBOX})[highway~"^(path|track)$"][name~"Barking|Dog|Shiba",i];);out tags geom;'
for url in ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass.kumi.systems/api/interpreter"] * 3:
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(), headers={"User-Agent": "SpeedWatch-trails/1.0"}), timeout=150)
        els = json.load(r)["elements"]
        print("ways", len(els), flush=True)
        if els: break
    except Exception as ex:
        print("retry", url, ex, flush=True); time.sleep(6)
out = [{"id": e["id"], "tags": e.get("tags", {}), "pts": [[g["lat"], g["lon"]] for g in e.get("geometry", [])]} for e in els]
blob = base64.b64encode(gzip.compress(json.dumps(out).encode())).decode()
for n in range(0, len(blob), 30000):
    print(f"EXTRADUMP {n // 30000} {blob[n:n + 30000]}", flush=True)
