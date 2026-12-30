# Weekly recap (for the update after 1.1)

Free, like the private stats it uses. **Garage > Weekly recap**, Leaderboard > My drives, or the Sunday notification.

- **Week:** Monday to Sunday, like the Leaderboard. Opens on the last finished week, or this one on a Sunday. Arrows go back to your first drive. (My drives counts weeks the way the phone's calendar does, Sunday first in the US, so its numbers can differ.)
- **Smoothness:** this week against the average of your earlier weeks, up to ten.
- **Best drive:** the smoothest that counts on the Leaderboard (2 miles, a few turns, no speeding). Without one, the longest drive without speeding.
- **New roads:** miles driven for the first time in any saved car or motorcycle drive, on a map. Names the roads the app knows once 60% of one is driven. Bits under 500 feet don't count.
- **One thing to work on:** over-limit warnings first, then possible missed stops (2 or more and 30% of known signs), then whatever cost the most smoothness. Needs 10 miles. The limits are judgment, not tuned on real drives.
- **Reminder:** Sundays at 6 PM in weeks with drives. Held during a drive and sent five minutes after it, or at 9 AM if that would be at night. Opening the app refreshes the waiting one, never sends a week twice. On by default with a switch at the bottom of the recap. Its text has no places or speeds, because it can show on a locked screen.

Worked out on the phone; nothing is sent, so the privacy page and App Store answers don't change. The map background comes from Apple Maps like every other map.

Code: `SpeedWatch/Recap/`. Tests: `SpeedWatchTests/WeeklyRecapTests.swift`, and `test4` in `SpeedWatchUITests/DriveSummaryUITests.swift` taps the real notification.
