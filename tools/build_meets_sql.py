"""Writes the venue upsert block of migration 0013 from Resources/meets.bayarea.json."""
import json
d = json.load(open("SpeedWatch/Resources/meets.bayarea.json"))
def q(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"
def arr(a):
    return "'{" + ",".join(a) + "}'"
rows = []
for m in d["meets"]:
    rows.append("  (" + ", ".join([q(m["id"]), q(m["name"]), q(m["place"]), q(m["schedule"]), q(m.get("note")),
        f"{m['lat']}", f"{m['lng']}", str(m["radius_m"]), arr(m["scenes"]), arr(m["kinds"]), q(m.get("address")), q(m.get("url")),
        q(json.dumps(m.get("when", []), separators=(",", ":"))) + "::jsonb"]) + ")")
print("insert into public.meets (id, name, place, schedule, note, lat, lng, radius_m, scenes, kinds, address, url, times) values")
print(",\n".join(rows))
print("on conflict (id) do update set name = excluded.name, place = excluded.place, schedule = excluded.schedule, note = excluded.note,")
print("  lat = excluded.lat, lng = excluded.lng, radius_m = excluded.radius_m, scenes = excluded.scenes, kinds = excluded.kinds,")
print("  address = excluded.address, url = excluded.url, times = excluded.times;")
