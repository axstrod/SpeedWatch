"""Checks meet venue coordinates against OpenStreetMap (Nominatim).
Prints each venue's geocoded point and how far our stored point is from it.
Run in CI (the cloud sandbox can't reach Nominatim)."""
import json, math, sys, time, urllib.parse, urllib.request

PATH = "SpeedWatch/Resources/meets.bayarea.json"
QUERIES = {   # better OSM search strings where the address is vague
    "santana-row": "Santana Row, San Jose", "eastridge": "Eastridge Center, San Jose",
    "danville-livery": "Danville Livery, Danville, California", "marin-prestage": "Marin County Civic Center",
    "crows-landing": "Crows Landing Air Facility", "marina-airport": "Marina Municipal Airport",
    "salinas-airport": "Salinas Municipal Airport", "sonoma-raceway": "Sonoma Raceway",
    "thunderhill": "Thunderhill Raceway Park", "laguna-seca": "WeatherTech Raceway Laguna Seca",
    "blackhawk-museum": "Blackhawk Museum, Danville", "alameda-fairgrounds": "Alameda County Fairgrounds",
    "cobra-experience": "The Cobra Experience, Martinez", "alices": "Alice's Restaurant, Skyline Boulevard",
    "autovino": "380 Industrial Road, San Carlos, California",
}

def dist(a, b, c, d):
    r = math.radians
    h = math.sin(r(c - a) / 2) ** 2 + math.cos(r(a)) * math.cos(r(c)) * math.sin(r(d - b) / 2) ** 2
    return 2 * 6371000 * math.asin(math.sqrt(h))

for m in json.load(open(PATH))["meets"]:
    q = QUERIES.get(m["id"], m["address"])
    url = "https://nominatim.openstreetmap.org/search?" + urllib.parse.urlencode({"q": q, "format": "json", "limit": 1, "countrycodes": "us"})
    req = urllib.request.Request(url, headers={"User-Agent": "speedwatch-data-check/1.0"})
    try:
        r = json.load(urllib.request.urlopen(req, timeout=20))
    except Exception as e:
        print(f"GEO {m['id']} ERROR {e}"); r = []
    if r:
        lat, lng = float(r[0]["lat"]), float(r[0]["lon"])
        print(f"GEO {m['id']} {lat:.5f},{lng:.5f} off={dist(m['lat'], m['lng'], lat, lng):.0f}m r={m['radius_m']} name={r[0].get('display_name','')[:90]}")
    else:
        print(f"GEO {m['id']} NOTFOUND q={q}")
    sys.stdout.flush()
    time.sleep(1.2)
