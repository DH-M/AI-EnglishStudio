'use strict';
// With no arguments produce an ignored, deterministic and directly openable artifact.
const fs = require('node:fs'), path = require('node:path'), crypto=require('node:crypto');
const root=path.resolve(__dirname,'../..'), courses=path.join(root,'ios/Resources/Courses');
const filename='My Room · P4.2 集成 v2（离线体验）.html';
const defaultPath=path.join(root,'artifacts','p42-integration','windows',filename);
const read=name=>fs.readFileSync(path.join(__dirname,name),'utf8');
function build(dest=defaultPath){
 // Delivery is always version-named; never use this command to overwrite the separate first lesson.
 if(path.basename(path.resolve(dest))!==filename)throw Error('Choose a directory using this exact versioned output filename: '+filename);
 const cfg=JSON.parse(fs.readFileSync(path.join(courses,'p42-formal/course-v2.json'),'utf8'));
 const media={}; for(const item of cfg.audio){
  const abs=path.resolve(courses,item.path), rel=path.relative(courses,abs);if(!rel||rel.startsWith('..')||path.isAbsolute(rel))throw Error('Illegal course path: '+item.id);
  const bytes=fs.readFileSync(abs), sha=crypto.createHash('sha256').update(bytes).digest('hex');
  if(!item.sha256 || sha.toLowerCase()!==item.sha256.toLowerCase())throw Error('Media digest mismatch: '+item.id);
  if(path.extname(abs).toLowerCase()!=='.m4a')throw Error('Unsupported audio format: '+item.id);
  media[item.id]='data:audio/mp4;base64,'+bytes.toString('base64');
 }
 const art=fs.readFileSync(path.join(root,'prototypes/p4-0/scene.js'),'utf8');
 // Use only original artwork. Export the artists' stateless shape functions without altering P4.0.
 const hook='global.RoomArt={render,layouts,objectBox};';if(art.split(hook).length!==2)throw Error('Review P4.0 vector adapter');
 const shapes=art.replace(hook,'global.P42Art={render,book,cup};');
 const safeJSON=x=>JSON.stringify(x).replace(/</g,'\\u003c').replace(/\u2028/g,'\\u2028').replace(/\u2029/g,'\\u2029');
 const html=read('page.html').replace('/*P42_STYLE*/',()=>read('styles.css')).replace('/*P42_APP*/',()=>['const CFG='+safeJSON(cfg)+';','const MEDIA='+safeJSON(media)+';',shapes,read('model.js'),read('player.js'),read('app.js')].join('\n'));
 fs.mkdirSync(path.dirname(dest),{recursive:true});fs.writeFileSync(dest,html,{encoding:'utf8'});return dest;
}
if(require.main===module)console.log(build(process.argv[2]&&path.resolve(process.argv[2])));
module.exports={build,defaultPath,filename};