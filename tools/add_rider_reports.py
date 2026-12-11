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

REPORTS["b-sweetness"] = dict(
    styles=["flow", "jumps", "technical"],
    features=["Beginner-friendly jumps at the top", "Optional gap jumps on the right side (or just follow the path)",
              "Switchbacks", "Rocky tech section about halfway down", "Small creek crossing",
              "Drops into Poop Chute about 3/4 of the way down (very technical, hard to avoid)"],
    note="Lots of flow and switchbacks. Starts with a few jump lines, then gets rocky and techy lower down.")
REPORTS["b-roller-coaster"] = dict(
    styles=["flow", "jumps"],
    features=["Constant flowing descent", "Steep switchbacks (incredibly tight for a beginner, fine for seasoned riders)",
              "Optional right-side berm gap", "Tiny bridge crossing (mandatory)"],
    note="Very flowy from the start, just keeps flowing downhill.")
REPORTS["b-poop-chute"] = dict(
    styles=["technical", "steep"],
    features=["One lane wide, rock and sand walls on both sides", "Very steep and rocky", "Loose rocks in a deep rut",
              "Hard to avoid coming down Sweetness"],
    note="The gnarly bit at the bottom of Sweetness. Commit and let it roll.")

# Features published online (trail pages opened 2026-12-11). Shown as "What riders say".
WEB = "Rider descriptions online (MTB Project / Trailforks), 2026-12-11"
PUBLISHED = {
    "b-emma-mccrary-trail": dict(styles=["flow"], features=["Lots of berms", "Roots", "Redwood groves"],
                                 note="Volunteer-built and super flowy on the way down. Mellow grade, good for newer riders."),
    "b-mailboxes": dict(styles=["flow", "jumps"], features=["Drops and jumps", "Steep, techy last pitch (bail out onto Wally World)"],
                        note="Shady, flowy singletrack that's mostly a gentle descent until the steep finish."),
    "b-old-cabin-trail": dict(styles=["flow", "technical"], features=["Flowy sections", "Root crossings"],
                              note="Classic forest trail: some flow, some techy roots."),
    "b-enchanted-loop": dict(styles=["technical"], features=["Root-strewn descent"], note="Ride it clockwise for the fun rooty descent."),
    "b-zane-gray-cutoff": dict(styles=["technical"], features=["Technical rocky terrain"], note="Rocky and techy. Good fun."),
    "b-engelsman-loop-trail": dict(styles=["flow"], features=["Flowy, some pedaling"], note="Green flow trail. Carry speed and it rides like a blue."),
    "b-twin-oaks-trail": dict(styles=[], features=["Beginner-friendly singletrack"], note="Easy, well-liked green trail."),
}

ACCESS_POINT = {
    "id": "ap-jugs-pullout", "name": "Jugs / Crankcase pullout", "lat": 37.02970, "lng": -122.10893,
    "verification": "probable",
    "note": "Rider report: paved pullout on the right side of the road. Up the hill is Jugs, down the hill and right is "
            "Crankcase. Both trails start within 35 m of this point in OpenStreetMap. Wilder Ranch SP: not official bike trails.",
}

d = json.loads(P.read_text())
for t in d["trails"]:
    reps = []
    if t["id"] in REPORTS: reps.append(dict(source=SRC, **REPORTS[t["id"]]))
    if t["id"] in PUBLISHED: reps.append(dict(source=WEB, **PUBLISHED[t["id"]]))
    if reps: t["reports"] = reps
    else: t.pop("reports", None)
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
