"""Every source: where it is, what each record stands for, and whether its terms allow showing it in a public app.

app: yes = the terms allow it; ask = the city publishes it with no license stated; no = the terms forbid it.
parser: the function in rules.py that reads it. vintage: the year the list was made, where the city says it is old.
"""
SJ = "https://geo.sanjoseca.gov/server/rest/services/"
CU = "https://gis.cupertino.org/cupgis/rest/services/Public/Traffic_Infrastructure/MapServer/"
CA = "https://gis.campbellca.gov/arcgis/rest/services/PublicWorks/"
SV = "https://gis.sunnyvale.ca.gov/arcgis/rest/services/DPW/Transportation/MapServer/"

SJT = dict(agency="City of San José", app="yes", license="CC BY and CC0 are both named on the dataset page",
           credit="City of San José")
CUT = dict(agency="City of Cupertino", app="approved", license="none stated", credit="City of Cupertino")
CAT = dict(agency="City of Campbell", app="approved", license="none stated; website says all rights reserved", credit="City of Campbell")
SVT = dict(agency="City of Sunnyvale", app="ask", license="unchecked: service is down", credit="City of Sunnyvale")

MV = "https://maps.mountainview.gov/arcgis/rest/services/Public/"
SR = "https://gis.sanramon.ca.gov/server/rest/services/Infrastructure/"
SO = "https://socogis.sonomacounty.ca.gov/map/rest/services/TPWPublic/"
OK = "https://services.arcgis.com/9tC74aDHuml0x5Yz/ArcGIS/rest/services/"
MVT = dict(agency="City of Mountain View", app="yes", license="as is; the city lets anyone copy, distribute and use it", credit="City of Mountain View")
SRT = dict(agency="City of San Ramon", app="approved", license="none stated", credit="City of San Ramon")
SOT = dict(agency="County of Sonoma", app="approved", license="CC BY-SA 3.0 US (name, license link, say it was changed, share-alike)", credit="County of Sonoma")
SFT = dict(agency="City and County of San Francisco", app="yes", license="PDDL 1.0 (public domain)", credit="City and County of San Francisco")
OKT = dict(agency="City of Oakland", app="approved", license="none stated", credit="City of Oakland")


def S(id, layer, url, parser, terms, kind="arcgis", key="GlobalID", **more):
    return dict(id=id, layer=layer, url=url, parser=parser, kind=kind, key=key, vintage=None, **terms, **more)


SOURCES = [
    S("sanjose_intersections", "Street Intersections", SJ + "OPN/OPN_OpenDataService/MapServer/276", "sj_intersection", SJT, key="FACILITYID"),
    S("sanjose_signals", "City Owned Traffic Signals", SJ + "OPN/OPN_OpenDataService/MapServer/506", "sj_signal", SJT, key="FACILITYID"),
    S("sanjose_signal_shop", "All Shop Master Intersection Types", SJ + "DOT/DOT_TrafficSignalsParkingOpsLayers/MapServer/1", "sj_signal",
      {**SJT, "app": "ask", "license": "none stated for this operations layer"}),
    S("sanjose_cameras", "Speed Safety Cameras", SJ + "DOT/DOT_TrafficSignalsParkingOpsLayers/MapServer/26", "sj_camera",
      {**SJT, "app": "ask", "license": "none stated for this operations layer"}),
    S("cupertino_signs", "Traffic Signs", CU + "34", "cu_sign", CUT),
    S("cupertino_signal_heads", "Traffic Signal Head", CU + "3", "cu_head", CUT),
    S("cupertino_ped_heads", "Traffic Pedestrian Head", CU + "39", "cu_ped", CUT),
    S("cupertino_beacons", "Warning Beacon", CU + "94", "cu_beacon", CUT),
    S("cupertino_calming", "Traffic Calming Device", CU + "32", "cu_calming", CUT),
    S("cupertino_crosswalks", "In Pavement Crosswalk", CU + "93", "cu_other", CUT, type="IN_PAVEMENT_CROSSWALK"),
    S("cupertino_cabinets", "Traffic Cabinet", CU + "84", "cu_other", CUT, type="SIGNAL_CONTROL_CABINET"),
    S("cupertino_supports", "Traffic Sign Support", CU + "35", "cu_other", CUT, type="SIGN_SUPPORT"),
    S("cupertino_striping", "Traffic Striping", CU + "36", "cu_other", CUT, type="ROAD_MARKING"),
    S("campbell_signals", "Traffic Signals", CA + "Traffic_Signals/FeatureServer/0", "ca_signal", CAT),
    S("campbell_beacons", "Flashing Beacon", CA + "Traffic_Signals/FeatureServer/1", "ca_signal", CAT),
    S("campbell_radar", "Radar Signal", CA + "Traffic_Signals/FeatureServer/2", "ca_signal", CAT),
    {**S("campbell_signs", "Traffic Signs", CA + "Traffic_Signs_All/MapServer/3", "ca_sign", CAT), "vintage": 2019},
    S("sunnyvale_stops", "Street Stop Sign", SV + "1", "simple", SVT, key="OBJECTID", type="STOP_SIGN"),
    S("sunnyvale_yields", "Street Yield Sign", SV + "0", "simple", SVT, key="OBJECTID", type="YIELD_SIGN"),
    S("sunnyvale_signals", "Signalized Intersections", SV + "2", "simple", SVT, key="OBJECTID", type="TRAFFIC_SIGNAL_INTERSECTION"),
    S("santaclara_signs", "Traffic Signs", "https://map.santaclaraca.gov/maps/rest/services/Lucity/TrafficSigns/FeatureServer/0", "sc_sign",
      dict(agency="City of Santa Clara", app="no", license="website terms forbid commercial use without written permission", credit="City of Santa Clara")),
    S("mountainview_signs", "Sign", MV + "Sign/MapServer/0", "mv_sign", MVT, key="OBJECTID"),
    S("mountainview_signal_heads", "Signal", MV + "Signal/MapServer/0", "mv_head", MVT, key="OBJECTID"),
    S("sanramon_signals", "Traffic Signal", SR + "TrafficSignal/MapServer/0", "sr_signal", SRT),
    S("sanramon_signs", "Sign Inventory", SR + "Sign_Inventory/MapServer/0", "sr_sign", SRT, key="OBJECTID", position="most points are placeholders or street corners, not the sign"),
    S("sonoma_signs", "All Signage", SO + "Signage_All/FeatureServer/0", "so_sign", SOT, key="SV_NUM", position="worked out by the county from road and postmile"),
    S("sonoma_signs_regulatory", "Regulatory Signage", SO + "Signage_Regulatory/FeatureServer/0", "so_sign", SOT, key="SV_NUM", position="worked out by the county from road and postmile"),
    S("sonoma_signals", "Signalized Intersections", SO + "Lighting_Intersections/MapServer/0", "simple",
      {**SOT, "license": "none stated for this layer"}, key="SignalID", type="TRAFFIC_SIGNAL_INTERSECTION", place="SignalLoc"),
    S("sanfrancisco_stops", "Stop Signs", "https://data.sf.gov/resource/4542-gpa3.json", "sf_stop", SFT, kind="socrata", key="objectid", position="middle of the junction, not the sign"),
    S("sanfrancisco_signals", "Traffic Signals", "https://data.sf.gov/resource/ybh5-27n2.json", "sf_signal", SFT, kind="socrata", key="objectid"),
    S("oakland_signals", "TrafficSignals", OK + "TrafficSignals/FeatureServer/0", "ok_signal", OKT, key="FACILITYID"),
    S("oakland_beacons", "TrafficWarmingLights", OK + "TrafficWarmingLights/FeatureServer/0", "ok_beacon", OKT, key="FACILITYID"),
    S("hayward_signs", "Signs", "https://maps.hayward-ca.gov/arcgis/rest/services/MaintenanceServices/Signs/MapServer/0", "hw_sign",
      dict(agency="City of Hayward", app="no", license="made from Mapillary photos, whose terms restrict sharing", credit="City of Hayward")),
    S("caltrans_intersections", "State Highway System Intersection",
      "https://gisdata.dot.ca.gov/arcgis/rest/services/CHhighway/State_Highway_System_Intersection/FeatureServer/0", "ct_intersection",
      dict(agency="Caltrans", app="yes", license="CC BY 4.0", credit="California Department of Transportation (Caltrans), CC BY 4.0"),
      statewide=True),
    dict(id="osm", statewide=True, layer="OpenStreetMap nodes through Overture Maps", url="s3://overturemaps-us-west-2/release", kind="overture", parser="osm",
         key="osm_id", agency="OpenStreetMap contributors", app="yes", license="ODbL 1.0", credit="© OpenStreetMap contributors", vintage=None),
]
BY_ID = {s["id"]: s for s in SOURCES}

# Looked at and left out, so nobody has to check them again.
CLOSED = {
    "City of Dublin": "gis.dublin.ca.gov asks for a login; gis111.dublin.ca.gov no longer answers",
    "Sunnyvale_Base_Map on services5.arcgis.com": "Sunnyvale, Texas",
    "Oakland PowerShutoffAssets_Clipped": "a cut-down copy (215 of 730 signals); the full list is used instead",
}
