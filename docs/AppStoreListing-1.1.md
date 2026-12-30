# CurveCrew 1.1: App Store page draft

**Not used.** John chose on 2026-12-30 to skip 1.1 on the App Store. Use `docs/AppStoreListing-1.2.md`, which covers these features too.

Draft for the first update. Nothing here is in App Store Connect, and version 1.0, which is with Apple, is unchanged.

## App privacy answers: no change

Apple's App Privacy answers don't need to change for 1.1. There is nothing to enter. Every new piece of data fits one of the ten types already declared, with the same answers: linked to the user, not used for tracking, App Functionality only.

| New in 1.1 | What our server gets | Apple's type (already declared) |
| --- | --- | --- |
| Opening Custom drives | The phone's position, to find drives nearby. Used once, not stored | Precise Location |
| Publishing a drive | Road and pins | Precise Location |
| Publishing a drive | Name and note | Other User Content |
| Publishing a drive | Length, corners, usual driving time, number of drives published | Other Usage Data |
| Course records | Best smoothness, number of runs, dates of the best and latest runs | Other Usage Data |
| Leaderboard, after joining | Weekly miles, driving time, number of drives, average smoothness | Other Usage Data |
| Names on both boards | Handle; car | User ID; Other User Content |
| Convoy gaps | Nothing new. Worked out on the phone from positions convoys already share | Precise Location |

Private driving stats and the traffic signs layer send nothing. They use drives and sign data saved on the phone, and Apple only counts data that leaves it.

Road and pins are chosen by the user, so they may not count as location under Apple's wording. Precise Location is the cautious answer and is already declared. Gameplay Content doesn't fit, because CurveCrew isn't a game. The types come from [Apple's definitions](https://developer.apple.com/app-store/app-privacy-details/) and were checked against the 1.1 code.

## What's New

1,639 of 4,000 characters.

```
New in 1.1

CUSTOM DRIVES
Drop two or more pins on the map and CurveCrew finds the road between them. Save the drive, follow spoken directions along it, or publish it so others can try it. Everyone can keep 3 saved drives and publish their first 3 for free. Premium adds more. Driving other people's published drives is always free.

COURSE RECORDS
Every published drive has a record, and it goes to the smoothest run, never the fastest. Your driving time and top speed stay on your iPhone.

LEADERBOARD
See the smoothest drivers of the week and who has driven the most miles. It's free, it's off until you join, and the smoothness ranking starts over every Monday. Find it in Garage.

YOUR DRIVING STATS
Open a drive to see your top and average speed, hard braking, hard launches, hard corners, what lowered your smoothness, and where each one happened on the map. Totals for the week, month, year and all time, plus a weekly trend, show whether you're getting smoother. Only you can see these stats, and they stay on your iPhone. Drives recorded before this update show only speed, time and smoothness. Find it all in Garage > Leaderboard > My drives.

TRAFFIC SIGNS ON THE MAP
Turn on stop signs and traffic lights across the US, plus yield signs and more in the Bay Area. Pick which ones to show in the map layers. It's free and off by default. Many signs are missing, so always follow the real ones.

CONVOYS
See how far ahead or behind each friend is, in feet and miles. CurveCrew tells you when someone drops back or stops. Friends who stop now stay on the map.

Obey posted limits and drive only on public roads. Smooth beats fast.
```

## Promotional text

151 of 170 characters.

```
New: pin your own drive, publish it and go for the smoothest run. Plus spoken alerts for San José's speed cameras, and car meets that are on right now.
```

## Description

3,941 of 4,000 characters. New: the custom drives and Leaderboard sections, the convoy, private stats and traffic signs lines, More custom drives under Premium, and two lines under Good to know.

```
CurveCrew is a driving app for people who take the long way home. It finds the good roads around the San Francisco Bay Area, warns you about speed cameras on the way, and shows you where the meet is.

FREE FOR EVERYONE

Camera alerts
• Spoken alerts for San José's 33 speed safety cameras, only when you're driving in the direction a camera enforces
• Alerts for San José red-light cameras and school zones too
• Police, cyclist, crash and hazard reports from other drivers

Roads worth driving
• Five Bay Area roads to try for every mood: twisty, coast, redwoods, wine country, mountain views, least traffic and more
• Corners, climb and current conditions on measured roads

Custom drives and course records
• Drop pins on the map to make your own drive, then follow spoken directions along it
• Publish a drive for others to try. Your first 3 are free, and driving other people's always is.
• The course record goes to the smoothest run, never the fastest

Navigation
• Turn-by-turn directions with standard, satellite and hybrid maps
• A 3D preview of your route before you leave
• Speed, limit and the next camera on your Lock Screen
• Optional map layer of US stop signs and traffic lights, plus other signs in the Bay Area. Many are missing.

Meets
• Cars and coffee, track days, drift days, autocross and shows
• Live status from people who are there, so you know if it's on before you go
• Clubs with private routes
• Convoys that show your group on one map, how far ahead or behind each friend is, and tell you when someone drops back or stops

Leaderboard
• The smoothest drivers, with a fresh ranking every Monday, and the most miles
• Off until you join, and you can leave at any time

Your garage and drives
• Record drives by hand or automatically
• Miles, routes, stats and a heatmap, stored on your iPhone
• Private stats for each drive: speed, hard braking, hard corners, smoothness and where it happened
• A business mileage log you can export
• Build sheets, car spotting and a photo studio

CURVECREW PREMIUM (OPTIONAL PURCHASE)
• All roads by mood: the full list of more than 100 Bay Area roads, and the best ones for the car in your garage
• More custom drives: save more than 3 of your own, and publish more after your first 3
• Describe your drive: say what you want and get roads that fit, with up to 60 AI answers every 30 days
• What kind of drive?: pick a mood and get measured roads near you
• Cornering coach and Apex coach: feedback on smooth, clean corners
• Road trip planner for California
• OBD-II link: live engine readings from a compatible Bluetooth LE adapter, sold separately
• Ghost: replay your last drive on the same trip
• UC Santa Cruz area bike trail rankings, the full trail list and a ride coach

PRIVACY
Your drives, cars and parking spots stay on your iPhone unless you choose to share something. No ads. No tracking across other apps. AI features ask before they send anything.

GOOD TO KNOW
• Speed camera alerts cover San José only. The road list and meets cover the Bay Area. Custom drives work outside it too.
• Data can be wrong or out of date. Posted signs and laws always come first.
• CurveCrew is not for racing on public roads. Leaderboards rank smoothness or miles, never speed or time.
• Using location in the background can reduce battery life.

SUBSCRIPTIONS
Premium is $2.99 a week, $4.99 a month or $49.99 a year, or $99.99 once for lifetime. These are US prices. Weekly, monthly and yearly plans are charged to your Apple Account and renew automatically unless you cancel at least 24 hours before the period ends. Manage or cancel in your Apple Account settings. There is no free trial.

Terms: https://curvecrew.com/terms
Apple's standard license agreement: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy policy: https://curvecrew.com/privacy

CurveCrew is an independent app and is not affiliated with the City of San José or any other agency.
```

## Notes for Apple's reviewer

3,996 of 4,000 bytes. The 1.0 notes were shortened to make room for the new features.

```
NEW IN 1.1
1. Custom drives: Twisties tab > Custom drives and course records > Make a drive. Tap 2 or more pins along a winding road, then Save. Open it and tap Drive it for directions, or Publish for a course record. Publishing needs 1 to 150 miles and 3 corners. A published drive shows its name, note, road, pins and the author's handle. Pins near places the user often parks get a warning, and the user must confirm every pin is a public place.
2. Course records rank the smoothest run. Speed and run time are never sent or ranked. A switch on each drive keeps a score off its leaderboard. Runs with a speed limit warning or over 90 mph don't count.
3. Leaderboard: Garage > Leaderboard. Free and off until the user joins. Ranks weekly smoothness, and miles driven. Leaving deletes the totals. New accounts have no score until they drive.
4. Convoys (Garage > Clubs and convoy) also show how far ahead or behind each member is, and say when one drops back or stops. No speeds are shown. Needs two moving phones.
5. Private driving stats: Garage > Leaderboard > My drives, and each drive's page. Speed, hard braking, launches and corners, smoothness and "possible missed stops", from GPS. Only the driver sees them, and they never leave the phone. Empty until a drive is recorded.
6. Drive tab > Map layers > Traffic signs and lights: free, off by default. Stop signs and lights are US-wide, others Bay Area. Many are missing.
Free accounts keep 3 saved drives and publish their first 3 free. Driving published drives is free.

NO LOGIN NEEDED
The app opens without an account. The first community action creates one automatically and asks for a handle and agreement to the community rules. Garage > person button > Account has an optional email and Delete account.

WHAT IT DOES
CurveCrew finds scenic roads, gives directions, speaks an alert before San Jose's 33 fixed speed safety cameras, lists car meets and records drives. Alerts help drivers slow to the posted limit. The app is not for racing: nothing ranks speed or time.

HOW TO TEST
- Drive tab: tap "Where to?", enter "Alum Rock Ave, San Jose", then Preview drive or Start.
- Camera list: Garage > person button > Cameras. Alerts need a moving device near a camera.
- Twisties > "Bay Area roads by mood": five roads per mood free, the full list with Premium.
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

Name, subtitle, keywords, categories, links, prices, screenshots and age rating stay as they are in 1.0. The age rating already declares frequent contests, which covers the new rankings.

## To check before 1.1 goes to Apple

- Don't claim that the app detects running a stop sign or a red light. It shows only "possible missed stops", the sign map is missing many signs, and red lights can't be detected.
- The traffic signs layer still has to pass its tests. If it drops out of 1.1, take out its three mentions: What's New, the Navigation list and note 6 for the reviewer.
- App Store Connect says CurveCrew has the rights to the third-party content it shows. Some cities in the sign data state no license, and John chose to show them with credit. Keep that in mind when confirming the answer.
- Recheck this text against the final 1.1 build, and release it together with the website's 1.1 pages.
