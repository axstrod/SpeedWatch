# CurveCrew 1.2: App Store page draft

Draft for the first update after 1.0. Version 1.1 is being skipped on the App Store, so this page covers everything new since 1.0. Nothing here is in App Store Connect, and version 1.0 is unchanged.

## App privacy answers: add Coarse Location

Version 1.2 needs one new answer: **Coarse Location**. The ten types already declared stay as they are, and they cover the features first planned for 1.1.

The reason is the backroads list, not the weather. To list roads near the driver, our server records which map squares an account asked for, each about 60 miles across, and keeps them for about 30 days to stop the list being copied. Apple calls that Coarse Location, and only Precise Location is declared today.

| New since 1.0 | Where data goes | Privacy answer |
| --- | --- | --- |
| Backroads across the US | Our server keeps the map squares, linked to the account, for about 30 days | **Add Coarse Location** |
| Backroads across the US | Our server keeps a scrambled network address with them | Device ID, already declared |
| Weather on drives | The phone sends the National Weather Service a drive's time and one to three places, rounded to within about 2 miles, with no account | None needed |
| Watch replay, weekly recap, car screens, driving stats, traffic signs | Nothing is sent to our server | None needed |
| Custom drives | Our server uses the phone's position once to find drives nearby. If you publish, it keeps the road, pins, name, note and length | Precise Location, Other User Content and Other Usage Data, already declared |
| Course records and Leaderboard | Our server keeps smoothness, runs, miles and driving time, with a handle and car | Other Usage Data, User ID and Other User Content, already declared |
| Convoy gaps | Worked out on the phone from positions convoys already share | Precise Location, already declared |

The weather lookup isn't collection under [Apple's definitions](https://developer.apple.com/app-store/app-privacy-details/). Nothing reaches our server, and the National Weather Service isn't a "third-party partner", which Apple limits to vendors whose code is in the app. The privacy page still has to mention it.

Enter this on the day 1.2 goes to Apple, not earlier. Version 1.0 doesn't collect it, and Apple asks for answers that match the version on sale:

1. Open CurveCrew in App Store Connect and click App Privacy in the sidebar.
2. Next to Data Types, click Edit. Tick Coarse Location, leave everything else as it is, and click Save.
3. Click Coarse Location and answer: used for App Functionality only, linked to the user's identity, not used for tracking. Click Save.
4. Click Publish at the top right.

These are [Apple's steps](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/).

## What's New

2,473 of 4,000 characters.

```
New in 1.2

BACKROADS ACROSS THE US
Pick a mood and see backroads near you, wherever you are in the US. Most are found and rated by computer from government map data, so they are marked as estimates. Everyone gets five roads per mood. Premium shows the whole list and lets you search any place in the US.

CUSTOM DRIVES
Drop two or more pins on the map and CurveCrew finds the road between them. Save the drive, follow spoken directions along it, or publish it so others can try it. Everyone can keep 3 saved drives and publish their first 3 for free. Premium adds more. Driving other people's published drives is always free.

COURSE RECORDS
Every published drive has a record, and it goes to the smoothest run, never the fastest. Your driving time and top speed stay on your iPhone.

LEADERBOARD
See the smoothest drivers of the week and who has driven the most miles. It's free, it's off until you join, and the smoothness ranking starts over every Monday. Find it in Garage.

YOUR DRIVING STATS
Open a drive to see your speed, hard braking, hard corners, what lowered your smoothness, and where each one happened on the map. Totals and a weekly trend show whether you're getting smoother. Only you can see these stats, and they stay on your iPhone. Drives recorded before this update show only speed, time and smoothness.

WATCH REPLAY
Play a recorded drive back on the map with its real speed and stops. Watch the whole route, follow the car or see it from above, at up to 60 times the speed. It's free for everyone.

WEATHER ON YOUR DRIVES
Each new drive shows the temperature, sky and wind at the time, from the nearest National Weather Service station.

WEEKLY RECAP
On Sundays, see how smooth your week was, your best drive, new roads you drove and one thing to work on. You can turn the reminder off.

CONVOYS
See how far ahead or behind each friend is, in feet and miles. CurveCrew tells you when someone drops back or stops.

TRAFFIC SIGNS ON THE MAP
Turn on stop signs and traffic lights across the US, plus yield signs and more in the Bay Area. It's free and off by default. Many signs are missing, so always follow the real ones.

CAR SCREENS
On iOS 26, a running drive shows your speed, next turn and cameras on the CarPlay Dashboard, and a widget shows a good road nearby (Bay Area only for now). You can also show a large drive view on a screen connected by HDMI or AirPlay. Set it up while parked.

Obey posted limits, gates and signs. Smooth beats fast.
```

## Promotional text

152 of 170 characters.

```
New: backroads near you anywhere in the US, sorted by mood. Replay your drives on the map with the weather you had, and get a weekly recap every Sunday.
```

## Description

3,997 of 4,000 characters. It covers everything new since 1.0.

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
• On iOS 26, a drive card and a Bay Area road widget in CarPlay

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

3,889 of 4,000 bytes.

```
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

## What stays the same

Name, subtitle, keywords, categories, links, prices, screenshots and age rating. Watch replay is free, and Ghost during a live drive stays Premium. Never use a screenshot of the US road list, because that list is private.

## To do before 1.2 goes to Apple

- Confirm the build includes three fixes made on December 30 (ee95361): Coarse Location in the app's privacy file, the map squares in its privacy text, and the US wording on the Premium page.
- Deploy the new road-finder function, so Describe your drive covers the whole US.
- The car screens have never been tried in a real car. If they fail or drop out, remove the CarPlay line, the Car screens section in What's New and note 10 for the reviewer.
- Privacy page: everything drafted for 1.1, plus map squares, weather lookup and the CarPlay widget.
- Check this text against the final build.
