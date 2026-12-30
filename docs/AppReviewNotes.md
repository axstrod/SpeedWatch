# App Review notes (version 1.0)

Submitted with 1.0, so don't edit this for later versions. For 1.1 see `docs/AppStoreListing-1.1.md`, for 1.2 see `docs/AppReviewNotes-1.2.md`.

Paste into App Store Connect > version page > App Review Information > Notes (4,000-byte limit). "Sign-in required" stays off.

```text
NO LOGIN NEEDED
The app opens without an account. The first time you use a community feature, it creates an account automatically and asks you to pick a handle and agree to the community rules. No email or password is needed. Adding an email (Garage > person button > Account) is optional and only lets a user sign back in on a new phone. The same screen has Delete account.

WHAT IT DOES
CurveCrew finds scenic roads in the San Francisco Bay Area, gives directions, speaks an alert before San Jose's 33 fixed speed safety cameras, lists car meets, track days and shows, and records drives. Camera locations are public City of San Jose data. Alerts are there to help drivers slow to the posted limit. The app is not for racing: leaderboards rank smoothness only, never speed or time.

HOW TO TEST
1. Welcome pages: tap through or Skip, then allow location.
2. Drive tab: tap "Where to?", enter "Alum Rock Ave, San Jose", then tap Preview drive for a 3D preview, or Start for directions. From outside the Bay Area, distances will be long.
3. Camera list: Garage > person button > Cameras. Spoken alerts need a moving device near a camera in San Jose.
4. Twisties tab: open "Bay Area roads by mood". Without Premium, each mood shows the same five roads as a preview. Premium shows the full list.
5. Meets tab: meets and the live map. Check-in only works at the meet.
6. Bike tab: UC Santa Cruz area trails. Trails not officially open to bikes are labeled.

PREMIUM
Garage > person button > CurveCrew Premium shows all four products: weekly, monthly and yearly subscriptions in one group, and a lifetime non-consumable. The page has Restore purchases, Terms and Privacy policy. Restore purchases reads the Apple Account's current entitlements from StoreKit 2, so it doesn't ask for a password. A free user who opens a locked feature, such as "Describe the drive you want" in Twisties, sees the same page.
With a test purchase (TestFlight or App Review), the same page also has "Show the free version", so you can check what free users get after buying. It only hides Premium on that phone and never unlocks anything. Restore purchases or reopening the app turns Premium back on. Customers who bought in the App Store don't see this button.
OBD-II link (Garage) needs a Bluetooth LE adapter. With Premium, tap "Try the demo adapter" to test it without hardware.

BACKGROUND MODES
- Location: camera alerts, directions and drive recording continue with the screen off during a drive. "Always" is only needed if the user turns on automatic recording.
- Audio: spoken alerts and directions during a drive.
- Fetch: checks for closures on roads the user chose to watch.

USER CONTENT
Users can post photos, comments, meets, build sheets, trail reviews and road reports. They must agree to rules with no tolerance for objectionable content or abusive users. Text is checked by a word filter before it is saved, and slurs, threats and sexual language are refused. Posts and comments can be reported and their authors blocked from the menu or by swiping. Content reported by several people is hidden automatically, and we review reports within 24 hours. Contact: support@curvecrew.com

AI
Car spotting and Describe your drive can send a photo or question to Claude by Anthropic. The app says what is sent and asks permission the first time. It can be turned off in Garage > person button > Privacy.

CRASH ALERT
Off by default. After a detected crash the user has 30 seconds to cancel, then the app contacts the person they chose, or opens a ready-to-send message if automatic texting is unavailable. It does not call 911 and says so. To see it: Garage > person button > Crash detection and SOS > "Test the alert". The test sends nothing.
```
