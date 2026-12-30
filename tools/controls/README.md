# Traffic-control database, Bay Area

Signs, signals and beacons from official city, county and state map services, with OpenStreetMap for the gaps.

    pip install -r requirements.txt
    python3 controls.py refresh              # download, load, report
    python3 controls.py export OUT           # app files
    python3 -m unittest test_controls

Data is not in this repository. It lives in `CONTROLS_DATA` (raw downloads, `traffic_controls.sqlite.gz`, `report.md`, `counts.xlsx`).
Some raw attributes hold details that should not be published, and some cities state no license.

## Rules

- **An intersection is not a sign.** San José and Caltrans list junctions ("4 Way Stop"). They have `granularity = intersection` and
  types `STOP_ALL_WAY`, `STOP_1_WAY` and so on, never `STOP_SIGN`. No sign positions are made up from them.
- **A signal asset is not always a working light.** `lifecycle` is active, listed (the source gives no status), proposed, inactive,
  removed, cancelled, unknown or gone_from_source. Beacons, cabinets, radar signs and cameras have their own types.
- **Government and community data stay apart.** `source_id = 'osm'` is community-mapped. Its license (ODbL) asks for credit and
  share-alike, so its app files are separate.
- **Nothing is deleted.** Duplicates share a `dup_group`, one has `is_primary = 1`, and `links` says why. `raw_attributes` keeps the
  source's own fields.
- `verification = 'needs_review'` with a reason in `review` is left out of the app files. `is_stale = 1` means the source last updated
  the record over 5 years ago; empty means the source gives no date.
- `position_note` marks sources whose points are not the sign itself (San Francisco, San Ramon, Sonoma County).

## Refresh

A changed record's old version goes to `history`. A record that vanishes is kept as `gone_from_source`. A download that is more than 30%
smaller than what is stored is refused, and the old records stay. Sources that fail, such as Sunnyvale while its service is stopped, are
tried again every time.

## App files

`export` uses sources marked `app="yes"` (their terms allow it) or `app="approved"` (no clear license; the app's owner chose on
2026-12-30 to show them with credit) in `sources.py`. `ask` and `no` stay out. `controls.<type>.<gov|osm>.bin`: UInt32 count, Int32 latitudes x 1e5
(sorted), Int32 longitudes x 1e5, then one byte of travel direction (256 = full turn; 0 also means unknown). `controls.json` has
the credits. `--licensed-only` leaves the approved ones out.

To add a source, add it to `sources.py` and a parser to `rules.py`, after checking its terms.
