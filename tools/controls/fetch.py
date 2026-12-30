"""Download records from ArcGIS layers and from OpenStreetMap (through Overture Maps).

Every ArcGIS download lists the layer's object IDs first and then asks for exactly those, so a short
answer is an error and never looks like a city that removed its signs.
"""
import concurrent.futures as cf, datetime as dt, json, os, subprocess, time, urllib.parse

UA = "traffic-controls/1.0"


def now():
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def ask(url, params, tries=5):
    """One request. POST keeps long ID lists out of the address. curl, because it follows this machine's proxy setup."""
    err = ""
    for n in range(tries):
        if n:
            time.sleep(2 ** n)
        r = subprocess.run(["curl", "-sS", "-m", "90", "-A", UA, "--data", urllib.parse.urlencode(params), url],
                           capture_output=True)
        if r.returncode:
            err = r.stderr.decode(errors="replace").strip()[:200]
            if "403" in err:                      # this machine's network settings refuse the host: no point retrying
                break
            continue
        try:
            d = json.loads(r.stdout)
        except ValueError:
            err = "not JSON: " + r.stdout[:80].decode(errors="replace")
            continue
        if isinstance(d, dict) and "error" in d:
            err = "server says: %s" % (d["error"].get("message") or d["error"])
            continue
        return d
    raise RuntimeError(err)


def arcgis(src):
    url = src["url"].rstrip("/")
    meta = ask(url, {"f": "json"})
    ids = ask(url + "/query", {"where": "1=1", "returnIdsOnly": "true", "f": "json"})
    oid, ids = ids["objectIdFieldName"], sorted(ids.get("objectIds") or [])
    step = min(meta.get("maxRecordCount") or 1000, 500)
    chunks = [ids[i:i + step] for i in range(0, len(ids), step)]

    def get(c):
        d = ask(url + "/query", {"objectIds": ",".join(map(str, c)), "outFields": "*", "returnGeometry": "true",
                                 "outSR": 4326, "f": "json"})
        return d["features"]

    with cf.ThreadPoolExecutor(3) as ex:          # gentle on city servers
        feats = [f for part in ex.map(get, chunks) for f in part]
    got = {f["attributes"][oid] for f in feats}
    if len(got) != len(ids):
        raise RuntimeError(f"asked for {len(ids)} records, got {len(got)}")
    keep = {k: meta.get(k) for k in ("name", "description", "copyrightText", "geometryType", "currentVersion", "editingInfo")}
    keep["fields"] = [{"name": f["name"], "alias": f.get("alias"), "type": f["type"],
                       "codes": {str(c["code"]): c["name"] for c in (f.get("domain") or {}).get("codedValues") or []}}
                      for f in meta["fields"]]
    return {"fetched_at": now(), "count": len(ids), "oid": oid, "meta": keep, "features": feats}


def socrata(src):
    out, off = [], 0
    while True:
        u = f"{src['url']}?$limit=5000&$offset={off}&$order=objectid"
        r = subprocess.run(["curl", "-sSf", "-m", "90", "--retry", "5", "--retry-all-errors", "-A", UA, "-g", u], capture_output=True)
        if r.returncode:
            raise RuntimeError(r.stderr.decode()[:200])
        page = json.loads(r.stdout)
        out += page
        off += len(page)
        if len(page) < 5000:
            break
    return {"fetched_at": now(), "count": len(out), "oid": ":id", "meta": {"name": src["layer"], "fields": []},
            "features": [{"attributes": {k: v for k, v in p.items() if not k.startswith(":")},
                          "geometry": dict(zip("xy", p["shape"]["coordinates"])) if p.get("shape") else None} for p in out]}


def overture(src, box):
    """OpenStreetMap nodes for signs, signals and signalled crossings. Overture republishes OpenStreetMap monthly and keeps
    each node's OpenStreetMap ID, version, edit time and tags."""
    import pyarrow.compute as pc, pyarrow.dataset as ds, pyarrow.fs as fs, shapely
    ca = os.path.expanduser("~/.ccr/ca-bundle.crt")
    kw = {"tls_ca_file_path": ca} if os.path.exists(ca) else {}
    if os.environ.get("HTTPS_PROXY"):
        kw["proxy_options"] = os.environ["HTTPS_PROXY"]
    s3 = fs.S3FileSystem(anonymous=True, region="us-west-2", **kw)
    rel = sorted(i.base_name for i in s3.get_file_info(fs.FileSelector("overturemaps-us-west-2/release")))[-1]
    d = ds.dataset(f"overturemaps-us-west-2/release/{rel}/theme=base/type=infrastructure/", filesystem=s3, format="parquet")
    b = lambda n: pc.field("bbox", n)
    w, s, e, n = box
    t = d.to_table(columns=["id", "class", "source_tags", "sources", "geometry"],
                   filter=(b("xmin") < e) & (b("xmax") > w) & (b("ymin") < n) & (b("ymax") > s)
                   & pc.field("class").isin(["stop", "give_way", "traffic_signals", "crossing"]))
    feats = []
    for r in t.to_pylist():
        o = next((x for x in r["sources"] if x["dataset"] == "OpenStreetMap"), None)
        tags = dict(r["source_tags"] or [])
        if not o or not (o["record_id"] or "").startswith("n"):
            continue                              # ways repeat the crossing that a node already marks
        if r["class"] == "crossing" and not (tags.get("crossing") == "traffic_signals" or tags.get("crossing:signals") == "yes"
                                             or tags.get("flashing_lights") not in (None, "no")):
            continue                              # a plain painted crossing is not a traffic control
        g = shapely.from_wkb(r["geometry"])
        node, ver = o["record_id"].split("@")
        feats.append({"attributes": {"osm_id": node, "osm_version": ver, "osm_edited": o["update_time"],
                                     "overture_id": r["id"], "class": r["class"], "tags": tags},
                      "geometry": {"x": g.x, "y": g.y}})
    return {"fetched_at": now(), "count": len(feats), "oid": "osm_id",
            "meta": {"name": "OpenStreetMap through Overture " + rel, "release": rel, "fields": []}, "features": feats}
