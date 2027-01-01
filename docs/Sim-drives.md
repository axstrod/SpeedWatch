# Sim drives (Garage › Sim drives)

A page where players see their own racing-game driving. Planned for 1.3 or later.

- **Live data:** Assetto Corsa on PC, through the game's own "Remote Telemetry" UDP service on port 9996.
  Written from the published document:
  https://docs.google.com/document/d/1KfkZiIluXZ6mMhLWfDX1qAGbvhGRC3ZUzjVIt5FQpp4/pub
  The document doesn't state character width or padding. The app assumes two-byte characters (408-byte answer) and
  4-byte alignment (328-byte updates), and ignores updates whose own size field disagrees.
  **Not tried with the real game yet.**
- **Other games and consoles:** the player adds a video from Photos.
- Nothing is uploaded. Files are in Application Support/sim. Videos are left out of the phone's backup.
- Sim sessions are `SimSession`, never `TripRecord`, so they can't reach real drives, stats, leaderboards or records.
- Nothing from the game ships in the app. Its name appears only in plain "works with" text. Keep it out of the app
  name, subtitle and keywords (App Review 2.3.7), and never use its logo.

Before release: try it with the game on a PC and a real iPhone (the Local Network question doesn't behave the same in
the simulator), and add Sim drives and Local Network to the privacy page and the reviewer notes
("Garage › Sim drives › Try a demo drive" shows everything without the game).

## The demo lap

A made-up lap on a real circuit, over a public-domain US government aerial photo that ships in the app (works offline).
"Follow the car" uses Apple's 3D satellite pictures and needs a connection. The app doesn't name the circuit: its name
and logo belong to others, so keep it that way in the app, the store page and pictures. How it's made: tools/sim/.
Players' own sessions are drawn as an asphalt track map, because the game sends no scenery.
