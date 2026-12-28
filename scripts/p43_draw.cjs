// Local illustration authoring only. This file, Node, and sharp do not enter the app.
// Original warm-paper reading corners. Base art is the same approved scene A geometry as P41Vectors.
'use strict';
const fs=require('node:fs'), path=require('node:path'),vm=require('node:vm');
const sharp=require(process.env.P43_SHARP_MODULE || 'sharp');
const root=path.resolve(__dirname,'..'), courses=path.join(root,'ios','Resources','Courses');
const dest=process.argv[2]; if(!dest)throw Error('Provide an empty scratch directory');
if(fs.existsSync(dest))throw Error('Refuse to overwrite existing artwork');fs.mkdirSync(dest,{recursive:true});
const native=JSON.parse(fs.readFileSync(path.join(courses,'p42-formal','course.json'),'utf8'));
const context={window:{}};vm.runInNewContext(fs.readFileSync(path.join(root,'prototypes','p4-0','scene.js'),'utf8'),context,{timeout:1000});
const art=context.window.RoomArt,original=structuredClone(art.layouts.A);
const scale=2,W=390,H=402;
const round=n=>Math.round(n*1e6)/1e6;
function hotspot(id,rect,placement){const o={id,rect:rect.map(round)};if(placement)o.placement=placement;return o;}
const baseLayouts=Object.fromEntries(native.layoutPresets.map(p=>[p.id,p.placements]));
baseLayouts['under-desk-drill']={...baseLayouts.morning,cup:'under-desk'};
const images=[];
function baseScene(id,placements){
  const layout=structuredClone(original);
  const objects=native.objects.map(o=>{
    let cx=o.x+o.w/2,cy=o.y+o.h/2;
    let zone=native.zones.find(z=>z.id===placements[o.id]);
    if(zone){ cx=zone.anchorX;cy=zone.anchorY;if(o.id==='cup'&&zone.id==='on-desk')cx=.27;
      if(o.id==='cup'&&zone.id==='under-desk')cx=.52;
      if(o.id==='cup'&&zone.id==='on-chair'&&placements.book==='on-chair')cx=.90;
      layout[o.id]=[original[o.id][0]+(cx-o.x-o.w/2)*W,original[o.id][1]+(cy-o.y-o.h/2)*H];
    }
    return hotspot(o.id,[cx-o.w/2,cy-o.h/2,o.w,o.h],placements[o.id] || (o.id==="picture" ? "on-wall" : undefined));
  });
  Object.assign(art.layouts.A,layout);
  const svg=art.render('A',{id:'p43'}).replace(/viewBox="0 0 390 420"/,'viewBox="0 5 390 402" width="780" height="804"');
  return {svg,objects};
}
const desk=`<g stroke-linejoin="round"><ellipse cx="117" cy="329" rx="109" ry="12" fill="#665448" opacity=".12"/>
<path d="M32 223l9 2-7 100-9 0zM186 224l10-1 14 100-10 0z" fill="#8b5c43" stroke="#72523f"/>
<path d="M61 209h8v89h-6zM168 205h7l8 92h-7z" fill="#97745a"/>
<path d="M15 218l26-45 153-5 36 42-14 14-194 5z" fill="#b87f55" stroke="#795738" stroke-width="2"/>
<path d="M16 216l25-42 151-4 35 39-201 13z" fill="url(#deskTop)" stroke="#ac7955" stroke-width="1.5"/>
<path d="M29 218l192-10M46 182l135-5M33 204l112-7" fill="none" stroke="#f0c48d" opacity=".58" stroke-width="1.6"/>
<path d="M38 231l155-5-3 21-149 3z" fill="#a77a55" stroke="#826042"/>
<path d="M100 236l38-2" stroke="#74593e" stroke-width="3.2" stroke-linecap="round"/></g>`;
const chair=`<g stroke-linejoin="round"><ellipse cx="306" cy="334" rx="54" ry="9" fill="#665448" opacity=".13"/>
<path d="M271 239l-9 88 7 1 15-80zM331 237l15 90 7-1-11-90zM281 193l4 110h6l4-107zM325 192l4 110h6l-1-110z" fill="#805b41" stroke="#735039" stroke-width="1.6"/>
<path d="M270 154l4 88 6 1 0-88zM330 152l2 88h7l-1-90z" fill="#8b684c" stroke="#71543e"/>
<path d="M268 152q34-10 71-2l-1 26q-36-6-68 1z" fill="#b6875d" stroke="#816146" stroke-width="2.5"/>
<path d="M278 157q28-5 53-1m-49 8q20-4 43-1" fill="none" stroke="#dfb58c" stroke-width="2"/>
<path d="M258 237l17-18 60-3 18 20-14 10-69 2z" fill="#b88b63" stroke="#805b43" stroke-width="2.5"/>
<path d="M264 235l14-14 56-3 14 15-71 7z" fill="#cca786"/><path d="M270 243l71-5" fill="none" stroke="#ead0a7" stroke-width="2"/></g>`;
const pen=`<g transform="translate(111 191) rotate(-14)" stroke-linejoin="round"><ellipse cx="1" cy="8" rx="46" ry="4" fill="#564a42" opacity=".23"/>
<path d="M-44 2l12-5h53l7 2 5 5-7 5h-56z" fill="#275c71" stroke="#274852" stroke-width="2"/>
<path d="M-44 2l13-5 4 12z" fill="#d3d1bd" stroke="#5c625b"/><path d="M-44 2l3 0" stroke="#262f31" stroke-width="2"/>
<path d="M-25-2h45v3h-44z" fill="#76a4ac"/><path d="M2-4h23q8 0 8 7" fill="none" stroke="#e8d7aa" stroke-width="2.5" stroke-linecap="round"/>
<path d="M-3-1v8" stroke="#c5b58f" stroke-width="2"/></g>`;
const notebook=`<g transform="translate(301 229) rotate(-6)" stroke-linejoin="round"><ellipse cx="5" cy="6" rx="36" ry="4" fill="#4e4a42" opacity=".22"/>
<path d="M-31-22l56-3 9 28-55 4z" fill="#e2cba4" stroke="#6c644d" stroke-width="2"/>
<path d="M-32-25l57-3 8 26-55 4z" fill="#bc7159" stroke="#795544" stroke-width="1.7"/><path d="M-22-22l4 22" stroke="#e0a181" stroke-width="2"/>
<path d="M-6-20l24-1 2 7-25 1z" fill="#f2dcba"/><path d="M-28-20q-7-3-4 3m6 3q-8-3-4 3m5 2q-7-1-3 3" fill="none" stroke="#495e5c" stroke-width="2.3" stroke-linecap="round"/>
<path d="M1 1l4 8 4-4 3 2-1-8" fill="#588176"/></g>`;
const pencil=`<g transform="translate(111 192) rotate(-14)" stroke-linejoin="round"><ellipse cx="1" cy="7" rx="46" ry="4" fill="#564a42" opacity=".20"/>
<path d="M-45 2l11-6h61v11h-61z" fill="#dba651" stroke="#73573a" stroke-width="1.8"/>
<path d="M-45 2l11-6v11z" fill="#e4c59b"/><path d="M-45 2l5-2v5z" fill="#343d39"/>
<path d="M-33-2h58v3h-58z" fill="#f6d677"/><path d="M-34 5h58" stroke="#be833d" stroke-width="2"/>
<path d="M23-4h7v11h-7z" fill="#bec2b6" stroke="#6d7670"/><path d="M30-4h5q6 0 6 5t-6 6h-5z" fill="#cf907d" stroke="#9b6a59" stroke-width="1.2"/></g>`;
const bag=`<g transform="translate(303 231)" stroke-linejoin="round"><ellipse cx="1" cy="4" rx="32" ry="5" fill="#504a40" opacity=".23"/>
<path d="M-17-47q-23 12-14 44l7 3 5-11" fill="none" stroke="#3f625d" stroke-width="5"/>
<path d="M-10-51q3-14 15-4l2 6" fill="none" stroke="#476862" stroke-width="5"/>
<path d="M-24-30q1-23 23-23t27 23l3 31q-25 8-56 1z" fill="#587e77" stroke="#3d5b52" stroke-width="2.2"/>
<path d="M-18-28q1-17 18-17t20 15" fill="none" stroke="#b0c2a3" stroke-width="2"/>
<path d="M-16-16q15-7 34-2l3 19q-20 4-38 0z" fill="#b98757" stroke="#6b6546" stroke-width="1.4"/>
<path d="M-14-11l29-2" stroke="#dfbc81" stroke-width="2"/><path d="M10-11l1 7" stroke="#635d49" stroke-width="2"/>
<path d="M-4-37h11v6H-4z" fill="#e5d5b4"/></g>`;
const lamp=`<g transform="translate(115 196)" stroke-linejoin="round"><ellipse cx="1" cy="3" rx="38" ry="6" fill="#604b3b" opacity=".24"/>
<path d="M-28 0q4-9 29-9 17 0 24 5l-2 5q-24 5-51 0z" fill="#547060" stroke="#3f594c" stroke-width="2"/>
<path d="M-2-5l-7-42 21-32" stroke="#566e5d" stroke-width="7" fill="none" stroke-linecap="round"/>
<circle cx="-9" cy="-47" r="5" fill="#d3aa71" stroke="#506452" stroke-width="2"/>
<g transform="translate(14 -80) rotate(20)"><path d="M-8 -8q8-9 17 0l13 23q-21 13-44 1z" fill="#6d896f" stroke="#475e4d" stroke-width="2"/>
<ellipse cx="0" cy="16" rx="21" ry="5" fill="#f1d298" stroke="#53654c" stroke-width="2"/><path d="M-8-3l-7 14" stroke="#a6b59a" stroke-width="2"/></g></g>`;
const clock=`<g transform="translate(282 76)"><circle cx="2" cy="5" r="31" fill="#776950" opacity=".22"/>
<circle r="32" fill="#a57451" stroke="#735940" stroke-width="2.4"/><circle r="27" fill="#f6ebcc" stroke="#c5a478" stroke-width="2"/>
${Array.from({length:12},(_,i)=>`<path transform="rotate(${30*i})" d="M0-24v${i%3===0?5:3}" stroke="#78684d" stroke-width="${i%3===0?2:1.2}"/>`).join('')}
<path d="M-11-8L0 0l11-15" stroke="#495f54" stroke-width="2.9" fill="none" stroke-linecap="round"/><circle r="2.4" fill="#b18552"/></g>`;
const N=(x,y,w,h)=>[x/W,y/H,w/W,h/H];
function vignette(id){
 const evening=id==='evening-reading',school=id==='school-prep';
 const svg=`<svg xmlns="http://www.w3.org/2000/svg" width="780" height="804" viewBox="0 0 390 402">
 <defs><linearGradient id="wall" x1="0" x2="1" y1="0" y2="1"><stop stop-color="${evening?'#ddd4be':school?'#f0e2c3':'#f2e7cf'}"/><stop offset="1" stop-color="${evening?'#afa997':'#d8ccb4'}"/></linearGradient>
 <linearGradient id="deskTop" x2=".9" y2="1"><stop stop-color="#d8ac7c"/><stop offset="1" stop-color="#bb865d"/></linearGradient>
 <pattern id="grain" width="13" height="15" patternUnits="userSpaceOnUse"><circle cx="2" cy="4" r=".6" fill="#775c47" opacity=".12"/><circle cx="11" cy="10" r=".55" fill="#fff" opacity=".17"/></pattern></defs>
 <path fill="url(#wall)" d="M0 0h390v402H0z"/><path d="M0 246l390-11v167H0z" fill="${evening?'#a68d74':'#b19677'}"/><path d="M0 245l390-12v6L0 252z" fill="#c5ae8e"/>
 <g stroke="#816b53" fill="none" stroke-width="1" opacity=".5"><path d="M0 281l390-18M0 336l390-25M10 402l142-161m93 160l-3-165m139 162l-78-163"/></g>
 <path d="M0 63l105-63h89L0 154z" fill="#fff9dc" opacity="${evening?'.12':'.4'}"/><path d="M0 165L197 0h21L0 188z" fill="#fff5d1" opacity=".24"/>
 <path d="M0 90l390-7m-390 9l390-7" fill="none" stroke="#b3a48b" opacity=".24"/>
 <path d="M23 320l286-20 48 35-303 32z" fill="${evening?'#78877a':'#829483'}" opacity=".71"/><path d="M38 325l267-18 34 25-283 27z" fill="none" stroke="#d7d5b2" opacity=".7"/>
 ${evening?'':chair}${desk}${evening?clock+lamp:school?bag+pencil:notebook+pen}
 <path d="M0 0h390v402H0z" fill="url(#grain)"/></svg>`;
 const objects=[hotspot('desk',N(37,214,140,34))];
 if(!evening)objects.push(hotspot('chair',N(266,147,76,35)));
 if(evening)objects.push(hotspot('lamp',N(82,102,74,100),'on-desk'),hotspot('clock',N(249,43,66,66),'on-wall'));
 else if(school)objects.push(hotspot('pencil',N(62,176,94,33),'on-desk'),hotspot('bag',N(267,166,69,73),'on-chair'));
 else objects.push(hotspot('pen',N(61,175,94,33),'on-desk'),hotspot('notebook',N(262,196,78,42),'on-chair'));
 return {svg,objects};
}
async function render(id,g){
 const file=id+'.png', output=path.join(dest,file);
 await sharp(Buffer.from(g.svg)).png({compressionLevel:9,palette:false}).toFile(output);
 const m=await sharp(output).metadata();if(m.width!==W*scale||m.height!==H*scale)throw Error('bad raster geometry');
 images.push({id,path:'p43-speaking/images/'+file,width:m.width,height:m.height,objects:g.objects,origin:id in baseLayouts?'original-room-geometry':'studio-original-corner',license:'studio-original'});
}
(async()=>{for(const [id,placements] of Object.entries(baseLayouts))await render(id,baseScene(id,placements));for(const id of ['writing-corner','school-prep','evening-reading'])await render(id,vignette(id));fs.writeFileSync(path.join(dest,'image-geometry.json'),JSON.stringify(images,null,2)+'\n');console.log('Rendered six original course figures.');})().catch(e=>{console.error(e);process.exitCode=1});
