# California trails

Builds `SpeedWatch/Resources/trails.california.json`, the list behind the Bike tab.

| Step | Script | What it does |
| --- | --- | --- |
| 1 | `stream.py` piped into `osmium extract` | California out of OpenStreetMap's weekly planet file (AWS Open Data), about 20 minutes |
| 2 | `arc.py` | Forest Service trails, the motor vehicle use map, and BLM trails |
| 3 | `osm_pull.sh`, `build.py` | Paths, parks and wilderness; bike and dirt bike rules per piece |
| 4 | `merge.py` | Joins pieces into named trails and drops closed ones, plain roads and stubs |
| 5 | `elev.py` | USGS 1/3 arc-second elevation every 50 ft |
| 6 | `mknotes.py`, `parks.py`, `final.py` | Notes with sources, bike parks, measurements, riding types, the app file |

Rules: a trail closed to bikes never goes in. Dirt bikes need the Forest Service motor
vehicle map, a BLM open route, or OpenStreetMap outside national forests. "Access unknown"
means riders use it and no rule was found. Nothing is copied from Trailforks or MTB Project;
short facts from public pages carry a link.

Trail lines come partly from OpenStreetMap, so the app file is shared under the Open
Database License 1.0, © OpenStreetMap contributors. Paths in the scripts point at `/home/user/work`.
