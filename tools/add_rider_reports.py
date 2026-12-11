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

REPORTS["b-jugs"] = dict(
    styles=["enduro", "technical", "steep", "jumps"],
    features=["Tight corners", "Small gap jumps", "Step-up gap jump about halfway down, roughly 5 ft tall"],
    note="Enduro, technical and very steep with tight corners. Start: paved pullout on the right of the road; go up the hill for Jugs (down the hill and right is Crankcase).")

ACCESS_POINT = {
    "id": "ap-jugs-pullout", "name": "Jugs / Crankcase pullout", "lat": 37.02970, "lng": -122.10893,
    "verification": "probable",
    "note": "Rider report: paved pullout on the right side of the road. Up the hill is Jugs, down the hill and right is "
            "Crankcase. Both trails start within 35 m of this point in OpenStreetMap. Wilder Ranch SP: not official bike trails.",
}

d = json.loads(P.read_text())
for t in d["trails"]:
    r = REPORTS.get(t["id"])
    if r:
        t["reports"] = [dict(source=SRC, **r)]
NOTES = {  # wording agreed with the app owner: not official, tolerated, rarely enforced
    "Henry Cowell allows bikes only on four fire roads. Riding here is tolerated but not permitted; possible ticket.":
        "Henry Cowell officially allows bikes only on four fire roads. Riding here is tolerated and rarely enforced.",
    "UCSC bans bikes on singletrack (code 24). Riding is tolerated but not permitted; possible ticket.":
        "UCSC rules (code 24) don't permit bikes on singletrack. Riding is tolerated and rarely enforced.",
    "Wilder Ranch SP: not an official bike trail. Riders have used it for years, but rangers occasionally give tickets (OpenStreetMap note on Jugs).":
        "Wilder Ranch SP: not an official bike trail. Riders have used it for years and enforcement is rare (an OpenStreetMap note mentions occasional tickets).",
}
for t in d["trails"]:
    t["accessNote"] = NOTES.get(t["accessNote"], t["accessNote"])
d["unmapped"] = []
d["gaps"] = [g for g in d["gaps"] if not g.startswith("Jugs:")]
d["accessPoints"] = [a for a in d["accessPoints"] if a["id"] != ACCESS_POINT["id"]] + [ACCESS_POINT]
AP_NOTES = {
    "ap-twin-gates": "Empire Grade, top corner of campus. Chinquapin Road and Chinquapin Trail start here (both open to bikes).",
    "ap-rincon-hwy9": "Gate off Hwy 9 by the 20 MPH sign. Gravel Rincon Road climbs to the Rincon Connector and U-Con, all legal.",
    "ap-jugs-pullout": "Paved pullout on the right. Head up the hill for Jugs, down and right for Crankcase.",
}
for a in d["accessPoints"]:
    a["note"] = AP_NOTES.get(a["id"], a["note"])
P.write_text(json.dumps(d, separators=(",", ":")))
print("reports on", sum(1 for t in d["trails"] if t.get("reports")), "trails; access points", len(d["accessPoints"]))
