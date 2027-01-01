# FasTrak tolls layer

Drive map > Map layers > **FasTrak tolls**. Free, off by default. Purple lines show the 8 Bay Area toll bridges, 14 express lanes and
5 toll roads in California. A badge shows the bridge toll, or "$" where the price moves with traffic or distance. Tapping it opens the
prices, hours, carpool rules and the official page.

- The app has no live express lane prices. It says that the sign at the entrance decides.
- Bridge prices change by themselves on their start dates (California time). The Golden Gate Bridge's price is known until
  June 30, 2027, the other bridges' until the end of 2030. After that the badge shows "$" until the list is updated.
- To update: edit `tools/tolls/facilities.py` (prices, rules, ends and their source pages), set `CHECKED`, and run
  `python3 tools/tolls/build_tolls.py`. Lines come from Caltrans' postmile points; express lane ends from Caltrans' 2025 carpool lane
  report and 511.org.
- Check by June 2027: Golden Gate price, and the 405's rule for 2 people, which is due to change in mid-2027.

Tests: `TollTests`, `TollUITests`, `tools/ci/toll-tests.sh`, workflow "FasTrak tolls".
