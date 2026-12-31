const {chromium}=require('playwright');const http=require('http'),fs=require('fs'),path=require('path');
const [,,model,places,W='1000',H='750',js='']=process.argv;
const T={html:'text/html',js:'text/javascript',json:'application/json',jpg:'image/jpeg',glb:'model/gltf-binary'};
const s=http.createServer((q,r)=>{const n=path.basename(q.url);const f=n==='model'?model:'out/'+n;if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[f.split('.').pop()]||'application/octet-stream'});fs.createReadStream(f).pipe(r)}).listen(0,async()=>{
const b=await chromium.launch({args:['--use-gl=angle','--use-angle=swiftshader','--enable-unsafe-swiftshader','--ignore-gpu-blocklist']});const p=await b.newPage({viewport:{width:+W,height:+H}});p.on('console',m=>console.log('>',m.text().slice(0,500)));p.on('pageerror',e=>console.log('ERR',e.message));
await p.goto(`http://localhost:${s.address().port}/car3d.html`);
for(const pl of places.split(',')){ if(pl===places.split(',')[0]) console.log(JSON.stringify(await p.evaluate(()=>car3d.load('model'))).slice(0,900)); console.log(JSON.stringify(await p.evaluate(x=>car3d.place(x),pl))); if(js) console.log(JSON.stringify(await p.evaluate(js))); const t=Date.now(); await p.waitForFunction(()=>!car3d.busy(),null,{timeout:150000}); console.log(pl,'bake',Date.now()-t); await p.waitForTimeout(600); await p.screenshot({path:`/tmp/out/v-${pl}.png`}) }
await b.close();s.close()});
