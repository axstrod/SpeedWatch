# SpeedWatch v2: plan, data model, refactor flags

Brief: car-culture repositioning (three parts, pasted 2026-12-09). Cameras become a layer; the core loop is navigation.

## 1. Short plan

| Phase | What ships | Needs server? |
|---|---|---|
| 0 (now) | Store seam: UUID, `createdAt`, `updatedAt`, `syncState` on every record; `RecordStore` protocol + local JSON implementation | no |
| 1 | IA migration: five tabs (Meets, Twisties, Drive, Garage, You); dark dash theme + night dim; Drive map with "Where to?" on top, bookmarks bar, controls at the bottom; cameras remapped to a toggleable layer; Cameras screen (old home: map, list, district filter, detail) from the layer sheet and from You | no |
| 2 | Roads: model, 22-road seed, dual difficulty (`difficulty_technical`, `car_punishment`, `clearance_risk`) computed in code from geometry + hazards, index (split map/list, sorts), road detail (numbered corners, hazards with age + confidence, best time weighted by cyclists, bail-outs, cameras nearby) | no |
| 3 | Navigation: route templates (7 seeded), briefing with hold-to-arm, corner-level call-outs, junction discipline ("stay on X", missed-turn chime, reroute back to the missed waypoint), passing zones, GPS-loss freeze, regroup/bail-outs, post-run card | no |
| **Backend** | **Lands before phase 4.** Accounts (Sign in with Apple), account deletion, location privacy policy, moderation queue, server-side App Store receipt validation, sync endpoint for the store seam | yes |
| 4 | Spots: model, 34-spot seed, geofenced check-in (90 min expiry), headcount + heat history, per-spot visibility public/unlisted/crew | yes |
| 5 | Meets: live status On/Dead/Moved/Cancelled from check-ins, grey-out 45 min past start, moved-to chain, rolling-in, etiquette | yes |
| 6 | Reports (one-tap, per-type expiry, confirm/clear, reporter weighting) and enforcement grades (rolling 30-day score; seeds are priors) | yes |
| 7 | Telemetry (GPS, g, elevation, OBD-II BLE), clip overlay export, dB meter + cold-start mode | no |
| 8a | Garage: cars, build sheets, share image, roads scored against the car | no |
| 8b | Crews (server CRUD) | yes |
| 8c | Convoy: separate realtime-presence spike (not CRUD) | yes, realtime |
| 9 | Tiers behind one soft enforcement flag; trial = 3 runs + 3 meet check-ins | receipts on server |

Each phase ships as its own CI-verified build and stops for review when asked. Phases 1 and 2 first, then stop.

## 2. Section name (pick one; code uses `SectionName.title`, now "The Twisties" / tab "Twisties", picked by John)

| Name | Nav label | Why |
|---|---|---|
| **Clean Runs** (recommended) | **Runs** | What you're after on 9 at night; ties to the clean-run score; covers roads and runs |
| Apex | Apex | Short, unmistakably car |
| Ridgelines | Ridges | Local: Skyline, Hamilton, the Gap |
| Point-By | Point-By | Etiquette-first, insider word |
| The Twisties | Twisties | Plain-spoken, bike and car crowd |

## 3. Data-model sketch

Every user-created record conforms to `SyncedRecord`:

```swift
protocol SyncedRecord: Codable, Identifiable where ID == UUID {
    var id: UUID { get }
    var createdAt: Date { get }
    var updatedAt: Date { get set }
    var syncState: SyncState { get set }   // localOnly | pendingUpload | synced | pendingDelete
}
protocol RecordStore<Record> { associatedtype Record: SyncedRecord
    var records: [Record] { get }; func upsert(_:); func delete(id:) }
// LocalRecordStore (JSON file, file protection) now; a SyncingRecordStore wraps it once the backend exists.
```

Reference data (cameras, roads, spots seeds) is read-only and keeps its source id (`sourceID`) plus `source`, `asOf`.

- **Road**: id, name, aliases, ref, geometry [coord], lengthMi, elevationProfile, corners [Corner(index, radiusM, direction, tightening)], surface (Observed<value>: value, observedAt, confidence, source), hazards [Hazard], cyclistDensity by weekday×hour, traffic, fog, wetRisk, cell, caltransDistrict, scores {technical, punishment, clearance} (derived, `RoadScoring` in code), enforcementPrior, bailOut {gas, majorRoad, signal, tow}, notes.
- **Route** (Synced): name, templateID?, segments [roadID + direction + range], start, rallyPoints, targetDuration, kind (loop, outAndBack, stitched).
- **Run** (Synced): routeID?, carID?, trace [Sample(t, lat, lng, speed, course, alt, gLat, gLong)], segments, camerasPassed, cleanRunScore, segmentPBs. Replaces `TripRecord` (migrated).
- **Car** (Synced): year, make, model, trim, colour, photos, buildSheet {suspension, wheelsTires, pads, exhaust, tune}, rideHeightMm, visibility. Replaces `Vehicle`.
- **Bookmark** (Synced, phase 1): name, lat, lng, symbol.
- **Spot** (server): type, geometry, surface (Observed), capacity, heritage, light, bestTime, enforcement, noise, legal, coordConfidence, visibility (public/unlisted/crew).
- **CheckIn** (server): subject (spot/meet), userID, at, expiresAt (90 min), distanceM.
- **Meet** (server): series/one-off, organizer, spotID, schedule, type, noise, shutdownFrequency, status (on/dead/moved/cancelled), lastConfirmed, movedTo chain.
- **Crew**, **Report** (type, location, at, reporter, confirms, clears, expiresAt by type), **EnforcementGrade** (road, 30-day score, noise field, CHP hotspot flag).

## 4. Refactor flags in the current code

1. **MapScreen does everything** (480 lines: cameras, trip, nav, flyover, layers). Phase 1 splits it: Drive map, `CameraLayer` map content, `CamerasScreen`.
2. **Records lack the sync seam.** `TripRecord`, `Vehicle`, `OdometerReading` get `createdAt`/`updatedAt`/`syncState` in phase 1 (old files still load). `HistoryStore` moves onto `RecordStore` in phase 3 when `Run` replaces `TripRecord`. Deletes are hard deletes; sync needs tombstones (`pendingDelete`).
3. **Trip path is too coarse** for telemetry (a point every 30 m, no speed/g). Phase 7 needs 1 Hz+ samples.
4. **Vehicle types**: bicycle and aircraft don't serve this audience ("if it serves commuters better than car guys, cut it"). Keep car and motorcycle; hide the other two unless you want them kept.
5. **Navigation is street-level** (MKRoute steps). Corner-level calls, multi-waypoint templates and "reroute back to the missed waypoint" need our own route model and curvature from geometry. Phase 3 rework; MKDirections stays as the leg router.
6. **Road geometry source.** OSM via Overpass is banned on your connection and blocked from the cloud build. Phase 2 plan: derive each road's line from Apple routing between known endpoints (cached on device), with an OSM build script as the upgrade path when a mirror works from your PC.
7. **Singletons** (`CameraStore.shared`, `HistoryStore.shared`, `AppModel.shared`). Fine for now; move to environment injection as stores multiply.
8. **"No runtime network" is baked in** (bundled JSON only). Phase 2+ needs fetch-and-cache with last-good fallback so no screen blanks offline.
9. **Battery**: location runs at best accuracy for the whole trip. Pause when stationary and drop to low power under 15 mph (phase 3/7).
10. **CI and UI tests assume the camera map is the home screen.** Phase 1 moves them to the Cameras screen (launch argument `-SWCameras YES`).
11. **Free-tier limits** (one car, one saved route, three runs) need a single `Entitlements` gate; not present yet (phase 9, but the seam is one flag).

## 5. Status (2026-12-09, overnight)

- Phase 1 shipped: five tabs, Drive map ("Where to?" and bookmarks on top, layers/cameras/history/Start at the bottom), cameras as a layer, Cameras screen, dark dash theme with night dim, store seam on bookmarks, routes, runs and history records.
- Phase 2 shipped: 22 roads, corner finder (numbered corners, pace-note grades, tightening), technical and car-punishment scores computed in `RoadScoring`, cyclist-weighted best time, clean-run odds, road index (map + 5 sorts) and road detail (corner map, segments, surface/hazards with age and confidence, bail-outs with live gas/tow lookup, camera sites).
- Road lines: 18 of 22 bundled (Apple Maps routing trimmed to each road). Redwood Gulch, Sierra and China Grade need endpoints checked in a car; Hicks derives on device. Elevation comes from Open-Meteo when online and is cached.
- Found and fixed: MKRoute step text describes the maneuver at the END of its polyline, so turn prompts were placed one step early. Seed coordinates for Alice's look wrong (it's at Skylonda, ~37.386, -122.264).
- CI: the camera-drive test failed after 7 AM UTC because school-zone alerts were counted as camera alerts; fixed.
