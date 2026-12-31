// The Garage's 3D car view: a glTF car standing in a real 360 degree photo, lit by that photo.
// Runs inside a web view with no network. Swift talks to window.car3d and gets "car3d" messages back.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { MeshoptDecoder } from 'three/examples/jsm/libs/meshopt_decoder.module.js';

const post = m => window.webkit?.messageHandlers?.car3d?.postMessage(m);
const LIMIT = { triangles: 1_500_000, texture: 2048, meshes: 4000 };
const GROUND = 16;                       // meters of ground that can hold the shadow
const TONE = 'vec3 c3dTone(vec3 x){ return clamp((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0.,1.); }';
THREE.ShaderChunk.tonemapping_pars_fragment = THREE.ShaderChunk.tonemapping_pars_fragment.replace(
  'vec3 CustomToneMapping( vec3 color ) { return color; }',
  TONE + ' vec3 CustomToneMapping( vec3 color ) { return c3dTone(color*toneMappingExposure); }');

const canvas = document.getElementById('c');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
renderer.toneMapping = THREE.CustomToneMapping;
renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2.5));
const scene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(30, 1, 0.1, 400);
const controls = new OrbitControls(camera, canvas);
Object.assign(controls, { enablePan: false, enableDamping: true, dampingFactor: .08, minPolarAngle: .95, maxPolarAngle: 1.535, minDistance: 3.6, maxDistance: 11 });
controls.target.set(0, .68, 0);
let dirty = true; const redraw = () => { dirty = true; };
controls.addEventListener('change', redraw);

// ---- the place -------------------------------------------------------------
let places = null, place = null, placeName = null, backdrop = null, env = null;
const shadowRT = new THREE.WebGLRenderTarget(1024, 1024, { type: THREE.HalfFloatType, generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, depthBuffer: false });
shadowRT.texture.anisotropy = 4;
const shadowScale = { value: new THREE.Vector3(0, 0, 0) };   // 1 / light that reaches open ground
const loadImage = src => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = () => no(new Error('photo ' + src)); i.src = src; });

const backMat = new THREE.ShaderMaterial({
  side: THREE.DoubleSide, depthWrite: false, toneMapped: false,
  uniforms: { all: { value: null }, band: { value: null }, y: { value: new THREE.Vector2() }, eye: { value: new THREE.Vector3() }, shadow: { value: shadowRT.texture }, k: shadowScale },
  vertexShader: 'varying vec3 p; void main(){ vec4 w=modelMatrix*vec4(position,1.); p=w.xyz; gl_Position=projectionMatrix*viewMatrix*w; }',
  fragmentShader: `uniform sampler2D all,band,shadow; uniform vec2 y; uniform vec3 eye,k; varying vec3 p;
  void main(){ vec3 d=normalize(p-eye); vec2 uv=vec2(atan(d.z,d.x)/6.28318530718+.5, .5-asin(clamp(d.y,-1.,1.))/3.14159265359);
    // the seam: take slopes from a copy without the jump
    vec2 u2=vec2(fract(uv.x+.5)-.5,uv.y); vec2 a=dFdx(uv),b=dFdy(uv),a2=dFdx(u2),b2=dFdy(u2); if(abs(a2.x)+abs(b2.x)<abs(a.x)+abs(b.x)){a=a2;b=b2;}
    vec3 c=textureGrad(all,vec2(uv.x,uv.y),a,b).rgb;
    float t=(uv.y-y.x)/(y.y-y.x); float m=smoothstep(0.,.04,t)*smoothstep(1.,.96,t);
    if(m>0.){ vec2 s=vec2(1.,1./(y.y-y.x)); c=mix(c,textureGrad(band,vec2(uv.x,t),a*s,b*s).rgb,m); }
    if(p.y<.01&&abs(p.x)<${GROUND / 2}.&&abs(p.z)<${GROUND / 2}.){ vec3 s=clamp(1.-texture2D(shadow,p.xz/${GROUND}.+.5).rgb*k,0.,1.); c*=pow(s,vec3(1./2.2)); }
    gl_FragColor=vec4(c,1.); }`
});
function photo(img, name) {
  const t = new THREE.Texture(img); t.flipY = false; t.wrapS = THREE.RepeatWrapping; t.colorSpace = THREE.NoColorSpace; t.name = name;
  t.generateMipmaps = true; t.minFilter = THREE.LinearMipmapLinearFilter; t.anisotropy = 8; t.needsUpdate = true; return t;
}
/** Light = an ordinary photo for everyday brightness, plus a second one that holds how bright the sun or lamps are. */
function lightMap(ldr, hi) {
  const rt = new THREE.WebGLRenderTarget(2048, 1024, { type: THREE.HalfFloatType, depthBuffer: false });
  const a = photo(ldr, 'light'), b = photo(hi, 'sun');
  const m = new THREE.ShaderMaterial({ toneMapped: false, depthTest: false, uniforms: { a: { value: a }, b: { value: b } },
    vertexShader: 'varying vec2 v; void main(){ v=uv; gl_Position=vec4(position.xy,0.,1.); }',
    fragmentShader: `uniform sampler2D a,b; varying vec2 v; void main(){ vec2 q=vec2(v.x,1.-v.y); vec3 s=texture2D(a,q).rgb; vec3 l=mix(s/12.92,pow((s+.055)/1.055,vec3(2.4)),step(.04045,s));
      vec3 h=exp2(texture2D(b,q).rgb*20.-4.); float m=smoothstep(.75,.97,max(s.r,max(s.g,s.b))); gl_FragColor=vec4(mix(l,max(h,l),m),1.); }` });
  fullscreen(m, rt); a.dispose(); b.dispose(); m.dispose(); return rt;
}
const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2)); quad.frustumCulled = false; const quadScene = new THREE.Scene(); quadScene.add(quad); const quadCam = new THREE.Camera();
function fullscreen(mat, target, clear = true) {
  quad.material = mat; const auto = renderer.autoClear; renderer.autoClear = clear; renderer.setRenderTarget(target); renderer.render(quadScene, quadCam); renderer.setRenderTarget(null); renderer.autoClear = auto;
}
function groundAndSky(R) {     // flat ground out to R, then a dome
  const g = new THREE.SphereGeometry(R, 96, 48); const p = g.attributes.position;
  const flat = new THREE.CircleGeometry(R, 96); flat.rotateX(-Math.PI / 2);
  const dome = new THREE.SphereGeometry(R, 96, 32, 0, Math.PI * 2, 0, Math.PI / 2); g.dispose();
  const grp = new THREE.Group(); for (const x of [dome, flat]) { const m = new THREE.Mesh(x, backMat); m.renderOrder = -10; m.frustumCulled = false; grp.add(m); } return grp;
}
async function setPlace(name) {
  places ??= await (await fetch('car3d.scenes.json')).json();
  const s = places[name] ?? places.mountain; name = places[name] ? name : 'mountain';
  if (name === placeName) return; placeName = name;
  const im = await Promise.all(['all', 'band', 'light', 'sun'].map(k => loadImage(`car3d.${name}.${k}.jpg`)));
  if (placeName !== name) return;
  place = s;
  backMat.uniforms.all.value?.dispose(); backMat.uniforms.band.value?.dispose();
  backMat.uniforms.all.value = photo(im[0], 'all'); backMat.uniforms.band.value = photo(im[1], 'band'); backMat.uniforms.y.value.set(s.y0, s.y1);
  const a = 2 * Math.PI * (s.off[0] - .5); backMat.uniforms.eye.value.set(-Math.cos(a) * s.off[1], s.ph, -Math.sin(a) * s.off[1]);
  if (backdrop) { scene.remove(backdrop); backdrop.children.forEach(m => m.geometry.dispose()); }
  backdrop = groundAndSky(s.R); scene.add(backdrop);
  const lm = lightMap(im[2], im[3]); lm.texture.mapping = THREE.EquirectangularReflectionMapping;
  const pm = new THREE.PMREMGenerator(renderer); const e = pm.fromEquirectangular(lm.texture); pm.dispose(); lm.dispose(); env?.dispose(); env = e;
  scene.environment = env.texture; renderer.toneMappingExposure = 2 ** s.ev;
  look(); startBake(); redraw();
}
function look(turn = 0) {                // stand so the best part of the place is behind the car
  if (!place) return; const a = 2 * Math.PI * (place.look - .5) + turn, d = fitDistance();
  camera.position.set(-Math.cos(a) * d, 1.15, -Math.sin(a) * d); controls.update();
  yaw.rotation.y = -(a + Math.PI) + Math.PI / 2 - .62 * (place.side ?? 1); yaw.updateMatrixWorld(true);
}
const fitDistance = () => { const h = 2 * Math.atan(Math.tan(camera.fov * Math.PI / 360) * camera.aspect); return Math.min(10.5, Math.max(4.2, (info?.length ?? 4.4) * .62 / Math.tan(h / 2) + .7)); };

// ---- the car ---------------------------------------------------------------
const yaw = new THREE.Group(), fit = new THREE.Group(); yaw.add(fit); scene.add(yaw);
let car = null, info = null, raw = null, adjust = null, merged = null, meshes = [];
const loader = new GLTFLoader(); loader.setMeshoptDecoder(MeshoptDecoder);
class Problem extends Error { constructor(code, text) { super(text ?? code); this.code = code; } }

const GLASS = /glass|window|windshield|windscreen|vidro|scheibe/i, PAINT = /paint|carros|lack|body.?col|car.?col|exterior|livery/i;
async function load(url, opt = {}) {
  clear(); let g;
  try { g = await loader.loadAsync(url); } catch (e) { throw new Problem('unreadable', String(e?.message ?? e)); }
  const root = g.scene; let tris = 0; meshes = [];
  root.traverse(o => { if (o.isMesh) { if (o.isSkinnedMesh) { o.isSkinnedMesh = false; } meshes.push(o); const x = o.geometry; tris += (x.index?.count ?? x.attributes.position?.count ?? 0) / 3; } else if (o.isLight || o.isCamera || o.isLine || o.isPoints) o.visible = false; });
  meshes = meshes.filter(m => m.geometry.attributes.position);
  if (!meshes.length || tris < 50) throw new Problem('empty');
  if (tris > LIMIT.triangles || meshes.length > LIMIT.meshes) throw new Problem('heavy', String(Math.round(tris)));
  const mats = new Set(); for (const m of meshes) { if (!m.geometry.attributes.normal) m.geometry.computeVertexNormals(); (Array.isArray(m.material) ? m.material : [m.material]).forEach(x => mats.add(x)); }
  const shrunk = new Set();
  const byIndex = new Map(); for (const m of mats) { const i = g.parser.associations.get(m)?.materials; if (i !== undefined) byIndex.set(m, i); }
  // a mesh that a file already saved by CurveCrew keeps inside its own holder
  let holder = null; root.traverse(o => { if (o.userData?.curvecrew) holder = o; });
  if (holder) { holder.matrixAutoUpdate = false; holder.matrix.identity(); }
  car = root; fit.matrixAutoUpdate = false; fit.matrix.identity(); fit.add(root);
  yaw.rotation.y = 0; yaw.updateMatrixWorld(true);
  raw = robustBox(); adjust = { ...guess(raw), ...(opt.adjust ?? {}) };
  for (const m of mats) { dress(m); for (const k of Object.keys(m)) if (m[k]?.isTexture && !shrunk.has(m[k])) { shrunk.add(m[k]); clamp(m[k]); } }
  info = { triangles: Math.round(tris), credit: g.asset?.extras ?? {} };
  applyFit(); info.paint = paintGuess(byIndex); info.materials = byIndex;
  merge(); look(); startBake(); redraw();
  return report();
}
/** Free models often have a stray plane or a far-off speck: ignore parts that hold almost nothing and stick far out. */
function robustBox() {
  const all = [], v = new THREE.Vector3(), b = new THREE.Box3();
  for (const m of meshes) { const p = m.geometry.attributes.position, n = Math.max(1, Math.floor(p.count / 400)); for (let i = 0; i < p.count; i += n) { v.fromBufferAttribute(p, i).applyMatrix4(m.matrixWorld); all.push([v.x, v.y, v.z]); } }
  const q = k => { const s = all.map(a => a[k]).sort((x, y) => x - y); const lo = s[Math.floor(s.length * .01)], hi = s[Math.floor(s.length * .99)]; const pad = (hi - lo) * .12; return [lo - pad, hi + pad]; };
  const r = [q(0), q(1), q(2)];
  b.makeEmpty(); const box = new THREE.Box3();
  for (const m of meshes) { box.setFromObject(m, true); const out = [box.min, box.max].some(c => [c.x, c.y, c.z].some((x, k) => x < r[k][0] || x > r[k][1])); if (out && box.getSize(v).length() > 0) { const s = box.getSize(new THREE.Vector3()); const big = Math.max(s.x / (r[0][1] - r[0][0]), s.y / (r[1][1] - r[1][0]), s.z / (r[2][1] - r[2][0])); if (big > 1.15) { m.visible = false; continue; } } b.union(box); }
  if (b.isEmpty()) { meshes.forEach(m => { m.visible = true; b.expandByObject(m); }); }
  return b;
}
function guess(b) {              // which way is up, how long it is
  const s = b.getSize(new THREE.Vector3()), d = [s.x, s.y, s.z]; let up = 1;
  if (d[1] > Math.min(d[0], d[2]) * 1.12) up = d[0] < d[2] ? 0 : 2;
  const flat = [0, 1, 2].filter(k => k !== up), L = Math.max(d[flat[0]], d[flat[1]]);
  return { up, turns: 0, flip: false, length: L >= 2.4 && L <= 7 ? +L.toFixed(2) : 4.5 };
}
function applyFit() {
  const m = new THREE.Matrix4(), t = new THREE.Matrix4();
  if (adjust.up === 2) m.makeRotationX(-Math.PI / 2); else if (adjust.up === 0) m.makeRotationZ(Math.PI / 2);
  if (adjust.flip) m.premultiply(t.makeRotationZ(Math.PI));
  let b = raw.clone().applyMatrix4(m), s = b.getSize(new THREE.Vector3());
  if (s.x > s.z) { m.premultiply(t.makeRotationY(-Math.PI / 2)); }         // long side along the road
  m.premultiply(t.makeRotationY(adjust.turns * Math.PI / 2));
  b = raw.clone().applyMatrix4(m); s = b.getSize(new THREE.Vector3());
  const k = adjust.length / Math.max(s.x, s.z); m.premultiply(t.makeScale(k, k, k));
  b = raw.clone().applyMatrix4(m); m.premultiply(t.makeTranslation(-(b.min.x + b.max.x) / 2, -b.min.y, -(b.min.z + b.max.z) / 2));
  fit.matrix.copy(m); fit.updateMatrixWorld(true); yaw.updateMatrixWorld(true);
  b = raw.clone().applyMatrix4(m); s = b.getSize(new THREE.Vector3());
  Object.assign(info, { length: s.z, width: s.x, height: s.y }); controls.target.y = Math.min(1.1, s.y * .52);
}
function clamp(t) {                      // big pictures inside the file: keep at most 2048 px
  const i = t.image, w = i?.width, h = i?.height; if (!w) return; const k = LIMIT.texture / Math.max(w, h); t.anisotropy = 8; if (k >= 1) return;
  const c = document.createElement('canvas'); c.width = Math.max(1, Math.round(w * k)); c.height = Math.max(1, Math.round(h * k)); c.getContext('2d').drawImage(i, 0, 0, c.width, c.height); i.close?.(); t.image = c; t.needsUpdate = true;
}
const bakeUniforms = { c3dShadow: { value: shadowRT.texture }, c3dK: shadowScale };
function dress(m) {
  const glass = m.transmission > 0 || GLASS.test(m.name) && (m.transparent || !m.map);
  if (glass) { m.transmission = 0; m.thickness = 0; m.transparent = true; m.opacity = m.opacity < .95 ? Math.max(m.opacity, .25) : .42; m.color?.multiplyScalar(.12); m.roughness = Math.min(m.roughness ?? 0, .05); m.metalness = 0; m.depthWrite = false; m.userData.glass = true; }
  if (m.isMeshBasicMaterial) return;
  m.envMapIntensity = 1;
  if (m.clearcoat > 0 && m.normalMap && !m.userData.calm) { m.userData.calm = true; m.normalScale.multiplyScalar(.3); }   // paint flakes shimmer at phone size
  m.onBeforeCompile = s => {
    Object.assign(s.uniforms, bakeUniforms);
    s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nattribute vec2 c3dLight; varying vec2 vLight; varying vec3 vC3d;')
      .replace('#include <project_vertex>', '#include <project_vertex>\nvLight=c3dLight; vC3d=(modelMatrix*vec4(transformed,1.)).xyz;');
    s.fragmentShader = s.fragmentShader.replace('#include <common>', '#include <common>\nuniform sampler2D c3dShadow; uniform vec3 c3dK; varying vec2 vLight; varying vec3 vC3d;')
      .replace('#include <aomap_fragment>', `#include <aomap_fragment>
      { float ao=clamp(vLight.y*1.08,0.,1.); float lit=clamp(vLight.x*2.,ao*.3,2.); vec3 wv=normalize(cameraPosition-vC3d); vec3 wn=inverseTransformDirection(normal,viewMatrix); vec3 r=reflect(-wv,wn);
        float nv=saturate(dot(wn,wv)); float so=clamp(pow(nv+ao,exp2(-16.*material.roughness-1.))-1.+ao,0.,1.); so=max(mix(so,1.,smoothstep(.3,.75,ao)),.16*step(.02,ao));
        vec3 gs=vec3(1.); if(r.y<-.02){ float t=vC3d.y/-r.y; vec2 h=(vC3d+r*t).xz; gs=clamp(1.-texture(c3dShadow,h/${GROUND}.+.5,3.+material.roughness*4.+min(t*2.,3.)).rgb*c3dK,.2,1.); gs=mix(gs,vec3(1.),smoothstep(5.,7.5,length(h))); gs=mix(vec3(1.),gs,smoothstep(-.02,-.12,r.y)); }
        reflectedLight.indirectDiffuse*=lit; reflectedLight.indirectSpecular*=so*gs;
        #ifdef USE_CLEARCOAT
        clearcoatSpecularIndirect*=so*gs;
        #endif
      }`);
  };
  m.customProgramCacheKey = () => 'c3d';
}
function paintGuess(byIndex) {           // the outside color: a paint-like name, else the biggest visible colored part
  const area = new Map(), v = [new THREE.Vector3(), new THREE.Vector3(), new THREE.Vector3()], n = new THREE.Vector3();
  for (const m of meshes) { if (!m.visible || Array.isArray(m.material)) continue; const x = m.geometry, p = x.attributes.position, c = x.index?.count ?? p.count, st = Math.max(3, Math.floor(c / 900) * 3); let a = 0;
    for (let i = 0; i + 2 < c; i += st) { for (let k = 0; k < 3; k++) v[k].fromBufferAttribute(p, x.index ? x.index.getX(i + k) : i + k).applyMatrix4(m.matrixWorld); a += n.crossVectors(v[1].sub(v[0]), v[2].sub(v[0])).length() / 2 * st / 3; }
    const b = new THREE.Box3().setFromObject(m), out = Math.max(Math.abs(b.min.x), b.max.x) / (info.width / 2 || 1); area.set(m.material, (area.get(m.material) ?? 0) + a * Math.min(1, out)); }
  let best = null, top = 0; for (const [m, a] of area) { if (m.userData.glass || !byIndex.has(m)) continue; const h = {}; m.color?.getHSL(h); const dark = (h.l ?? 0) < .02 && !m.map ? .15 : 1; const s = a * dark * (PAINT.test(m.name) ? 6 : 1) * (1 + (h.s ?? 0)); if (s > top) { top = s; best = m; } }
  if (best) gloss(best); return best ? byIndex.get(best) : null;
}
function gloss(m) { if (m.isMeshPhysicalMaterial && m.clearcoat > 0) return; if (m.roughness > .6 && !m.roughnessMap) m.roughness = .4;
  const p = new THREE.MeshPhysicalMaterial(); THREE.MeshStandardMaterial.prototype.copy.call(p, m); p.defines = { STANDARD: '', PHYSICAL: '' }; p.clearcoat = 1; p.clearcoatRoughness = .03; p.name = m.name; p.userData = m.userData; dress(p);
  for (const x of meshes) if (x.material === m) x.material = p; const i = info?.materials?.get(m); m.userData.swapped = p; }
const current = m => m.userData.swapped ?? m;
function materialAt(index) { for (const [m, i] of info?.materials ?? []) if (i === index) return current(m); return null; }
function setPaint(index, hex) {
  const m = materialAt(index); if (!m) return; m.userData.first ??= { c: m.color.clone(), map: m.map };
  if (hex) { m.color.set(hex); m.map = null; } else { m.color.copy(m.userData.first.c); m.map = m.userData.first.map; } m.needsUpdate = true; redraw();
}
function clear() {
  if (car) { fit.remove(car); const seen = new Set(); car.traverse(o => { o.geometry?.dispose(); for (const m of [].concat(o.material ?? [])) for (const x of [m, m.userData?.swapped]) if (x) { for (const k in x) if (x[k]?.isTexture && !seen.has(x[k])) { seen.add(x[k]); x[k].image?.close?.(); x[k].dispose(); } x.dispose?.(); } }); }
  car = null; info = null; meshes = []; merged?.dispose(); merged = null; bake = null; shadowScale.value.set(0, 0, 0); redraw();
}

// ---- soft shadows: the car blocks each bit of the photo's light in turn ------
const flatMat = new THREE.ShaderMaterial({ side: THREE.DoubleSide, depthTest: false, depthWrite: false, toneMapped: false, uniforms: { d: { value: new THREE.Vector3() }, m: { value: new THREE.Matrix4() } },
  vertexShader: `uniform vec3 d; uniform mat4 m; void main(){ vec3 p=(m*vec4(position,1.)).xyz; vec2 g=p.xz-d.xz*max(p.y,0.)/d.y; gl_Position=vec4(g/${GROUND / 2}.,0.,1.); }`, fragmentShader: 'void main(){ gl_FragColor=vec4(1.); }' });
const addMat = new THREE.ShaderMaterial({ depthTest: false, depthWrite: false, toneMapped: false, transparent: true, blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, uniforms: { t: { value: null }, c: { value: new THREE.Vector3() } },
  vertexShader: 'varying vec2 v; void main(){ v=uv; gl_Position=vec4(position.xy,0.,1.); }', fragmentShader: 'uniform sampler2D t; uniform vec3 c; varying vec2 v; void main(){ gl_FragColor=vec4(texture2D(t,v).r*c,1.); }' });
const depthMat = new THREE.ShaderMaterial({ side: THREE.DoubleSide, toneMapped: false, uniforms: { m: { value: new THREE.Matrix4() }, a: { value: new THREE.Matrix4() } },
  vertexShader: 'uniform mat4 m,a; varying float z; void main(){ vec4 p=a*m*vec4(position,1.); z=p.z*.5+.5; gl_Position=vec4(p.xyz,1.); }', fragmentShader: 'varying float z; void main(){ gl_FragColor=vec4(z,0.,0.,1.); }' });
const visMat = new THREE.ShaderMaterial({ depthTest: false, depthWrite: false, toneMapped: false, transparent: true, blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, blendSrcAlpha: THREE.OneFactor, blendDstAlpha: THREE.OneFactor,
  uniforms: { p: { value: null }, n: { value: null }, z: { value: null }, g: { value: shadowRT.texture }, k: shadowScale, m: { value: new THREE.Matrix4() }, a: { value: new THREE.Matrix4() }, d: { value: new THREE.Vector3() }, w: { value: 0 }, s0: { value: 1 } },
  vertexShader: 'varying vec2 v; void main(){ v=uv; gl_Position=vec4(position.xy,0.,1.); }',
  fragmentShader: `uniform sampler2D p,n,z,g; uniform mat4 m,a; uniform vec3 d,k; uniform float w,s0; varying vec2 v; void main(){ vec3 q=(m*texture2D(p,v)).xyz; vec3 o=normalize(mat3(m)*texture2D(n,v).xyz); float f=dot(o,d), c=f*w; f*=s0; if(c<=0.) discard;
    vec4 s=a*vec4(q+o*.02,1.); vec3 e=s.xyz*.5+.5; float vis=step(e.z-.0016,texture2D(z,e.xy).r); float sky=vis;
    if(d.y<-.02){ vec2 h=(q-d*q.y/d.y).xz; vec3 t=clamp(1.-texture2D(g,h/${GROUND}.+.5).rgb*k,0.,1.); vis*=t.g; sky*=mix(1.,t.g,.6); }
    gl_FragColor=vec4(c*vis,f*sky,f,c); }` });
const maskRT = new THREE.WebGLRenderTarget(1024, 1024, { depthBuffer: false }), depthRT = new THREE.WebGLRenderTarget(1024, 1024, { type: THREE.HalfFloatType, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter });
const bakeScene = new THREE.Scene(), bakeMesh = new THREE.Mesh(); bakeMesh.frustumCulled = false; bakeScene.add(bakeMesh);
let bake = null;
function merge() {                       // one light mesh with only positions, for the shadow passes
  const list = meshes.filter(m => m.visible); let nv = 0, ni = 0; for (const m of list) { nv += m.geometry.attributes.position.count; ni += m.geometry.index?.count ?? m.geometry.attributes.position.count; }
  const W = Math.ceil(Math.sqrt(nv)), H = Math.ceil(nv / W), P = new Float32Array(W * H * 4), N = new Float32Array(W * H * 4), pos = new Float32Array(nv * 3), idx = new Uint32Array(ni); let o = 0, k = 0;
  const p = new THREE.Vector3(), nn = new THREE.Vector3(), nm = new THREE.Matrix3(), local = new THREE.Matrix4(), inv = yaw.matrixWorld.clone().invert(); const spans = [];
  for (const m of list) { const g = m.geometry, a = g.attributes.position, b = g.attributes.normal; local.multiplyMatrices(inv, m.matrixWorld); nm.getNormalMatrix(local); spans.push([m, o, a.count]);
    const see = ![].concat(m.material).every(x => x.userData.glass);
    for (let i = 0; i < a.count; i++) { p.fromBufferAttribute(a, i).applyMatrix4(local); nn.fromBufferAttribute(b, i).applyMatrix3(nm).normalize(); const q = o + i; pos.set([p.x, p.y, p.z], q * 3); P.set([p.x, p.y, p.z, 1], q * 4); N.set([nn.x || 0, nn.y || 0, nn.z || 0, 0], q * 4); }
    if (see) { if (g.index) for (let i = 0; i < g.index.count; i++) idx[k++] = o + g.index.getX(i); else for (let i = 0; i < a.count; i++) idx[k++] = o + i; } o += a.count; }
  const g = new THREE.BufferGeometry(); g.setAttribute('position', new THREE.BufferAttribute(pos, 3)); g.setIndex(new THREE.BufferAttribute(idx, 1)); g.setDrawRange(0, k);
  const tex = d => { const t = new THREE.DataTexture(d, W, H, THREE.RGBAFormat, THREE.FloatType); t.needsUpdate = true; return t; };
  const tp = tex(P), tn = tex(N), rt = new THREE.WebGLRenderTarget(W, H, { type: THREE.HalfFloatType, depthBuffer: false, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter }), out = new THREE.WebGLRenderTarget(W, H, { depthBuffer: false });
  merged = { g, tp, tn, rt, out, W, H, spans, dispose() { [g, tp, tn, rt, out].forEach(x => x.dispose()); } };
  for (const [m, , c] of spans) m.geometry.setAttribute('c3dLight', new THREE.BufferAttribute(new Uint8Array(c * 2).fill(120), 2, true));
}
function startBake() { if (!merged || !place) return; bake = { i: 0, part: 0, sum: new THREE.Vector3() }; for (const t of [shadowRT, merged.rt]) { renderer.setRenderTarget(t); renderer.setClearColor(0, 0); renderer.clear(); } renderer.setRenderTarget(null); }
function bakeStep(n) {
  const D = place.dirs, d = new THREE.Vector3(), M = yaw.matrixWorld, auto = renderer.autoClear; renderer.setClearColor(0, 0); bakeMesh.geometry = merged.g;
  while (n-- > 0 && bake) {
    const [x, y, z, r, g, b] = D[bake.i]; d.set(x, y, z);
    if (bake.part === 0) { if (y > .035) { const c = addMat.uniforms.c.value.set(r, g, b).multiplyScalar(y); bake.sum.add(c);
        flatMat.uniforms.d.value.copy(d); flatMat.uniforms.m.value.copy(M); bakeMesh.material = flatMat; renderer.autoClear = true; renderer.setRenderTarget(maskRT); renderer.render(bakeScene, quadCam); addMat.uniforms.t.value = maskRT.texture; shadowRT.texture.generateMipmaps = false; fullscreen(addMat, shadowRT, false); } else n++;
      if (++bake.i === D.length) { bake.i = 0; bake.part = 1; shadowScale.value.set(1 / bake.sum.x, 1 / bake.sum.y, 1 / bake.sum.z); mip(); redraw(); }
    } else { const L = info.length * .62 + .4, A = new THREE.OrthographicCamera(-L, L, L, -L, 0, 2 * L); A.position.set(0, info.height / 2, 0).addScaledVector(d, L); A.up.set(Math.abs(y) > .95 ? 1 : 0, Math.abs(y) > .95 ? 0 : 1, 0); A.lookAt(0, info.height / 2, 0); A.updateMatrixWorld(); const a = A.projectionMatrix.clone().multiply(A.matrixWorldInverse);
      depthMat.uniforms.m.value.copy(M); depthMat.uniforms.a.value.copy(a); bakeMesh.material = depthMat; renderer.setClearColor(0xffffff, 1); renderer.autoClear = true; renderer.setRenderTarget(depthRT); renderer.render(bakeScene, quadCam); renderer.setClearColor(0, 0);
      const u = visMat.uniforms; u.p.value = merged.tp; u.n.value = merged.tn; u.z.value = depthRT.texture; u.m.value.copy(M); u.a.value.copy(a); u.d.value.copy(d); u.w.value = Math.min(40, (r + g + b) / 3); u.s0.value = bake.i < 176 ? 1 : 0; fullscreen(visMat, merged.rt, false);
      if (++bake.i === D.length) { finishBake(); bake = null; post({ type: 'ready' }); }
    }
  }
  renderer.autoClear = auto; renderer.setRenderTarget(null);
}
function mip() { shadowRT.texture.generateMipmaps = true; const p = renderer.properties.get(shadowRT.texture), gl = renderer.getContext(); renderer.state.bindTexture(gl.TEXTURE_2D, p.__webglTexture); gl.generateMipmap(gl.TEXTURE_2D); renderer.state.unbindTexture(); }
const ratioMat = new THREE.ShaderMaterial({ toneMapped: false, depthTest: false, uniforms: { t: { value: null } }, vertexShader: 'varying vec2 v; void main(){ v=uv; gl_Position=vec4(position.xy,0.,1.); }', fragmentShader: 'uniform sampler2D t; varying vec2 v; void main(){ vec4 s=texture2D(t,v); gl_FragColor=vec4(s.a>0.?s.r/s.a*.5:.1, s.b>0.?s.g/s.b:.2,0.,1.); }' });
function finishBake() {
  const { W, H, rt, out, spans } = merged; ratioMat.uniforms.t.value = rt.texture; fullscreen(ratioMat, out); const px = new Uint8Array(W * H * 4); renderer.readRenderTargetPixels(out, 0, 0, W, H, px);
  for (const [m, o, c] of spans) { const a = m.geometry.attributes.c3dLight; for (let i = 0; i < c; i++) { a.array[i * 2] = px[(o + i) * 4]; a.array[i * 2 + 1] = px[(o + i) * 4 + 1]; } a.needsUpdate = true; } redraw();
}

// ---- drawing: only when something changed ------------------------------------
function resize() { const w = canvas.clientWidth || innerWidth, h = canvas.clientHeight || innerHeight; if (!w || !h) return; renderer.setSize(w, h, false); setLens(w / h); redraw(); }
function setLens(aspect) { camera.aspect = aspect; const want = 40 * Math.PI / 180; camera.fov = THREE.MathUtils.clamp(2 * Math.atan(Math.tan(want / 2) / aspect) * 180 / Math.PI, 20, 50); camera.updateProjectionMatrix(); }
addEventListener('resize', () => { const f = fitDistance(); resize(); const g = fitDistance(); camera.position.sub(controls.target).multiplyScalar(g / f).add(controls.target); controls.update(); });
let slow = 4;
function tick() { requestAnimationFrame(tick); if (document.hidden) return; if (bake) { const t = performance.now(); bakeStep(slow); const e = performance.now() - t; slow = e > 24 ? Math.max(1, slow - 1) : Math.min(12, slow + 1); redraw(); } controls.update(); if (dirty) { dirty = false; renderer.render(scene, camera); } }
function report() { const c = info.credit; const txt = x => typeof x === 'string' ? x.slice(0, 200) : null;
  return { triangles: info.triangles, length: info.length, width: info.width, height: info.height, paint: info.paint, paintColor: info.paint == null ? null : '#' + materialAt(info.paint).color.getHexString(), adjust, matrix: fit.matrix.elements.slice(), title: txt(c.title), author: txt(c.author), license: txt(c.license), source: txt(c.source) }; }
const ray = new THREE.Raycaster(); let down = null;
canvas.addEventListener('pointerdown', e => { down = [e.clientX, e.clientY]; });
canvas.addEventListener('pointerup', e => { if (!down || !info || Math.hypot(e.clientX - down[0], e.clientY - down[1]) > 8) return; const r = canvas.getBoundingClientRect(); ray.setFromCamera(new THREE.Vector2((e.clientX - r.left) / r.width * 2 - 1, 1 - (e.clientY - r.top) / r.height * 2), camera);
  const h = ray.intersectObjects(meshes.filter(m => m.visible), false).find(x => !x.object.material.userData?.glass); if (!h) return; for (const [m, i] of info.materials) if (current(m) === h.object.material) post({ type: 'part', index: i, color: '#' + current(m).color.getHexString() }); });
canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); post({ type: 'lost' }); });

const guard = f => async (...a) => { try { return { ok: true, ...(await f(...a)) }; } catch (e) { return { ok: false, code: e.code ?? 'error', text: String(e.message ?? e).slice(0, 300) }; } };
window.car3d = {
  load: guard(load), clear, place: guard(setPlace), paint: setPaint, look,
  adjust(a) { if (!info) return null; Object.assign(adjust, a); yaw.rotation.y = 0; yaw.updateMatrixWorld(true); merged?.dispose(); applyFit(); look(); merge(); startBake(); redraw(); return report(); },
  busy: () => !!bake,
  photo(w = 2048, h = 1536) { const s = new THREE.Vector2(), r = renderer.getPixelRatio(), asp = camera.aspect, f = camera.fov; renderer.getSize(s); renderer.setPixelRatio(1); renderer.setSize(w, h, false); setLens(w / h); renderer.render(scene, camera); const d = canvas.toDataURL('image/jpeg', .92); renderer.setPixelRatio(r); renderer.setSize(s.x, s.y, false); camera.aspect = asp; camera.fov = f; camera.updateProjectionMatrix(); redraw(); return d; }
};
resize(); tick(); post({ type: 'start' });
