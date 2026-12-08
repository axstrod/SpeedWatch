# App Review notes (draft)

SpeedWatch warns drivers as they approach San José's 33 fixed speed-safety cameras.

**Location use**
- Location is used only while a trip is active (the user taps Start). Tapping Stop ends location updates, and the blue location indicator disappears.
- "When In Use" is requested on first launch. "Always" is requested only after the user starts their first trip, and it is used only so spoken alerts keep working with the screen off during that trip.
- Background location updates are enabled only while a trip is running.

**Data**
- No data leaves the device. There are no accounts, analytics, ads or network calls. Camera locations ship inside the app as a bundled file sourced from the City of San José DOT, with road geometry and speed limits from OpenStreetMap.

**How to test**
1. Launch, allow location, tap Start.
2. In the simulator, use Features > Location > Custom location or a GPX file from `TestDrives/` to drive through a camera, for example Alum Rock Ave near Kentucky Pl.
3. A spoken "Speed camera ahead" alert plays once per pass in the camera's direction of travel. Driving more than 11 mph over the limit, as on Branham Ln, plays "Slow down" instead.
