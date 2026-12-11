"""Prints the OSM areas (parks, land owners, boundaries) that contain a point. Usage: is_in.py lat lng"""
import json, sys, urllib.parse, urllib.request, time
lat, lng = sys.argv[1], sys.argv[2]
q = f'[out:json][timeout:60];is_in({lat},{lng})->.a;area.a[~"^(name|boundary|leisure|landuse|operator|owner|protect_class|access|bicycle)$"~"."];out tags;'
for url in ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"] * 2:
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(), headers={"User-Agent": "SpeedWatch-trails/1.0"}), timeout=90)
        for e in json.load(r)["elements"]:
            print("ISIN", json.dumps(e.get("tags", {})), flush=True)
        break
    except Exception as ex:
        print("retry", url, ex, flush=True); time.sleep(5)
# nearby paths/tracks within 400 m, with names and access tags
q2 = f'[out:json][timeout:60];way(around:400,{lat},{lng})[highway];out tags center;'
for url in ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"] * 2:
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, data=urllib.parse.urlencode({"data": q2}).encode(), headers={"User-Agent": "SpeedWatch-trails/1.0"}), timeout=90)
        for e in json.load(r)["elements"]:
            print("NEAR", e["id"], json.dumps(e.get("center")), json.dumps(e.get("tags", {})), flush=True)
        break
    except Exception as ex:
        print("retry", url, ex, flush=True); time.sleep(5)
