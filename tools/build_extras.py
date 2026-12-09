#!/usr/bin/env python3
"""Build SpeedWatch/Resources/extras.json: red-light cameras and schools.

Run on a machine that can reach geo.sanjoseca.gov (John's PC):
    python tools/build_extras.py
Prints what it found, then writes the JSON. Needs only the standard library.
"""
import json, os, sys, urllib.parse, urllib.request
from datetime import date

CAM = ("https://geo.sanjoseca.gov/server/rest/services/DOT/"
       "DOT_TrafficSignalsParkingOpsLayers/MapServer/26")
SCH = "https://geo.sanjoseca.gov/server/rest/services/OPN/OPN_OpenDataService/MapServer/342"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "SpeedWatch", "Resources", "extras.json")

def get(url, **q):
    if q:
        url += "?" + urllib.parse.urlencode(q)
    req = urllib.request.Request(url, headers={"User-Agent": "SpeedWatch-databuild/1.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)

def point(geom):
    """GeoJSON geometry -> (lat, lng); polygons/lines use the mean of their vertices."""
    t, c = geom["type"], geom["coordinates"]
    if t == "Point":
        return c[1], c[0]
    flat = []
    def walk(x):
        if isinstance(x[0], (int, float)):
            flat.append(x)
        else:
            for y in x:
                walk(y)
    walk(c)
    return sum(p[1] for p in flat) / len(flat), sum(p[0] for p in flat) / len(flat)

def first(props, *keys):
    low = {k.lower(): v for k, v in props.items()}
    for k in keys:
        v = low.get(k.lower())
        if v not in (None, "", " "):
            return str(v).strip()
    return None

def main():
    fields = [f["name"] for f in get(CAM, f="json").get("fields", [])]
    print("Camera layer fields:", fields)
    types = get(CAM + "/query", where="1=1", outFields="CAMERATYPE", returnDistinctValues="true",
                returnGeometry="false", f="json")
    print("Camera types:", sorted({f["attributes"].get("CAMERATYPE") for f in types.get("features", [])}, key=str))
    rl = get(CAM + "/query", where="CAMERATYPE<>'Speed'", outFields="*", outSR="4326", f="geojson")["features"]
    red = []
    for f in rl:
        p = f["properties"]
        lat, lng = point(f["geometry"])
        red.append({
            "id": first(p, "GlobalID", "OBJECTID") or f"{lat:.6f},{lng:.6f}",
            "type": first(p, "CAMERATYPE") or "Red Light",
            "name": first(p, "LOCATION", "NAME") or "Red-light camera",
            "direction": first(p, "TRAVELDIRECTION"),
            "district": first(p, "COUNCILDISTRICT"),
            "lat": round(lat, 6), "lng": round(lng, 6),
        })
        print("  camera:", red[-1]["type"], "|", red[-1]["name"], "|", red[-1]["direction"])
    print(f"{len(red)} non-speed cameras")

    meta = get(SCH, f="json")
    print("School layer:", meta.get("name"), meta.get("geometryType"))
    print("School fields:", [f["name"] for f in meta.get("fields", [])])
    schools, offset = [], 0
    while True:
        page = get(SCH + "/query", where="1=1", outFields="*", outSR="4326", f="geojson",
                   resultOffset=offset, resultRecordCount=1000)["features"]
        for f in page:
            if not f.get("geometry"):
                continue
            p = f["properties"]
            status = (first(p, "STATUS") or "Open").lower()
            if status not in ("open", "active"):
                continue
            lat, lng = point(f["geometry"])
            acres = first(p, "SCHOOLAREA")
            schools.append({
                "name": first(p, "NAME", "SCHOOLNAME", "SCHOOL_NAME", "SCHOOL", "FACILITY") or "School",
                "kind": first(p, "TYPE", "SCHOOLTYPE", "SCHOOL_TYPE", "CATEGORY", "LEVEL_", "GRADES"),
                "lat": round(lat, 6), "lng": round(lng, 6),
                # Campus size, so the 500 ft zone is measured from its edge, not its middle.
                "acres": round(float(acres), 2) if acres else None,
            })
        if len(page) < 1000:
            break
        offset += len(page)
    print(f"{len(schools)} schools; first 3: {schools[:3]}")
    if schools:
        print("Sample school attributes:", page[0]["properties"] if page else None)

    out = {"version": date.today().isoformat(), "source": "City of San José open data",
           "redLightCameras": red, "schools": schools}
    with open(OUT, "w", encoding="utf-8") as fh:
        json.dump(out, fh, indent=1, ensure_ascii=False)
    print("Wrote", os.path.normpath(OUT))

if __name__ == "__main__":
    sys.exit(main())
