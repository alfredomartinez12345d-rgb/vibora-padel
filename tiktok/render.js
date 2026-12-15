// Renderiza lima.html fotograma a fotograma: node render.js [prueba]  (prueba = solo fotogramas clave)
const {chromium}=require('playwright');const fs=require('fs'),path=require('path');
const FPS=30,DUR=16.5,dir=path.join(__dirname,'fr');
(async()=>{const b=await chromium.launch({args:['--allow-file-access-from-files']});
  const p=await b.newPage({viewport:{width:1080,height:1920},deviceScaleFactor:1});
  const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.goto('file://'+path.resolve(process.argv[3]||path.join(__dirname,'video.html')));await p.evaluate(()=>document.fonts.ready);await p.waitForTimeout(800);
  const prueba=process.argv[2]==='prueba';
  const ts=prueba?[9.8,10.8,11.6,12.4,16.2]:[...Array(FPS*DUR).keys()].map(i=>i/FPS);
  fs.mkdirSync(prueba?path.join(__dirname,'clave'):dir,{recursive:true});
  for(let i=0;i<ts.length;i++){await p.evaluate(t=>window.render(t),ts[i]);
    const out=prueba?path.join(__dirname,'clave',`t${ts[i].toFixed(1)}.jpg`):path.join(dir,`f${String(i).padStart(4,'0')}.jpg`);
    await p.screenshot({path:out,type:'jpeg',quality:prueba?70:93});
    if(!prueba&&i%60===0)console.log('fotograma',i)}
  console.log('errores',JSON.stringify(errs));await b.close()})();
