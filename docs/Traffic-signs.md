# Traffic signs layer

Drive map > Map layers > **Traffic signs and lights**, then **Choose which signs**. Free, off by default. Each type has its own switch;
stop signs, yield signs and traffic lights are chosen at first. Signs show once zoomed in (at most 250 pins, or the 120 nearest while
navigating), because a map full of overlays once ran an iPhone out of memory.

Data is in the app, so looking signs up sends no position: `SpeedWatch/Resources/controls.<type>.<gov|osm>.bin` (made by
`tools/controls` in the database work, layout in `tools/stops/README.md`), plus the stop and signal files of the private driving
stats. A type gets a switch only when a file for it is there.

| Type | Government records | OpenStreetMap |
|---|---|---|
| stop | 11,481 | 53,841 |
| allway (intersections) | 515 | |
| partstop (intersections, 1, 2 or 3-way) | 5,707 | |
| light | 2,993 | 5,077 |
| pedsignal | 8 | 29,058 |
| beacon | 169 | 230 |
| hawk | 12 | 8 |
| yield | 61 | 2,254 |
| warning | 729 | |
| radar | 164 | |

Bay Area, 2026-12-30. Government: City of San José, City and County of San Francisco, City of Mountain View, Caltrans (CC BY 4.0).
OpenStreetMap files are under the ODbL and stay separate. When a source is added, name it in `DataCredits` (`SpeedWatch/You/CreditsScreen.swift`) too.
Credits live only on the Credits page, opened from the Credits bar (John, 2026-12-29), not next to the switches.

Tests: `TrafficSignLayerTests`, `TrafficSignsUITests`, `tools/ci/signs-tests.sh` (also logs memory with the layer off and on).
