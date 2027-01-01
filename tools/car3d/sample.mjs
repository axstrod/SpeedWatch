// Builds car3d.sample.glb from Khronos "CarConcept" (CC BY 4.0): logos, plate and color variants removed.
import {NodeIO} from '@gltf-transform/core'; import {ALL_EXTENSIONS} from '@gltf-transform/extensions';
import {prune,dedup,textureCompress,quantize,weld} from '@gltf-transform/functions'; import sharp from 'sharp';
const io=new NodeIO().registerExtensions(ALL_EXTENSIONS); const d=await io.read(process.argv[2]); const r=d.getRoot();
for(const n of r.listNodes()) if(['License Plate','InteriorSteeringEmblem'].includes(n.getName())) n.dispose();
for(const e of r.listExtensionsUsed()) if(e.extensionName==='KHR_materials_variants') e.dispose();
for(const m of r.listMaterials()) if(m.getName()==='Tireside'){m.setBaseColorTexture(null).setNormalTexture(null).setMetallicRoughnessTexture(null).setBaseColorFactor([.018,.018,.018,1]).setMetallicFactor(0).setRoughnessFactor(.75)}
// front wheels: 30 degrees of steering down to 12
for(const n of r.listNodes()) if(/^WheelFront[LR]$/.test(n.getName())){
  const m=n.getMatrix(),a=18*Math.PI/180,c=Math.cos(a),s=Math.sin(a),o=m.slice();
  for(const k of [0,4,8]){o[k]=c*m[k]-s*m[k+1];o[k+1]=s*m[k]+c*m[k+1]} n.setMatrix(o)}
await d.transform(dedup(),prune(),weld(),quantize({quantizePosition:14}),textureCompress({encoder:sharp,targetFormat:'webp',resize:[1024,1024],quality:85}));
const a=r.getAsset(); a.extras={title:'Car Concept',author:'Eric Chadwick, Darmstadt Graphics Group GmbH (from a public domain model by Unity Fan)',license:'CC BY 4.0',source:'https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/CarConcept'};
await io.write('out/car3d.sample.glb',d);
