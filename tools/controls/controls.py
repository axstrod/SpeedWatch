#!/usr/bin/env python3
"""Traffic-control database: fetch, build, report, export. See README.md.

  python3 controls.py fetch  [source ...]      download into DATA/raw (all sources unless named)
  python3 controls.py build                    load the newest downloads, place them, find duplicates
  python3 controls.py report                   write DATA/report.md and DATA/counts.xlsx
  python3 controls.py export OUT               app files, from sources marked yes or approved
  python3 controls.py refresh                  fetch + build + report
"""
import collections, concurrent.futures as cf, glob, gzip, hashlib, json, math, os, shutil, sqlite3, struct, sys, urllib.request
import fetch as F, rules
from sources import BY_ID, SOURCES

DATA = os.environ.get("CONTROLS_DATA", "/mnt/project-files/CurveCrew-traffic-controls").rstrip("/")
DB = os.environ.get("CONTROLS_DB", "/tmp/traffic_controls.sqlite")
GEO = os.environ.get("CONTROLS_GEO", "/tmp/geo")        # Census PLACE and COUNTY zips
COUNTIES = {"001": "Alameda", "013": "Contra Costa", "041": "Marin", "055": "Napa", "075": "San Francisco", "081": "San Mateo",
            "085": "Santa Clara", "095": "Solano", "097": "Sonoma"}
BOX = (-123.7, 36.85, -121.15, 38.9)
STALE_YEARS = 5
M = 111195.0
KX = math.cos(math.radians(37.6))

SCHEMA = """
create table if not exists sources(source_id text primary key, agency text, layer text, url text, kind text, license text, app_use text,
  credit text, vintage int, layer_info text, last_attempt text, last_success text, last_error text, server_count int);
create table if not exists records(uid text primary key, source_id text, source_object_id text, source_global_id text, source_key text,
  feature_type text, source_feature_type text, sign_code text, granularity text, control_configuration text, all_way int,
  municipality text, county text, owner text, maintained_by text, lifecycle text, source_status text, is_current int, verification text,
  latitude real, longitude real, geometry text, location_text text, direction text, heading_deg real, source_updated_at text,
  is_stale int, review text, position_note text, dup_group text, is_primary int default 1, join_id text, shop_id text,
  first_seen text, last_seen text, missing_since text, raw_hash text, raw_attributes text);
create table if not exists history(uid text, seen_at text, change text, old_raw text);
create table if not exists links(a text, b text, kind text, distance_m real, why text);
create table if not exists exports(file text, latitude real, longitude real, heading real, members text);
create index if not exists r_src on records(source_id); create index if not exists r_type on records(feature_type, municipality);
create index if not exists h_uid on history(uid); create index if not exists l_a on links(a); create index if not exists l_b on links(b);
"""


def db():
    if not os.path.exists(DB) and os.path.exists(f"{DATA}/traffic_controls.sqlite.gz"):
        with gzip.open(f"{DATA}/traffic_controls.sqlite.gz", "rb") as i, open(DB, "wb") as o:
            shutil.copyfileobj(i, o)
    c = sqlite3.connect(DB)
    c.row_factory = sqlite3.Row
    c.executescript(SCHEMA)
    return c


# ---------- fetch
def fetch_one(s):
    try:
        d = {"arcgis": lambda: F.arcgis(s), "socrata": lambda: F.socrata(s), "overture": lambda: F.overture(s, BOX)}[s["kind"]]()
        if not d["features"]:
            raise RuntimeError("the source answered with no records")
        p = f"{DATA}/raw/{s['id']}"
        os.makedirs(p, exist_ok=True)
        f = f"{p}/{d['fetched_at'][:10]}.json.gz"
        with gzip.open(f, "wt") as o:
            json.dump(d, o)
        return s["id"], d["count"], None
    except Exception as e:
        return s["id"], None, str(e)[:300]


def fetch(names):
    todo = [BY_ID[n] for n in names] or SOURCES
    log = {}
    with cf.ThreadPoolExecutor(5) as ex:
        for i, n, e in ex.map(fetch_one, todo):
            log[i] = {"at": F.now(), "count": n, "error": e}
            print(f"{i:26} {n if n is not None else 'FAILED: ' + e}", flush=True)
    p = f"{DATA}/fetch-log.json"
    old = json.load(open(p)) if os.path.exists(p) else {}
    old.update(log)
    json.dump(old, open(p, "w"), indent=1)


# ---------- build
def places():
    import shapefile, shapely
    from shapely.geometry import shape
    out = []
    for z, ok, name in (("tl_2025_06_place", lambda r: True, "NAME"), ("tl_2025_us_county", lambda r: r["STATEFP"] == "06" and r["COUNTYFP"] in COUNTIES, "NAME")):
        if not os.path.exists(f"{GEO}/{z}.zip"):
            os.makedirs(GEO, exist_ok=True)
            u = f"https://www2.census.gov/geo/tiger/TIGER2025/{'PLACE' if 'place' in z else 'COUNTY'}/{z}.zip"
            with urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": F.UA}), timeout=120) as i, open(f"{GEO}/{z}.part", "wb") as o:
                shutil.copyfileobj(i, o)
            os.replace(f"{GEO}/{z}.part", f"{GEO}/{z}.zip")
        r = shapefile.Reader(f"{GEO}/{z}.zip")
        got = []
        for sr in r.iterShapeRecords(bbox=BOX):
            if ok(sr.record):
                # Only real cities and towns; Census also draws named areas that have no city government.
                if "place" in z and not str(sr.record["CLASSFP"]).startswith("C"):
                    continue
                got.append((sr.record[name], shape(sr.shape.__geo_interface__)))
        out.append(([n for n, _ in got], shapely.STRtree([g for _, g in got])))
    return out


def geom(g):
    """ArcGIS geometry -> (lat, lon, GeoJSON). Lines and shapes keep all their points; lat/lon is then the middle point."""
    if not g:
        return None, None, None
    if "x" in g:
        if not isinstance(g["x"], (int, float)) or not isinstance(g["y"], (int, float)):
            return None, None, None
        return g["y"], g["x"], None
    ps = g.get("paths") or g.get("rings") or ([g["points"]] if g.get("points") else [])
    if not ps or not ps[0]:
        return None, None, None
    big = max(ps, key=len)
    x, y = big[len(big) // 2][:2]
    t = "MultiLineString" if g.get("paths") else "Polygon" if g.get("rings") else "MultiPoint"
    return y, x, json.dumps({"type": t, "coordinates": ps if t != "MultiPoint" else ps[0]})


def load(c, s, today):
    files = sorted(glob.glob(f"{DATA}/raw/{s['id']}/*.json.gz"))
    logp = f"{DATA}/fetch-log.json"
    log = json.load(open(logp)).get(s["id"], {}) if os.path.exists(logp) else {}
    c.execute("insert into sources(source_id) values(?) on conflict do nothing", (s["id"],))
    c.execute("update sources set agency=?,layer=?,url=?,kind=?,license=?,app_use=?,credit=?,vintage=?,last_attempt=?,last_error=? where source_id=?",
              (s["agency"], s["layer"], s["url"], s["kind"], s["license"], s["app"], s["credit"], s["vintage"], log.get("at"), log.get("error"), s["id"]))
    if not files:
        return
    d = json.load(gzip.open(files[-1], "rt"))
    at = d["fetched_at"]
    if c.execute("select last_success from sources where source_id=?", (s["id"],)).fetchone()[0] == at:
        replay = True
    else:
        replay = False
    old = {r["uid"]: r for r in c.execute("select uid,raw_hash,raw_attributes,first_seen,missing_since from records where source_id=?", (s["id"],))}
    live = sum(1 for r in old.values() if not r["missing_since"])
    if live and not replay and len(d["features"]) < .7 * live:
        c.execute("update sources set last_error=? where source_id=?", (f"kept the old records: new download has {len(d['features'])}, database has {live}", s["id"]))
        print("  !", s["id"], "shrank by more than 30%, not loaded")
        return
    c.execute("update sources set last_success=?,server_count=?,layer_info=? where source_id=?", (at, d["count"], json.dumps(d["meta"]), s["id"]))
    codes = {f["name"]: f["codes"] for f in d["meta"]["fields"] if f.get("codes")}
    parse, seen, rows = getattr(rules, s["parser"]), set(), []
    keys = collections.Counter(str(f["attributes"].get(s["key"])) for f in d["features"])
    for f in d["features"]:
        a = f["attributes"]
        k = rules.clean(a.get(s["key"]))
        oid = str(a.get(d["oid"]))
        if k is None or keys[k] > 1:              # a blank or repeated ID can't identify a record, so fall back to the row number
            k = "oid" + oid
        uid = f"{s['id']}:{k}"
        seen.add(uid)
        raw = json.dumps({"attributes": a, "geometry": f.get("geometry")}, sort_keys=True, ensure_ascii=False)
        h = hashlib.sha1(raw.encode()).hexdigest()
        o = old.get(uid)
        if o and (o["raw_hash"] != h or o["missing_since"]):
            c.execute("insert into history values(?,?,?,?)", (uid, at, "returned" if o["missing_since"] else "changed", o["raw_attributes"]))
        dec = {n: (codes[n].get(str(v), v) if n in codes and v is not None else v) for n, v in a.items()}
        r = parse(dec, s)
        lat, lon, gj = geom(f.get("geometry"))
        if lat is None or not (BOX[1] < lat < BOX[3] and BOX[0] < lon < BOX[2]):
            r["review"].append("no usable position" if lat is None else "position is outside the Bay Area")
        life = r["lifecycle"]
        if life == "unknown" and "no status given" not in r["review"]:
            r["review"].append(f"status not recognised: {r.get('source_status')}")
        u = r.get("updated") or (f"{s['vintage']}-12-31" if s["vintage"] else None)
        stale = None if not u else int(int(u[:4]) * 12 + int(u[5:7]) < (int(today[:4]) - STALE_YEARS) * 12 + int(today[5:7]))
        ver = "osm_mapped" if s["id"] == "osm" else "needs_review" if r["review"] else \
              "official_intersection_control" if r["granularity"] == "intersection" else "official_asset_inventory"
        gid = rules.clean(a.get("GlobalID"))
        rows.append((uid, s["id"], oid, gid, k, r["feature_type"], r.get("source_type"), r.get("sign_code"), r["granularity"], r.get("control"),
                     r.get("all_way"), None, None, r.get("owner"), r.get("maintainer"), life, r.get("source_status"), rules.CURRENT.get(life), ver,
                     lat, lon, gj, r.get("location"), r.get("direction"), r.get("heading"), r.get("updated"), stale, "; ".join(r["review"]) or None,
                     s.get("position"), None, 1, r.get("join_id"), r.get("shop_id"), o["first_seen"] if o else at, at, None, h, raw))
    c.executemany("insert or replace into records values(" + ",".join("?" * 38) + ")", rows)
    for uid in set(old) - seen:
        if not old[uid]["missing_since"]:         # gone from the city's list: keep the record, mark when it went
            c.execute("update records set missing_since=?,lifecycle='gone_from_source',is_current=0 where uid=?", (at, uid))
            c.execute("insert into history values(?,?,?,?)", (uid, at, "gone", None))


def place(c):
    import numpy as np, shapely
    (pn, pt), (cn, ct) = places()
    rs = c.execute("select uid,latitude,longitude from records where latitude is not null").fetchall()
    pts = shapely.points([r[2] for r in rs], [r[1] for r in rs])
    P, C = {}, {}
    for names, tree, out in ((pn, pt, P), (cn, ct, C)):
        i, j = tree.query(pts, predicate="within")
        for a, b in zip(i, j):
            out[a] = names[b]
    c.executemany("update records set municipality=?,county=? where uid=?",
                  [((P.get(i) or f"Unincorporated {C[i]} County") if i in C else "Outside the nine counties", C.get(i), r[0]) for i, r in enumerate(rs)])
    # Sources that cover more than the Bay Area: drop what falls outside the nine counties. City records are always kept.
    wide = [s["id"] for s in SOURCES if s.get("statewide")]
    c.execute("delete from records where source_id in (%s) and coalesce(municipality,'Outside the nine counties')='Outside the nine counties'"
              % ",".join("?" * len(wide)), wide)
    # Many signs on one spot is a stand-in position, not a place.
    c.execute("""update records set verification='needs_review', review=coalesce(review||'; ','')||'many records share this one position'
        where granularity='sign' and coalesce(review,'') not like '%share this one position%' and (source_id,latitude,longitude) in
        (select source_id,latitude,longitude from records where granularity='sign' group by 1,2,3 having count(*)>12)""")


# ---------- duplicates
FAMILY = {"STOP_SIGN": ("stop", 20), "YIELD_SIGN": ("yield", 20), "TRAFFIC_SIGNAL_INTERSECTION": ("light", 40), "HAWK_BEACON": ("hawk", 40),
          "PEDESTRIAN_FLASHING_BEACON": ("beacon", 30), "FLASHING_BEACON": ("beacon", 30), "RADAR_FEEDBACK_DEVICE": ("radar", 30),
          "PEDESTRIAN_SIGNAL_CROSSING": ("pedx", 30), "WARNING_SIGN": ("warning", 10), "OVERHEAD_FLASHER": ("flasher", 40)}
STOPS = ("STOP_ALL_WAY", "STOP_1_WAY", "STOP_2_WAY", "STOP_3_WAY", "STOP_PARTIAL")
FAMILY.update({t: ("stop junction", 25) for t in STOPS})


def xy(r):
    return r["longitude"] * M * KX, r["latitude"] * M


def turn(a, b):
    return abs((a - b + 180) % 360 - 180)


def dedupe(c):
    import shapely
    c.execute("delete from links")
    c.execute("update records set dup_group=null,is_primary=1")
    R = c.execute("""select uid,source_id,feature_type,granularity,latitude,longitude,heading_deg,lifecycle,source_updated_at,join_id,shop_id,sign_code,
        source_status,direction from records where latitude is not null""").fetchall()
    live = [r for r in R if r["lifecycle"] in ("active", "listed")]
    links = []
    # 1. The same San José record in two of the city's layers: the city's own IDs match.
    shop = {r["shop_id"]: r for r in R if r["source_id"] == "sanjose_signal_shop" and r["shop_id"]}
    for r in R:
        if r["source_id"] == "sanjose_signals" and r["shop_id"] in shop:
            o = shop[r["shop_id"]]
            links.append((r["uid"], o["uid"], "same_record", d2(r, o), "same FACILITYID in both San José layers"))
    allsigns = {r["shop_id"]: r for r in R if r["source_id"] == "sonoma_signs"}
    for r in R:
        if r["source_id"] == "sonoma_signs_regulatory" and r["shop_id"] in allsigns:
            o = allsigns[r["shop_id"]]
            links.append((o["uid"], r["uid"], "same_record", d2(r, o), "same sign number in both Sonoma County layers"))
    by = {}
    for r in R:
        if r["source_id"] in ("sanjose_signals", "sanjose_signal_shop") and r["feature_type"] == "TRAFFIC_SIGNAL_INTERSECTION" and r["join_id"]:
            by.setdefault(r["join_id"], r)
    for r in R:
        if r["source_id"] == "sanjose_intersections" and r["feature_type"] == "TRAFFIC_SIGNAL_INTERSECTION" and r["join_id"] in by:
            o = by[r["join_id"]]
            links.append((o["uid"], r["uid"], "same_record", d2(r, o), "same San José intersection ID"))
    tied = {(a, b) for a, b, *_ in links} | {(b, a) for a, b, *_ in links}
    # 2. Same kind of thing from two different sources, close together. One record pairs with at most one record per other source.
    fam = collections.defaultdict(list)
    for r in live:
        if r["feature_type"] in FAMILY:
            fam[FAMILY[r["feature_type"]][0]].append(r)
    for f, rs in fam.items():
        lim = max(v[1] for v in FAMILY.values() if v[0] == f)
        P = shapely.points([xy(r) for r in rs])
        i, j = shapely.STRtree(P).query(P, predicate="dwithin", distance=lim)
        cand = []
        for a, b in zip(i, j):
            x, y = rs[a], rs[b]
            if a < b and x["source_id"] != y["source_id"] and (x["uid"], y["uid"]) not in tied:
                if x["heading_deg"] is not None and y["heading_deg"] is not None and turn(x["heading_deg"], y["heading_deg"]) > 60:
                    continue
                if f == "warning" and x["sign_code"] != y["sign_code"]:
                    continue
                cand.append((d2(x, y), a, b))
        used = set()
        for dist, a, b in sorted(cand):
            x, y = rs[a], rs[b]
            if (a, y["source_id"]) in used or (b, x["source_id"]) in used:
                continue
            used |= {(a, y["source_id"]), (b, x["source_id"])}
            links.append((x["uid"], y["uid"], "likely_duplicate", dist, f"same kind of control within {lim} m in two sources"))
    # 3. The same source listing one sign twice. Only for signs that can't share a pole with a twin (two street names can), and
    # only where the source's points are the signs themselves.
    seen = {}
    for r in live:
        if r["granularity"] == "sign" and r["feature_type"] in ("STOP_SIGN", "YIELD_SIGN", "WARNING_SIGN") and not BY_ID[r["source_id"]].get("position"):
            k = (r["source_id"], r["sign_code"], r["direction"], r["heading_deg"], round(r["latitude"], 5), round(r["longitude"], 5))
            if k in seen:
                links.append((seen[k], r["uid"], "repeated_in_source", 0, "same sign code, direction and spot in one source"))
            else:
                seen[k] = r["uid"]
    # 4. Different things that describe one junction. These are related, not duplicates.
    inter = [r for r in live if r["feature_type"] in STOPS + ("TRAFFIC_SIGNAL_INTERSECTION",)]
    part = [r for r in live if r["feature_type"] in ("STOP_SIGN", "VEHICLE_SIGNAL_HEAD", "PEDESTRIAN_SIGNAL_HEAD", "TRAFFIC_SIGNAL_NODE")]
    if inter and part:
        ti = shapely.STRtree(shapely.points([xy(r) for r in inter]))
        n, dd = ti.query_nearest(shapely.points([xy(r) for r in part]), max_distance=45, return_distance=True, all_matches=False)
        for a, b, dist in zip(n[0], n[1], dd):
            p, q = part[a], inter[b]
            if (p["feature_type"] == "STOP_SIGN") == (q["feature_type"] in STOPS):
                links.append((q["uid"], p["uid"], "same_junction", float(dist), "sign or signal at this intersection"))
    # 5. One source says stop, another says working signal, at the same spot.
    st = [r for r in inter if r["feature_type"] in STOPS]
    sg = [r for r in inter if r["feature_type"] not in STOPS and r["lifecycle"] == "active"]
    flag = []
    if st and sg:
        n = shapely.STRtree(shapely.points([xy(r) for r in sg])).query(shapely.points([xy(r) for r in st]), predicate="dwithin", distance=20)
        for a, b in zip(*n):
            links.append((st[a]["uid"], sg[b]["uid"], "conflict", d2(st[a], sg[b]), "one says stop signs, the other a working signal"))
            flag.append((sg[b]["uid"], st[a]["uid"]))
    c.executemany("insert into links values(?,?,?,?,?)", links)
    c.executemany("update records set verification='needs_review', review=coalesce(review||'; ','')||'conflicts with working signal '||? where uid=? and "
                  "coalesce(review,'') not like '%conflicts with%'", flag)
    # Groups. The record shown for a group is a city one before OpenStreetMap, then the one with a direction, then the newest.
    up = {}

    def find(x):
        while up.setdefault(x, x) != x:
            x = up[x]
        return x
    for a, b, k, *_ in links:
        if k in ("same_record", "likely_duplicate", "repeated_in_source"):
            up[find(a)] = find(b)
    G, info = collections.defaultdict(list), {r["uid"]: r for r in R}
    for u in up:
        G[find(u)].append(info[u])
    order = ["sanjose_signals", "sanjose_signal_shop"]
    for g in G.values():
        g.sort(key=lambda r: r["source_updated_at"] or "", reverse=True)
        g.sort(key=lambda r: (r["source_id"] == "osm", r["lifecycle"] not in ("active", "listed"),
                              order.index(r["source_id"]) if r["source_id"] in order else 5, r["heading_deg"] is None))
        for n, r in enumerate(g):
            c.execute("update records set dup_group=?,is_primary=? where uid=?", (g[0]["uid"], int(n == 0), r["uid"]))


def d2(a, b):
    (x, y), (u, v) = xy(a), xy(b)
    return round(math.hypot(x - u, y - v), 1)


def build():
    c = db()
    today = F.now()[:10]
    for s in SOURCES:
        load(c, s, today)
    place(c)
    dedupe(c)
    c.commit()
    c.execute("vacuum")
    c.close()
    keep = f"{DATA}/traffic_controls.sqlite.gz"      # SQLite can't work safely on the shared folder, so build locally and store a copy
    with open(DB, "rb") as i, gzip.open(keep + ".part", "wb", 6) as o:
        shutil.copyfileobj(i, o)
    os.replace(keep + ".part", keep)
    c = db()
    print("records", c.execute("select count(*) from records").fetchone()[0], collections.Counter(r[0] for r in c.execute("select kind from links")))


# ---------- export
SETS = {"stop": ("STOP_SIGN",), "allway": (), "partstop": (), "light": ("TRAFFIC_SIGNAL_INTERSECTION", "TRAFFIC_SIGNAL_NODE", "VEHICLE_SIGNAL_HEAD"),
        "pedsignal": ("PEDESTRIAN_SIGNAL_CROSSING", "PEDESTRIAN_SIGNAL_HEAD"), "beacon": ("PEDESTRIAN_FLASHING_BEACON", "FLASHING_BEACON", "OVERHEAD_FLASHER"),
        "hawk": ("HAWK_BEACON",), "yield": ("YIELD_SIGN",), "warning": ("WARNING_SIGN",), "radar": ("RADAR_FEEDBACK_DEVICE",), "calming": ("TRAFFIC_CALMING",)}
HUMPS = ("Speed Hump", "Speed Bump", "Speed Table")


def near(rs, d):
    """Groups of points where each is within d metres of another in the group."""
    import shapely
    P = shapely.points([xy(r) for r in rs])
    up = list(range(len(rs)))

    def find(x):
        while up[x] != x:
            up[x] = up[up[x]]
            x = up[x]
        return x
    for a, b in zip(*shapely.STRtree(P).query(P, predicate="dwithin", distance=d)):
        up[find(a)] = find(b)
    G = collections.defaultdict(list)
    for i, r in enumerate(rs):
        G[find(i)].append(r)
    return list(G.values())


def export(out, allow=("yes", "approved")):
    import shapely
    c = db()
    c.execute("delete from exports")
    os.makedirs(out, exist_ok=True)
    ok = [r[0] for r in c.execute("select source_id from sources where app_use in (%s)" % ",".join("?" * len(allow)), allow)]
    R = [r for r in c.execute("""select r.* from records r where latitude is not null and lifecycle in ('active','listed') and verification!='needs_review'""")
         if r["source_id"] in ok]
    use = {r["uid"] for r in R}
    lead = {}                                     # one record per duplicate group, chosen among the ones allowed here
    for r in sorted(R, key=lambda r: (-r["is_primary"], r["source_id"] == "osm", r["uid"])):
        lead.setdefault(r["dup_group"] or r["uid"], r["uid"])
    keep = set(lead.values())
    n = {}
    for t, types in SETS.items():
        for g in ("gov", "osm"):
            rs = [r for r in R if (r["source_id"] == "osm") == (g == "osm") and r["uid"] in keep]
            if t in ("allway", "partstop"):
                rs = [r for r in rs if r["feature_type"] in STOPS and (r["all_way"] == 1) == (t == "allway") and r["all_way"] is not None]
            else:
                rs = [r for r in rs if r["feature_type"] in types and (t != "calming" or r["source_feature_type"] in HUMPS)]
            pts = [(r["latitude"], r["longitude"], r["heading_deg"], [r["uid"]]) for r in rs]
            if t == "light" and rs:               # one point per junction
                full = [r for r in rs if r["feature_type"] == "TRAFFIC_SIGNAL_INTERSECTION"]
                bits = [r for r in rs if r["feature_type"] != "TRAFFIC_SIGNAL_INTERSECTION"]
                city = [r for r in R if r["feature_type"] in ("TRAFFIC_SIGNAL_INTERSECTION", "VEHICLE_SIGNAL_HEAD") and r["source_id"] != "osm"]
                block = full if g == "gov" else city
                if block and bits:
                    hit = set(shapely.STRtree(shapely.points([xy(r) for r in block])).query(shapely.points([xy(r) for r in bits]), predicate="dwithin", distance=50)[0])
                    bits = [r for i, r in enumerate(bits) if i not in hit]
                pts = [(r["latitude"], r["longitude"], None, [r["uid"]]) for r in full]
                for G in near(bits, 35) if bits else []:
                    pts.append((sum(r["latitude"] for r in G) / len(G), sum(r["longitude"] for r in G) / len(G), None, [r["uid"] for r in G]))
            if not pts:
                continue
            pts.sort(key=lambda p: (round(p[0] * 1e5), p[1]))
            f = f"controls.{t}.{g}.bin"
            with open(f"{out}/{f}", "wb") as o:
                o.write(struct.pack("<I", len(pts)))
                o.write(struct.pack(f"<{len(pts)}i", *(round(p[0] * 1e5) for p in pts)))
                o.write(struct.pack(f"<{len(pts)}i", *(round(p[1] * 1e5) for p in pts)))
                o.write(bytes(round((p[2] or 0) / 360 * 256) % 256 for p in pts))
            c.executemany("insert into exports values(?,?,?,?,?)", [(f, p[0], p[1], p[2], json.dumps(p[3])) for p in pts])
            n[f] = {"count": len(pts), "with_direction": sum(p[2] is not None for p in pts),
                    "credit": sorted({BY_ID[u.split(":")[0]]["credit"] for p in pts for u in p[3]})}
    c.commit()
    json.dump(n, open(f"{out}/controls.json", "w"), indent=1, ensure_ascii=False)
    for f, x in n.items():
        print(f"{f:28}{x['count']:7}  {x['with_direction']:6} with direction  {', '.join(x['credit'])}")


if __name__ == "__main__":
    cmd, *a = sys.argv[1:] or ["help"]
    if cmd in ("fetch", "refresh"):
        fetch(a if cmd == "fetch" else [])
    if cmd in ("build", "refresh"):
        build()
    if cmd in ("report", "refresh"):
        import report
        report.write(db(), DATA)
    if cmd == "export":
        export(a[0], ("yes",) if "--licensed-only" in a else ("yes", "approved"))
    if cmd not in ("fetch", "build", "report", "export", "refresh"):
        print(__doc__)
