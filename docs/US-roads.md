# Backroads across the US

For the version after 1.1. Branch `claude/project-thread-0xbvez`.

- **App:** Twisties > a mood. The list covers wherever the driver is, or a place they search for. Premium shows everything; free users get five roads per mood.
- **The list:** about 145,000 roads and loops, found and measured by computer from US government maps (sources are on the Credits page). The app marks them "Estimated from map data" and says when the surface is unknown. It is private: never put it, or a picture of it, in this repository, a release, an artifact or a log.
- **Server:** private `usroads` bucket. `road_squares()` hands out 1 degree squares: 60 new ones a day and 200 in 30 days per account.
- **Downloads:** squares within 50 miles, and within 100 only when a mood has fewer than ten roads or the driver picks 100. Saved on the phone for places with no signal, left out of backups.

## Before it's released

1. Done: migration `0022_road_squares_30_days.sql` ran live on 2026-12-30. Test: `supabase/tests/us_roads.sql`.
2. Done: the US version of `road-finder` went live on 2026-12-30 (version 3). Only its instructions to Claude and comments changed. With Claude and the database simulated, it answered 1.0, 1.1 and 1.2 questions exactly like the old one. The live copy gives the same refusals as before. A real Claude answer needs an account with Premium, so check one on a phone.
3. Privacy page, under Location:
   > **Roads near you:** to list backroads by mood, the app asks our server for the map squares around you, or around a place you search for. Each is about 60 miles across. We keep which squares your account asked for, and a scrambled form of your network address, for up to 30 days to stop the list being copied.
4. App Store text and the website can say "across the US". Don't promise every road, or that roads were driven or checked.

Old records go when anyone next loads roads, so with nobody using the app they can stay a little longer.
