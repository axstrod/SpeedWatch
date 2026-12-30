"""python3 -m unittest test_controls   (no network)"""
import json, os, struct, tempfile, unittest
import rules


class Rules(unittest.TestCase):
    def test_sign_codes(self):
        for code, want in {"R1-1": "STOP_SIGN", "R1-1 ": "STOP_SIGN", "R1-2": "YIELD_SIGN", "R1-2a": "OTHER_TRAFFIC_SIGN", "R1-3P": "ALL_WAY_PLAQUE", "R1-3(4-WAY)": "ALL_WAY_PLAQUE",
                           "R1-3(2-WAY)": "OTHER_TRAFFIC_SIGN", "R1-10": "OTHER_TRAFFIC_SIGN", "R10-6": "OTHER_TRAFFIC_SIGN", "W3-1": "WARNING_SIGN",
                           "W16-7p": "WARNING_PLAQUE", "W13-1": "WARNING_PLAQUE", "W1-1a": "WARNING_SIGN", "SW24-2(CA)": "WARNING_SIGN", "R26": "OTHER_TRAFFIC_SIGN"}.items():
            self.assertEqual(rules.sign_type(code), want, code)

    def test_direction_and_status(self):
        self.assertEqual([rules.bound(x) for x in ("NB", "WBLT", "SE", "S", None, "Facing up PM", "NORTH")], [0, 270, 135, 180, None, None, None])
        self.assertEqual([rules.status(x) for x in ("Existing", "Future", "Owned by Other-Future", "Deactivated", None, "??")],
                         ["active", "proposed", "proposed", "inactive", "unknown", "unknown"])

    def sj(self, **k):
        a = dict.fromkeys("TRAFFICCONTROLTYPE INTERSECTIONTYPE INTNAME LASTUPDATE OWNEDBY SHOPOPERATOR DEVICETYPE SHOPSTATUS UNITYNAME".split())
        return rules.sj_intersection({**a, **k}, {})

    def test_intersections_are_never_signs(self):
        r = self.sj(TRAFFICCONTROLTYPE="4 Way Stop", INTERSECTIONTYPE="4 Leg")
        self.assertEqual((r["feature_type"], r["all_way"], r["granularity"]), ("STOP_ALL_WAY", 1, "intersection"))
        self.assertEqual(self.sj(TRAFFICCONTROLTYPE="3 Way Stop", INTERSECTIONTYPE="3 Leg")["all_way"], 1)
        self.assertEqual(self.sj(TRAFFICCONTROLTYPE="2 Way Stop", INTERSECTIONTYPE="4 Leg")["all_way"], 0)
        self.assertTrue(self.sj(TRAFFICCONTROLTYPE="4 Way Stop", INTERSECTIONTYPE="3 Leg")["review"])
        self.assertTrue(self.sj(TRAFFICCONTROLTYPE="1 Way Stop", DEVICETYPE="Traffic Signal", SHOPSTATUS="Existing")["review"])
        self.assertEqual(self.sj(TRAFFICCONTROLTYPE="Signal", SHOPSTATUS="Cancelled")["lifecycle"], "cancelled")
        self.assertEqual(self.sj()["feature_type"], "INTERSECTION_NOT_STATED")

    def test_openstreetmap(self):
        f = lambda c, **t: rules.osm({"class": c, "tags": t, "osm_edited": "2024-01-02T00:00:00Z"}, {})["feature_type"]
        self.assertEqual(f("traffic_signals"), "TRAFFIC_SIGNAL_NODE")
        self.assertEqual(f("traffic_signals", traffic_signals="ramp_meter"), "RAMP_METER")
        self.assertEqual(f("crossing", crossing="traffic_signals"), "PEDESTRIAN_SIGNAL_CROSSING")
        self.assertEqual(f("crossing", flashing_lights="yes"), "PEDESTRIAN_FLASHING_BEACON")


class Refresh(unittest.TestCase):
    """A changed record keeps its old version, a vanished one is marked and kept, and a half-empty download is refused."""

    def test_refresh(self):
        import gzip, controls as C
        with tempfile.TemporaryDirectory() as d:
            C.DATA, C.DB = d, d + "/t.sqlite"
            s = C.BY_ID["campbell_signs"]

            def put(day, rows):
                os.makedirs(f"{d}/raw/campbell_signs", exist_ok=True)
                fs = [{"attributes": {"OBJECTID": i, "GlobalID": f"g{i}", "MUTCD": m, "Status": "Active", "last_edited_date": None, "created_date": None},
                       "geometry": {"x": -121.95, "y": 37.28 + i / 1e4}} for i, m in rows]
                with gzip.open(f"{d}/raw/campbell_signs/{day}.json.gz", "wt") as o:
                    json.dump({"fetched_at": day + "T00:00:00Z", "count": len(fs), "oid": "OBJECTID", "meta": {"fields": []}, "features": fs}, o)
                c = C.db()
                C.load(c, s, day)
                c.commit()
                return c
            put("2026-01-01", [(i, "R1-1") for i in range(10)])
            c = put("2026-02-01", [(i, "R1-2" if i == 0 else "R1-1") for i in range(9)])
            self.assertEqual(c.execute("select feature_type,first_seen from records where uid='campbell_signs:g0'").fetchone()[:], ("YIELD_SIGN", "2026-01-01T00:00:00Z"))
            self.assertEqual(c.execute("select lifecycle,missing_since from records where uid='campbell_signs:g9'").fetchone()[:], ("gone_from_source", "2026-02-01T00:00:00Z"))
            self.assertEqual(sorted(r[0] for r in c.execute("select change from history")), ["changed", "gone"])
            c = put("2026-03-01", [(0, "R1-1")])
            self.assertEqual(c.execute("select count(*) from records where last_seen like '2026-02%'").fetchone()[0], 9)
            self.assertIn("kept the old records", c.execute("select last_error from sources where source_id='campbell_signs'").fetchone()[0])


if __name__ == "__main__":
    unittest.main()
