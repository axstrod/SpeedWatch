# Stop signs and traffic lights in the app

Four files in `SpeedWatch/Resources`, looked up on the phone, so no position is ever sent:

| File | What | Source and license |
|---|---|---|
| `stops.us.bin` | 960,722 stop sign approaches, whole US | OpenStreetMap (ODbL), through Overture Maps 2026-12-16 |
| `stops.sanjose.bin` | 3,518 more approaches in San José | City of San José, Street Intersections (credit the city), with road directions from OpenStreetMap (ODbL) |
| `signals.us.bin` | 296,985 intersections with lights | OpenStreetMap (ODbL) |
| `signals.sanjose.bin` | 971 lights | City of San José, City Owned Traffic Signals (credit the city) |

The city's dataset pages say CC BY in one place and link CC0 in another, so the app credits the city, which satisfies both.
ODbL: anyone who gets the app may ask for the three OpenStreetMap-based files, under ODbL. They are in this repository; if it
goes private, publish them somewhere else.

**Format:** little-endian. UInt32 count; Int32 latitudes x 1e5, sorted; Int32 longitudes x 1e5; one byte per entry for the direction of
travel it applies to (0-255 for a full turn clockwise from north; 0 for lights).

**Directions.** OpenStreetMap says whether a sign faces the way's forward or backward traffic. It is kept only when the next
junction (within 45 m) lies that way; 4,894 that disagreed and unclear ones were dropped. San José's list has no directions:
all-way stops get every leg, one-way stops the leg that ends there, two-way stops the lesser street, and unclear shapes are
skipped. Where OpenStreetMap also has the sign, that agreed for 738 of 750 one-way, 274 of 284 two-way and 822 of 844 all-way legs.

**Coverage is partial.** On 2026-12-30 about 4 in 10 stop-controlled 4-way intersections in central San José were in
OpenStreetMap, and fewer in Milpitas and Fremont. Never tell a driver they stopped at every sign.

**Rebuild** (`pip install pyarrow shapely numpy scipy`, in an empty folder, about 10 minutes):

    python3 get.py base infrastructure id,source_tags,geometry us_stops.pq -179.5,-66.5,18.5,71.5 class=stop
    python3 get.py base infrastructure id,geometry us_sig.pq -179.5,-66.5,18.5,71.5 class=traffic_signals
    python3 get.py divisions division_area id,country,subtype,geometry,is_land us.pq -170,-66,18,71 subtype=country
    python3 get.py transportation segment id,class,geometry,connectors seg.pq -122.1,-121.6,37.1,37.5
    python3 us_stops.py && python3 pack.py OUT us && python3 us_signals.py OUT
    python3 sanjose_stops.py && python3 pack.py OUT sj
