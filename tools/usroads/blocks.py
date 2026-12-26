"""Prints the 2 degree blocks that touch a US state, grouped into jobs, as JSON.

    python3 blocks.py JOBS [--only W,S,E,N]
"""
import json
import sys

import pyarrow.dataset as ds
import shapely

import sources as src

SIZE = 2


def main():
    jobs = int(sys.argv[1])
    only = [float(v) for v in sys.argv[3].split(",")] if len(sys.argv) > 3 else None
    f = ds.field
    t = src.overture("theme=divisions/type=division_area", (-180, 18, -66, 72), ["region", "geometry"],
                     (f("country") == "US") & (f("subtype") == "region") & (f("class") == "land"))
    tree = shapely.STRtree(shapely.from_wkb(t["geometry"].to_numpy(zero_copy_only=False)))
    out = []
    for w in range(-180, -66, SIZE):
        for s in range(18, 72, SIZE):
            if only and not (w + SIZE > only[0] and w < only[2] and s + SIZE > only[1] and s < only[3]):
                continue
            if len(tree.query(shapely.box(w, s, w + SIZE, s + SIZE), predicate="intersects")):
                out.append(f"{w} {s}")
    # Deal the blocks out so busy areas (which sit next to each other) spread over the jobs.
    groups = [out[i::jobs] for i in range(jobs)]
    print(json.dumps([",".join(g) for g in groups if g]))
    print(f"{len(out)} blocks", file=sys.stderr)


main()
