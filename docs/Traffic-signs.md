# Traffic signs layer

Drive map > Map layers > **Traffic signs and lights**, then **Choose which signs**. Free, off by default. Each type has its own switch;
stop signs, yield signs and traffic lights are chosen at first. Signs show once zoomed in (at most 250 pins, or the 120 nearest while
navigating), because a map full of overlays once ran an iPhone out of memory.

Data is in the app, so looking signs up sends no position: `SpeedWatch/Resources/controls.<type>.<gov|osm>.bin` (made by
`tools/controls` in the database work, layout in `tools/stops/README.md`), plus the stop and signal files of the private driving
stats. A type gets a switch only when a file for it is there.

| Type | Government records | OpenStreetMap |
|---|---|---|
| stop | 15,392 | 51,988 |
| allway (intersections) | 515 |  |
| partstop (intersections, 1, 2 or 3-way) | 5,707 |  |
| light | 3,919 | 4,271 |
| pedsignal | 383 | 29,058 |
| beacon | 272 | 227 |
| hawk | 26 | 5 |
| yield | 167 | 2,224 |
| warning | 8,883 |  |
| radar | 233 |  |
| calming | 93 |  |

Bay Area, 2026-12-30. Government: City of San José, City and County of San Francisco, City of Mountain View, Caltrans (CC BY 4.0),
Cupertino, Campbell, San Ramon and Oakland (no license stated; John chose on 2026-12-29 to show them with credit), and County of Sonoma
(signs CC BY-SA 3.0 US; anyone may have the adapted Sonoma records under that license; signals, no license stated).
OpenStreetMap files are under the ODbL and stay separate. When a source is added, name it in `DataCredits` (`SpeedWatch/You/CreditsScreen.swift`) too.
Credits live only on the Credits page, opened from the Credits bar (John, 2026-12-29), not next to the switches.

Tests: `TrafficSignLayerTests`, `TrafficSignsUITests`, `tools/ci/signs-tests.sh` (also logs memory with the layer off and on).
