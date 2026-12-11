#!/usr/bin/env python3
"""Land-manager boundaries (parks, campus), roads near the access points, and named
trailhead features around UCSC, from Overpass. Prints BOUNDSDUMP chunks (base64 gzip JSON)."""
import base64, gzip, json, sys, time, urllib.parse, urllib.request
BBOX = "36.955,-122.115,37.065,-122.010"
MIRRORS = ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
           "https://overpass.kumi.systems/api/interpreter"]
q = f"""[out:json][timeout:120];
(
  relation["boundary"~"^(protected_area|national_park)$"]({BBOX});
  relation["leisure"~"^(park|nature_reserve)$"]({BBOX});
  relation["amenity"="university"]({BBOX});
  way["amenity"="university"]({BBOX});
  way["leisure"="park"]["name"]({BBOX});
  way["highway"~"^(primary|secondary|tertiary|residential|unclassified|service)$"](around:400,37.009313,-122.049236);
  way["highway"~"^(primary|secondary|tertiary|residential|unclassified|service)$"](around:400,37.0145,-122.0745);
  node["name"~"Twin Gate",i]({BBOX});
  way["name"~"Twin Gate",i]({BBOX});
  node["highway"="trailhead"]({BBOX});
  node["traffic_sign"](around:500,37.009313,-122.049236);
  node["maxspeed"](around:500,37.009313,-122.049236);
);
out tags geom;"""
for rnd in range(3):
    for url in MIRRORS:
        try:
            raw = urllib.request.urlopen(urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(),
                                         headers={"User-Agent": "SpeedWatch-trails/1.0 (CI build)"}), timeout=120).read()
            data = json.loads(raw)
            print(f"ok {url} {len(data['elements'])}", file=sys.stderr, flush=True)
            blob = base64.b64encode(gzip.compress(json.dumps(data, separators=(",", ":")).encode())).decode()
            for n in range(0, len(blob), 30000):
                print(f"BOUNDSDUMP {n // 30000} {blob[n:n + 30000]}", flush=True)
            sys.exit(0)
        except SystemExit:
            raise
        except Exception as e:
            print(f"{url}: {e}", file=sys.stderr, flush=True)
    time.sleep(15)
sys.exit("no mirror")
