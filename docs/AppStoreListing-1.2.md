# CurveCrew 1.2: App Store page draft

Draft for the update after 1.1. Nothing here is in App Store Connect, and versions 1.0 and 1.1 are unchanged.

## App privacy answers: add Coarse Location

Version 1.2 needs one new answer: **Coarse Location**. The other ten types stay as they are.

The reason is the backroads list, not the weather. To list roads near the driver, our server records which map squares an account asked for, each about 60 miles across, and keeps them for up to 30 days to stop the list being copied. Apple calls that Coarse Location, and only Precise Location is declared today.

| New in 1.2 | Where data goes | Privacy answer |
| --- | --- | --- |
| Backroads across the US | Our server keeps the map squares, linked to the account, for up to 30 days | **Add Coarse Location** |
| Backroads across the US | Our server keeps a scrambled network address with them | Device ID, already declared |
| Weather on drives | The phone sends the National Weather Service a drive's time and one to three places, rounded to within about 2 miles, with no account | None needed |
| Watch replay, weekly recap, car screens | Nothing is sent to our server | None needed |

The weather lookup isn't collection under [Apple's definitions](https://developer.apple.com/app-store/app-privacy-details/). Nothing reaches our server, and the National Weather Service isn't a "third-party partner", which Apple limits to vendors whose code is in the app. The privacy page still has to mention it.

What to enter, before 1.2 goes to Apple:

1. Open CurveCrew in App Store Connect and click App Privacy in the sidebar.
2. Next to Data Types, click Edit. Tick Coarse Location, leave everything else as it is, and click Save.
3. Click Coarse Location and answer: used for App Functionality only, linked to the user's identity, not used for tracking. Click Save.
4. Click Publish at the top right.

These are [Apple's steps](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/).

## What's New

1,094 of 4,000 characters.

```
New in 1.2

BACKROADS ACROSS THE US
Pick a mood and see backroads near you, wherever you are in the US. Most are found and rated by computer from government map data, so they are marked as estimates. Everyone gets five roads per mood. Premium shows the whole list and lets you search any place in the US.

WATCH REPLAY
Play a recorded drive back on the map with its real speed and stops. Watch the whole route, follow the car or see it from above, at up to 60 times the speed. It's free for everyone.

WEATHER ON YOUR DRIVES
Each new drive shows the temperature, sky and wind at the time, from the nearest National Weather Service station.

WEEKLY RECAP
On Sundays, see how smooth your week was, your best drive, new roads you drove and one thing to work on. You can turn the reminder off.

CAR SCREENS
On iOS 26, a running drive shows your speed, next turn and cameras on the CarPlay Dashboard, and a widget shows a good road nearby. You can also show a large drive view on a screen connected by HDMI or AirPlay. Set it up while parked.

Obey posted limits, gates and signs. Smooth beats fast.
```

## Promotional text

152 of 170 characters.

```
New: backroads near you anywhere in the US, sorted by mood. Replay your drives on the map with the weather you had, and get a weekly recap every Sunday.
```

## Description

3,995 of 4,000 characters. New: US backroads, Watch replay, weather, weekly recap and CarPlay. A few 1.1 lines are shorter to make room.

```
CurveCrew is a driving app for people who take the long way home. It finds backroads near you anywhere in the US, warns you about San José's speed cameras, and shows you where the Bay Area meet is.

FREE FOR EVERYONE

Camera alerts
• Spoken alerts for San José's 33 speed safety cameras, only when you're driving in the direction a camera enforces
• Alerts for San José red-light cameras and school zones too
• Police, cyclist, crash and hazard reports from other drivers

Roads worth driving
• Five backroads near you for every mood: twisty, coast, mountain views, least traffic and more
• Corners, climb and current conditions on measured roads

Custom drives and course records
• Drop pins on the map to make your own drive with spoken directions
• Publish a drive for others to try. Your first 3 are free, and driving other people's always is.
• The course record goes to the smoothest run, never the fastest

Navigation
• Turn-by-turn directions with standard, satellite and hybrid maps
• A 3D preview of your route before you leave
• Speed, limit and the next camera on your Lock Screen
• Optional map layer of US stop signs and traffic lights. Many are missing.
• On iOS 26, a drive card and a nearby road widget in CarPlay

Meets
• Cars and coffee, track days, drift days, autocross and shows
• Live status from people who are there
• Clubs with private routes
• Convoys that show your group on one map and how far ahead or behind each friend is

Leaderboard
• The smoothest drivers, with a fresh ranking every Monday, and the most miles
• Off until you join

Your garage and drives
• Record drives by hand or automatically
• Miles, routes and a heatmap, stored on your iPhone
• Private stats for each drive: speed, hard braking, hard corners, smoothness and the weather
• Watch replay: play a drive back on the map with its real speed and stops
• A weekly recap on Sundays
• A business mileage log you can export
• Build sheets, car spotting and a photo studio

CURVECREW PREMIUM (OPTIONAL PURCHASE)
• All roads by mood: every road on our list, near you or any US place you search for, and the best ones for your car
• More custom drives: save more than 3 of your own, and publish more after your first 3
• Describe your drive: say what you want and get roads that fit, with up to 60 AI answers every 30 days
• What kind of drive?: pick a mood and get measured roads near you
• Cornering coach and Apex coach: feedback on smooth, clean corners
• Road trip planner for California
• OBD-II link: live engine readings from a compatible Bluetooth LE adapter, sold separately
• Ghost: replay your last drive on the same trip
• UC Santa Cruz area bike trail rankings, the full trail list and a ride coach

PRIVACY
Your drives, cars and parking spots stay on your iPhone unless you choose to share something. Weather lookups send a drive's time and rough area to the National Weather Service. No ads. No tracking across other apps. AI features ask before they send anything.

GOOD TO KNOW
• Speed camera alerts cover San José only. Meets cover the Bay Area.
• Most roads are found by computer from map data, not driven or checked.
• Data can be wrong or out of date. Posted signs and laws always come first.
• CurveCrew is not for racing on public roads. Leaderboards rank smoothness or miles, never speed or time.
• Background location can reduce battery life.

SUBSCRIPTIONS
Premium is $2.99 a week, $4.99 a month or $49.99 a year, or $99.99 once for lifetime. These are US prices. Weekly, monthly and yearly plans are charged to your Apple Account and renew automatically unless you cancel at least 24 hours before the period ends. Manage or cancel in your Apple Account settings. There is no free trial.

Terms: https://curvecrew.com/terms
Apple's standard license agreement: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy policy: https://curvecrew.com/privacy

CurveCrew is an independent app and is not affiliated with the City of San José or any other agency.
```

## Notes for Apple's reviewer

3,595 of 4,000 bytes.

```
NEW IN 1.2
1. US backroads: Twisties > Roads near you by mood. Lists roads near the user anywhere in the US. Five per mood free. Premium shows all and can search another place. Most are found by computer from US government maps, marked "Estimated from map data".
2. Watch replay: on a recorded drive's page (Drives > All drives). Free, and only on the phone.
3. Weather on a drive's page, from the National Weather Service. The phone sends the time and a place within about 2 miles, with no account.
4. Weekly recap: Garage > Weekly recap. Reminder on Sundays at 6 PM, with an off switch.
5. Garage > person button > Car screens: a Live Activity and widget that iOS 26 shows in CarPlay, and a view-only drive view for HDMI or AirPlay. There is no CarPlay app or entitlement.

ALSO
- Twisties > Custom drives and course records: pin a drive, then Publish. Courses rank the smoothest run, never speed or time. Free accounts publish 3.
- Garage > Leaderboard: opt in. Ranks weekly smoothness and miles. My drives has private stats that stay on the phone.
- Garage > Clubs and convoy: shows how far ahead or behind members are, not speeds.
- Drive > Map layers > Traffic signs and lights: off by default. Many are missing.

NO LOGIN NEEDED
The app opens without an account. The first community action creates one automatically and asks for a handle and agreement to the community rules. Garage > person button > Account has an optional email and Delete account.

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

## What stays the same

Name, subtitle, keywords, categories, links, prices, screenshots and age rating. Watch replay is free, and Ghost during a live drive stays Premium. Never use a screenshot of the US road list, because that list is private.

## To do before 1.2 goes to Apple

- Add Coarse Location to the app's own privacy file (PrivacyInfo.xcprivacy), so it matches the new answer.
- Mention the map squares in the app's privacy text (Garage > person button > Privacy). It covers the weather lookup but not the squares.
- Update "All roads by mood" on the Premium page. It still says over 100 Bay Area roads.
- Deploy the new road-finder function, so Describe your drive covers the whole US.
- The car screens have never been tried in a real car. If they fail or drop out, remove the CarPlay line, the Car screens section in What's New and note 5 for the reviewer.
- Privacy page: map squares, weather lookup and the CarPlay widget.
- This draft builds on the 1.1 text. Check both against the final builds.
