"""Merges the Jugs / Crankcase network (Wilder Ranch SP, west of the first build's scope) into
SpeedWatch/Resources/bike.ucsc.json. Input: the EXTRADUMP from tools/fetch_extra_area.py, decoded to
a JSON list of {id, tags, pts}. Usage: add_extra_area.py extra.json   (idempotent; elevations are
filled afterwards by fill_bike_elevation.py)."""
import collections, json, math, pathlib, re, sys

P = pathlib.Path(__file__).resolve().parent.parent / "SpeedWatch/Resources/bike.ucsc.json"
ways = json.load(open(sys.argv[1]))
d = json.loads(P.read_text())

def dist(a, b):
    return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * math.cos(math.radians(37)))

def simplify(pts, tol=2.5):
    if len(pts) < 3: return pts
    a, b = pts[0], pts[-1]
    best, idx = 0, 0
    for i in range(1, len(pts) - 1):
        p = pts[i]
        bx, by = (b[1] - a[1]) * 111320 * math.cos(math.radians(37)), (b[0] - a[0]) * 111320
        px, py = (p[1] - a[1]) * 111320 * math.cos(math.radians(37)), (p[0] - a[0]) * 111320
        L2 = bx * bx + by * by
        t = 0 if L2 == 0 else max(0, min(1, (px * bx + py * by) / L2))
        dd = math.hypot(px - t * bx, py - t * by)
        if dd > best: best, idx = dd, i
    if best <= tol: return [a, b]
    return simplify(pts[:idx + 1], tol)[:-1] + simplify(pts[idx:], tol)

def chain(segs):
    best = []
    for start in range(len(segs)):
        path, used, grew = list(segs[start]), {start}, True
        while grew:
            grew = False
            for i, s in enumerate(segs):
                if i in used: continue
                if s[0] == path[-1]: path += s[1:]
                elif s[-1] == path[-1]: path += s[::-1][1:]
                elif s[-1] == path[0]: path = s[:-1] + path
                elif s[0] == path[0]: path = s[::-1][:-1] + path
                else: continue
                used.add(i); grew = True
        if plen(path) > plen(best): best = path
    return best

def plen(p): return sum(dist(p[i - 1], p[i]) for i in range(1, len(p)))
R = lambda x: round(x, 5)
slug = lambda n: "b-" + re.sub(r"[^a-z0-9]+", "-", n.lower()).strip("-")

OSM = {"name": "OpenStreetMap", "url": "https://www.openstreetmap.org/copyright"}
RIDER = {"name": "Rider report (app owner, local rider), 2026-12-11", "url": ""}
TFV = {"name": "Trailforks video: \"Shredding Jugs Trail\"", "url": "https://www.trailforks.com/video/221813/"}
NOTE = ("Wilder Ranch SP: not an official bike trail. Riders have used it for years and enforcement is rare "
        "(an OpenStreetMap note mentions occasional tickets).")
KIND = {"Dog Connector": ("connector", None), "Barking Dogs Upper Exit": ("connector", None),
        "Upper Barking Dogs": ("segment", "Barking Dogs")}
SCALE = {0: 1, 1: 2, 2: 3, 3: 4}

existing = {t["name"] for t in d["trails"]}
named = collections.defaultdict(list)
for w in ways:
    n = w["tags"].get("name")
    if n and n not in existing and w["tags"].get("highway") != "footway" and len(w["pts"]) >= 2:
        named[n].append(w)

new = []
for n, ws in sorted(named.items()):
    segs = [w["pts"] for w in ws]
    prof = chain(segs)
    L = sum(plen(s) for s in segs)
    tags = collections.Counter()
    for w in ws:
        for k in ("mtb:scale", "surface", "alt_name"):
            if k in w["tags"]: tags[(k, w["tags"][k])] += 1
    scale = next((v for (k, v), _ in tags.most_common() if k == "mtb:scale"), None)
    tech = None
    if scale is not None:
        try: tech = SCALE.get(int(str(scale)[0]), 5)
        except ValueError: tech = None
    kind, parent = KIND.get(n, ("trail", None))
    srcs = [OSM] + ([RIDER, TFV] if n == "Jugs" else [RIDER] if n == "Crankcase" else [])
    new.append({
        "id": slug(n), "name": n,
        "alt": sorted({v for (k, v), _ in tags.items() if k == "alt_name"}),
        "kind": kind, "parent": parent, "area": "Wilder Ranch SP",
        "access": "unsanctioned", "accessNote": NOTE,
        "verification": "verified" if len(srcs) >= 3 else "probable",
        "lengthMi": round(L / 1609.34, 2), "tech": tech, "techSource": "OpenStreetMap mtb:scale" if tech else None,
        "surface": next((v for (k, v), _ in tags.most_common() if k == "surface"), None),
        "start": [R(prof[0][0]), R(prof[0][1])], "end": [R(prof[-1][0]), R(prof[-1][1])],
        "connects": [], "sources": srcs,
        "lines": [[[R(p[0]), R(p[1])] for p in simplify(s)] for s in segs],
        "profileLine": [[R(p[0]), R(p[1])] for p in simplify(prof, 4)],
        "elevationFt": None, "gainFt": None, "lossFt": None, "avgGradePct": None, "maxGradePct": None,
        "steepness": None, "osmWays": [w["id"] for w in ws], "elevationSource": None,
    })

d["trails"] = [t for t in d["trails"] if t["id"] not in {x["id"] for x in new}] + new
# connections: endpoints within 10 m of another trail's line
for t in d["trails"]:
    if t["area"] != "Wilder Ranch SP": continue
    ends = [l[0] for l in t["lines"]] + [l[-1] for l in t["lines"]]
    for o in d["trails"]:
        if o is t or o["area"] != "Wilder Ranch SP": continue
        pts = [p for l in o["lines"] for p in l]
        if any(dist(e, p) < 10 for e in ends for p in pts):
            for a, b in ((t, o), (o, t)):
                if b["id"] not in a["connects"]: a["connects"] = sorted(a["connects"] + [b["id"]])
known = {tuple(map(tuple, l)) for l in d["unnamed"]}
for w in ways:
    if not w["tags"].get("name") and w["tags"].get("highway") in ("path", "track"):
        l = [[R(p[0]), R(p[1])] for p in simplify(w["pts"], 4)]
        if tuple(map(tuple, l)) not in known: d["unnamed"].append(l)
P.write_text(json.dumps(d, separators=(",", ":")))
print("added", [t["name"] for t in new])
