# Install SpeedWatch on your iPhone from Windows (free)

Every time all the cloud checks pass, a new **SpeedWatch.ipa** is published at
https://github.com/axstrod/SpeedWatch/releases/latest

## One-time setup on the PC
1. Install **iTunes** and **iCloud** from apple.com. Use the downloads on Apple's site, not the Microsoft Store versions, because Sideloadly needs the Apple-site ones.
2. Install **Sideloadly** from https://sideloadly.io.

## Install (about 5 minutes)
1. Download `SpeedWatch.ipa` from the link above.
2. Plug the iPhone into the PC with a cable. Unlock the phone and tap **Trust**.
3. Open Sideloadly. Choose your iPhone, enter your Apple ID email, drag in `SpeedWatch.ipa`, and click **Start**. Type your Apple ID password and the 2-factor code when it asks.
   - Sideloadly says it sends the login only to Apple. Some people use a spare Apple ID for this anyway.
4. On the iPhone, go to **Settings > Privacy & Security > Developer Mode** and turn it on. The phone restarts. Confirm **Turn On** after it restarts.
5. Go to **Settings > General > VPN & Device Management**, tap your Apple ID under Developer App, and tap **Trust**.
6. Open SpeedWatch and allow location.

## Limits of a free Apple ID
- The app stops opening after **7 days**. Reinstall it the same way, or turn on Sideloadly's auto-refresh while the PC and phone share Wi-Fi.
- You can have at most 3 sideloaded apps at once.

## What to check on the phone (things the simulator can't)
- **VoiceOver:** triple-click the side button if that's set up, or turn it on in Settings > Accessibility. Pins should read "Speed camera, Tully Rd, limit 40 miles per hour".
- **Podcast ducking:** play a podcast, start a trip, and drive past a camera. The podcast should dip during the alert and come back afterwards.
- **Blue indicator:** after allowing Always, the blue location pill shows during a trip and disappears after Stop.
- **Screen stays on** during a trip and sleeps normally after Stop.
- **Real drive with a passenger:** one alert per camera pass in your direction, and none for the opposite side.
- **Battery:** note the battery % before and after a 60-minute drive. The target is under 8% per hour.
