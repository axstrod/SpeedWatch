#!/usr/bin/env python3
"""Shared/widget.roads.json: the small road list the "Good road nearby" widget reads.

The widget has little memory, so it gets both ends of each Bay Area road and a few
words instead of the full lines. Run again after changing bayarea.*.json or the
geometry files; CarScreenTests fails when this file is out of date.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "SpeedWatch/Resources"
KIND = {"calm": "Calm", "views": "Mountain views", "twisty": "Twisty", "coast": "Coast", "redwoods": "Redwoods",
        "flowing": "Flowing", "wine": "Wine country", "quiet": "Quiet", "lights": "Night views"}


def load(name):
    return json.loads((RES / name).read_text())


lines = {}
for name in ("roads.geometry", "drives.geometry", "bayarea.geometry"):   # same order as BayAreaRoads
    lines.update(load(name + ".json")["roads"])
free = {i for ids in load("bayarea.preview.json")["moods"].values() for i in ids}
out = []
for r in load("bayarea.roads.json")["roads"]:
    pts = lines.get(r["line"], {}).get("points", [])
    if len(pts) < 2:
        print("no line:", r["id"])
        continue
    out.append({"id": r["id"], "name": r["name"], "kind": KIND[r["moods"][0]], "miles": r["length_mi"],
                "free": r["id"] in free, "ends": [[round(v, 4) for v in p[:2]] for p in (pts[0], pts[-1])]})
(ROOT / "Shared/widget.roads.json").write_text(
    "[\n" + ",\n".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) for r in out) + "\n]\n")
print(len(out), "roads,", sum(r["free"] for r in out), "free")
