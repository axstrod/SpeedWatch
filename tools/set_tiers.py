"""Marks each bike trail free or premium (locals-only) in SpeedWatch/Resources/bike.ucsc.json.
Free = legal, on official park/campus maps, or widely published. Everything else is premium.
List agreed with the app owner 2026-12-11; edit FREE_NAMES to change it."""
import json, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "SpeedWatch/Resources/bike.ucsc.json"
FREE_NAMES = {
    # official park / campus trails (closed or not, they're on public maps)
    'Eagle Creek Trail', 'Graham Hill Trail', 'Pine Trail', 'Powder Mill Trail', 'Buckeye Trail', 'Big Rock Hole Trail',
    'Ox Trail Path', 'North Meadow Trail', 'Seven Springs Trail', 'Ridge Trail', 'Swamp Trail',
    # widely published (Trailforks, MTB Project, Singletracks)
    'Sweetness', 'Upper Magic Carpet', 'Lower Magic Carpet', 'Chupacabra', 'Sidewinder', 'Mailboxes', 'Rock and Roll',
    '44 Logs', 'Star Wars', 'Across Campus', 'Camper Park', 'Pipeline / Pipe Dream', 'Lower Pipeline / Pipe Dream',
    'Chinquapin Trail', 'Seltzer', 'Lizard', 'Red Mailbox',
}
d = json.loads(P.read_text())
for t in d["trails"]:
    free = (t["access"] == "open" or t["kind"] in ("road", "connector") or t["name"] in FREE_NAMES
            or t["area"].startswith("Pogonip"))
    t["tier"] = "free" if free else "premium"
P.write_text(json.dumps(d, separators=(",", ":")))
print("free", sum(t["tier"] == "free" for t in d["trails"] if t["kind"] != "connector"),
      "premium", sum(t["tier"] == "premium" for t in d["trails"]))
