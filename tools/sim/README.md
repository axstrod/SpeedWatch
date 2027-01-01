# The demo lap for Sim drives

Makes `SpeedWatch/Resources/sim.demo.json` (a lap) and `sim.demo.jpg` (the ground under it).

1. Get the photo as `hi.jpg`, 1800 x 2221, public domain (USGS/USDA NAIP):
   `https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPImagery/ImageServer/exportImage?bbox=-13554172.143396355,4380586.155675247,-13552947.628997628,4382097.256289567&bboxSR=3857&imageSR=3857&size=1800,2221&format=jpg&f=image`
2. In the same folder run `python3 trace.py` (needs numpy, scipy, pillow). It pulls a hand-placed line onto the middle
   of the asphalt and saves `v1.png` to `v5.png` to check.
3. Run `python3 lap.py`: works out speeds from the corners and writes `sim.demo.json` and `lap.jpg`.
4. Copy the JSON to Resources, and the photo at 1300 pixels wide, quality 80, as `sim.demo.jpg`.
