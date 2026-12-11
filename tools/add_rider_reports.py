"""Adds first-hand rider reports to SpeedWatch/Resources/bike.ucsc.json (idempotent).

Reports are what a rider told us; they are labelled as rider reports in the app and are
never presented as measured or verified data.
"""
import json, pathlib

P = pathlib.Path(__file__).resolve().parent.parent / "SpeedWatch/Resources/bike.ucsc.json"
SRC = "Rider report (app owner, local rider), 2026-12-11"

REPORTS = {
    "b-zzz-s": dict(styles=["jumps", "freestyle"],
                    features=["Tabletop jumps", "Gap jumps", "Step-ups", "Wooden bridge jump"],
                    note="Freestyle jump line."),
    "b-upper-magic-carpet": dict(styles=["flow", "jumps"],
                                 features=["A few jumps along the course"],
                                 note="Nice and flowy; good for medium-skilled riders. (Report covers Magic Carpet as a whole.)"),
    "b-lower-magic-carpet": dict(styles=["flow", "jumps"],
                                 features=["A few jumps along the course"],
                                 note="Nice and flowy; good for medium-skilled riders. (Report covers Magic Carpet as a whole.)"),
}

UNMAPPED = [dict(
    name="Jugs",
    area="Back side of the UCSC campus (exact location not confirmed)",
    styles=["enduro", "technical", "steep", "jumps"],
    features=["Tight corners", "Small gap jumps", "Step-up gap jump about halfway down, roughly 5 ft tall"],
    note="Enduro, technical and very steep with tight corners. No GPS line in OpenStreetMap or any source we can reach, so it isn't on the map yet.",
    access="unknown",
    sources=[{"name": SRC, "url": ""},
             {"name": "Trailforks video: \"Shredding Jugs Trail\" (confirms the trail exists)", "url": "https://www.trailforks.com/video/221813/"}],
)]

d = json.loads(P.read_text())
for t in d["trails"]:
    r = REPORTS.get(t["id"])
    if r:
        t["reports"] = [dict(source=SRC, **r)]
d["unmapped"] = UNMAPPED
gap = "Jugs: confirmed by rider videos but has no GPS line in any reachable source; needs a recorded track to map it."
if gap not in d["gaps"]:
    d["gaps"].append(gap)
P.write_text(json.dumps(d, separators=(",", ":")))
print("reports on", sum(1 for t in d["trails"] if t.get("reports")), "trails; unmapped", len(d["unmapped"]))
