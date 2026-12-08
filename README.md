# SpeedWatch

iOS 17+ SwiftUI app that shows San Jose's speed-safety cameras as directional enforcement zones and alerts the driver on approach. MapKit only, no third-party dependencies, no API keys.

## Status

Part 1 (data pipeline, project scaffold, model layer). The app runs to an empty screen and prints the camera count.

`SpeedWatch/Resources/cameras.json` holds the 33 cameras from the City of San Jose DOT, each with one 240 m enforcement zone per direction of travel snapped to OpenStreetMap roads. Speed limits come from OpenStreetMap `maxspeed` (step 1.4); 20 of 33 cameras have one, the rest are null.

## Layout

```
SpeedWatch.xcodeproj
SpeedWatch/
  SpeedWatchApp.swift
  Info.plist              location strings + UIBackgroundModes=location
  Models/Camera.swift
  Models/Zone.swift
  Data/CameraStore.swift
  Resources/cameras.json
tools/build_cameras.py
.github/workflows/ios-build.yml   macOS CI: build + launch in Simulator
```

The project uses Xcode 16 folder-synchronized groups, so new files under `SpeedWatch/` are picked up automatically. MapKit on Apple platforms needs no key, and its attribution is shown automatically.
