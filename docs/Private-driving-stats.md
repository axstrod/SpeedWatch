# Private driving stats (version 1.1)

Free. **Garage > Leaderboard > My drives**, and on every drive (Drives > All drives > a drive, and the Drive Summary popup).

- **Totals** for the week, month, year or all time: smoothness, top and average speed, miles, driving and stopped time.
- **How you drove:** hard brakes (0.35 g, about 8 mph per second), hard launches (0.30 g), hard corners (0.40 g), the hardest of each, and what lowered smoothness. All from GPS, once a second. The limits are judgment, not tuned on real drives yet.
- **Possible missed stops:** "1 of 6 known". GPS never showed under 10 mph at a sign on our map, with good GPS all the way. A slow roll isn't counted. "I stopped" and "There's no stop sign here" remove one.
- **Traffic lights:** passed, waited at, time waiting. Red lights run can't be detected.
- **Getting smoother?** Weekly smoothness for ten weeks.
- **Each drive:** speed chart, list of moments, and marks on its map.
- **Stop signs and lights map:** every sign and light the app knows.

Nothing here is sent, and none of it changes the smoothness score or the leaderboard. The sign and light maps are inside the app, so
looking one up sends no position. Drives recorded before this version only have speed, time and smoothness.

Sources and licenses: `tools/stops/README.md`. Tests: `SpeedWatchTests/DrivingStatsTests.swift`.
