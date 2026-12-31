"""Finds and measures the backroads in one block of the US.

    python3 build_block.py W S SIZE OUT.json.gz

Every number written here is computed from the sources in sources.py. Nothing is
rated by hand, and the 0-100 mood scores are formulas over those measurements
(see scores()), so the app labels them as estimates.
"""
import collections
import gzip
import heapq
import json
import os
import re
import resource
import sys
import time

import numpy as np
import pyarrow.compute as pc
import pyarrow.dataset as ds
import rasterio.features
import shapely
from rasterio.transform import from_origin
from scipy import ndimage

import loops
import shape
import sources as src

MARGIN = 0.4                 # degrees read around the block so roads aren't cut at its edge
MIN_MI, MAX_MI = 2.0, 32.0   # shorter is not a drive; longer gets split into sections
CTX = 600                    # context grid, cells per degree (about 600 ft)
DEM = 1800                   # elevation grid, cells per degree (about 200 ft)
MI = 1609.344
FT = 3.28084
CLASSES = ["trunk", "primary", "secondary", "tertiary", "unclassified", "residential"]
CLASS_TRAFFIC = {"trunk": 4.0, "primary": 3.3, "secondary": 2.6, "tertiary": 1.9, "unclassified": 1.3, "residential": 1.6}
PRIVATE = {"as_private", "as_employee", "as_student", "as_customer"}
CAR = {"motor_vehicle", "car", "vehicle"}
LANE = re.compile(r"^(US:US|US:[A-Z]{2})$")
PLAIN_HWY = re.compile(r"^(((north|south|east|west|old)\s+)?(u\.?s\.?|state|[a-z]{2,14}(\s[a-z]{2,9})?)\s+)?(highway|hwy|route|road|sr|state road|trunk highway)\s*[-#]?\s*\d+[a-z]?(\s+(north|south|east|west|business))?$", re.I)


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


T0 = time.time()
DEBUG = os.environ.get("ROAD")


def share(between):
    return 1.0 if not between else between[1] - between[0]


def blocked(rules, minor):
    """Share of a segment that ordinary drivers can't use, whether it is one-way,
    and what to know before going: "permit" (a pass or timed entry) or "hours"."""
    closed, oneway, notes = 0.0, False, set()
    for r in rules or []:
        w = r["when"] or {}
        heading, mode = w.get("heading"), set(w.get("mode") or [])
        if r["access_type"] == "denied":
            if w.get("vehicle") or w.get("using"):
                continue                       # trucks over a weight, and the like
            if heading:
                oneway = oneway or not mode or bool(mode & CAR)
            elif (not mode or mode & CAR) and w.get("during"):
                notes.add("hours")
            elif not mode or mode & CAR:
                closed = max(closed, share(r["between"]))
        elif r["access_type"] == "allowed" and (not mode or mode & CAR):
            who = set(w.get("recognized") or [])
            # A permit on a main road is park entry; on a back road it's a landowner's say-so.
            if who & PRIVATE or ("as_permitted" in who and minor):
                closed = max(closed, share(r["between"]))
            elif "as_permitted" in who:
                notes.add("permit")
    return closed, oneway, notes


def surface_of(x):
    s = collections.Counter()
    for r in x["road_surface"] or []:
        if r["value"]:
            s["paved" if r["value"] in ("paved", "paving_stones", "metal") else "unpaved"] += share(r["between"])
    return s.most_common(1)[0][0] if s else None


def rows_of(t, size=20_000):
    """A table as Python rows, a slice at a time: dense areas don't fit in memory at once."""
    for i in range(0, t.num_rows, size):
        part = t.slice(i, size)
        yield from zip(part.drop(["geometry"]).to_pylist(), shapely.from_wkb(part["geometry"].to_numpy(zero_copy_only=False)))


def load_segments(box):
    t = src.overture("theme=transportation/type=segment", box,
                     ["id", "geometry", "names", "class", "connectors", "road_surface", "road_flags",
                      "access_restrictions", "speed_limits", "routes"],
                     (ds.field("subtype") == "road") & ds.field("class").isin(CLASSES))
    total = t.num_rows
    # Junctions: connection points that more than one segment touches.
    every = pc.value_counts(pc.struct_field(pc.list_flatten(t["connectors"]), "connector_id"))
    shared = set(every.filter(pc.greater(every.field("counts"), 1)).field("values").to_pylist())
    del every
    segs = []
    for x, g in rows_of(t):
        closed, oneway, notes = blocked(x["access_restrictions"], x["class"] in ("unclassified", "residential"))
        flags = {v for f in x["road_flags"] or [] for v in f["values"] or [] if share(f["between"]) > 0.5}
        if closed > 0.2 or flags & {"is_link", "is_under_construction", "is_abandoned", "is_indoor"}:
            continue
        ref = cr = byway = None
        for r in x["routes"] or []:
            n = r["network"] or ""
            if LANE.match(n) and r["ref"]:
                label = ("US-" if n == "US:US" else n[3:] + "-") + r["ref"]
                if ref is None or (label.startswith("US-") and not ref.startswith("US-")):
                    ref = label
            elif r["ref"] and re.match(r"^US:[A-Z]{2}:(CR|[A-Z][a-z])", n) and not re.search(r"Old|Business|Historic|Loop|Spur", n):
                cr = cr or r["ref"]
            if r["name"] and re.search(r"scenic|byway|all-american", r["name"], re.I):
                byway = r["name"]
            elif not byway and re.search(r":(Scenic|Byway|NSBP?)\b", n):
                byway = "a state scenic byway"
        name = ((x["names"] or {}).get("primary") or "").strip()
        key = ref or name.lower() or (cr and "cr " + cr)
        mph = [m["max_speed"]["value"] for m in x["speed_limits"] or [] if m["max_speed"] and m["max_speed"]["unit"] == "mph"]
        ll = shapely.get_coordinates(g)
        if len(ll) < 2:
            continue
        segs.append(dict(id=x["id"], key=key, name=name, ref=ref, cr=cr, byway=byway, cls=x["class"], oneway=oneway, notes=notes,
                         surface=surface_of(x), mph=max(mph) if mph else None, tunnel="is_tunnel" in flags, ll=ll,
                         nodes=[(c["at"], c["connector_id"]) for c in x["connectors"] or [] if c["connector_id"] in shared],
                         joins=[c["at"] for c in x["connectors"] or [] if c["connector_id"] in shared]))
    log(f"{total} segments, {len(segs)} public")
    return segs


# MARK: chaining segments into roads

def longest_path(adj, start):
    """Farthest node from start, and the way back to it."""
    dist, back, heap = {start: 0.0}, {start: None}, [(0.0, start)]
    while heap:
        d, n = heapq.heappop(heap)
        if d > dist[n]:
            continue
        for m, ln, e in adj[n]:
            if d + ln < dist.get(m, 1e18):
                dist[m], back[m] = d + ln, (n, e)
                heapq.heappush(heap, (d + ln, m))
    end = max(dist, key=dist.get)
    path, n = [], end
    while back[n]:
        n, e = back[n]
        path.append(e)
    return end, dist[end], path[::-1]


def chains(segs):
    """Joins segments of one road end to end: [(key, [(segment index, reversed)])]."""
    by = collections.defaultdict(list)
    for i, s in enumerate(segs):
        if s["key"]:
            by[s["key"]].append(i)
    out = []
    for key, idx in by.items():
        if sum(segs[i]["len"] for i in idx) < MIN_MI * MI:
            continue
        ends = {i: (tuple(np.round(segs[i]["ll"][0], 6)), tuple(np.round(segs[i]["ll"][-1], 6))) for i in idx}
        # Close small gaps (a roundabout or an unnamed bridge) with virtual joins.
        left = set(idx)
        paths = []
        while left:
            adj = collections.defaultdict(list)
            for i in left:
                a, b = ends[i]
                adj[a].append((b, segs[i]["len"], i))
                adj[b].append((a, segs[i]["len"], i))
            seen, found = set(), False
            for n0 in list(adj):
                if n0 in seen:
                    continue
                comp, st = {n0}, [n0]
                while st:
                    for m, _, _ in adj[st.pop()]:
                        if m not in comp:
                            comp.add(m)
                            st.append(m)
                seen |= comp
                a, _, _ = longest_path(adj, n0)
                b, ln, path = longest_path(adj, a)
                if not path:                         # a single closed circle
                    path = [adj[n0][0][2]]
                    a = n0
                n, walk = a, []
                for e in path:
                    rev = ends[e][0] != n
                    walk.append((e, rev))
                    n = ends[e][0] if rev else ends[e][1]
                if ln >= 150 or len(path) == 1:
                    paths.append(walk)
                left -= set(path)
                rest = {e for m in comp for _, _, e in adj[m]} & left
                if sum(segs[e]["len"] for e in rest) < MIN_MI * MI:
                    left -= rest
                else:
                    found = True
            if not found:
                break
        out += [(key, p) for p in bridge(paths, ends)]
    return out


def bridge(paths, ends, gap=0.0025):
    """Joins paths of the same road whose ends are within about 800 ft of each other."""
    def tip(p, last):
        e, rev = p[-1] if last else p[0]
        return ends[e][(0 if rev else 1) if last else (1 if rev else 0)]
    paths = sorted(paths, key=len, reverse=True)
    if len(paths) > 400:
        return paths
    i = 0
    while i < len(paths):
        for j in range(i + 1, len(paths)):
            hit = None
            for la in (True, False):
                for lb in (True, False):
                    a, b = tip(paths[i], la), tip(paths[j], lb)
                    if abs(a[0] - b[0]) < gap and abs(a[1] - b[1]) < gap:
                        hit = (la, lb)
            if hit:
                a, b = paths[i], paths.pop(j)
                if not hit[0]:
                    a = [(e, not r) for e, r in a[::-1]]
                if hit[1]:
                    b = [(e, not r) for e, r in b[::-1]]
                paths[i] = a + b
                break
        else:
            i += 1
    return paths


# MARK: what surrounds a road

class Context:
    def __init__(self, box):
        g = self.grid = src.Grid(box, CTX)
        self.dem_grid = src.Grid(box, DEM)
        lat = (box[1] + box[3]) / 2
        self.kx, self.ky = 111_320 * np.cos(np.radians(lat)) / CTX, 110_540 / CTX
        lc = src.landcover(g)
        self.dem, missing = src.elevation(self.dem_grid)
        log(f"ground cover and elevation read, {missing} elevation tiles missing")
        f = DEM // CTX
        e = self.dem[f // 2::f, f // 2::f][:g.h, :g.w]
        have = np.isfinite(e)
        e = np.where(have, e, 0)
        built, tree = lc == 50, lc == 10
        self.farm = self.box(np.isin(lc, [40]), 800)
        self.tree = self.box(tree, 350)
        self.built = self.box(built, 600)
        self.town = self.box(built, 5000)
        # Water: big connected bodies. At sea level it's the sea, above it a lake.
        lab, n = ndimage.label(lc == 80)
        area = np.bincount(lab.ravel(), minlength=n + 1) * self.kx * self.ky / 1e6
        level = ndimage.median(e, lab, np.arange(n + 1)) if n else np.zeros(1)
        area[0] = 0
        sea = (area > 60) & (np.asarray(level) < 1.5)
        lake = (area > 1.5) & ~sea
        self.sea = self.distance(sea[lab])
        self.lake = self.distance(lake[lab])
        # Terrain around each cell.
        rx, ry = int(1500 / self.kx), int(1500 / self.ky)
        low = ndimage.minimum_filter(e, size=(2 * ry + 1, 2 * rx + 1))
        rx, ry = int(4000 / self.kx), int(4000 / self.ky)
        lo, hi = (fn(e, size=(2 * ry + 1, 2 * rx + 1)) for fn in (ndimage.minimum_filter, ndimage.maximum_filter))
        self.drop, self.relief = e - low, hi - lo
        # City below: how far above the built-up land within 5 miles, and how much there is.
        city = ((self.built > 0.3) & (self.town > 0.2)).astype(np.float32)
        near = self.box(city, 8000)
        self.above_city = np.where(near > 0.08, e - self.box(city * e, 8000) / np.maximum(near, 1e-6), 0)
        self.city = near

    def box(self, a, metres):
        a = a.astype(np.float32)
        return ndimage.uniform_filter(a, size=(2 * int(metres / self.ky) + 1, 2 * int(metres / self.kx) + 1), mode="nearest")

    def distance(self, mask):
        if not mask.any():
            return np.full(mask.shape, 1e6, np.float32)
        return ndimage.distance_transform_edt(~mask, sampling=(self.ky, self.kx)).astype(np.float32)

    def paint(self, geoms):
        g = self.grid
        if len(geoms) == 0:
            return np.zeros((g.h, g.w), bool)
        return rasterio.features.rasterize([(x, 1) for x in geoms], out_shape=(g.h, g.w), dtype=np.uint8,
                                           transform=from_origin(g.box[0], g.box[3], 1 / g.n, 1 / g.n)).astype(bool)

    def height(self, ll):
        """Smooth elevation along a line, metres."""
        g = self.dem_grid
        x = (ll[:, 0] - g.box[0]) * g.n - 0.5
        y = (g.box[3] - ll[:, 1]) * g.n - 0.5
        v = ndimage.map_coordinates(self.dem, [y, x], order=1, mode="nearest")
        ok = np.isfinite(v)
        if ok.mean() < 0.9:
            return None
        v = np.interp(np.arange(len(v)), np.flatnonzero(ok), v[ok])
        return ndimage.uniform_filter1d(v, 5, mode="nearest") if len(v) > 5 else v


# MARK: measuring

def clamp(x, lo, hi):
    return float(min(1, max(0, (x - lo) / (hi - lo))))


def scores(m):
    """0-100 per mood, from measurements only. 0 = doesn't belong in that mood."""
    curvy = clamp(m["cpm"], 1.5, 14)
    # A long road with a famous twisty stretch counts for that stretch.
    peak = max(m["cpm"], 0.9 * m["peak"])
    wiggly = clamp(peak, 1.5, 14)
    sweep = clamp(m["spm"], 0.1, 2.2)
    tight = clamp(m["tpm"], 0.3, 6)
    climb = clamp(m["climb_ft"] / max(m["mi"], 1), 20, 260)
    relief = clamp(m["relief_ft"], 250, 3200)
    drop = clamp(m["drop_ft"], 100, 1100)
    empty = 1 - clamp(m["traffic"], 1.2, 4)
    lonely = 1 - clamp(m["town"], 0.0, 0.12)
    clear = 1 - clamp(m["jpm"], 1, 8)
    water = max(m["sea"], 0.8 * m["lake"])
    views = m["views"]
    size = 0.75 + 0.25 * clamp(m["mi"], 2, 10)
    paved = 0.55 if m["surface"] == "unpaved" else 1.0
    interest = max(curvy, views)
    if m["surface"] == "unknown" and m["cls"] in ("residential", "unclassified"):
        paved = 0.8                                    # could be dirt: nobody has recorded it
    s = {}
    if views > 0.24 and m["cpm"] < 10:
        s["calm"] = 0.5 * views + 0.25 * empty + 0.15 * clear + 0.1 * (1 - curvy)
    if m["relief_ft"] > 900 and views > 0.35:
        s["views"] = 0.45 * views + 0.25 * climb + 0.2 * drop + 0.1 * relief
    if peak >= 5:
        s["twisty"] = 0.55 * wiggly + 0.2 * clamp(m["tpm"] * peak / max(m["cpm"], 0.1), 0.3, 6) + 0.15 * empty + 0.1 * climb
    if water > 0.25:
        s["coast"] = 0.6 * clamp(water, 0.1, 0.8) + 0.25 * views + 0.15 * empty
    if m["tree"] > 0.55:
        s["redwoods"] = 0.55 * clamp(m["tree"], 0.45, 0.95) + 0.25 * empty + 0.2 * curvy
    if m["cpm"] < 11 and m["spm"] > 0.3 and m["jpm"] < 5:
        s["flowing"] = 0.5 * sweep + 0.25 * clear + 0.15 * views + 0.1 * (1 - tight)
    if (m["vine"] > 0.08 or m["farm"] > 0.35) and interest > 0.12 and m["town"] < 0.15:
        s["wine"] = 0.3 * clamp(m["vine"], 0, 0.3) + 0.3 * clamp(max(m["farm"], m["vine"]), 0.1, 0.7) + 0.15 * empty + 0.25 * clamp(interest, 0, 0.6)
    if m["traffic"] < 2.5 and m["town"] < 0.05 and interest > 0.2:
        s["quiet"] = 0.35 * empty + 0.2 * lonely + 0.1 * clear + 0.35 * clamp(interest, 0.1, 0.8)
    if m["city_ft"] > 350:
        s["lights"] = 0.6 * clamp(m["city_ft"], 250, 1500) + 0.4 * clamp(m["city"], 0.05, 0.4)
    return {k: round(100 * v * size * paved) for k, v in s.items()}


def label_name(parts, ref, cr):
    """The road's name, or its highway number where the name only repeats it."""
    names = collections.Counter()
    for n, ln in parts:
        if n and not PLAIN_HWY.match(n) and not (ref and "Memorial" in n):
            names[n] += ln
    total = sum(ln for _, ln in parts)
    if names:
        n, ln = names.most_common(1)[0]
        if ln > (0.45 if ref else 0.0) * total:
            return n
    if ref or cr:
        return ref or f"County Road {cr}"
    return next((n for n, _ in parts if n), None)


def split(attr, lo, hi, step_mi):
    """Cuts [lo, hi) into sections of at most MAX_MI, at the most built-up spot near the middle."""
    if (hi - lo) * step_mi <= MAX_MI:
        return [(lo, hi)]
    third = (hi - lo) // 3
    mid = np.arange(lo + third, hi - third)
    cost = attr[mid] * 4 - 0.3 * np.abs(mid - (lo + hi) / 2) / (hi - lo)
    m = int(mid[cost.argmax()])
    return split(attr, lo, m, step_mi) + split(attr, m, hi, step_mi)


STEP100 = 100.0


def sections(segs, chain, ctx):
    """Drivable, out-of-town pieces of one chained road, as index ranges on a 100 m grid."""
    key, walk = chain
    # Follow the direction of travel on one-way roads.
    if sum(segs[e]["len"] * (1 if rev else -1) for e, rev in walk if segs[e]["oneway"]) > 0:
        walk = [(e, not rev) for e, rev in walk[::-1]]
    lls, owner, joins, off = [], [], [], 0.0
    for e, rev in walk:
        s = segs[e]
        ll = s["ll"][::-1] if rev else s["ll"]
        joins += [off + (1 - a if rev else a) * s["len"] for a in s["joins"]]
        lls.append(ll)
        owner.append((off, e))
        off += s["len"]
    ll = np.vstack(lls)
    cum = shape.lengths(ll)
    if cum[-1] < MIN_MI * MI:
        return
    d = np.arange(0, cum[-1], STEP100)
    pts = np.column_stack([np.interp(d, cum, ll[:, 0]), np.interp(d, cum, ll[:, 1])])
    r, c = ctx.grid.rc(pts[:, 0], pts[:, 1])
    built = ndimage.uniform_filter1d(ctx.built[r, c], 11, mode="nearest")
    urban = built > 0.42
    # Short villages stay in the drive; more than 1.2 miles of town ends it.
    lab, n = ndimage.label(urban)
    for k, sl in enumerate(ndimage.find_objects(lab)):
        a, b = sl[0].start, sl[0].stop
        if b - a < 19 and a > 5 and b < len(d) - 5:
            urban[a:b] = False
    lab, n = ndimage.label(~urban)
    starts = np.array([o for o, _ in owner])
    seg_at = np.clip(np.searchsorted(starts, d, side="right") - 1, 0, len(owner) - 1)
    seg_of = np.array([e for _, e in owner])[seg_at]
    names = [segs[e]["name"] for e in seg_of]
    joins = np.unique(np.round(joins, 0))
    for sl in ndimage.find_objects(lab):
        a, b = sl[0].start, sl[0].stop
        if (b - a) * STEP100 < MIN_MI * MI:
            continue
        # A real change of road name ends a section when both sides are long enough.
        cuts = [a]
        for i in range(a + 1, b):
            if names[i] != names[i - 1] and i - cuts[-1] > 48 and b - i > 48:
                ahead = collections.Counter(names[i:i + 48]).most_common(1)[0]
                behind = collections.Counter(names[max(cuts[-1], i - 48):i]).most_common(1)[0]
                if ahead[0] != behind[0] and ahead[1] > 40 and behind[1] > 40 and ahead[0] and behind[0]:
                    cuts.append(i)
        cuts.append(b)
        for u, v in zip(cuts, cuts[1:]):
            for lo, hi in split(built, u, v, STEP100 / MI):
                yield dict(ll=ll, cum=cum, d=d, pts=pts, lo=lo, hi=hi, seg_of=seg_of, joins=joins, r=r, c=c, key=key)


CLOSED = re.compile(r"fire (road|break|trail)|motorway|power ?line|service road|\bohv\b|private", re.I)
UTILITY = re.compile(r"truck trail|jeep|access road|\btrail$", re.I)


def measure(segs, sec, ctx, layers, loop=None):
    lo, hi, d = sec["lo"], sec["hi"], sec["d"]
    a, b = d[lo], min(sec["cum"][-1], d[hi - 1] + STEP100)
    used = [segs[e] for e in sec["seg_of"][lo:hi]]
    n = hi - lo
    oneway = sum(s["oneway"] for s in used) / n
    if oneway > 0.4 and not loop:
        if sec["key"] not in layers["oneway"]:
            layers["oneway"][sec["key"]] = [s for s in segs if s["key"] == sec["key"] and s["oneway"]]
        mine = {s["id"] for s in used}
        other = [shapely.LineString(s["ll"]) for s in layers["oneway"][sec["key"]] if s["id"] not in mine]
        here = shapely.LineString(sec["pts"][lo:hi])
        beside = here.intersection(shapely.union_all(shapely.buffer(other, 0.0012))).length / here.length if other else 0
        if beside > 0.3 or oneway < 0.7:               # half of a divided highway
            return None
    ll, cum = sec["ll"], sec["cum"]
    inside = (cum > a) & (cum < b)
    end = [[np.interp(t, cum, ll[:, 0]), np.interp(t, cum, ll[:, 1])] for t in (a, b)]
    line = np.vstack([end[0], ll[inside], end[1]])
    p = shape.project(line)
    lc = shape.cumulative(p)
    mi = lc[-1] / MI
    if mi < MIN_MI:
        return None
    fine, _ = shape.resample(p, lc, shape.STEP)
    cs = shape.corners(fine)
    # The twistiest six miles, for roads long enough to have dull parts.
    at = np.array([k[0] * shape.STEP for k in cs])
    peak = max((((at >= t) & (at < t + 6 * MI)).sum() for t in at), default=0) / 6 if mi > 7 else len(cs) / mi
    r, c = sec["r"][lo:hi], sec["c"][lo:hi]
    g = lambda grid: grid[r, c]
    if g(layers["military"]).mean() > 0.3 and not sec["key"][:2].isupper():
        return None
    elev = ctx.height(sec["pts"][lo:hi])
    # A road that ends where it started, or doubles back, isn't a line between two places.
    cls = collections.Counter(s["cls"] for s in used).most_common(1)[0][0]
    surf = collections.Counter(s["surface"] for s in used)
    unpaved = surf["unpaved"] / n
    surface = "unpaved" if unpaved > 0.35 else "part" if unpaved > 0.05 else "paved" if surf["paved"] / n > 0.6 else "unknown"
    town, near = float(g(ctx.town).mean()), float(g(ctx.built).mean())
    jpm = ((sec["joins"] > a + 30) & (sec["joins"] < b - 30)).sum() / mi
    gates = 0
    if len(layers["gates"]):
        gates = len(layers["gate_tree"].query(shapely.LineString(line), predicate="dwithin", distance=0.00004))
    if not loop and cls in ("residential", "unclassified"):
        if town > 0.2 or jpm > 7 or near > 0.3:        # a neighborhood street, however bendy
            return None
        track = used[n // 2]["name"]
        if CLOSED.search(track) or (UTILITY.search(track) and (gates or surface != "paved")):
            return None                                # utility tracks: usually closed to the public
        if gates and (surface == "unpaved" or (gates > 1 and surface != "paved")):
            return None
    traffic = min(5, max(1, np.mean([CLASS_TRAFFIC[s["cls"]] for s in used]) - 0.7 + 7 * town + 1.5 * near))
    tree = float(g(ctx.tree).mean())
    relief, drop = float(np.mean(g(ctx.relief))) * FT, float(np.percentile(g(ctx.drop), 70)) * FT
    # By the water, or high enough above it to look out over it.
    high = elev if elev is not None else np.zeros(n)
    sea = float(((g(ctx.sea) < 700) | ((g(ctx.sea) < 4000) & (high > 90) & (g(ctx.drop) > 60))).mean())
    lake = float((g(ctx.lake) < 500).mean())
    park = g(layers["park"])
    vp = layers["viewpoints"]
    looks = 0
    if len(vp):
        q = layers["view_tree"].query(shapely.LineString(line), predicate="dwithin", distance=0.0025)
        looks = len(q)
    byways = collections.Counter(s["byway"] for s in used if s["byway"])
    byway = next((k for k, v in byways.most_common(1) if v > 0.4 * n), None)
    views = min(1.0, 0.42 * clamp(relief, 200, 3000) + 0.28 * clamp(drop, 80, 900) + 0.35 * max(sea, 0.6 * lake)
                + 0.12 * float(park.mean()) + 0.04 * min(looks, 5) + (0.15 if byway else 0) - 0.18 * clamp(tree, 0.5, 1)
                + 0.05 * (1 - clamp(near, 0, 0.3)))
    mph = [s["mph"] for s in used if s["mph"]]
    parts = [(s["name"], 1) for s in used]
    ref = collections.Counter(s["ref"] for s in used).most_common(1)[0][0]
    cr = collections.Counter(s["cr"] for s in used).most_common(1)[0][0]
    name = loop or label_name(parts, ref, cr)
    if not name:
        return None
    m = dict(mi=mi, peak=peak, cpm=len(cs) / mi, tpm=sum(k[3] < 30 for k in cs) / mi,
             spm=sum(80 <= k[3] and (k[1] - k[0]) >= 6 for k in cs) / mi,
             climb_ft=(shape.climb(elev) + shape.climb(elev[::-1])) / 2 * FT if elev is not None else 0.0,
             relief_ft=relief, drop_ft=drop, traffic=traffic, town=town, jpm=jpm, sea=sea, lake=lake,
             views=max(0.0, views), tree=tree, farm=float(g(ctx.farm).mean()), vine=float(g(layers["vine"]).mean()),
             city_ft=float(np.percentile(g(ctx.above_city), 80)) * FT, city=float(g(ctx.city).max()), surface=surface, cls=cls)
    sc = scores(m)
    if DEBUG and DEBUG in name:
        log(name, {k: v if isinstance(v, str) else round(v, 2) for k, v in m.items()}, sc)
    if not sc or max(sc.values()) < 35:
        return None
    keep = shape.simplify(p, 9.0)
    parks = collections.Counter(layers["park_names"][i] for i in layers["park_id"][r, c] if i >= 0)
    top = parks.most_common(1)
    out = dict(n=name, ref=ref if ref and ref != name else None, mi=round(mi, 1), s=sc, g=shape.polyline(line[keep]),
               cpm=round(m["cpm"], 1), tpm=round(m["tpm"], 1), spm=round(m["spm"], 1),
               cls=cls, srf=surface, tr=round(traffic, 1), v=round(m["views"], 2), tree=round(tree, 2),
               farm=round(m["farm"], 2), vine=round(m["vine"], 2), sea=round(sea, 2), lake=round(lake, 2),
               town=round(town, 3), jpm=round(jpm, 1), city=round(m["city_ft"]) if m["city_ft"] > 350 else 0,
               mph=int(np.median(mph)) if len(mph) > 0.5 * n else None,
               looks=looks, gate=gates, byway=byway, park=top[0][0] if top and top[0][1] > 0.4 * n else None,
               mid=[round(float(x), 5) for x in sec["pts"][(lo + hi) // 2]],
               ends=[[round(float(x), 5) for x in line[0]], [round(float(x), 5) for x in line[-1]]],
               seg=[[k, v * 100] for k, v in collections.Counter(s["id"][-12:] for s in used).items()])
    if mi > 7 and peak > 1.25 * m["cpm"] and peak >= 5:
        out["pk"] = round(peak, 1)
    if oneway > 0.7 and not loop:
        out["ow"] = 1
    notes = collections.Counter(k for s in used for k in s["notes"])
    for k in ("permit", "hours"):
        if notes[k] > 0.15 * n:
            out[k] = 1
    if elev is not None:
        out |= dict(up=round(m["climb_ft"]), top=round(float(elev.max()) * FT), low=round(float(elev.min()) * FT))
    return out


def load_layers(box, ctx):
    f = ds.field
    lu = src.overture("theme=base/type=land_use", box, ["subtype", "class", "names", "geometry"],
                      f("class").isin(["vineyard", "orchard", "military", "base", "range", "training_area", "airfield",
                                       "naval_base", "national_park", "state_park", "nature_reserve", "protected",
                                       "forest", "wilderness_area", "national_monument", "natural_monument",
                                       "protected_landscape_seascape", "species_management_area"]))
    rows = lu.drop(["geometry"]).to_pylist()
    geo = shapely.from_wkb(lu["geometry"].to_numpy(zero_copy_only=False))
    poly = [shapely.get_dimensions(x) == 2 for x in geo]
    pick = lambda ok: [g for g, x, p in zip(geo, rows, poly) if p and ok(x)]
    parks = [(g, x["names"]["primary"]) for g, x, p in zip(geo, rows, poly)
             if p and x["subtype"] == "protected" and (x["names"] or {}).get("primary") and shapely.area(g) > 0.0005]
    parks.sort(key=lambda z: -shapely.area(z[0]))       # the smallest park a road is in names it
    g = ctx.grid
    ids = np.full((g.h, g.w), -1, np.int32)
    if parks:
        ids = rasterio.features.rasterize([(x[0], i) for i, x in enumerate(parks)], out=ids,
                                          transform=from_origin(g.box[0], g.box[3], 1 / g.n, 1 / g.n))
    inf = src.overture("theme=base/type=infrastructure", box, ["class", "geometry"], f("class").isin(["viewpoint", "gate"]))
    pts, kinds = shapely.from_wkb(inf["geometry"].to_numpy(zero_copy_only=False)), np.array(inf["class"].to_pylist())
    vine = ctx.paint(pick(lambda x: x["class"] in ("vineyard", "orchard")))
    looks, gates = (shapely.centroid(pts[kinds == k]) if len(pts) else np.array([]) for k in ("viewpoint", "gate"))
    log(f"{len(parks)} parks and forests, {(kinds == 'viewpoint').sum()} viewpoints")
    return dict(oneway={}, park=ids >= 0, park_id=ids, park_names=[n for _, n in parks],
                military=ctx.paint(pick(lambda x: x["subtype"] == "military")),
                vine=ndimage.binary_dilation(vine, iterations=2),
                viewpoints=looks, view_tree=shapely.STRtree(looks), gates=gates, gate_tree=shapely.STRtree(gates))


def build(w, s, size):
    core = (w, s, w + size, s + size)
    box = (w - MARGIN, s - MARGIN, w + size + MARGIN, s + size + MARGIN)
    segs = load_segments(box)
    for x in segs:
        x["len"] = float(shape.lengths(x["ll"])[-1])
    if not segs:
        return []
    ch = chains(segs)
    log(f"{len(ch)} roads joined")
    ctx = Context(box)
    layers = load_layers(box, ctx)
    log("context ready")
    out = []
    for c in ch:
        for sec in sections(segs, c, ctx):
            x, y = sec["pts"][(sec["lo"] + sec["hi"]) // 2]
            if core[0] - 0.1 <= x < core[2] + 0.1 and core[1] - 0.1 <= y < core[3] + 0.1:
                m = measure(segs, sec, ctx, layers)
                if m:
                    out.append(m)
                    m["walk"] = sec
    log(f"{len(out)} drives, {sum(x['mi'] for x in out):.0f} miles")
    found = loops.find(segs, out, ctx, layers, core, measure)
    log(f"{len(found)} loops, {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6:.1f} GB peak")
    for m in out:
        del m["walk"]
    return out + found


if __name__ == "__main__":
    w, s, size = map(float, sys.argv[1:4])
    rows = build(w, s, size)
    with gzip.open(sys.argv[4], "wt") as f:
        json.dump(rows, f, separators=(",", ":"))
