# Beat-the-competition batch (Dec 16, 2026)

Everything John picked, in his order: CarPlay, offline maps, share cards and
videos, smoothness leaderboards, crash SOS; then OBD-II, badges and season
challenges, clubs and convoy; last, Apple Watch.

## What's in the app

| Feature | Where | Works on the sideloaded build? |
|---|---|---|
| Offline mountain maps | Twisties › any route › "Download offline map". You › Offline maps lists them. Every route you open with signal is also saved, so it arms in a dead zone. | Yes |
| Story card + video | Run summary › Story card (1080×1920 image) and Make video (8 s, the route drawing itself, corner dots by smoothness). Both show time and top speed with a disclaimer: they aren't a target, it's not a race, drive within your limits and the road conditions. | Yes |
| Smoothness leaderboards | Twisties › route briefing › "Smoothest drivers" (this season / all time). Runs post automatically; toggle in You. | After migration 0007 |
| Crash detection + SOS | You › Crash detection and SOS. Hard impact (4 g+) at 20 mph+ followed by a stop → alarm, 30 s countdown, then a text to your contact. | Alarm and one-tap Messages: yes. Automatic text: after the `sos` function + Twilio |
| CarPlay | Car screen: map with cameras and your speed, camera alerts as banners, Twisties list (guides you to the start), nearby cameras. | Needs Apple's CarPlay entitlement (paid account) |
| OBD-II link | Garage › OBD-II link. BLE ELM327 adapters (Vgate iCar Pro BLE, OBDLink CX, Veepeak BLE+). RPM, throttle, boost and coolant live; RPM/throttle/boost charted on every run summary. "Try the demo adapter" works without hardware. | Yes |
| Badges + season challenges | Garage › Badges and season challenges. 10 badges + 4 challenges per season (Winter 2026–27 now). None reward speed. | Yes |
| Clubs + convoy | Garage › Clubs and convoy. Invite codes, private routes ("Add to my routes"), convoy map with everyone's live position. | After migration 0008 |
| Apple Watch | Separate watchOS app: haptic taps for cameras (stronger when over the limit) and corners (left = two taps, right = rising tap), speed vs limit, lap timer that starts/stops with runs. | Needs the paid account to install on a watch |

## Morning steps for John (Supabase, about 5 minutes)

1. Supabase › SQL Editor › New query: paste `supabase/migrations/0007_leaderboards_sos.sql`, Run.
2. New query: paste `supabase/migrations/0008_clubs_convoy.sql`, Run.
3. Optional, for automatic SOS texts: Edge Functions › Deploy new function named `sos`, paste
   `supabase/functions/sos/index.ts`. Then add secrets `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`,
   `TWILIO_FROM` from a Twilio account (about $1/month for a number plus ~1¢ per text). Until then
   the app shows a one-tap "Text your contact" button instead.

## Needs the paid Apple Developer account ($99/yr)

- CarPlay: request the CarPlay Navigation entitlement at developer.apple.com/contact/carplay,
  then add `docs/CarPlay.entitlements` to the app target's signing.
- Apple Watch: the watch app builds in CI as its own target (`SpeedWatchWatch`). It isn't embedded in
  the sideload IPA, because a free Apple ID can't sign a second app ID for it and Sideloadly could fail.
  With the paid account it gets embedded and ships through TestFlight.

## Safety and App Store notes

- Leaderboards rank smoothness only. No times, speeds or positions leave the phone; a run with any
  speed alert is refused by the server.
- Convoy positions are visible only to that convoy, hidden after 2 minutes, deleted when it ends.
- Crash detection says plainly that it doesn't replace Apple's Crash Detection or 911.
