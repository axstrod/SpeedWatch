"""Scenic loops: a good road out, and a different way back that stays on good roads."""
import collections

import numpy as np
from scipy.sparse import csr_matrix
from scipy.sparse.csgraph import dijkstra

import shape

MI = 1609.344
MIN_MI, MAX_MI = 12, 110
ROAD = {"trunk", "primary", "secondary", "tertiary", "unclassified"}
STEP = 100.0


def find(segs, drives, ctx, layers, core, measure):
    # How good each segment is: the best score of the drive it belongs to.
    good, best = {}, {}
    for k, m in enumerate(drives):
        sec = m["walk"]
        top = max(m["s"].values())
        if m["srf"] == "unpaved":
            continue
        for e in set(sec["seg_of"][sec["lo"]:sec["hi"]].tolist()):
            if top > best.get(e, 0):
                best[e], good[e] = top, k
    # Graph: every junction is a node, every piece of road between two is an edge.
    ids, edges = {}, []
    for i, s in enumerate(segs):
        if i not in good and (s["cls"] not in ROAD or s["surface"] == "unpaved"):
            continue
        nodes = sorted(s["nodes"])
        for (a, na), (b, nb) in zip(nodes, nodes[1:]):
            if b <= a or na == nb:
                continue
            u, v = ids.setdefault(na, len(ids)), ids.setdefault(nb, len(ids))
            ln = (b - a) * s["len"]
            q = best.get(i, 0)
            cost = ln * (1.0 if q >= 60 else 1.3 if q >= 45 else 1.7 if q else 3.2 if s["cls"] in ("trunk", "primary") else 2.4)
            edges.append((u, v, cost, i, a, b, False))
            if not s["oneway"]:
                edges.append((v, u, cost, i, a, b, True))
    if not edges:
        return []
    # Keep the cheapest of parallel edges.
    pair = {}
    for k, e in enumerate(edges):
        o = pair.get(e[:2])
        if o is None or edges[o][2] > e[2]:
            pair[e[:2]] = k
    keep = np.array(sorted(pair.values()))
    U, V = np.array([edges[k][0] for k in keep]), np.array([edges[k][1] for k in keep])
    W = np.array([edges[k][2] for k in keep])
    n = len(ids)
    M = csr_matrix((W, (U, V)), shape=(n, n))
    order = csr_matrix((np.arange(1, len(keep) + 1), (U, V)), shape=(n, n))   # edge behind each stored weight
    slot = order.data - 1
    seg_of_slot = np.array([edges[keep[k]][3] for k in slot])
    by_seg = collections.defaultdict(list)
    for p, e in enumerate(seg_of_slot):
        by_seg[e].append(p)
    out = []
    for m in drives:
        x, y = m["mid"]
        if not (core[0] <= x < core[2] and core[1] <= y < core[3]):
            continue
        if m["mi"] < 4 or max(m["s"].values()) < 50 or m["srf"] == "unpaved":
            continue
        sec = m["walk"]
        path = list(dict.fromkeys(sec["seg_of"][sec["lo"]:sec["hi"]].tolist()))
        mine = [p for e in path for p in by_seg.get(e, [])]
        if not mine:
            continue
        a, b = _ends(segs, ids, path)
        if a is None or a == b:
            continue
        # Out along the drive, then back with its own segments priced out.
        old = M.data[mine].copy()
        _, back = dijkstra(M, indices=a, return_predecessors=True, limit=60 * MI)
        there = _walk(back, a, b)
        M.data[mine] = old * 40
        dist, pred = dijkstra(M, indices=b, return_predecessors=True, limit=100 * MI)
        M.data[mine] = old
        home = _walk(pred, b, a)
        if not there or not home:
            continue
        pieces = [edges[pair[h]] for h in there + home]
        total = sum((e[5] - e[4]) * segs[e[3]]["len"] for e in pieces) / MI
        if not MIN_MI <= total <= MAX_MI:
            continue
        fun = sum((e[5] - e[4]) * segs[e[3]]["len"] for e in pieces if best.get(e[3], 0) >= 40) / MI
        if fun < 0.6 * total or len({e[3] for e in pieces if e[3] in path}) == 0:
            continue
        r = _measure(segs, pieces, good, drives, ctx, layers, measure)
        if r:
            r["fun"] = round(fun / total, 2)
            out.append(r)
    # Loops that share most of their road are one loop.
    out.sort(key=lambda r: -max(r["s"].values()) * r["fun"])
    kept = []
    for r in out:
        mine = dict(r["seg"])
        size = sum(mine.values())
        if all(sum(min(v, k["_d"].get(e, 0)) for e, v in mine.items()) < 0.6 * min(size, k["_n"]) for k in kept):
            r["_d"], r["_n"] = mine, size
            kept.append(r)
    for r in kept:
        del r["_d"], r["_n"]
    return kept


def _ends(segs, ids, path):
    """Junctions nearest the two ends of a drive."""
    first = [ids[c] for _, c in sorted(segs[path[0]]["nodes"]) if c in ids]
    last = [ids[c] for _, c in sorted(segs[path[-1]]["nodes"]) if c in ids]
    if not first or not last:
        return None, None
    if len(path) == 1:
        return first[0], first[-1]
    shared = {ids[c] for _, c in segs[path[1]]["nodes"] if c in ids}
    a = first[-1] if first[0] in shared else first[0]
    shared = {ids[c] for _, c in segs[path[-2]]["nodes"] if c in ids}
    b = last[-1] if last[0] in shared else last[0]
    return a, b


def _walk(pred, a, b):
    out, n = [], b
    while n != a:
        p = pred[n]
        if p < 0:
            return None
        out.append((int(p), int(n)))
        n = p
    return out[::-1]


def _piece(s, a, b, rev):
    c = shape.lengths(s["ll"])
    c = c / c[-1] if c[-1] else c
    pts = [[np.interp(t, c, s["ll"][:, k]) for k in (0, 1)] for t in (a, b)]
    ll = np.vstack([pts[0], s["ll"][(c > a) & (c < b)], pts[1]])
    return ll[::-1] if rev else ll


def _measure(segs, pieces, good, drives, ctx, layers, measure):
    lls = [_piece(segs[e[3]], e[4], e[5], e[6]) for e in pieces]
    ll = np.vstack(lls)
    cum = shape.lengths(ll)
    ends = np.cumsum([shape.lengths(x)[-1] for x in lls])
    d = np.arange(0, cum[-1] - 1, STEP)
    pts = np.column_stack([np.interp(d, cum, ll[:, 0]), np.interp(d, cum, ll[:, 1])])
    # A loop has to enclose ground, not go up one side of a highway and down the other.
    p = shape.project(pts)
    area = abs(np.sum(p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1])) / 2
    if area < 0.025 * cum[-1] ** 2:
        return None
    # ... and not use the same stretch twice.
    cells = collections.Counter(zip((p[:, 0] // 150).astype(int), (p[:, 1] // 150).astype(int)))
    if sum(v for v in cells.values() if v > 4) > 0.1 * len(p):
        return None
    seg_of = np.array([e[3] for e in pieces])[np.clip(np.searchsorted(ends, d, side="right"), 0, len(pieces) - 1)]
    r, c = ctx.grid.rc(pts[:, 0], pts[:, 1])
    if ctx.town[r, c].mean() > 0.18:
        return None
    # Named after the drives that make it up, longest first.
    names, order = collections.Counter(), {}
    for i, e in enumerate(seg_of.tolist()):
        if e in good:
            nm = drives[good[e]]["n"]
            names[nm] += 1
            order.setdefault(nm, i)
    main = [x for x, v in names.most_common(3) if v * STEP / MI > 1.5]
    if len(main) < 2:
        return None
    main.sort(key=order.get)
    joins = np.unique(np.round([ends[i] for i in range(len(ends) - 1)], 0))
    sec = dict(ll=ll, cum=cum, d=d, pts=pts, lo=0, hi=len(d), seg_of=seg_of, joins=joins, r=r, c=c, key="LOOP")
    m = measure(segs, sec, ctx, layers, loop=main[0] + " loop")
    if not m:
        return None
    m["loop"] = [[x, round(names[x] * STEP / MI, 1)] for x in main]
    m["ref"] = None
    return m
