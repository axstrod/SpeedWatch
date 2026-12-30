# Leaderboard for everyone (first update, not the 1.0 launch build)

Free. Garage > Leaderboard, also linked from Drives and from each scored drive.

- **Smoothest drivers**: a new ranking every Monday, with last week's result. Average of all your counting drives, so one lucky drive can't win. Needs 3 drives and 20 miles.
- **Most miles**: this week and all time (from the week you joined).
- **My drives**: your best by smoothness, distance and top speed. Worked out on the phone, never sent.
- **Share card**: a story-size picture of your place. No speed, no map.
- There is no speed ranking (App Review 1.4.4 and 1.4.5).

## How a drive is scored

`History/DriveSmoothness.swift`. Each brake, push on the gas and turn is scored by its peak g-force from GPS; the drive is the average. Freeway cruising adds nothing. The thresholds come from judgment and synthetic drives, not yet from real ones.

A drive counts with a car or motorcycle, 2 miles, 4 real turns (keeps trains out), no over-limit warning and nothing over 90 mph.

## Cheating

The server only knows what the phone says. `0019_driver_board.sql` refuses totals that can't be true (more driving than the week has had, over 90 mph on average, miles growing faster than time). Deleting a rough drive does raise your average. To take someone off: the `insert` in the comment above `driver_board_removed`.

Touch and hold a name to report or block that person (same on the road leaderboards). The boards send handles only, so the app looks up the account by its unique handle; no migration needed.

## Before release

1. Run `0019_driver_board.sql` (adds only). Until then the app says the leaderboard isn't open yet.
2. Privacy page, under "What you share": "The Leaderboard is off until you join. Then our server stores your weekly miles, driving time, number of drives and average smoothness, and other signed-in users see them with your handle and car, except driving time. It never gets speeds, routes, places or times of day. Leaving the leaderboard deletes these totals."
3. App Store privacy answers: no new type. This is Other Usage Data, linked to the account, for app functionality, which is already declared.
4. App Store text can add: "Free weekly leaderboard for the smoothest drivers".

Tests: `SpeedWatchTests/DriverBoardTests.swift`, `supabase/tests/driver_board.sql`.
