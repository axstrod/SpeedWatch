"""Joins the blocks into the files the app downloads.

    python3 merge.py BLOCKS_DIR OUT_DIR

One gzipped JSON file per 1 degree square, plus index.json listing them.
"""
import collections
import datetime
import glob
import gzip
import hashlib
import json
import math
import os
import re
import sys

import numpy as np
import pyarrow.dataset as ds
import shapely
from scipy.spatial import cKDTree

import sources as src

FORMAT = 1
CREDIT = ("Roads © OpenStreetMap contributors (ODbL), via Overture Maps Foundation. "
          "Elevation: USGS 3DEP. Ground cover: © ESA WorldCover project 2021, contains modified Copernicus Sentinel data.")
RANK = {"city": 0, "town": 1, "village": 2, "hamlet": 3}
US = [(-125, 24, -66, 49.6), (-180, 51, -129, 72), (-161, 18.5, -154, 22.6)]


def decode(s):
    out, i, lat, lon = [], 0, 0, 0
    while i < len(s):
        v = []
        for _ in (0, 1):
            shift = r = 0
            while True:
                b = ord(s[i]) - 63
                i += 1
                r |= (b & 31) << shift
                shift += 5
                if b < 32:
                    break
            v.append(~(r >> 1) if r & 1 else r >> 1)
        lat, lon = lat + v[0], lon + v[1]
        out.append((lon / 1e5, lat / 1e5))
    return np.array(out)


def without_repeats(rows):
    """Neighboring blocks overlap: keep each stretch of road once, longest version first."""
    taken = collections.defaultdict(float)
    out = []
    for loop in (False, True):
        for x in sorted((r for r in rows if bool(r.get("loop")) == loop), key=lambda r: (-r["mi"], r["mid"])):
            size = sum(v for _, v in x["seg"])
            if not loop:
                shared = sum(min(v, taken[k]) for k, v in x["seg"])
                if shared > 0.3 * size:
                    continue
                for k, v in x["seg"]:
                    taken[k] += v
            elif any(len({k for k, _ in x["seg"]} & y["_s"]) > 0.6 * min(len(x["seg"]), len(y["_s"]))
                     for y in out if y.get("loop") and abs(y["mid"][0] - x["mid"][0]) < 0.6 and abs(y["mid"][1] - x["mid"][1]) < 0.6):
                continue
            x["_s"] = {k for k, _ in x["seg"]}
            out.append(x)
    return out


def hand_rated():
    """Lines of the Bay Area roads that are already in the app, rated by hand."""
    res = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../SpeedWatch/Resources")
    lines = {}
    for f in ("roads.geometry", "drives.geometry", "bayarea.geometry"):
        lines |= json.load(open(os.path.join(res, f + ".json")))["roads"]
    used = [r["line"] for r in json.load(open(os.path.join(res, "bayarea.roads.json")))["roads"]]
    return [shapely.LineString([(b, a) for a, b in lines[k]["points"]]) for k in used if k in lines]


def without_hand_rated(rows):
    known = hand_rated()
    if not known:
        return rows
    area = shapely.union_all([shapely.buffer(k, 0.0006) for k in known])
    shapely.prepare(area)
    out = []
    for x in rows:
        if not x.get("loop"):
            line = shapely.LineString(decode(x["g"]))
            if area.intersects(line) and area.intersection(line).length > 0.6 * line.length:
                continue
        out.append(x)
    return out


class Places:
    def __init__(self, box):
        f = ds.field
        t = src.overture("theme=divisions/type=division", box, ["class", "names", "bbox"],
                         (f("country") == "US") & (f("subtype") == "locality")).to_pylist()
        t = [x for x in t if x["class"] in RANK and (x["names"] or {}).get("primary")]
        self.name = [x["names"]["primary"] for x in t]
        self.rank = np.array([RANK[x["class"]] for x in t])
        self.xy = np.array([[x["bbox"]["xmin"], x["bbox"]["ymin"]] for x in t]).reshape(-1, 2)
        self.k = math.cos(math.radians((box[1] + box[3]) / 2))
        self.tree = cKDTree(self.xy * [self.k, 1]) if len(t) else None
        a = src.overture("theme=divisions/type=division_area", box, ["names", "region", "geometry"],
                         (f("country") == "US") & (f("subtype") == "county") & (f("class") == "land"))
        self.county = [(x["names"]["primary"], x["region"][3:]) for x in a.drop(["geometry"]).to_pylist()]
        self.shapes = shapely.STRtree(shapely.from_wkb(a["geometry"].to_numpy(zero_copy_only=False)))

    def near(self, p):
        """The place people would use to describe this spot: the closest, leaning to bigger ones."""
        if self.tree is None:
            return None
        d, i = self.tree.query([p[0] * self.k, p[1]], k=min(8, len(self.name)))
        d, i = np.atleast_1d(d) * 69, np.atleast_1d(i)
        cost = d + self.rank[i] * 2.5
        j = int(np.argmin(cost))
        return self.name[i[j]] if d[j] < 18 else None

    def county_of(self, p):
        q = self.shapes.query(shapely.Point(p), predicate="within")
        if len(q) == 0:
            q = self.shapes.query(shapely.Point(p), predicate="dwithin", distance=0.03)
        return self.county[q[0]] if len(q) else None


def tidy(name):
    return re.sub(r"\s+", " ", name).strip()


def finish(x, places):
    c = places.county_of(x["mid"])
    if not c:
        return None                                    # Canada, Mexico, open water
    county, state = c
    a, b, m = places.near(x["ends"][0]), places.near(x["ends"][1]), places.near(x["mid"])
    if x.get("loop"):
        where = " → ".join(n for n, _ in x["loop"])
    elif a and b and a != b:
        where = f"{a} to {b}"
    elif a or b or m:
        where = f"Near {m or a or b}"
    else:
        where = county
    o = dict(id="us-" + hashlib.sha1((x["n"] + x["g"][:60]).encode()).hexdigest()[:10], n=tidy(x["n"]), w=where, c=county, st=state)
    for k in ("ref", "mi", "s", "g", "cpm", "tpm", "spm", "up", "top", "srf", "tr", "v", "jpm", "town", "tree", "mph", "looks",
              "gate", "byway", "park", "pk", "ow", "permit", "hours"):
        v = x.get(k)
        if v not in (None, 0, 0.0, ""):
            o[k] = v
    if x.get("loop"):
        o["loop"] = 1
    return o


def main(blocks, out):
    rows, by = [], collections.defaultdict(list)
    for f in sorted(glob.glob(os.path.join(blocks, "**", "*.json.gz"), recursive=True)):
        rows += json.load(gzip.open(f))
    n = len(rows)
    # Repeats only happen near each other, so clean up a 4 degree square at a time.
    rows = without_repeats(rows)
    print(f"{n} found, {len(rows)} after removing repeats", flush=True)
    rows = without_hand_rated(rows)
    print(f"{len(rows)} after leaving out roads already rated by hand", flush=True)
    os.makedirs(out, exist_ok=True)
    big = collections.defaultdict(list)
    for x in rows:
        big[(math.floor(x["mid"][0] / 4) * 4, math.floor(x["mid"][1] / 4) * 4)].append(x)
    for (w, s), xs in sorted(big.items()):
        pl = Places((w - 0.3, s - 0.3, w + 4.3, s + 4.3))
        for x in xs:
            o = finish(x, pl)
            if o:
                by[(math.floor(x["mid"][1]), math.floor(x["mid"][0]))].append(o)
    tiles, seen, states = {}, set(), collections.Counter()
    miles = raw = zipped = 0
    for (lat, lon), xs in sorted(by.items()):
        xs = [x for x in sorted(xs, key=lambda x: -max(x["s"].values())) if not (x["id"] in seen or seen.add(x["id"]))]
        data = json.dumps({"v": FORMAT, "roads": xs}, separators=(",", ":"), ensure_ascii=False).encode()
        name = f"{lat}_{lon}.json"
        open(os.path.join(out, name), "wb").write(data)
        tiles[name[:-5]] = [len(xs), hashlib.sha1(data).hexdigest()[:8]]
        raw += len(data)
        zipped += len(gzip.compress(data, 9))
        miles += sum(x["mi"] for x in xs if not x.get("loop"))
        states.update(x["st"] for x in xs)
    json.dump({"v": FORMAT, "asOf": datetime.date.today().isoformat(), "source": src.RELEASE, "credit": CREDIT,
               "license": "https://opendatacommons.org/licenses/odbl/1-0/", "tiles": tiles},
              open(os.path.join(out, "index.json"), "w"), separators=(",", ":"), ensure_ascii=False)
    print(json.dumps(dict(roads=len(seen), miles=round(miles), files=len(tiles), mb=round(raw / 1e6, 1),
                          mb_zipped=round(zipped / 1e6, 1), biggest_kb=max(os.path.getsize(os.path.join(out, t + ".json")) for t in tiles) // 1000,
                          states=dict(sorted(states.items())))), flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
