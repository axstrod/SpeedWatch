#!/usr/bin/env python3
"""Takes wrong detours out of the bundled road lines.

The router was given pins that sit a little off the road, so some lines turn off
onto a side road or driveway, go to the pin and come back the same way. That adds
miles and draws a spur on the map. This finds every place where a line runs back
over itself and removes it. Real hairpins and real loops stay.

  python3 tools/cut_detours.py --check   # lists what is left, exit 1 if anything is
  python3 tools/cut_detours.py           # fixes the files, then run:
  python3 tools/build_bayarea.py && python3 tools/build_widget_roads.py

Running it twice changes nothing the second time. A fixed line keeps the
elevation samples of the part that stays.
"""
import json, math, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "SpeedWatch/Resources"
TRACE = ROOT / "tools/data/bayarea.trace.json"
STEP = 4.0          # metres between test points
NEAR = 12.0         # the two legs of a detour are within this
LEAST = 40.0        # shortest shared leg that counts

# Checked on aerial photos: where the line leaves the road and where it is back (null: the
# rest of the line is wrong). For detours whose two legs are too far apart to find above.
BY_EYE_FILE = ROOT / "tools/data/detours_by_eye.json"


def project(pts):
    la, lo = pts[0]
    k = math.cos(math.radians(la))
    return [((p[1] - lo) * 111320 * k, (p[0] - la) * 111320) for p in pts]


def along(xy):
    s = [0.0]
    for a, b in zip(xy, xy[1:]):
        s.append(s[-1] + math.dist(a, b))
    return s


def at(s, v, x):
    """v (numbers or points) at distance x"""
    lo, hi = 0, len(s) - 1
    if x <= s[0]: return v[0]
    if x >= s[-1]: return v[-1]
    while hi - lo > 1:
        m = (lo + hi) // 2
        if s[m] <= x: lo = m
        else: hi = m
    f = (x - s[lo]) / max(s[hi] - s[lo], 1e-9)
    a, b = v[lo], v[hi]
    return a + (b - a) * f if isinstance(a, (int, float)) else [p + (q - p) * f for p, q in zip(a, b)]


def detours(pts):
    """[(from, to)] in metres along the line"""
    xy = project(pts); s = along(xy); n = int(s[-1] / STEP)
    if n < 30: return []
    P = [at(s, xy, i * STEP) for i in range(n + 1)]; m = len(P)
    T = []
    for i in range(m):
        a, b = P[max(i - 1, 0)], P[min(i + 1, m - 1)]; d = math.dist(a, b) or 1
        T.append(((b[0] - a[0]) / d, (b[1] - a[1]) / d))
    grid = {}
    for i, p in enumerate(P): grid.setdefault((int(p[0] // NEAR), int(p[1] // NEAR)), []).append(i)
    back = [-1] * m
    for i, p in enumerate(P):
        gx, gy = int(p[0] // NEAR), int(p[1] // NEAR)
        for x in (gx - 1, gx, gx + 1):
            for y in (gy - 1, gy, gy + 1):
                for j in grid.get((x, y), ()):
                    if j > i + 3 and j > back[i] and math.dist(p, P[j]) < NEAR and T[i][0] * T[j][0] + T[i][1] * T[j][1] < -.6: back[i] = j
    out, a = [], 0
    while a < m:
        if back[a] < 0: a += 1; continue
        b = back[a]; x, y, c, miss = a, b, a, 0
        while c < y and miss < 12:                       # walk in from both ends while the legs stay together
            c += 1
            if c < m and 0 < back[c] <= y + 3 and y - back[c] < 40: x, y, miss = c, min(y, back[c]), 0
            else: miss += 1
        run, gap = (x - a) * STEP, (y - x) * STEP
        if run < LEAST and not (gap <= 24 and run >= 16): a += 1; continue
        i, j, tip = a * STEP, min(b * STEP, s[-1]), (x + y) / 2 * STEP; a = b + 1
        if gap > max(400, .8 * run): continue            # a real loop with a shared way in
        if s[-1] - j < 80: out.append((tip, s[-1]))       # never comes back to another road
        elif i < 80: out.append((0, tip))
        else:
            p0, p1, q1, q0 = at(s, xy, i - 25), at(s, xy, i), at(s, xy, j), at(s, xy, j + 25)
            u, v = (p1[0] - p0[0], p1[1] - p0[1]), (q0[0] - q1[0], q0[1] - q1[1])
            if (u[0] * v[0] + u[1] * v[1]) / max(math.hypot(*u) * math.hypot(*v), 1e-9) > -.75: out.append((i, j))   # else a real sharp turn
    return out


def by_eye(key, pts):
    c = json.loads(BY_EYE_FILE.read_text())["lines"].get(key)
    if not c: return []
    xy = project(pts + [c["leaves"]] + ([c["back"]] if c["back"] else [])); line = xy[:len(pts)]; s = along(line)
    def places(q):
        r = []; x = 0.0
        while x <= s[-1]:
            if math.dist(at(s, line, x), q) < 9: r.append(x)
            x += 1
        return r
    a = places(xy[len(pts)])
    if not a: return []
    if c["back"] is None: return [(a[0], s[-1])] if s[-1] - a[0] > 40 else []
    b = places(xy[-1])
    return [(a[0], b[-1])] if b and b[-1] - a[0] > 60 else []


def fix(key, pts, elev, elev_s=None):
    """new points, new elevations, metres removed"""
    ds = by_eye(key, pts)
    ds += [d for d in detours(pts) if all(d[1] <= a or d[0] >= b for a, b in ds)]
    if not ds: return None
    ds.sort(); s = along(project(pts)); inside = lambda x: any((a < x or a == 0) and (x < b or b == s[-1]) for a, b in ds)
    marks = [(x, p) for x, p in zip(s, pts) if not inside(x)] + [(x, [round(c, 6) for c in at(s, pts, x)]) for d in ds for x in d if 0 < x < s[-1]]
    marks.sort(key=lambda t: t[0]); new = []
    for _, p in marks:
        if not new or new[-1] != p: new.append(p)
    gone = lambda x: sum(min(b, x) - a for a, b in ds if a < x)
    total = s[-1] - gone(s[-1]); e2 = elev
    if len(elev) > 1:                                    # the samples on the part that stays, untouched
        es = elev_s or [s[-1] * i / (len(elev) - 1) for i in range(len(elev))]
        e2 = [e for x, e in zip(es, elev) if not inside(x)]
    return new, e2, ds, s[-1], total


def main():
    check = "--check" in sys.argv; left = 0
    def go(key, pts, elev, elev_s=None):
        nonlocal left
        r = fix(key, pts, elev, elev_s)
        if r:
            left += 1; print(f"{key}: {r[3] / 1609.344:.1f} -> {r[4] / 1609.344:.1f} mi, {len(r[2])} detour(s)")
        return r
    for name in ("roads.geometry", "drives.geometry", "milpitas.geometry"):
        f = RES / (name + ".json"); raw = f.read_text(); d = json.loads(raw); hit = False
        for k, g in d["roads"].items():
            r = go(k, g["points"], g.get("elevations") or [])
            if r: g["points"], g["elevations"], hit = r[0], r[1], True
        if hit and not check:
            f.write_text(json.dumps(d, separators=(",", ":"), ensure_ascii=False, sort_keys=list(d) == sorted(d)))
    if check:                                            # what the app ships
        for k, g in json.loads((RES / "bayarea.geometry.json").read_text())["roads"].items(): go(k, g["points"], g["elevations"])
    else:                                                # the traced source of bayarea.geometry.json
        t = json.loads(TRACE.read_text())
        for k, g in t.items():
            s = along(project(g["points"])); st = max(1, len(g["points"]) // 80)
            es = s[::st][:100]; es = es if len(es) == len(g.get("elev") or []) else None
            r = go("ba-" + k, g["points"], g.get("elev") or [], es)
            if r: g["points"], g["elev"] = r[0], r[1]
        TRACE.write_text(json.dumps(t, separators=(",", ":")))
    print(left, "line(s) with detours" + ("" if check or not left else ", fixed"))
    return 1 if check and left else 0


if __name__ == "__main__":
    sys.exit(main())
