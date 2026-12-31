#!/usr/bin/env python3
"""Makes SpeedWatch/Resources/tolls.california.json: where FasTrak is used in California
and what it costs. Lines come from Caltrans (0.1-mile postmile points of each highway,
one line per direction). Where each toll section starts and ends, and the prices and
rules, are in facilities.py with the page each came from.

    python3 tools/tolls/build_tolls.py         (about 1 minute, no packages needed)
"""
import json, math, os, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from facilities import CHECKED, FACILITIES, SCHEDULES

BASE = "https://gisdata.dot.ca.gov/arcgis/rest/services/CHhighway/"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../SpeedWatch/Resources/tolls.california.json")


def query(layer, where, fields, geometry=True):
    out = []
    while True:
        p = {"f": "json", "outSR": 4326, "where": where, "outFields": fields, "orderByFields": "OBJECTID",
             "resultOffset": len(out), "returnGeometry": str(geometry).lower()}
        for attempt in range(4):
            try:
                with urllib.request.urlopen(BASE + layer + "/query?" + urllib.parse.urlencode(p), timeout=60) as r:
                    d = json.load(r)
                if "error" not in d: break
            except OSError as e: d = {"error": str(e)}
            time.sleep(2 ** attempt)
        if "error" in d: sys.exit(f"{layer} {where}: {d['error']}")
        out += d["features"]
        if not d.get("exceededTransferLimit"): return out


def metres(a, b):
    k = math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot(a[0] - b[0], (a[1] - b[1]) * k) * 111195


def highway(key):
    """{direction: [(odometer, postmile text, county, (lat, lng))]} in order along the road."""
    number, suffix = (key[:-1], key[-1]) if key[-1].isalpha() else (key, "")
    lines = {}
    for f in query("SHN_Postmiles_Tenth/FeatureServer/0", f"Route={number}", "OBJECTID,PMRouteID,County,PMc,PMSuffix,Odometer,Direction"):
        p = f["attributes"]
        # "LA.010S..L" is the separate I-10 busway; "LA.010...L" the freeway.
        if p["PMRouteID"][6:7].strip(".") != suffix: continue
        lines.setdefault(p["Direction"], []).append(
            (p["Odometer"], p["PMc"], p["County"].strip("."), (f["geometry"]["y"], f["geometry"]["x"])))
    return {d: sorted(v) for d, v in lines.items()}


def number(pm):
    return float("".join(c for c in pm if c.isdigit() or c == "."))


def street(county, name):
    """All corners of the streets with this name in the county."""
    fs = query("All_Roads/FeatureServer/0", f"RouteId LIKE '{county}%{name}%'", "OBJECTID,RouteId")
    pts = []
    for f in fs:
        for path in f.get("geometry", {}).get("paths", []):
            for a, b in zip(path, path[1:]):
                n = max(1, int(metres((a[1], a[0]), (b[1], b[0])) // 40))
                pts += [(a[1] + (b[1] - a[1]) * i / n, a[0] + (b[0] - a[0]) * i / n) for i in range(n + 1)]
    return pts


def place(end, line, roads):
    """Where on the line this end is: ("pm", county, postmile), ("at", county, street),
    ("meets", route) or ("end", 0 or -1)."""
    kind = end[0]
    if kind == "end": return end[1] % len(line)
    if kind == "pm":
        c = [(abs(number(p[1]) - end[2]), i) for i, p in enumerate(line) if p[2] == end[1] and p[1].startswith(end[3] if len(end) > 3 else "")]
        d, i = min(c)
        if d > 0.15: sys.exit(f"no postmile {end}: nearest is {d:.2f} away")
        return i
    if kind == "meets":
        other = [p[3] for v in roads[end[1]].values() for p in v]
    else:
        other = street(end[1], end[2])
    best = (1e9, 0)
    for i, p in enumerate(line):
        near = [q for q in other if abs(q[0] - p[3][0]) < 0.01 and abs(q[1] - p[3][1]) < 0.012]
        if near: best = min(best, (min(metres(p[3], q) for q in near), i))
    if best[0] > 250: sys.exit(f"{end} is {best[0]:.0f} m from the highway")
    return best[1]


def simplify(pts, tol=6.0):
    if len(pts) < 3: return pts
    a, b = pts[0], pts[-1]
    k = math.cos(math.radians(a[0]))
    bx, by = (b[1] - a[1]) * k, b[0] - a[0]
    L = math.hypot(bx, by) or 1e-12
    far, at = 0, 0
    for i in range(1, len(pts) - 1):
        px, py = (pts[i][1] - a[1]) * k, pts[i][0] - a[0]
        t = max(0, min(1, (px * bx + py * by) / L ** 2))
        d = math.hypot(px - t * bx, py - t * by) * 111195
        if d > far: far, at = d, i
    if far <= tol: return [a, b]
    return simplify(pts[:at + 1], tol)[:-1] + simplify(pts[at:], tol)


def cut(part, roads):
    if part[0] == "nhs":        # the Golden Gate Bridge isn't a state highway, so it has no postmiles
        f, = query("National_Highway_System/FeatureServer/0", f"RouteID='{part[1]}'", "OBJECTID,RouteID")
        path, = f["geometry"]["paths"]
        pts = [(y, x) for x, y, *_ in reversed(path)]
        return pts, sum(metres(a, b) for a, b in zip(pts, pts[1:])) / 1609.344
    route, direction, start, stop = part
    line = roads[route][direction]
    i, j = place(start, line, roads), place(stop, line, roads)
    lo, hi = sorted((i, j))
    pts = [p[3] for p in line[lo:hi + 1]]
    gaps = [metres(a, b) for a, b in zip(pts, pts[1:])]
    if not gaps or max(gaps) > 900: sys.exit(f"{part}: broken line {max(gaps or [0]):.0f} m")
    return pts, sum(gaps) / 1609.344


def badges(parts, every=9):
    """Where the price badges go: evenly along the longest line, and in the middle of a
    line that is somewhere else (US-101's short part on SR-85)."""
    at = []
    for pts, mi in sorted(parts, key=lambda p: -p[1]):
        n = max(1, round(mi / every))
        spots = [pts[int(len(pts) * (i + 0.5) / n)] for i in range(n)]
        at += [s for s in spots if all(metres(s, b) > 5000 for b in at)] if at else spots
    return [[round(x, 5) for x in p] for p in at]


def main():
    keys = {p[0] for f in FACILITIES for p in f["parts"] if p[0] != "nhs"} | {e[1] for f in FACILITIES for p in f["parts"] for e in p[2:] if e[0] == "meets"}
    with ThreadPoolExecutor(6) as ex: roads = dict(zip(keys, ex.map(highway, keys)))
    with ThreadPoolExecutor(6) as ex: cuts = list(ex.map(lambda f: [cut(p, roads) for p in f["parts"]], FACILITIES))
    out = []
    for f, parts in zip(FACILITIES, cuts):
        print(f"{f['id']:14}", ", ".join(f"{p[0]} {p[1]} {mi:.1f} mi ({pts[0][0]:.4f},{pts[0][1]:.4f} to {pts[-1][0]:.4f},{pts[-1][1]:.4f})"
                                        for p, (pts, mi) in zip(f["parts"], parts)))
        out.append({**{k: v for k, v in f.items() if k != "parts"},
                    "badges": badges(parts),
                    "lines": [[[round(x, 5) for x in p] for p in simplify(pts)] for pts, _ in parts]})
    with open(OUT, "w") as fh:
        json.dump({"checked": CHECKED, "schedules": SCHEDULES, "facilities": out}, fh, ensure_ascii=False, separators=(",", ":"))
    print(len(out), "facilities,", os.path.getsize(OUT) // 1024, "KB")


if __name__ == "__main__": main()
