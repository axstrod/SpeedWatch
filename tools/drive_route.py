#!/usr/bin/env python3
"""Make simulated drives through a camera, for the simulator and for Xcode.

  drive_route.py waypoints STREET [--offset DEG] [--half M] [--n N]
      Print "lat,lng lat,lng ..." for `xcrun simctl location <udid> start`.
      The route runs along the camera's first zone bearing (+ offset degrees),
      from HALF metres before the camera to HALF metres after it.

  drive_route.py gpx STREET OUT.gpx --mph-list 30,30,...  [--offset DEG]
      Write a GPX with one waypoint per speed, spaced so each 20 s leg
      is driven at that speed (Xcode: Debug > Simulate Location).
"""
import argparse, json, math, os
from datetime import datetime, timedelta, timezone

R = 6378137.0
HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "SpeedWatch", "Resources", "cameras.json")

def camera(street):
    cams = json.load(open(DATA))["cameras"]
    for c in cams:
        if street.lower() in c["street"].lower():
            return c
    raise SystemExit(f"no camera on {street}")

def move(lat, lng, bearing, m):
    b = math.radians(bearing)
    dlat = m * math.cos(b) / R
    dlng = m * math.sin(b) / (R * math.cos(math.radians(lat)))
    return lat + math.degrees(dlat), lng + math.degrees(dlng)

def route(c, offset, half, n):
    bearing = (c["zones"][0]["bearing"] + offset) % 360
    pts = []
    for i in range(n):
        d = -half + 2 * half * i / (n - 1)
        pts.append(move(c["lat"], c["lng"], bearing, d))
    return pts

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["waypoints", "gpx"])
    ap.add_argument("street")
    ap.add_argument("out", nargs="?")
    ap.add_argument("--offset", type=float, default=0)
    ap.add_argument("--half", type=float, default=600)
    ap.add_argument("--n", type=int, default=13)
    ap.add_argument("--mph-list", default="")
    a = ap.parse_args()
    c = camera(a.street)
    if a.mode == "waypoints":
        print(" ".join(f"{la:.6f},{ln:.6f}" for la, ln in route(c, a.offset, a.half, a.n)))
        return
    mphs = [float(x) for x in a.mph_list.split(",")]
    bearing = (c["zones"][0]["bearing"] + a.offset) % 360
    legs = [m / 2.23694 * 20 for m in mphs]          # metres per 20 s leg
    total = sum(legs)
    start = move(c["lat"], c["lng"], bearing, -total / 2)
    t = datetime(2026, 1, 1, 9, 0, 0, tzinfo=timezone.utc)
    pts = [(start, t)]
    for leg in legs:
        (la, ln), t = pts[-1]
        pts.append((move(la, ln, bearing, leg), t + timedelta(seconds=20)))
    with open(a.out, "w") as f:
        f.write('<?xml version="1.0"?>\n<gpx version="1.1" creator="SpeedWatch tools/drive_route.py">\n')
        f.write(f'  <!-- {c["street"]} ({c["segment"]}), bearing {bearing:.0f}, legs mph: {a.mph_list} -->\n')
        for (la, ln), tt in pts:
            f.write(f'  <wpt lat="{la:.6f}" lon="{ln:.6f}"><time>{tt.strftime("%Y-%m-%dT%H:%M:%SZ")}</time></wpt>\n')
        f.write("</gpx>\n")
    print(f"wrote {a.out}: {len(pts)} waypoints, {total:.0f} m")

main()
