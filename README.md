# SpeedWatch

iOS 17+ SwiftUI app that shows San Jose's speed-safety cameras as directional enforcement zones and alerts the driver on approach. MapKit only, no third-party dependencies, no API keys.

## Status

Part 1 (data pipeline, project scaffold, model layer). The app runs to an empty screen and prints the camera count.

> **`SpeedWatch/Resources/cameras.json` is a PLACEHOLDER** with 2 fake records (plus one deliberately bad record that the loader skips). Replace it by running `python3 tools/build_cameras.py` from the repo root.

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
