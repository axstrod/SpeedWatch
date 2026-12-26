"""Lays the road files out for Cloudflare: publish.py TILES_DIR OUT_DIR

They go on their own Worker, "curvecrew-roads", so publishing roads can never
change the website. It only serves files, which Cloudflare doesn't charge for.
"""
import glob
import json
import os
import shutil
import sys

import merge

tiles, out = sys.argv[1], sys.argv[2]
v1 = os.path.join(out, "public", "v1")
os.makedirs(v1)
for f in glob.glob(os.path.join(tiles, "*.json")):
    shutil.copy(f, v1)
index = json.load(open(os.path.join(tiles, "index.json")))
count = len(glob.glob(os.path.join(v1, "*.json")))
if count != len(index["tiles"]) + 1 or count > 19_000:
    sys.exit(f"FAILED: {count} files for {len(index['tiles'])} squares (the free limit is 20,000)")
with open(os.path.join(out, "public", "_headers"), "w") as f:
    f.write("/v1/*\n  Cache-Control: public, max-age=3600\n  Access-Control-Allow-Origin: *\n")
with open(os.path.join(out, "public", "index.html"), "w") as f:
    f.write(f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>CurveCrew road data</title>
<body style="font:17px/1.5 system-ui;max-width:40em;margin:3em auto;padding:0 1em">
<h1>CurveCrew road data</h1>
<p>Backroads across the United States, found and measured from open map data. Version {index['asOf']}.
Start at <a href="/v1/index.json">index.json</a>; each file covers one degree of latitude and longitude, named by its southwest corner.</p>
<p>{merge.CREDIT}</p>
<p>This database is available under the <a href="{index['license']}">Open Database License 1.0</a>.
<a href="https://www.openstreetmap.org/copyright">OpenStreetMap copyright</a>.</p>
<p>Scores are estimates made by a computer. A road listed here can be closed, private or unsafe. Obey posted signs.</p>
""")
json.dump({
    "name": "curvecrew-roads", "compatibility_date": "2026-12-01", "workers_dev": True, "preview_urls": False,
    "routes": [{"pattern": "roads.curvecrew.com", "custom_domain": True}] if os.environ.get("DOMAIN") == "1" else [],
    "assets": {"directory": "public"},
}, open(os.path.join(out, "wrangler.json"), "w"), indent=1)
print(count, "files ready")
