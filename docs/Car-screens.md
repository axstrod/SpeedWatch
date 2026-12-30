# Car screens

Three ways CurveCrew shows up in a car without being a CarPlay app (that needs Apple's approval).

| | Where | Needs |
|---|---|---|
| Drive card | CarPlay Dashboard | iOS 26, "Speed on the lock screen" on |
| "Good road nearby" widget | Next to the CarPlay Dashboard | iOS 26, location allowed for the widget |
| Big drive view | Any screen on an HDMI adapter or AirPlay | CurveCrew open, phone unlocked |

All three are view only.

## First test in a car

Set up while parked.

1. Install the TestFlight build and open CurveCrew once. Location: Always.
2. Home Screen: add the "Good road nearby" widget once and allow location for it.
3. Plug the iPhone into the car and wait for CarPlay.
4. iPhone Settings > General > CarPlay > the car > Widgets: add CurveCrew.
5. In CurveCrew, start a drive on the phone, then look at the CarPlay Dashboard (split screen).
6. Then try it hands-free: Shortcuts > Automation > CarPlay > Connects > Run Immediately > "Start a drive in the car". Unplug and plug in again.

Check: the card appears, speed changes, a turn shows its distance, the card goes away when the drive ends.

## Before release

- Privacy page, Location: say the widget uses location on the phone and doesn't send it.
- App Store text and reviewer notes: mention the card, widget and connected-screen view; they need no CarPlay entitlement.
- After changing Bay Area roads: `python3 tools/build_widget_roads.py`.
