#!/usr/bin/env python3
"""Fills an installed simulator copy of the app with a heavy user's garage.
  garage-seed.py <app data folder> <photo.jpg>
Several cars with photos, a year of drives, runs with corner notes, fill-ups
and spotted cars. GarageScrollUITests checks that the app could read them."""
import json, math, os, shutil, sys, uuid
from datetime import datetime, timedelta, timezone

root, photo = sys.argv[1], sys.argv[2]
support = os.path.join(root, "Library", "Application Support")
photos = os.path.join(support, "vehicle-photos")
spotted = os.path.join(root, "Documents", "spotted")
for d in (support, photos, spotted):
    os.makedirs(d, exist_ok=True)

now = datetime.now(timezone.utc).replace(microsecond=0)
iso = lambda d: d.strftime("%Y-%m-%dT%H:%M:%SZ")
uid = lambda: str(uuid.uuid4()).upper()
sync = {"createdAt": iso(now), "updatedAt": iso(now), "syncState": "localOnly"}

def path(points, seconds):
    return [[37.25 + 0.0003 * i, -122.03 + 0.002 * math.sin(i / 15), i * seconds] for i in range(points)]

cars = [{"id": uid(), "name": f"Test car {n}", "make": "Honda", "model": "Civic", "year": 2000 + n,
         "colorName": "blue", **sync} for n in range(1, 7)]
for c in cars:
    shutil.copy(photo, os.path.join(photos, c["id"] + ".jpg"))

trips = []
for n in range(700):
    start = now - timedelta(hours=12 * n + 2)
    trips.append({"id": uid(), "start": iso(start), "end": iso(start + timedelta(minutes=50)), "miles": 24.5,
                  "startLat": 37.25, "startLng": -122.03, "endLat": 37.5, "endLng": -122.03,
                  "isBusiness": False, "purpose": "", "cameraPasses": 1, "overLimitAlerts": 0, "maxSpeedMph": 62,
                  "path": path(1300, 2.3), "vehicleID": cars[n % len(cars)]["id"], **sync})
# Downtown, where the map opens: 15 drives (red), 5 (blue) and 1 (green).
for times, line in [(15, [[37.30 + 0.0003 * i, -121.895, i * 2.0] for i in range(260)]),
                    (5, [[37.345, -121.94 + 0.0003 * i, i * 2.0] for i in range(360)]),
                    (1, [[37.30 + 0.0003 * i, -121.875, i * 2.0] for i in range(260)])]:
    trips += [{**trips[0], "id": uid(), "path": line} for _ in range(times)]
json.dump({"trips": trips, "odometer": [], "vehicles": cars}, open(os.path.join(support, "history.json"), "w"))

verdicts = ["good", "lateBrake", "earlyThrottle", "coasting"]
runs = []
for n in range(150):
    start = now - timedelta(hours=14 * n + 3)
    notes = [{"index": i, "label": "Left 4", "lat": 37.25, "lng": -122.03, "verdict": verdicts[(i + n) % 4],
              "minMph": 24, "profile": [[m, 30.0] for m in range(-120, 61, 10)]} for i in range(120)]
    runs.append({"id": uid(), "routeName": "Test run", "templateID": "tpl-nine", "start": iso(start),
                 "end": iso(start + timedelta(minutes=40)), "miles": 20, "maxMph": 50, "corners": 120,
                 "camerasPassed": 0, "missedTurns": 0, "overLimitAlerts": 0, "signalLosses": 0, "cleanRunScore": 100,
                 "path": path(1000, 2.4), "smoothness": 88, "coaching": notes, **sync})
json.dump(runs, open(os.path.join(support, "runs.json"), "w"))

fills = [{"id": uid(), "vehicleID": cars[n % len(cars)]["id"], "date": iso(now - timedelta(days=3 * n)), "gallons": 11.0,
          "totalCost": 52.0, "fullTank": True, "station": "", **sync} for n in range(240)]
json.dump(fills, open(os.path.join(support, "fuel.json"), "w"))

seen = [{"id": uid(), "date": now.timestamp() - 978307200 - n * 3600, "make": "Make", "model": f"Model {n}", "trim": "",
         "years": "", "rarity": "common", "note": "", "tells": "", "fromAI": True} for n in range(400)]
json.dump(seen, open(os.path.join(spotted, "collection.json"), "w"))
print(f"seeded {len(cars)} cars, {len(trips)} drives, {len(runs)} runs, {len(fills)} fill-ups, {len(seen)} spotted cars")
