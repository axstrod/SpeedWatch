# Custom drives and course records (first update, not the 1.0 launch build)

Twisties > Custom drives and course records.

- **Make a drive**: tap 2 to 12 pins, or search. Apple Maps finds the road between them. Saved on the phone. Free accounts keep 3 at a time; Premium has no limit.
- **Publish**: an account's first 3 are free, counted for good, then Premium (John, 2026-12-28). The server counts and checks. Sends the name, note, road and pins. Pin names stay on the phone.
- **Drive any published drive (free)**: guidance goes to the start, then pin to pin. All legs are fetched first, so losing signal doesn't stop it.
- **Course record**: the smoothest run. A tie stays with the earlier one. Everyone's best is ranked; top 25 plus you.
- **Your runs**: score, driving time and top speed, on the phone only.

## No public time or speed

App Review 1.4.4/1.4.5, and the App Store text says "Leaderboards rank smoothness, never speed". The server has no column for either. John asked on 2026-12-28 for speed to show too; the answer so far is private only.

## What counts

`Courses/CourseTracker.swift`: checkpoints about every 330 ft, passed in order, at most 5% missed. Checked in simulation on 81 bundled roads at 22, 45 and 67 mph: all finish forwards, none backwards. Not tried on a real drive.

Out: any over-limit warning, over 90 mph, bicycles and aircraft, driving more than 2.5 times the usual time. The app only knows limits near speed cameras, so "no speeding" can't be checked everywhere.

The server refuses scores over 94.5 (the formula's ceiling) and runs closer together than the drive takes at 90 mph. It can't watch anyone drive. To remove a cheater: `driver_board_removed` (0019), which covers both boards.

## Home privacy

Before publishing, pins within a quarter mile of a place where 3 or more drives started or ended get a warning, and the person must confirm every pin is a public place.

## Before release

1. Merge after `claude/project-thread-x5c7bg` (Leaderboard); this branch contains it and needs migration 0019.
2. Run `0021_courses.sql`. Adds only. Until then the app says published drives aren't open yet.
3. Privacy page, "What you share": "If you publish a drive, our server stores its name, note, road and pins, and other signed-in users see them with your handle. If you put a score on a drive's leaderboard, it stores your best smoothness, how many runs you sent, how many drives you have published, and when your best and latest runs were; others see your handle, car, best score and its date. It never gets your speed or how long a run took. Stopping publishing deletes the drive and its leaderboard, and you can take your own score off."
4. Terms #premium, App Store text and review notes: add "More custom drives" to the Premium list, with "first 3 published drives free" (the app's wording is in `PremiumGate.swift`).
5. Update the App Store Premium feature list picture if it shows every feature.

Tests: `SpeedWatchTests/CourseTests.swift`, `supabase/tests/courses.sql`.
