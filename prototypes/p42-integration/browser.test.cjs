'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {build,defaultPath}=require('./build.cjs'),{openEdge}=require('./edge-session.cjs');
const out=path.dirname(defaultPath), profiles=path.join(out,'.qa');
const course=JSON.parse(fs.readFileSync(path.join(__dirname,'../../ios/Resources/Courses/p42-formal/course-v2.json')));
const key='englishStudio.p42.offlinePreview.v2.'+course.courseID,K=JSON.stringify(key), S='JSON.parse(localStorage.getItem('+K+'))';
const cmd=x=>'[data-cmd="'+x+'"]',obj=x=>'[data-object="'+x+'"]',zone=x=>'[data-zone="'+x+'"]',n=x=>JSON.stringify(x);
async function open(t,mobile=false,source=defaultPath){
 fs.mkdirSync(profiles,{recursive:true});const p=await openEdge({edge:process.env.P4_EDGE||path.join(process.env['ProgramFiles(x86)']||process.env.ProgramFiles,'Microsoft','Edge','Application','msedge.exe'),profileDir:profiles,html:source,mobile});
 t.after(()=>p.close());await p.until('document.querySelector("[data-cmd=welcome]")||document.querySelector("#screen h2")');assert.equal(await p.evaluate('navigator.onLine'),false);return p;
}
async function pageReload(p){await p.send('Page.reload',{ignoreCache:true});await p.until('document.readyState==="complete"&&document.querySelector("#screen h2")');}
const click=(p,id)=>p.tap(cmd(id));const quiet=p=>{assert.deepEqual(p.errors,[]);assert.deepEqual(p.attemptedNetwork,[]);};
const model=p=>p.evaluate(S);
async function core(p){await click(p,'welcome');await click(p,'core');}
async function listen(p,slow=false){await click(p,slow?'slow':'hear');await p.until(S+'.session.task.heard === true');}
async function autoNext(p){
 const {session}=await model(p);
 if(session.index===session.ids.length-1)await p.until(S+'.session.done');
 else await p.until(S+'.session.index==='+ (session.index+1)+'&&'+S+'.session.task.heard');
}
async function snap(p,file){await p.screenshot(path.join(out,file+'.png'));}
build();
test('real file: welcome, free recognition, actual slow + replays, wrong correction, assistance, refresh, no next-answer leak', {timeout:100000},async t=>{
 const p=await open(t,true);await p.tap(cmd('explore'));await p.tap(obj('cup'));assert.equal((await model(p)).session,null);assert.equal((await model(p)).exploration[0].objectID,'cup');await p.until('document.querySelector(".pad").textContent.includes("杯子")');await click(p,'core');
 assert.equal(await p.evaluate('document.body.innerText.includes("Find the book.")'),false);
 assert.equal(await p.evaluate('document.querySelectorAll("#room [data-object]").length'),course.objects.length);
 await p.tap(obj('book'));assert.equal((await model(p)).session.task.outcome,null);
 await listen(p,true);let st=await model(p);assert.equal(st.session.task.replays,0);assert.equal(st.session.task.slow,true);
 await p.tap(obj('cup'));await click(p,'undo');await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.finished"&&f.source==="system")');
 assert.equal((await model(p)).session.task.wrong,0);await click(p,'hear');await p.until(S+'.session.task.replays===1');
 await click(p,'help');assert.deepEqual((await model(p)).session.task.assists,[]);await click(p,'hint:english');await p.until("document.querySelector('#sheet').textContent.includes('Find the book.')");await click(p,'closeHelp');await pageReload(p);await click(p,'continue');
 assert.ok((await model(p)).session.task.assists.includes('english'));await p.tap(obj('book'));assert.equal((await model(p)).session.task.outcome.condition,'assisted');await autoNext(p);
 assert.equal((await model(p)).session.task.id,'S04b');assert.equal(await p.evaluate('document.querySelector("#screen").textContent.includes("Find the cup.") || document.querySelector("#sheet").textContent.includes("Find the cup.")'),false);
 await snap(p,'01-Listening');quiet(p);
});
test('real file: complete four, same-day dedup, goals/growth independent; actual drag cancel & drop, extension entry', {timeout:140000},async t=>{
 const p=await open(t,false);await core(p);for(const [i,id] of ['book','cup','desk'].entries()){if(!i)await listen(p);await p.tap(obj(id));assert.equal((await model(p)).session.task.outcome.condition,'independent');await autoNext(p);}
 async function xy(selector){return p.evaluate('(()=>{let r=document.querySelector('+n(selector)+').getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()');}
 const from=await xy(obj('book'));async function drag(to){await p.send('Input.dispatchMouseEvent',{type:'mousePressed',button:'left',buttons:1,clickCount:1,...from});await p.send('Input.dispatchMouseEvent',{type:'mouseMoved',button:'left',buttons:1,...to});await p.send('Input.dispatchMouseEvent',{type:'mouseReleased',button:'left',buttons:0,clickCount:1,...to});}
 let room=await p.evaluate('(()=>{let r=document.querySelector("#room").getBoundingClientRect();return {x:r.x,y:r.y,w:r.width,h:r.height}})()');await drag({x:room.x+7,y:room.y+7});assert.equal((await model(p)).session.task.wrong,0);assert.equal((await model(p)).session.task.outcome,null);
 const z=course.zones.find(z=>z.id==='on-desk');await drag({x:room.x+(z.x+z.w*.7)*room.w,y:room.y+(z.y+z.h*.6)*room.h});await p.until(S+'.session.task.outcome?.kind==="completed"');await snap(p,'02-Placement');await autoNext(p);
 let st=await model(p);assert.equal(st.session.done,true);assert.equal(st.session.outcomes.reduce((n,o)=>n+o.xp,0),20);await snap(p,'03-Summary');await click(p,'settings');
 await p.evaluate('let s=document.querySelector("#goal");s.value="1";s.dispatchEvent(new Event("change",{bubbles:true}));');await click(p,'growth');await click(p,'back');
 assert.equal(await p.evaluate('document.querySelector("#screen").innerText.includes("累计 20 XP")'),false);assert.equal(await p.evaluate('document.querySelector("#screen").innerText.includes("目标 1 项（已达标）")'),true);
 await click(p,'extension');await click(p,'segment:position');await listen(p);await p.tap(obj('cup'));assert.equal(await p.evaluate('document.querySelectorAll("[data-zone]").length'),course.zones.length);await p.tap(zone('on-chair'));assert.equal((await model(p)).session.task.outcome.xp,0);
 await click(p,'home');await click(p,'restart');await listen(p);await p.tap(obj('book'));assert.equal((await model(p)).session.task.outcome.xp,0);quiet(p);
});
test('real file: detail playback, accurate chunk/whole labels, close stops looping, skip/partial summary and no generated evidence', {timeout:90000},async t=>{
 const p=await open(t);await core(p);await click(p,'cards');await click(p,'card:card-book');assert.equal(await p.evaluate('document.querySelector("#sheet").textContent.includes("/bʊk/")'),false);await click(p,'phonics');assert.equal(await p.evaluate('document.querySelector("#sheet").textContent.includes("/bʊk/")'),true);await click(p,'sound:word-book');
 await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.finished"&&f.scope==="detail")');await click(p,'closeHelp');assert.equal((await model(p)).session.task.heard,false);
 for(let i=0;i<3;i++){await click(p,'skip');}
 await click(p,'listen');const cid=course.tasks.find(x=>x.id==='S05').chunkIDs[0],aid=course.chunks.find(x=>x.id===cid).audioID;
 await click(p,'detail:'+aid);await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.finished"&&f.id==='+n(aid)+')');await click(p,'loop:'+aid);await click(p,'closeHelp');await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.interrupted"&&f.reason==="sheet.closed")');assert.equal((await model(p)).session.task.heard,false);await click(p,'skip');
 assert.equal((await model(p)).session.outcomes.filter(o=>o.kind==='completed').length,0);assert.deepEqual((await model(p)).awards,{});quiet(p);
});
test('real file: refused writes and corrupt simulation retain prior record, next task is unrevealed after retry', {timeout:90000},async t=>{
 const p=await open(t);await core(p);await listen(p);await click(p,'help');await click(p,'hint:chinese');await click(p,'closeHelp');
 const before=await p.evaluate('localStorage.getItem('+K+')');await p.evaluate('window.origSet=Storage.prototype.setItem;Storage.prototype.setItem=function(){throw Error("synthetic quota")};');await p.tap(obj('book'));await p.until('document.body.textContent.includes("记录没有保存")&&!!document.querySelector("[data-cmd=retrySave]")');assert.equal(await p.evaluate('localStorage.getItem('+K+')'),before);
 await p.evaluate('Storage.prototype.setItem=window.origSet');await click(p,'retrySave');await click(p,'next');assert.equal((await model(p)).session.task.id,'S04b');assert.equal(await p.evaluate('document.querySelector(".phone").innerText.includes("找到那个杯子")'),false);
 await p.evaluate('localStorage.setItem('+K+',"synthetic unknown format")');await pageReload(p);assert.equal(await p.evaluate('localStorage.getItem('+K+')'),'synthetic unknown format');assert.equal(await p.evaluate('document.querySelector("#screen h2").textContent'),'保留原记录');quiet(p);
});
test('real file: every extension segment across object discovery, pickup, mixed placement and a rearranged transfer room', {timeout:160000},async t=>{
 const p=await open(t,false);for(const stage of ['discover','handle','position','transfer']){
  await click(p,'segments');await click(p,'segment:'+stage);const list=course.tasks.filter(q=>q.group==='extension'&&q.stage===stage);
  for(const q of list){assert.equal((await model(p)).session.task.id,q.id);if(q===list[0])await listen(p);
   if(q.action==='place'){await p.tap(obj(q.target));const z=course.zones.find(z=>z.destination===q.destination&&z.relation===q.relation);await p.tap(zone(z.id));}
   else await p.tap(obj(q.target));
   assert.equal((await model(p)).session.task.outcome?.kind,'completed',q.id);assert.equal((await model(p)).session.task.outcome.xp,0);
   await autoNext(p);
  }
  assert.equal((await model(p)).session.done,true);await click(p,'home');
 }quiet(p);
});
test('real file: skipped movement never marks future no-op as completion; real change after explicitly opting into a new start', {timeout:50000},async t=>{
 const p=await open(t,false);await click(p,'segments');await click(p,'segment:position');for(let i=0;i<2;i++){await click(p,'skip');}
 await listen(p);await p.tap(obj('cup'));await p.tap(zone('on-desk'));const before=await model(p);assert.equal(before.session.task.outcome,null);assert.equal(before.session.positions.cup,undefined);assert.equal(before.session.task.needsSetup,true);
 await click(p,'restage');await p.tap(obj('cup'));await p.tap(zone('on-desk'));assert.equal((await model(p)).session.task.outcome.kind,'completed');quiet(p);
});
test('real file: rapid replay/stop/navigation cancels old signals; synthetic missing clip fails closed with usable skip', {timeout:45000},async t=>{
 const p=await open(t,false);await core(p);await click(p,'hear');await click(p,'slow');await click(p,'hear');await new Promise(r=>setTimeout(r,1400));assert.equal((await model(p)).session.task.heard,false);
 await p.evaluate('window.realPlay=HTMLMediaElement.prototype.play; HTMLMediaElement.prototype.play=function(){return Promise.reject(new Error("synthetic unavailable media"))};');await click(p,'hear');await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.failed")');assert.equal((await model(p)).session.task.heard,false);
 await click(p,'help');await click(p,'hint:english');await click(p,'closeHelp');await p.tap(obj('book'));let outcome=(await model(p)).session.task.outcome;assert.equal(outcome.condition,'visual');assert.equal(outcome.xp,5);assert.equal(outcome.heard,false);
 await click(p,'next');await click(p,'skip');assert.equal((await model(p)).session.task.id,'S04c');await p.evaluate('HTMLMediaElement.prototype.play=window.realPlay');quiet(p);
});
test('real browser: AX first listen conceals target; unrelated card vs actually seeing current target, all media decode', {timeout:60000},async t=>{
 const p=await open(t,true);await core(p);await p.send('Accessibility.enable');const ax=(await p.send('Accessibility.getFullAXTree')).nodes.filter(n=>!n.ignored);
 assert.ok(ax.some(n=>n.role.value==='button'&&n.name.value==='书'));assert.ok(ax.some(n=>n.role.value==='button'&&n.name.value==='杯子'));
 assert.ok(!ax.some(n=>/Find the book|找到那本书/.test(n.name?.value||'')));
 await click(p,'cards');await click(p,'card:card-cup');await click(p,'closeHelp');assert.deepEqual((await model(p)).session.task.assists,[]);
 await click(p,'explore');await p.tap(obj('book'));await click(p,'continue');assert.ok((await model(p)).session.task.assists.includes('exploredTarget'));
 await listen(p);await p.tap(obj('book'));const o=(await model(p)).session.task.outcome;assert.equal(o.condition,'assisted');assert.equal(o.newBadges.length,0);
 const decoded=await p.evaluate('(async()=>{const ctx=new AudioContext();try{const results=[];for(const [id,url] of Object.entries(MEDIA)){const bytes=Uint8Array.from(atob(url.split(",")[1]),c=>c.charCodeAt(0));const buf=await ctx.decodeAudioData(bytes.buffer);results.push({id,seconds:buf.duration});}return results;}finally{await ctx.close();}})()');
 assert.equal(decoded.length,course.audio.length);assert.ok(decoded.every(x=>x.seconds>0));quiet(p);
});

test('Edge plays instruction, word and close listening at the selected media rate', {timeout:60000},async t=>{
 const p=await open(t);await core(p);
 // Observe the media element after source selection, independently of model flags.
 await p.evaluate(`window.actualRates=[];window.Audio=class extends Audio {
  constructor(){super();this.addEventListener('playing',()=>window.actualRates.push(this.playbackRate),{once:true});}
 };true`);
 const expected=[];
 async function check(id,rate){
  await click(p,id);expected.push(rate);
  await p.until('window.actualRates.length>='+expected.length);
  assert.deepEqual(await p.evaluate('window.actualRates'),expected);
 }
 await check('slow',0.8);await p.until(S+'.session.task.heard');
 await check('hear',1);await click(p,'cards');await click(p,'card:card-book');
 await check('slowclip:word-book',0.8);await check('sound:word-book',1);await click(p,'closeHelp');
 await click(p,'listen');
 const id=course.tasks.find(k=>k.id==='S04a').audioID;
 await check('slowclip:'+id,0.8);await check('detail:'+id,1);
 await click(p,'closeHelp');quiet(p);
});
test('correct feedback and the quiet gap can pause; leaving cancels automatic advance', {timeout:60000},async t=>{
 const p=await open(t);await core(p);await listen(p);
 await p.evaluate(`window.lastSound=null;window.Audio=class extends Audio{
  constructor(){super();window.lastSound=this;}
 };true`);
 await p.tap(obj('book'));await click(p,'toggleFollow');
 assert.equal(await p.evaluate('window.lastSound.paused'),true);
 await new Promise(resolve=>setTimeout(resolve,1200));
 assert.equal((await model(p)).session.index,0);
 await click(p,'toggleFollow');
 await p.until('window.lastSound.ended');await click(p,'toggleFollow');
 await new Promise(resolve=>setTimeout(resolve,1100));
 assert.equal((await model(p)).session.index,0);
 await click(p,'toggleFollow');await autoNext(p);
 const q=(await model(p)).session.task;
 assert.equal(q.id,'S04b');assert.equal(q.replays,0);
 await p.tap(obj('cup'));await p.until('window.lastSound.ended');
 await click(p,'explore');await new Promise(resolve=>setTimeout(resolve,1100));
 assert.equal((await model(p)).session.index,1);
 await click(p,'continue');await click(p,'next');
 await p.until(S+'.session.task.heard');assert.equal((await model(p)).session.task.id,'S04c');quiet(p);
});
test('V2 Edge: six Sam word-only tasks; resumed sequence; no core rewards; each card accessible', {timeout:110000},async t=>{
 const p=await open(t);await click(p,'wordMode');const first=(await model(p)).session;assert.equal(first.ids.length,6);assert.equal(new Set(first.ids).size,6);
 await pageReload(p);await click(p,'continue');assert.deepEqual((await model(p)).session.ids,first.ids);assert.equal((await model(p)).session.task.heard,false);
 await listen(p);for(let i=0;i<first.ids.length;i++){const k=course.wordTasks.find(w=>w.id===first.ids[i]);assert.equal(course.audio.find(a=>a.id===k.audioID).text.toLowerCase().replace(/[.!]/g,''),k.target);
 await p.tap(obj(k.target));assert.equal((await model(p)).session.task.outcome.xp,0);await autoNext(p);}
 assert.deepEqual((await model(p)).awards,{});await click(p,'home');await click(p,'randomMode');assert.ok((await model(p)).session.ids.length>0);assert.equal((await model(p)).session.mode,'random');quiet(p);
});
test('V2 Edge: card-linked practice restores attempt, help, room; explicit queue marking', {timeout:65000},async t=>{
 const p=await open(t);await core(p);await click(p,'help');await click(p,'hint:english');await click(p,'closeHelp');const old=(await model(p)).session;
 await click(p,'cards');assert.equal(await p.evaluate('Array.from(document.querySelectorAll("#sheet [data-cmd]")).filter(x=>x.dataset.cmd.startsWith("card:")).length'),6);
 await click(p,'card:card-book');await click(p,'cardPractice:book');assert.equal((await model(p)).session.mode,'card');await listen(p);await p.tap(obj('book'));await autoNext(p);assert.equal((await model(p)).session.outcomes[0].xp,0);assert.equal((await model(p)).session.outcomes[0].condition,'assisted');
 await click(p,'returnCard');const restored=(await model(p)).session;assert.equal(restored.task.attempt,old.task.attempt);assert.deepEqual(restored.positions,old.positions);assert.ok(restored.task.assists.includes('english'));
 await listen(p);await p.tap(obj('book'));await autoNext(p);for(let i=0;i<3;i++){await click(p,'skip');}
 await click(p,'mark:S04a');await click(p,'reviewQueue');const has='Array.from(document.querySelectorAll("[data-cmd]")).some(x=>x.dataset.cmd==="reviewOne:S04a")';assert.equal(await p.evaluate(has),true);await click(p,'remove:S04a');assert.equal(await p.evaluate(has),false);quiet(p);
});

test('V2 Edge: staged guide never submits a formal answer; temporary pickup returns to the original room', {timeout:55000},async t=>{
 const p=await open(t);await core(p);for(let i=0;i<3;i++){await click(p,'skip');}
 const prior=(await model(p)).session;await click(p,'guided');await click(p,'guideNext');await p.tap(obj('book'));
 let st=(await model(p)).session;assert.equal(st.task.outcome,null);assert.deepEqual(st.positions,prior.positions);assert.ok(st.task.facts.some(f=>f.kind==='guide.practice'&&f.temporary));
 await click(p,'guideNext');await click(p,'guideNext');await click(p,'guidePlay');await p.until(S+'.session.task.facts.some(f=>f.kind==="demo.finished"&&f.type==="guided")');await click(p,'closeHelp');
 st=(await model(p)).session;assert.equal(st.task.outcome,null);assert.deepEqual(st.positions,prior.positions);await listen(p);await p.tap(obj('book'));await p.tap(zone('on-desk'));assert.equal((await model(p)).session.task.outcome.kind,'completed');await autoNext(p);quiet(p);
});

test('V2 Edge: find demonstration visibly marks the target and completes only with actual detail media', {timeout:35000},async t=>{
 const p=await open(t);await core(p);await click(p,'help');await click(p,'hint:demo');await click(p,'hint:demo');
 assert.equal(await p.evaluate('document.querySelectorAll("#room .range[aria-hidden=true]").length'),1);
 await p.until(S+'.session.task.facts.some(f=>f.kind==="demo.finished"&&f.type==="shown")');
 assert.equal((await model(p)).session.task.heard,false);assert.equal((await model(p)).session.task.outcome,null);await click(p,'closeHelp');assert.equal(await p.evaluate('document.querySelectorAll("#room .range[aria-hidden=true]").length'),0);quiet(p);
});

test('V2 Edge: before-prompt-finished action is retained without XP, receipt, or independent credit', {timeout:35000},async t=>{
 const p=await open(t);await core(p);await click(p,'slow');await p.until(S+'.session.task.facts.some(f=>f.kind==="audio.started"&&f.scope==="instruction")');await p.tap(obj('book'));
 const o=(await model(p)).session.task.outcome;assert.equal(o.condition,'early');assert.equal(o.heard,false);assert.equal(o.xp,0);await autoNext(p);assert.equal((await model(p)).session.outcomes[0].facts.some(f=>f.kind==="action.early"),true);quiet(p);
});

test('V2 Edge: local synonym 画 reveals picture as target; semantic clue alone does not', {timeout:35000},async t=>{
 const p=await open(t);await click(p,'segments');await click(p,'segment:discover');await click(p,'skip');await click(p,'skip');await click(p,'help');await click(p,'hint:chinese');assert.ok((await model(p)).session.task.facts.some(f=>f.kind==='help.answerRevealed'&&f.target));await click(p,'closeHelp');await click(p,'home');await click(p,'segments');await click(p,'segment:transfer');await click(p,'help');await click(p,'hint:chinese');assert.equal((await model(p)).session.task.facts.some(f=>f.kind==='help.answerRevealed'),false);quiet(p);
});
