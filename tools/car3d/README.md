# The Garage's 3D car view

`SpeedWatch/Resources/Car3D/` is made here. The app shows `car3d.html` in a web view with no network.

- `viewer.js`: the view (three.js, MIT). `npm install`, then `npx esbuild viewer.js --bundle --minify --format=iife --target=safari17 --legal-comments=eof --outfile=out/car3d.js`.
- `sample.mjs <CarConcept.glb>`: the sample car, from Khronos glTF-Sample-Assets (CC BY 4.0), with the logos removed.
- `scenes.py <folder with 8K .hdr files> <out>`: the places, from Poly Haven (CC0): red_hill_curve, rooftop_night, zwartkops_straight_sunset, autoshop_01. Run it with a Python that has `bpy`, `numpy` and `pillow`. Set `side` (1 or -1) in `car3d.scenes.json` for which way the car is turned.
- `shot.cjs <model.glb> <place,place> [width] [height]`: pictures of the view, with files from `out/`.

Saved cars are `Application Support/car-models/<vehicle id>.glb`: meters, +Y up, nose toward +Z, on the ground at the origin. The size is in the `.json` next to it.
