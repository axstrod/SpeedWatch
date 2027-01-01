# CurveCrew 1.3: App Store page

Checked against claude/project-thread-jhs5c4 a8d0dad on 2027-01-01. John approved submitting 1.3 the same day, with the photo feed hidden.

## App privacy answers: add two

The App Store page showed eleven types on 2027-01-01: Precise Location, Coarse Location, Email Address, Phone Number, Photos or Videos, Other User Content, User ID, Device ID, Fitness, Purchase History, Other Usage Data. They stay. 1.3 adds two, each used for App Functionality only, linked to the user, not used for tracking:

- **Emails or Text Messages**, because friends and convoys can message each other through our server. Apple says to declare in-app private messaging under this type.
- **Contacts**, because our server keeps who is friends with whom. Apple's definition includes a social graph. The app never reads the phone's address book.

Already covered: photos checked by AI before others see them (Photos or Videos, Other User Content), posted drives with speed (Precise Location, Other User Content, Other Usage Data), bios and comments (Other User Content), likes (Other Usage Data). Not collected, because they stay on the phone: Sim drives, 3D car files, own road videos, tolls, trails, replays, age.

Definitions: https://developer.apple.com/app-store/app-privacy-details/

The app's PrivacyInfo.xcprivacy needs the same two types.

## Age rating: no change, 13+

User-generated content, social media, messaging and chat, location sharing and age assurance are already yes, and contests are frequent. "Social media disabled for users under 13" stays no: Apple wants its age-range check before those features for everyone, and the app asks Apple only where the law calls for it.

## What's New (1,502 of 4,000)

```
New in 1.3

PROFILES, FRIENDS AND MESSAGES
Tap any handle to see that driver's profile, add them as a friend or message them. Convoys have a group chat, and you can like and comment on meets. Typing is off while you're moving.

POST A DRIVE
Put one of your drives on your profile, for everyone or only friends. The app leaves out the start, the end and the area around places you often park. You choose whether to show your speed, and the app asks before every post. Speed is never ranked.

CONVOY INVITE LINKS
Send friends a link to join your convoy. You choose how long it works, and you can turn it off any time.

BIKE TRAILS ACROSS CALIFORNIA
Over 7,000 mountain bike and dirt bike trails, plus bike parks. Browse the map and list for free. Premium ranks them by switchbacks, steepness, descent and difficulty.

YOUR CAR IN 3D
Add a 3D model file of your car, paint it and look around it in front of real places. The app can help you find a free model on Sketchfab.

MORE REALISTIC REPLAYS
Replays swing into corners and dip under braking, with road and wind sound, rain and night.

SIM DRIVES
See your Assetto Corsa driving from your PC live, replay every lap, and keep gameplay videos from any racing game.

YOUR OWN ROAD VIDEOS
Add your own clip to a road and watch it before you go. It stays on your iPhone.

FASTRAK TOLLS
Turn on a map layer with California's toll bridges, express lanes and toll roads. Express lane prices aren't live.

Obey posted limits, gates and signs. Smooth beats fast.
```

## Promotional text (147 of 170)

```
New: profiles, friends and messages. Share a convoy with a link, find bike trails across California, and put your own car in 3D. Free for everyone.
```

## Description (3,772 of 4,000)

```
CurveCrew is a driving app for people who take the long way home. Find backroads near you anywhere in the US, get warned about San José's speed cameras, and drive together with friends.

FREE FOR EVERYONE

Camera alerts
• Spoken alerts for San José's 33 speed safety cameras, only in the direction a camera enforces
• San José red-light cameras and school zones too
• Police, cyclist, crash and hazard reports from other drivers

Roads worth driving
• Five backroads near you for every mood: twisty, coast, mountain views and more
• Make your own drive with pins and spoken directions, and publish your first 3
• Course records go to the smoothest run, never the fastest
• Add your own preview video to a road

Friends, convoys and meets
• Profiles, friends and messages
• Post a drive to your profile. You choose who sees it and whether it shows your speed.
• Convoys on one live map, with a group chat and invite links
• Bay Area meets: cars and coffee, track days, drift days, autocross and shows
• Leaderboard for the smoothest drivers and the most miles. Off until you join.

Navigation
• Turn-by-turn directions with standard, satellite and hybrid maps
• Speed, limit and the next camera on your Lock Screen
• Optional map layers: US stop signs and traffic lights (many are missing) and California FasTrak tolls
• On iOS 26, a drive card and a Bay Area road widget in CarPlay

Your garage and drives
• Record drives by hand or automatically, with a heatmap and a business mileage log
• Stats for each drive: speed, hard braking, smoothness and weather
• Watch replay: play a drive back in 3D with sound, rain and night
• A weekly recap
• Your car in 3D from your own model file
• Sim drives: gameplay videos and live Assetto Corsa data from your PC

Bike trails
• Over 7,000 mountain and dirt bike trails across California, plus bike parks

CURVECREW PREMIUM (OPTIONAL PURCHASE)
• Every road on our list by mood, near you or anywhere in the US, and the best ones for your car
• More custom drives to save and publish
• Describe your drive: up to 60 AI answers every 30 days
• What kind of drive?: measured roads for your mood
• Cornering coach and Apex coach
• Road trip planner for California
• OBD-II link: live engine readings from a compatible Bluetooth LE adapter, sold separately
• Ghost: replay your last drive on the same trip
• Trail rankings by switchbacks, steepness, descent and difficulty, the full UC Santa Cruz list and a ride coach

PRIVACY
Your drives, cars and parking spots stay on your iPhone unless you choose to share something. Weather lookups send a drive's time and rough area to the National Weather Service. No ads. No tracking across other apps. AI features ask before they send anything.

GOOD TO KNOW
• Community features are for ages 13 and up.
• Speed camera alerts cover San José only. Meets cover the Bay Area.
• Most roads are found by computer from map data, not driven or checked.
• Data can be wrong or out of date. Posted signs and laws come first.
• CurveCrew is not for racing on public roads. Leaderboards never rank speed or time.
• Background location can reduce battery life.

SUBSCRIPTIONS
Premium is $2.99 a week, $4.99 a month or $49.99 a year, or $99.99 once for lifetime (US prices). Weekly, monthly and yearly plans are charged to your Apple Account and renew automatically unless you cancel at least 24 hours before the period ends. Manage or cancel in your Apple Account settings. There is no free trial.

Terms: https://curvecrew.com/terms
Apple's standard license agreement: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy policy: https://curvecrew.com/privacy

CurveCrew is independent. It is not affiliated with the City of San José, FasTrak, Sketchfab, any game maker or any agency.
```

## Notes for Apple's reviewer (3,767 of 4,000 bytes)

```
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

## Before 1.3 is sent

- The build includes the hidden photo feed (claude/project-thread-netxlf dbc3b52 or later) and the two new types in PrivacyInfo.xcprivacy.
- Sim drives hadn't been tried with the real game when this was written. If it fails, remove its three mentions (What's New, description, reviewer note 6).
- The website's 1.3 privacy page and /join page must be live before 1.3 goes on sale.
