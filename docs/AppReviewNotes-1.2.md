# App Review notes for version 1.2 (draft)

Same text as `reviewNotes` in `docs/app-store/listing-1.2.json`. Not in App Store Connect. 4,000-byte limit.

```text
NEW IN 1.2
1. US backroads: Twisties > Roads near you by mood. Lists roads near the user anywhere in the US. Five per mood free. Premium shows all and can search another place. Most are found by computer from US government maps, marked "Estimated from map data".
2. Watch replay: on a recorded drive's page (Drives > All drives). Free, and only on the phone.
3. Weather on a drive's page, from the National Weather Service. The phone sends the time and a place within about 2 miles, with no account.
4. Weekly recap: Garage > Weekly recap. Reminder on Sundays at 6 PM, with an off switch.
5. Garage > person button > Car screens: a Live Activity and a widget (Bay Area roads only) that iOS 26 shows in CarPlay, and a view-only drive view for HDMI or AirPlay. There is no CarPlay app or entitlement.

ALSO
- Twisties > Custom drives and course records: pin a drive, then Publish. Courses rank the smoothest run, never speed or time. Free accounts publish 3.
- Garage > Leaderboard: opt in. Ranks weekly smoothness and miles. My drives has private stats that stay on the phone.
- Garage > Clubs and convoy: shows how far ahead or behind members are, not speeds.
- Drive > Map layers > Traffic signs and lights: off by default. Many are missing.

NO LOGIN NEEDED
The app opens without an account. It creates one with no name or email the first time it needs the server, such as loading roads near you. Community features then ask for a handle and agreement to the community rules. Garage > person button > Account has an optional email and Delete account.

WHAT IT DOES
CurveCrew finds scenic US roads, gives directions, speaks an alert before San Jose's 33 fixed speed safety cameras, lists car meets and records drives. Alerts help drivers slow to the posted limit. The app is not for racing: nothing ranks speed or time.

HOW TO TEST
- Drive tab: tap "Where to?", enter "Alum Rock Ave, San Jose", then Preview drive or Start.
- Camera list: Garage > person button > Cameras. Alerts need a moving device near a camera.
- Meets: check-in only works at the meet.
- Bike tab: unofficial trails are labeled.

PREMIUM
Garage > person button > CurveCrew Premium shows three subscriptions in one group and a lifetime non-consumable, with Restore purchases, Terms and Privacy policy. Locked features open the same page.
With a test purchase, the page also has "Show the free version", which only hides Premium on that phone. Restore purchases or reopening the app turns it back on. App Store customers don't see it.
OBD-II link (Garage): tap "Try the demo adapter" to test without hardware.

BACKGROUND MODES
Location: alerts, directions and recording with the screen off. "Always" is only for automatic recording. Audio: spoken alerts and directions. Fetch: closures on watched roads.

USER CONTENT
Users agree to rules with no tolerance for objectionable content or abusive users. A word filter checks text before it is saved, including drive names and notes, handles and cars. Posts, comments, published drives and names on leaderboards can be reported and their authors blocked. Content reported by several people is hidden automatically, and we review reports within 24 hours. Contact: support@curvecrew.com

AI
Car spotting and Describe your drive can send a photo or question to Claude by Anthropic, after asking permission. Turn it off in Garage > person button > Privacy.

CRASH ALERT
Off by default. After a detected crash the user has 30 seconds to cancel, then the app contacts the person they chose, or opens a ready-to-send message if automatic texting is unavailable. It does not call 911 and says so. Garage > person button > Crash detection and SOS > "Test the alert" sends nothing.
```
