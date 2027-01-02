#!/usr/bin/env python3
"""Checks the Bay Area road lines against the road names in US Census TIGER/Line and
fixes them: cuts starts and ends that lie on side streets, and where a line leaves its
own road in the middle, draws that road from the Census lines instead.

  pip install pyshp numpy scipy rasterio
  python3 tools/line_names.py DIR            # lists the names along every line
  python3 tools/line_names.py DIR --fix      # writes tools/data/bayarea.trace.json

DIR holds 001.zip ... 113.zip, the county files
https://www2.census.gov/geo/tiger/TIGER2026/ROADS/tl_2026_06<county>_roads.zip
Run tools/cut_detours.py first, tools/build_bayarea.py and build_widget_roads.py after.
Elevations of a redrawn road come from the USGS 1/3 arc-second national map (needs rasterio).
"""
import heapq, json, math, sys
from pathlib import Path
import numpy as np, shapefile
from scipy.spatial import cKDTree

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "SpeedWatch/Resources"
TRACE = ROOT / "tools/data/bayarea.trace.json"
TIGER = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".")
K = 111320
c0 = math.cos(math.radians(37.8))

# the first and last road name that belong to each drive ("#0": stop after the first road)
ENDS={
    'quimby': ('Quimby', 'Quimby'),
    'oldsc': ('Old Santa Cruz', 'Old Santa Cruz'),
    'lucasvalley': ('Lucas Valley',None),
    'nicasio': ('Nicasio Valley', 'Nicasio Valley'),
    'ptreyes-petaluma': (None,'D St'),
    'sfd-west': ('Sir Francis',None),
    'panoramic': ('Panoramic', 'State Rte 1'),
    'shoreline-muir': (None,'State Rte 1'),
    'hwy1-olema': ('State Rte 1',None),
    'marshall-petaluma': ('Marshall',None),
    'ptreyes-lighthouse': ('Sir Francis',None),
    'coleman-valley': ('Coleman', 'Coleman'),
    'bohemian': ('Bohemian', 'Bohemian'),
    'fortross-rd': ('Fort Ross', 'Fort Ross'),
    'skaggs': ('Stewarts',None),
    'dry-creek': ('Dry Creek',None),
    'westside': ('Westside', 'Westside'),
    'hwy128-alexander': ('State Hwy 128',None),
    'trinity-oakville': ('Trinity', 'Oakville'),
    'hwy12-moon': ('W Napa', 'State Rte 12'),
    'chileno': ('Western', 'Tomales'),
    'st-helena-rd': ('Spring Mountain', 'Saint Helena'),
    'silverado': ('Silverado',None),
    'sage-canyon': ('State Hwy 128',None),
    'putah-canyon': (None,'State Rte 128'),
    'monticello': ('Monticello', 'State Hwy 128'),
    'mt-veeder': ('Mount Veeder', 'Dry Creek'),
    'howell-mtn': ('Deer Park',None),
    'petrified-forest': ('Petrified', 'Mark West'),
    'carneros': ('Napa Rd', 'State Hwy 12'),
    'diablo-north': ('N Gate',None),
    'morgan-territory': ('Marsh Creek',None),
    'marsh-creek': (None,'Marsh Creek'),
    'pinehurst': (None,'Pinehurst'),
    'redwood-rd': ('Redwood Rd', 'Redwood Rd'),
    'grizzly-peak': (None,'Grizzly'),
    'bear-creek-cc': (None,'Alhambra Valley'),
    'san-pablo-dam': ('Cam Pablo',None),
    'crow-canyon': ('Crow', 'Crow'),
    'patterson-pass': ('Patterson', 'Patterson'),
    'altamont-old': ('Altamont', 'Altamont'),
    'tesla-corral': ('Tesla', 'S Corral'),
    'hwy1-hmb-sc': ('Cabrillo',None),
    'devils-slide': (None,'State Rte 1'),
    'pescadero-creek': ('Pescadero Creek', 'Pescadero Rd'),
    'paradise': ('Paradise Dr',None),
    'twin-peaks': (None,'#0'),
}

# counties and names of roads that are drawn again from the Census lines
MID={
    'lucasvalley': ('041',['Lucas Valley', 'Nicasio Valley']),
    'sfd-west': ('041',['Sir Francis']),
    'paradise': ('041',['Paradise Dr', 'Main St']),
    'silverado': ('055',['Silverado Trl']),
    'hwy1-hmb-sc': ('081 087',['Cabrillo', 'State Rte 1']),
    'presidio': ('075',['Lincoln Blvd', 'El Camino del Mar']),
}

def xy(p):return np.array(p)[:,::-1]*[K*c0,K]
def cut(pts,a,b):
    q=xy(pts);s=np.r_[0,np.cumsum(np.hypot(*np.diff(q,axis=0).T))];a=max(a,0);b=min(b,s[-1]);at=lambda x:[round(float(np.interp(x,s,np.array(pts)[:,i])),6) for i in(0,1)]
    return [at(a)]+[p for p,x in zip(pts,s) if a+.5<x<b-.5]+[at(b)],s,a,b


def graph(cs,names):
    G={};
    for c in cs.split():
        for s in shapefile.Reader(TIGER / f'{c}.zip').iterShapeRecords():
            n=s.record['FULLNAME'] or '-';w=1 if any(n.startswith(x) for x in names) else 40
            if s.record['MTFCC'] in('S1710','S1720','S1750','S1820','S1830'):continue
            ps=[(round(y,6),round(x,6)) for x,y in s.shape.points]
            for a,b in zip(ps,ps[1:]):
                d=math.hypot((a[0]-b[0])*K,(a[1]-b[1])*K*c0);G.setdefault(a,[]).append((b,d*w,d,n));G.setdefault(b,[]).append((a,d*w,d,n))
    return G
def route(G,a,b,names):
    P=[p for p in G if any(any(e[3].startswith(x) for x in names) for e in G[p])];A=np.array(P)*[K,K*c0];T=cKDTree(A);da,ia=T.query(np.array(a)*[K,K*c0]);db,ib=T.query(np.array(b)*[K,K*c0]);s,t=P[ia],P[ib]
    D={s:0};pr={};h=[(0,s)]
    while h:
        d,u=heapq.heappop(h)
        if u==t:break
        if d>D[u]:continue
        for v,w,_,_ in G[u]:
            if d+w<D.get(v,1e18):D[v]=d+w;pr[v]=u;heapq.heappush(h,(d+w,v))
    path=[t]
    while path[-1]!=s:path.append(pr[path[-1]])
    path=path[::-1];run=[]
    for u,v in zip(path,path[1:]):
        e=min((x for x in G[u] if x[0]==v),key=lambda x:x[1])
        if run and run[-1][0]==e[3]:run[-1][1]+=e[2]
        else:run.append([e[3],e[2]])
    return path,run,da,db



def tiger():
    P, N, D, names = [], [], [], []
    for f in sorted(TIGER.glob("[0-9][0-9][0-9].zip")):
        for r in shapefile.Reader(str(f)).iterShapeRecords():
            names.append(r.record["FULLNAME"] or "-"); q = np.array(r.shape.points) * [K * c0, K]; d = np.diff(q, axis=0)
            for a, e, m in zip(q[:-1], d, np.hypot(*d.T)):
                k = max(1, int(m // 12)); t = (np.arange(k) + .5) / k
                P.append(a + e * t[:, None]); N.append(np.full(k, len(names) - 1)); D.append(np.tile(e / max(m, .01), (k, 1)))
    return cKDTree(np.concatenate(P)), np.concatenate(N), np.concatenate(D), names


def runs(pts, census):
    """[[road name, metres]] along a line; "?" has no Census road within 35 m, "-" one without a name"""
    T, N, D, names = census
    q = xy(pts); s = np.r_[0, np.cumsum(np.hypot(*np.diff(q, axis=0).T))]; x = np.arange(0, s[-1], 25.)
    L = np.c_[np.interp(x, s, q[:, 0]), np.interp(x, s, q[:, 1])]; t = np.gradient(L, axis=0); t /= np.maximum(np.hypot(*t.T), .01)[:, None]
    d, j = T.query(L, 12, distance_upper_bound=35.); lab, prev, every = [], None, []
    for a in range(len(L)):
        best = {}
        for dd, jj in zip(d[a], j[a]):
            if not np.isfinite(dd): continue
            al = abs(t[a] @ D[jj])                      # runs the same way as the line
            if al >= .75: best[names[N[jj]]] = min(best.get(names[N[jj]], 1e9), dd + 15 * (1 - al))
        if not best: lab.append("?"); every.append([]); prev = None; continue
        near = [k for k in best if best[k] < min(best.values()) + 6]; every.append(near)      # one road can have several names
        lab.append(prev if prev in near else min(near, key=best.get)); prev = lab[-1]
    run = []
    for k in lab:
        if run and run[-1][0] == k: run[-1][1] += 25
        else: run.append([k, 25])
    i = 1
    while i < len(run) - 1:                             # short gaps inside one road
        if run[i][1] <= 150 and run[i - 1][0] == run[i + 1][0]:
            run[i - 1][1] += run[i][1] + run[i + 1][1]; del run[i:i + 2]; i = max(1, i - 1)
        else: i += 1
    return run, every


def trim(key, run, every):
    """metres to keep, from and to: 75 m in a row on the first name, and the same for the last"""
    first, last = ENDS[key]; n = len(every)
    on = lambda name, i: 0 <= i < n and any(x.startswith(name) for x in every[i])
    a = 0 if first is None else next((i for i in range(n) if all(on(first, i + d) for d in (0, 1, 2))), None)
    if last == "#0": return 0., float(run[0][1])
    b = n if last is None else next((i + 1 for i in range(n - 1, 0, -1) if all(on(last, i - d) for d in (0, 1, 2))), None)
    if a is None or b is None: raise SystemExit(f"{key}: {ENDS[key]} isn't on the line: {run}")
    return a * 25., b * 25. if b < n - 1 else 1e9


def elevations(pts, n=82):
    import rasterio
    q = xy(pts); s = np.r_[0, np.cumsum(np.hypot(*np.diff(q, axis=0).T))]; a = np.array(pts); out = []
    for x in np.linspace(0, s[-1], n):
        la, lo = np.interp(x, s, a[:, 0]), np.interp(x, s, a[:, 1]); t = f"n{math.floor(la) + 1}w{math.floor(-lo) + 1:03d}"
        if t not in TILES: TILES[t] = rasterio.open(f"/vsicurl/https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/13/TIFF/current/{t}/USGS_13_{t}.tif")
        out.append(round(float(next(TILES[t].sample([(lo, la)]))[0]), 1))
    return out


TILES = {}


def main():
    trace = json.loads(TRACE.read_text()); census = tiger(); fixing = "--fix" in sys.argv
    for k, g in trace.items():
        run, every = runs(g["points"], census); mi = lambda p: float(np.hypot(*np.diff(xy(p), axis=0).T).sum()) / 1609.344
        print(k, f"{mi(g['points']):.1f} mi:", " > ".join(f"{a} {b / 1609:.2f}" for a, b in run if b >= 60))
        if not fixing or g.get("checked"): continue
        old = mi(g["points"])
        if k in ENDS:
            new, s, a, b = cut(g["points"], *trim(k, run, every)); step = max(1, len(g["points"]) // 80); e = g.get("elev") or []
            es = s[::step][:100] if len(s[::step][:100]) == len(e) else np.linspace(0, s[-1], len(e))
            g["elev"] = [v for v, x in zip(e, es) if a <= x <= b]; g["points"] = new
        if k in MID:
            path, r2, da, db = route(graph(*MID[k]), g["points"][0], [38.5837, -122.5727] if k == "silverado" else g["points"][-1], MID[k][1])
            g["points"] = [list(p) for p in path]; g["elev"] = elevations(path); g["source"] = "US Census TIGER/Line 2026 roads"
        if k in ENDS or k in MID:
            g["checked"] = "2027-01-02"; print(f"   FIXED {k}: {old:.1f} -> {mi(g['points']):.1f} mi")
    if fixing: TRACE.write_text(json.dumps(trace, separators=(",", ":")))


if __name__ == "__main__":
    main()
