# App Review notes for version 1.3

Same text as `reviewNotes` in `docs/app-store/listing-1.3.json`. 4,000-byte limit.

```text
NEW IN 1.3
1. Profiles, friends, messages: Social tab > people button, or tap any handle. Only friends, or people in the same running convoy, can message. Text only. Needs two accounts.
2. Posted drives: Social > Roads, or a drive's page > Post to my profile. Optional. The user picks who sees it and whether it shows speed and top speed. A notice before every post says what others will see. The start, end and often-parked areas are cut out. Speed is never ranked, and the page says it's not a target. Needs a recorded drive of a few miles.
3. Convoy invites: Garage > Clubs and convoy. The link opens curvecrew.com/join. Live position is shared only after the person taps Join.
4. Bike tab: California trails from public map data. Trails that ban bikes are left out.
5. 3D car: Garage > a car > Add a 3D model. A sample car shows without a file. Files stay on the phone.
6. Sim drives: Garage > Sim drives > Try a demo drive shows it without the game. Local Network is used only to find the user's own PC after they tap Connect.
7. Road page > Add your own preview video: stays on the phone.
8. Drive > Map layers > FasTrak tolls: off by default.
The code also has a public photo feed for a later version. It is switched off, and no screen opens it.

AGES
The app uses the Declared Age Range API where the law calls for it, or asks the birth year once. Under 13: no community, AI or Premium purchase. 13 to 17: posted drives go to friends only, friend requests only from people in their clubs or convoys, no public convoys, no posting a meet.

NO LOGIN NEEDED
The app opens without an account. It creates one with no name or email the first time it needs the server, such as loading roads near you. Community features then ask for a handle and agreement to the community rules. Delete account: Garage > person button > Account.

WHAT IT DOES
CurveCrew finds scenic US roads, gives directions, speaks an alert before San Jose's 33 speed safety cameras so drivers slow to the limit, lists car meets and records drives. It is not for racing: nothing ranks speed or time.

HOW TO TEST
- Drive tab: tap "Where to?", enter "Alum Rock Ave, San Jose", then Preview drive or Start.
- Camera list: Garage > person button > Cameras. Alerts need a moving device near a camera.
- Meets (Social tab): check-in only works at the meet.

PREMIUM
Garage > person button > CurveCrew Premium has three subscriptions, a lifetime purchase, Restore purchases, Terms and Privacy policy.
With a test purchase, "Show the free version" hides Premium on that phone until Restore purchases or reopening the app. App Store customers don't see it.
OBD-II link (Garage): tap "Try the demo adapter" to test without hardware.

BACKGROUND MODES
Location: alerts, directions and recording with the screen off. "Always" is only for automatic recording. Audio: spoken alerts and directions. Fetch: closures on watched roads.

USER CONTENT
Rules allow no objectionable content or abusive users. A word filter checks text, messages included. Profiles, messages, drives, comments and photos can be reported, and people blocked. Content reported by several people is hidden automatically. We review reports within 24 hours. Contact: support@curvecrew.com

AI
Car spotting, Describe your drive and the check on photos posted to a road or photo spot send a photo, caption or question to Claude by Anthropic, after asking permission. For the photo check, the user can choose a person instead. Off switch: Garage > person button > Privacy.

CRASH ALERT
Off by default. After a detected crash the user has 30 seconds to cancel, then the app contacts the person they chose, or opens a ready-to-send message. It does not call 911. Garage > person button > Crash detection and SOS > "Test the alert" sends nothing.
```
