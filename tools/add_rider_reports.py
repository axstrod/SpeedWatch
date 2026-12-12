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

REPORTS["b-crankcase"] = dict(
    styles=["enduro", "technical", "steep", "jumps"],
    features=["Very steep technical drop-in right at the start (walk it down, butt off the back of the seat)",
              "Steep, tight and technical for the first quarter",
              "Fast, flowing, very technical and steep descent with 6 downhill bridges",
              "Halfway split: right line = mandatory creek gap jump",
              "Left line = steep tech with an optional right hip jump and a left berm jump into a right downhill landing",
              "Optional 10 ft gap jump on the left at about 3/4"],
    note="Same trail as Bridgerton. Gnarly from the first move, then fast and flowing with lots of bridges. Joins Jugs for the last stretch, so both spit you out at the same spot.")

REPORTS["b-cobb"] = dict(
    styles=["enduro", "technical", "steep"],
    features=["Fast, flowing redwood singletrack up top with greasy corners",
              "Fast, bumpy straightaway past a big fallen log",
              "Steep dirt chute into a banked left turn",
              "Steep rooty step-down with small ledges",
              "Steep lower chute torn up by rain ruts, braking bumps and roots",
              "Loamy and rooty; gets steeper and more technical toward the bottom"],
    note="Black diamond. Drops in off Ridge Trail at 37.0129, -122.0660 and pops out on the road by the concrete water trough. Starts flowy, ends steep and rutted, so pick your lines.")

REPORTS["b-airborne"] = dict(styles=["enduro", "technical", "steep"],
    features=["17 features top to bottom", "Techy, steep and rooty", "Proper downhill"],
    note="Tech, steep, rooty enduro descent.")
REPORTS["b-99-bottles"] = dict(styles=["flow", "enduro"],
    features=["11 features top to bottom", "Flowy downhill", "Loose dirt"],
    note="Flowy, loose enduro descent. Not much recent info on this one, so check the riders' thread.")
REPORTS["b-wally-world"] = dict(styles=["flow", "steep"],
    features=["6 features", "Flowy but pedally", "Roots", "Steep sections"],
    note="Flowy and rooty with some pedaling and steep bits. Also the bail-out from the steep end of Mailboxes.")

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

# Crankcase and Bridgerton (a.k.a. Lower Crankcase) are the same trail (local rider, 2026-12-11): merge into one entry.
T = {t["id"]: t for t in d["trails"]}
if "b-bridgerton" in T and "b-crankcase" in T:
    c, b = T["b-crankcase"], T["b-bridgerton"]
    c["alt"] = sorted(set(c["alt"]) | {"Bridgerton"} | set(b["alt"]))
    c["lines"] += b["lines"]
    c["osmWays"] += b["osmWays"]
    c["lengthMi"] = round(c["lengthMi"] + b["lengthMi"], 2)
    c["end"] = b["end"]
    off = (c["elevationFt"] or [[0, 0]])[-1][0]
    if c.get("elevationFt") and b.get("elevationFt"):
        c["elevationFt"] = c["elevationFt"] + [[round(off + m, 3), e] for m, e in b["elevationFt"]]
        c["gainFt"] += b["gainFt"]; c["lossFt"] += b["lossFt"]
        c["maxGradePct"] = max(c["maxGradePct"] or 0, b["maxGradePct"] or 0)
        c["steepness"] = max(c["steepness"] or 0, b["steepness"] or 0)
        lenft = c["lengthMi"] * 5280
        c["avgGradePct"] = round((c["gainFt"] + c["lossFt"]) / lenft * 100, 1)
    c["profileLine"] = c["profileLine"] + b["profileLine"]
    c["connects"] = sorted((set(c["connects"]) | set(b["connects"])) - {"b-crankcase", "b-bridgerton"})
    c["sources"] = c["sources"] + [x for x in b["sources"] if x not in c["sources"]]
    d["trails"] = [t for t in d["trails"] if t["id"] != "b-bridgerton"]
    for t in d["trails"]:
        if "b-bridgerton" in t["connects"]:
            t["connects"] = sorted((set(t["connects"]) - {"b-bridgerton"}) | ({"b-crankcase"} if t["id"] != "b-crankcase" else set()))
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
ACCESS_POINT2 = {
    "id": "ap-crankcase-bottom", "name": "Crankcase bottom pullout", "lat": 37.021936, "lng": -122.105485,
    "verification": "probable",
    "note": "Right-side pullout about 1,000 ft down the road from the Crankcase finish. Park here.",
}
d["accessPoints"] = [a for a in d["accessPoints"] if a["id"] != ACCESS_POINT2["id"]] + [ACCESS_POINT2]
ACCESS_POINT3 = {
    "id": "ap-barking-dogs", "name": "Barking Dogs parking", "lat": 37.048461, "lng": -122.115011,
    "verification": "probable",
    "note": "Small pullout on the left, 3 cars max. The trail drops in at 37.04810, -122.11430: left side of Empire Grade going up, right going down.",
}
d["accessPoints"] = [a for a in d["accessPoints"] if a["id"] != ACCESS_POINT3["id"]] + [ACCESS_POINT3]
ROUTE = {"id": "r-barking-dogs", "name": "Barking Dogs", "kind": "unsanctioned",
         "trails": ["b-upper-barking-dogs", "b-dog-connector", "b-barking-dogs"],
         "note": "Full loop is about 7.8 mi with 1,732 ft of climbing. Drop in off Empire Grade at the top of Upper Barking Dogs and ride it all the way down."}
d["routes"] = [r for r in d["routes"] if r["id"] != ROUTE["id"]] + [ROUTE]
for t in d["trails"]:
    if t["id"] == "b-cobb":
        t["alt"] = [x for x in t["alt"] if x != "Cobb's"]
        # Top and bottom confirmed by a local rider (drop-in 37.0129,-122.0660; exit at the water trough).
        t["verification"] = "verified"
for r in d["routes"]:
    if r["id"] == "r-legal-campus": r["note"] = "All legal, start to finish. Climb from Hwy 9 up into campus."
    if r["id"] == "r-mtbp-ucsc":
        r["name"] = "The classic UCSC loop"
        r["note"] = "About 12.9 mi and 2,300 ft of climbing, almost all singletrack. Starts near Twin Gates."
        r.pop("url", None)
AP_NOTES = {
    "ap-twin-gates": "Empire Grade, top corner of campus. Chinquapin Road and Chinquapin Trail start here (both open to bikes).",
    "ap-rincon-hwy9": "Gate off Hwy 9 by the 20 MPH sign. Gravel Rincon Road climbs to the Rincon Connector and U-Con, all legal.",
    "ap-jugs-pullout": "Paved pullout on the right. Head up the hill for Jugs, down and right for Crankcase.",
}
for a in d["accessPoints"]:
    a["note"] = AP_NOTES.get(a["id"], a["note"])

# John (2026-12-11): no "closed" trails in the app, call them unsanctioned; no OpenStreetMap tag talk in notes.
WILDER_UNS = "Wilder Ranch SP: not an official bike trail. Riders have used it for years and enforcement is rare."
for t in d["trails"]:
    n = t.get("accessNote", "")
    if t["access"] == "closed":
        t["access"] = "unsanctioned"
        n = WILDER_UNS if n.startswith("Wilder") else "Pogonip (City of Santa Cruz): hiking only on paper. Not an official bike trail."
    n = n.replace(" (OpenStreetMap bike tag)", "").replace(" (an OpenStreetMap note mentions occasional tickets)", "")
    n = n.replace("OpenStreetMap marks bikes allowed on some pieces and not on others.", "Bikes are allowed on some pieces and not on others. Stick to the fire road bits.")
    t["accessNote"] = n
P.write_text(json.dumps(d, separators=(",", ":")))
print("reports on", sum(1 for t in d["trails"] if t.get("reports")), "trails; access points", len(d["accessPoints"]))
