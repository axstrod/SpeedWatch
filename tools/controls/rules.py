"""Turn one raw record into the shared fields. Nothing here guesses: what a source doesn't say stays None or needs_review."""
import datetime as dt, re

COMPASS = {"N": 0, "NE": 45, "E": 90, "SE": 135, "S": 180, "SW": 225, "W": 270, "NW": 315}
# What the source says -> one word. "listed" (set by the parsers) means the source has it but gives no status.
STATUS = {"active": "active", "existing": "active", "existing-to be modified": "active", "owned by other": "active",
          "future": "proposed", "proposed": "proposed", "owned by other-future": "proposed", "denied": "cancelled",
          "cancelled": "cancelled", "deactivated": "inactive", "not connected": "inactive", "abandoned": "removed",
          "removed": "removed", "retired": "removed", "auction": "removed",
          "out of service": "inactive", "pending": "proposed"}
CURRENT = {"active": 1, "proposed": 0, "cancelled": 0, "inactive": 0, "removed": 0}


def clean(v):
    return None if v is None or str(v).strip() in ("", "None", "<Null>") else str(v).strip()


def status(v):
    v = clean(v)
    return "unknown" if v is None else STATUS.get(v.lower(), "unknown")


def when(v):
    """ArcGIS milliseconds or ISO text -> YYYY-MM-DD. The 1900 placeholder some cities use is not a date."""
    if v in (None, ""):
        return None
    if isinstance(v, str):
        return v[:10]
    d = dt.date(1970, 1, 1) + dt.timedelta(days=v // 86400000)
    return d.isoformat() if d.year > 1905 else None


def last(*v):
    v = [when(x) for x in v]
    return max([x for x in v if x], default=None)


def bound(v):
    """'NB', 'WBLT', 'S' -> direction of travel in degrees clockwise from north."""
    m = re.match(r"(NE|NW|SE|SW|N|S|E|W)(B|$)", (clean(v) or "").upper())
    return COMPASS[m[1]] if m else None


def sign_type(code):
    """Sign code (MUTCD, with California's own) -> type."""
    c = re.sub(r"\s+", "", (code or "").upper())
    if re.match(r"R1-1($|[(\[/])", c):
        return "STOP_SIGN"
    if re.match(r"R1-2($|[(\[/])", c):
        return "YIELD_SIGN"
    if re.match(r"R1-3", c) and "2-WAY" not in c or c.startswith("R1-4"):
        return "ALL_WAY_PLAQUE"                   # the small plate under a STOP sign, not a sign of its own
    if re.match(r"(W13-1|W16-|W\d+-\d+[A-Z]*P($|\())", c):
        return "WARNING_PLAQUE"
    if re.match(r"(W\d|SW\d|S1-1|S3-|S4-5)", c):
        return "WARNING_SIGN"
    return "OTHER_TRAFFIC_SIGN"


DEVICE = {"traffic signal": "TRAFFIC_SIGNAL_INTERSECTION", "traffic signal (ped crossing)": "PEDESTRIAN_SIGNAL_CROSSING",
          "rrfb": "PEDESTRIAN_FLASHING_BEACON", "hawk": "HAWK_BEACON", "radar sign": "RADAR_FEEDBACK_DEVICE",
          "original flashing beacon": "FLASHING_BEACON", "warning beacon": "FLASHING_BEACON", "stop beacon": "FLASHING_BEACON",
          "speed limit sign beacon": "FLASHING_BEACON", "fire station flashing beacon": "FLASHING_BEACON",
          "overhead flashing beacon": "OVERHEAD_FLASHER", "overhead speed limit beacon": "OVERHEAD_FLASHER",
          "overhead warning beacon": "OVERHEAD_FLASHER", "dynamic message sign": "MESSAGE_SIGN",
          "changeable message sign": "MESSAGE_SIGN"}


def sj_intersection(a, s):
    t, legs = clean(a["TRAFFICCONTROLTYPE"]), clean(a["INTERSECTIONTYPE"])
    r = dict(granularity="intersection", source_type=t, location=clean(a["INTNAME"]), updated=last(a["LASTUPDATE"]),
             owner=clean(a["OWNEDBY"]), maintainer=clean(a["SHOPOPERATOR"]), control=t, lifecycle="listed", review=[])
    m = re.match(r"([1-4]) Way Stop$", t or "", re.I)
    n = int(legs[0]) if legs and legs[0].isdigit() else None
    if m:
        w = int(m[1])
        r["feature_type"] = "STOP_ALL_WAY" if w == 4 else f"STOP_{w}_WAY"
        r["all_way"] = None if n is None else int(w >= n and w > 1)
        if n and w > n:
            r["review"].append(f"{w}-way stop listed at {n} legs")
        if (clean(a["DEVICETYPE"]) or "").lower() == "traffic signal" and status(a["SHOPSTATUS"]) == "active":
            r["review"].append("listed as a stop and as a working signal")
    elif t and t.lower() == "signal":
        r["feature_type"] = "TRAFFIC_SIGNAL_INTERSECTION"
        if clean(a["SHOPSTATUS"]):
            r["lifecycle"], r["source_status"] = status(a["SHOPSTATUS"]), a["SHOPSTATUS"]
    elif t and t.lower() == "yield sign":
        r["feature_type"] = "YIELD_INTERSECTION"
    elif t and t.lower() == "no control":
        r["feature_type"] = "INTERSECTION_NO_CONTROL"
    else:
        r["feature_type"] = "INTERSECTION_NOT_STATED"
    r["join_id"] = clean(a["UNITYNAME"])
    return r


def sj_signal(a, s):
    t = clean(a["SHOPTYPE"])
    r = dict(granularity="intersection", source_type=t, feature_type=DEVICE.get((t or "").lower(), "OTHER_DEVICE"),
             source_status=a["STATUS"], lifecycle=status(a["STATUS"]), location=clean(a["INTERSECTIONNAME1"]),
             updated=last(a["LASTUPDATE"]), owner=clean(a["PRIMARYOWNERSHIPNAME"]), maintainer=clean(a["OPERATOR"]), review=[])
    if r["feature_type"] in ("RADAR_FEEDBACK_DEVICE", "PEDESTRIAN_FLASHING_BEACON", "FLASHING_BEACON"):
        r["granularity"] = "device"
    r["join_id"], r["shop_id"] = clean(a["DOTINTERSECTIONSFID"]), clean(a["FACILITYID"])
    return r


def sj_camera(a, s):
    r = dict(granularity="device", feature_type="TRAFFIC_CAMERA", source_type=clean(a["CAMERATYPE"]), source_status=a["STATUS"],
             lifecycle="listed" if clean(a["STATUS"]) is None else status(a["STATUS"]), location=clean(a["NAME"]),
             direction=clean(a["TRAVELDIRECTION"]), updated=last(a["LASTUPDATE"]), review=[])
    return r


def cu(a, **k):
    r = dict(granularity="device", source_status=a["Status"], lifecycle=status(a["Status"]), owner=clean(a["OwnedBy"]),
             maintainer=clean(a["MaintainedBy"]), location=clean(a.get("Location") or a.get("LocationDescription")),
             updated=last(a.get("last_edited_date"), a.get("created_date"), a.get("InstallDate")), review=[], **k)
    if r["lifecycle"] == "unknown":
        r["review"].append("no status given")
    if clean(a.get("DataSource") or a.get("ConversionMethod")) == "Need Verification":
        r["review"].append("city marks it as needing verification")
    return r


def cu_sign(a, s):
    code = next((clean(a[k]) for k in ("MUTCDRegulatory", "MUTCDWarning", "MUTCDGuide") if clean(a[k])), None)
    r = cu(a, source_type=code or clean(a["MUTCDType"]), sign_code=code, direction=clean(a["TravelDirection"]),
           heading=bound(a["TravelDirection"]))
    r["granularity"], r["location"] = "sign", r["location"] or clean(a["StreetName"])
    r["feature_type"] = sign_type(code) if code else "UNCLASSIFIED_SIGN"
    if not code:
        r["review"].append("sign code missing")
    return r


def cu_head(a, s):
    return cu(a, feature_type="VEHICLE_SIGNAL_HEAD", source_type=clean(a["SignalHeadType"]), direction=clean(a["SignalDirection"]),
              heading=bound(a["SignalDirection"]))


def cu_ped(a, s):
    return cu(a, feature_type="PEDESTRIAN_SIGNAL_HEAD", direction=clean(a["PedHeadDirection"]), heading=bound(a["PedHeadDirection"]))


def cu_beacon(a, s):
    t = clean(a["BeaconType"])
    return cu(a, feature_type="PEDESTRIAN_FLASHING_BEACON" if t == "Crosswalk" else "FLASHING_BEACON", source_type=t,
              direction=clean(a["FacingDirection"]))


def cu_calming(a, s):
    return cu(a, feature_type="TRAFFIC_CALMING", source_type=clean(a["DeviceType"]))


def cu_other(a, s):
    return cu(a, feature_type=s["type"], source_type=clean(a.get("SupportType") or a.get("CabinetType") or a.get("CalTransDetail")))


def ca_signal(a, s):
    t = clean(a["SignalType"])
    b = {"RRFB": "PEDESTRIAN_FLASHING_BEACON", "HAWK": "HAWK_BEACON"}.get(clean(a["FlashingBeaconType"]) or "", "FLASHING_BEACON")
    ft = {"Traffic Signal": "TRAFFIC_SIGNAL_INTERSECTION", "Flashing Beacon": b, "Radar Sign": "RADAR_FEEDBACK_DEVICE"}.get(t, "OTHER_DEVICE")
    return dict(granularity="intersection" if t == "Traffic Signal" else "device", feature_type=ft, source_status=a["Status"],
                source_type=clean(a["FlashingBeaconType"]) or t, lifecycle=status(a["Status"]), location=clean(a["Location"]),
                direction=clean(a["Direction"]), heading=bound(a["Direction"]), updated=last(a["RevDate"], a["CreateDate"]), review=[])


def ca_sign(a, s):
    code = clean(a["MUTCD"])
    known = code and code != "UNKNOWN"
    return dict(granularity="sign", feature_type=sign_type(code) if known else "UNCLASSIFIED_SIGN", source_type=code, sign_code=code if known else None,
                source_status=a["Status"], lifecycle=status(a["Status"]), updated=last(a["last_edited_date"], a["created_date"]),
                review=[] if known else ["city lists the sign type as UNKNOWN"])


def sc_sign(a, s):
    code = clean(a["MUTCD"])
    r = dict(granularity="sign", feature_type=sign_type(code) if code else "UNCLASSIFIED_SIGN", source_type=code, sign_code=code,
             source_status=a["Status"], lifecycle=status(a["Status"]), direction=clean(a["TravelDirection"]),
             heading=bound((clean(a["TravelDirection"]) or "").replace("/", "")), updated=last(a["LastModDate"], a["InstallDate"]),
             location=" & ".join(x for x in (clean(a["StreetName_1"]), clean(a["StreetName_2"])) if x) or None, review=[])
    if not code:
        r["review"].append("sign code missing")
    return r


def mv_sign(a, s):
    code = clean(a["SIGN_STYLE_CODE"]) or clean(a["SIGNSTYLE"])
    r = dict(granularity="sign", feature_type=sign_type(code) if code else "UNCLASSIFIED_SIGN", source_type=code, sign_code=code,
             source_status=a["STATUS"], lifecycle="listed", owner=clean(a["OWNEDBY"]), maintainer=clean(a["MAINTBY"]),
             updated=last(a["last_edited_date"], a["REPLDATE"], a["INSTALLDATE"]), review=[])
    if a["STATUS"] not in (0, None, "0"):         # nearly every sign is 0; the city doesn't publish what the others mean
        r["review"].append(f"status {a['STATUS']} is not explained by the city")
    if not code:
        r["review"].append("sign code missing")
    return plan(r, a)


def mv_head(a, s):
    return plan(dict(granularity="device", feature_type="VEHICLE_SIGNAL_HEAD", source_type=clean(a["MOUNTTYPE"]), lifecycle="listed",
                     owner=clean(a["OWNEDBY"]), maintainer=clean(a["MAINTBY"]), updated=last(a["last_edited_date"], a["created_date"]), review=[]), a)


def plan(r, a):
    c = clean(a["ConstructionStatus"]) or ""
    if c.startswith(("Abandoned", "Deleted")):
        r["lifecycle"], r["source_status"] = "removed", c
    elif c.startswith("New"):
        r["lifecycle"], r["source_status"] = "proposed", c
    return r


def sr_signal(a, s):
    t, note = clean(a["Signal_Type"]), clean(a["Notes"])
    ft = {"Traffic Signal": "TRAFFIC_SIGNAL_INTERSECTION", "Flashing Beacon": "FLASHING_BEACON", "Radar Sign": "RADAR_FEEDBACK_DEVICE",
          "RRFB": "PEDESTRIAN_FLASHING_BEACON", "Xwalk": "PEDESTRIAN_FLASHING_BEACON"}.get(t, "OTHER_DEVICE")
    r = dict(granularity="intersection" if t == "Traffic Signal" else "device", feature_type=ft, source_type=t or note, source_status=a["Status"],
             lifecycle="proposed" if "Future" in (clean(a["Status"]), note) else "listed", location=clean(a["Intersection"]), owner=clean(a["Owner"]), review=[])
    if not t and r["lifecycle"] == "listed":
        r["review"].append("device type missing")
    return r


def sr_sign(a, s):
    code = (clean(a["TYPE_"]) or "").split(" (")[0] or None
    d = clean(a["DateReplaced"])                  # a spreadsheet day number
    d = dt.date(1899, 12, 30) + dt.timedelta(days=int(float(d))) if d and re.match(r"\d{5}(\.0)?$", d) else None
    r = dict(granularity="sign", feature_type=sign_type(code) if code else "UNCLASSIFIED_SIGN", source_type=clean(a["TYPE_"]), sign_code=code,
             lifecycle="listed", location=" & ".join(x for x in (clean(a["Street1"]), clean(a["Street2"])) if x) or None,
             direction=clean(a["Direction"]), updated=last(a["Date_"], d.isoformat() if d else None), review=[])
    if not code:                                  # the city doesn't say if Direction is the way the sign or the driver faces, so no heading
        r["review"].append("sign code missing")
    return r


def so_sign(a, s):
    code, st = clean(a["MUTCD"]), str(a["SV_STAT_CD"])
    # The county doesn't publish its status codes. Santa Clara runs the same Lucity software and does: 1 active, 951 out of service, 999 retired.
    life = {"1": "listed", "951": "inactive", "999": "removed"}.get(st, "unknown")
    r = dict(granularity="sign", feature_type=sign_type(code) if code else "UNCLASSIFIED_SIGN", source_type=clean(a["Caption"]), sign_code=code,
             source_status=a["SV_STAT_CD"], lifecycle=life, location=clean(a["RoadName"]), direction=clean(a["SignDirection"]),
             owner="County of Sonoma", maintainer="County of Sonoma", updated=last(a.get("created_date")), review=[])
    if not code:
        r["review"].append("sign code missing")
    r["shop_id"] = str(a["SV_NUM"])
    return r


def sf_stop(a, s):
    st = clean(a.get("status"))
    d = a.get("install_date")
    return dict(granularity="sign", feature_type="STOP_SIGN", source_type="stop sign", source_status=st,
                lifecycle={"I": "active", "L": "proposed", None: "listed"}.get(st, "unknown"),        # I installed, L approved but not yet up
                location=" & ".join(x for x in (a.get("street"), a.get("x_street")) if x), direction=clean(a.get("st_facing")),
                heading=bound(a.get("st_facing")), updated=last(int(d) if str(d or "").isdigit() else None), review=[])


def sf_signal(a, s):
    t = (clean(a.get("type")) or "").upper()
    ft = "HAWK_BEACON" if "HAWK" in t else "RADAR_FEEDBACK_DEVICE" if "RADAR" in t else "PEDESTRIAN_FLASHING_BEACON" if "RRFB" in t or "LIGHTED CROSS" in t \
        else "FLASHING_BEACON" if "BEACON" in t or "FLASHER" in t else "TRAFFIC_SIGNAL_INTERSECTION" if t.startswith("SIGNAL") or t in ("PENDING SIGNAL", "FUTURE SIGNAL") \
        else "MESSAGE_SIGN" if t == "MESSAGE SIGN" else "OTHER_DEVICE"
    new = t.startswith(("PENDING", "FUTURE"))
    r = dict(granularity="intersection" if ft == "TRAFFIC_SIGNAL_INTERSECTION" else "device", feature_type=ft, source_type=t or None, source_status=t or None,
             lifecycle="proposed" if new else "listed", location=" & ".join(x for x in (a.get("street1"), a.get("street2")) if x),
             updated=when(a.get("data_as_of")), review=[])
    if ft == "OTHER_DEVICE":
        r["review"].append("the city's type doesn't say what the device is")
    return r


def ok_signal(a, s):
    hawk = "HAWK" in (clean(a["D_CONTROLL"]) or "").upper()
    m = clean(a["MODIFIED"]) or ""
    return dict(granularity="intersection", feature_type="HAWK_BEACON" if hawk else "TRAFFIC_SIGNAL_INTERSECTION", source_type=clean(a["D_CONTROLL"]),
                source_status=m or None, lifecycle="removed" if m in ("Retired", "INVALID") else "listed", location=clean(a["LOCATION"]),
                maintainer=clean(a["O_M_STATUS"]), updated=last(a["UPDATE_DAT"]), review=[])


def ok_beacon(a, s):
    p = (clean(a["PURPOSE"]) or "").lower()
    d = (clean(a["DIRECTION"]) or "").lower()
    h = {x: COMPASS[x[0].upper()] for x in ("northbound", "southbound", "eastbound", "westbound")}.get(d)
    ft = "RADAR_FEEDBACK_DEVICE" if "radar" in p or "feedback" in (clean(a["ASSETTYPE"]) or "") else \
        "PEDESTRIAN_FLASHING_BEACON" if "crosswalk" in p or "pedestrian" in p else "FLASHING_BEACON"
    return dict(granularity="device", feature_type=ft, source_type=clean(a["PURPOSE"]), lifecycle="listed", direction=clean(a["DIRECTION"]), heading=h,
                location=" & ".join(x for x in (clean(a["LOCATION"]), clean(a["CRSTREET"])) if x), updated=last(a["INSTALLDAT"]), review=[])


def hw_sign(a, s):
    v = clean(a["VALUE"]) or ""
    ft = "STOP_SIGN" if v.startswith("regulatory--stop--") else "YIELD_SIGN" if v.startswith("regulatory--yield--") else \
        "WARNING_SIGN" if v.startswith("warning--") else "OTHER_TRAFFIC_SIGN" if v else "UNCLASSIFIED_SIGN"
    return dict(granularity="sign", feature_type=ft, source_type=v or None, lifecycle="listed", updated=last(a["last_edited_date"]),
                review=[] if clean(a["Verified"]) else ["read from photos and not verified by the city"])


CALTRANS = {"B": ("STOP_PARTIAL", 0), "C": ("STOP_PARTIAL", 0), "D": ("STOP_ALL_WAY", 1), "S": ("TRAFFIC_SIGNAL_INTERSECTION", None),
            "O": ("HAWK_BEACON", None), "Q": ("FLASHING_BEACON", None), "E": ("FLASHING_BEACON", None), "F": ("FLASHING_BEACON", None),
            "G": ("FLASHING_BEACON", None), "H": ("YIELD_INTERSECTION", None), "I": ("YIELD_INTERSECTION", None), "R": ("YIELD_INTERSECTION", None),
            "A": ("INTERSECTION_NO_CONTROL", None)}


def ct_intersection(a, s):
    t = clean(a["Intersection_Control"])
    ft, aw = CALTRANS.get((t or "")[:1], ("INTERSECTION_NOT_STATED", None))
    return dict(granularity="intersection", feature_type=ft, all_way=aw, control=t, source_type=t, lifecycle="listed", owner="Caltrans",
                location=" & ".join(x for x in (clean(a["Major_StreetName"]), clean(a["Description"])) if x), updated=last(a["Date_Of_Record"]), review=[])


def simple(a, s):
    return dict(location=clean(a.get(s.get("place", ""))), granularity="intersection" if "INTERSECTION" in s["type"] else "sign", feature_type=s["type"], lifecycle="listed", review=[])


def osm(a, s):
    t, c = a["tags"], a["class"]
    r = dict(granularity="osm_node", source_type="highway=" + (t.get("highway") or c), updated=when(a["osm_edited"]), lifecycle="listed", review=[],
             direction=t.get("direction") or t.get("traffic_signals:direction"))
    kind = t.get("traffic_signals") or ""
    if c == "stop":
        r["feature_type"] = "STOP_SIGN"
        r["all_way"] = 1 if t.get("stop") == "all" else None
        r["control"] = "stop=" + t["stop"] if t.get("stop") else None
    elif c == "give_way":
        r["feature_type"] = "YIELD_SIGN"
    elif c == "crossing":
        signal = t.get("crossing") == "traffic_signals" or t.get("crossing:signals") == "yes"
        r["feature_type"] = "PEDESTRIAN_SIGNAL_CROSSING" if signal else "PEDESTRIAN_FLASHING_BEACON"
        r["source_type"] = "crossing with signals" if signal else "crossing with flashing lights"
    elif "ramp_meter" in kind:
        r["feature_type"] = "RAMP_METER"
    elif kind in ("blinker", "blink_mode", "emergency"):
        r["feature_type"] = "FLASHING_BEACON"
    elif kind in ("hawk", "pedestrian_crossing_hybrid"):
        r["feature_type"] = "HAWK_BEACON"
    elif kind == "pedestrian_crossing" or t.get("crossing") == "traffic_signals":
        r["feature_type"] = "PEDESTRIAN_SIGNAL_CROSSING"
    else:
        r["feature_type"] = "TRAFFIC_SIGNAL_NODE"  # OpenStreetMap often has one per approach, so never count these as intersections
    if kind:
        r["source_type"] += ";traffic_signals=" + kind
    d = r["direction"]
    if d and d.isdigit():
        r["heading"] = None                        # a number is the way the sign faces in some places, travel in others
    return r
