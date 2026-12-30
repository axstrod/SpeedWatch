# App Review notes for version 1.2 (draft)

Same text as `reviewNotes` in `docs/app-store/listing-1.2.json`. Covers everything since 1.0, because 1.1 is skipped. Not in App Store Connect. 4,000-byte limit.

```text
NEW SINCE 1.0 (1.1 was not released)
1. US backroads: Twisties > Roads near you by mood. Five per mood free. Premium shows all and can search another place. Most are found by computer from US government maps, marked "Estimated from map data".
2. Custom drives: Twisties > Custom drives and course records > Make a drive. Tap 2 or more pins along a winding road, Save, then Drive it or Publish (1 to 150 miles, 3 corners). The user must confirm every pin is a public place. Others see the pins and the author's handle. Free accounts keep 3 and publish 3.
3. Course records rank the smoothest run. Speed and time are never sent or ranked. Runs with a speed limit warning or over 90 mph don't count.
4. Garage > Leaderboard: off until the user joins. Ranks weekly smoothness, and miles.
5. Driving stats: Leaderboard > My drives, and each drive's page. Private, and stay on the phone. Empty until a drive is recorded.
6. A drive's page also has Watch replay (free) and weather from the National Weather Service. The phone sends it the time and places within about 2 miles, with no account.
7. Garage > Weekly recap: Sunday reminder, with an off switch.
8. Garage > Clubs and convoy: shows how far ahead or behind members are, not speeds. Needs two moving phones.
9. Drive > Map layers > Traffic signs and lights: off by default. Many are missing.
10. Garage > person button > Car screens: a Live Activity and a widget (Bay Area roads only) that iOS 26 shows in CarPlay, and a view-only drive view for HDMI or AirPlay. There is no CarPlay app or entitlement.

NO LOGIN NEEDED
The app opens without an account. It creates one with no name or email the first time it needs the server, such as loading roads near you. Community features then ask for a handle and agreement to the community rules. Garage > person button > Account has an optional email and Delete account.

WHAT IT DOES
CurveCrew finds scenic US roads, gives directions, speaks an alert before San Jose's 33 speed safety cameras so drivers slow to the limit, lists car meets and records drives. It is not for racing: nothing ranks speed or time.

HOW TO TEST
- Drive tab: tap "Where to?", enter "Alum Rock Ave, San Jose", then Preview drive or Start.
- Camera list: Garage > person button > Cameras. Alerts need a moving device near a camera.
- Meets: check-in only works at the meet.
- Bike tab: unofficial trails are labeled.

PREMIUM
Garage > person button > CurveCrew Premium shows three subscriptions in one group and a lifetime non-consumable, with Restore purchases, Terms and Privacy policy. Locked features open the same page.
With a test purchase, "Show the free version" hides Premium on that phone until Restore purchases or reopening the app. App Store customers don't see it.
OBD-II link (Garage): tap "Try the demo adapter" to test without hardware.

BACKGROUND MODES
Location: alerts, directions and recording with the screen off. "Always" is only for automatic recording. Audio: spoken alerts and directions. Fetch: closures on watched roads.

USER CONTENT
Rules allow no objectionable content or abusive users. A word filter checks text before it is saved, including drive names and notes, handles and cars. Posts, comments, published drives and leaderboard names can be reported and their authors blocked. Content reported by several people is hidden automatically. We review reports within 24 hours. Contact: support@curvecrew.com

AI
Car spotting and Describe your drive send a photo or question to Claude by Anthropic, after asking permission. Off switch: Garage > person button > Privacy.

CRASH ALERT
Off by default. After a detected crash the user has 30 seconds to cancel, then the app contacts the person they chose, or opens a ready-to-send message if automatic texting is unavailable. It does not call 911 and says so. Garage > person button > Crash detection and SOS > "Test the alert" sends nothing.
```
