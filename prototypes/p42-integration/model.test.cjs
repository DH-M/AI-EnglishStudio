'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),M=require('./model.js');
const c=JSON.parse(fs.readFileSync(path.resolve(__dirname,'../../ios/Resources/Courses/p42-formal/course-v2.json'))),core=c.tasks.filter(q=>q.group==='core'),ext=c.tasks.filter(q=>q.group==='extension');
function run(s,t,{date=new Date(2026,11,19,10),heard=true,skip=false,help=[],slow=false,wrong=0}={}){M.begin(s,[t.id]);const step=s.session.task;step.heard=heard;step.assists=help;step.slow=slow;step.wrong=wrong;M.settle(s,t,skip?'skipped':'completed',t.action,date);const o=step.outcome;M.next(s);return o;}
test('same day, stable task; explicit visual assisted action rewarded, listening not inferred; all four capped; extension and skip separate',()=>{
 const s=M.fresh(c);let o=run(s,core[0],{heard:false,help:['english']});assert.equal(o.condition,'visual');assert.equal(o.xp,5);assert.deepEqual(o.newBadges,[]);
 assert.equal(run(s,core[0]).xp,0);assert.deepEqual(Object.keys(s.badges),['初次找对']);for(const k of core.slice(1)){assert.equal(run(s,k).xp,5);}
 assert.equal(run(s,ext[0]).xp,0);assert.equal(run(s,core[3],{skip:true}).xp,0);assert.equal(s.awards['2026-12-19'].length,4);assert.ok(s.badges['整理书桌']);
});
test('slow first, wrong, assistance do not grant first-independent; practice days need not be consecutive',()=>{
 const s=M.fresh(c);run(s,core[0],{slow:true});assert.equal(Object.keys(s.badges).length,0);assert.equal(M.reviewList(s,c)[0].reason,'help');
 run(s,core[1],{wrong:1,date:new Date(2026,11,23,10)});assert.equal(Object.keys(s.badges).length,0);
 run(s,core[1],{help:['demo'],date:new Date(2026,11,31,10)});assert.deepEqual(Object.keys(s.badges),['坚持练习']);
});
test('unknown storage/version fail closed; duplicate submit/advance is idempotent',()=>{
 const s=M.fresh(c);assert.throws(()=>M.checked({...s,version:999},c));M.begin(s,[core[0].id]);assert.throws(()=>M.checked({...s,session:{ids:['invalid']}},c));s.session.task.heard=true;
 assert.equal(M.settle(s,core[0],'completed','find'),true);assert.equal(M.settle(s,core[0],'completed','find'),false);assert.equal(M.next(s),true);assert.equal(M.next(s),false);assert.equal(s.history.length,1);
});
test('10k synthetic prior sessions: read + append + serialize retains every outcome, measure footprint; not a device performance claim',t=>{
 const s=M.fresh(c);s.history=Array.from({length:10000},(_,i)=>({id:'synthetic-'+i,day:'2026-12-10',mode:'core',ids:['S04a','S04b','S04c','S05'],count:4}));
 const start=performance.now();const loaded=M.checked(JSON.parse(JSON.stringify(s)),c);run(loaded,core[0]);const text=JSON.stringify(loaded),elapsed=performance.now()-start;assert.equal(JSON.parse(text).history.length,10001);assert.ok(text.length<4*1024*1024);t.diagnostic('Synthetic UTF-8 bytes '+Buffer.byteLength(text)+'; JSON read/update/write '+elapsed.toFixed(1)+' ms. Browser localStorage quotas vary.');
});
test('V2: six dedicated words, seeded legal learned challenges, no core XP from card or random',()=>{
 const s=M.fresh(c),words=c.wordTasks;assert.equal(words.length,6);assert.equal(new Set(words.map(w=>w.target)).size,6);
 s.history=[{id:'learned',day:'2026-12-23',mode:'core',ids:[...core,...ext,...words].map(q=>q.id),count:26}];
 const seq=(n)=>()=>((n=(n*1664525+1013904223)>>>0)/2**32);
 const a=M.challenge(s,c,seq(234),26),b=M.challenge(s,c,seq(234),26);assert.deepEqual(a,b);assert.equal(new Set(a).size,a.length);
 assert.notDeepEqual(a,M.challenge(s,c,seq(987),26));
 const layout={...c.initialState},items=new Map([...c.tasks,...words].map(k=>[k.id,k]));for(const id of a){const k=items.get(id);if(k.action==='place'){const z=c.zones.find(z=>z.destination===k.destination&&z.relation===k.relation);assert.notEqual(layout[k.target],z.id);layout[k.target]=z.id;}if(k.action==='pickup'){assert.notEqual(layout[k.target],'held');layout[k.target]='held';}}
 M.begin(s,[core[0].id],'random');s.session.task.heard=true;M.settle(s,core[0],'completed','find');assert.equal(s.session.task.outcome.xp,0);
});
test('V2: review queue order, explicit removal never changes history, card round returns exact parent',()=>{
 const s=M.fresh(c);M.begin(s,[core[0].id]);M.help(s.session.task,'english');const original=structuredClone(s.session);
 assert.ok(M.enterCard(s,[c.wordTasks[0].id]));assert.equal(M.enterCard(s,[core[1].id]),false);assert.ok(M.checked(JSON.parse(JSON.stringify(s)),c));
 s.session.task.heard=true;M.settle(s,c.wordTasks[0],'completed','find');assert.equal(s.session.task.outcome.xp,0);assert.equal(s.session.task.outcome.condition,'assisted');M.next(s);assert.equal(M.leaveCard(s),true);assert.deepEqual(s.session,original);
 M.mark(s,core[0].id,'replay','ev1');M.mark(s,core[1].id,'help','ev2');M.mark(s,core[2].id,'marked','ev3');assert.deepEqual(M.reviewList(s,c).map(x=>x.id),[core[2].id,core[1].id,core[0].id]);
 M.remove(s,core[1].id);M.mark(s,core[1].id,'help','ev2');assert.ok(!M.reviewList(s,c).some(x=>x.id===core[1].id));M.mark(s,core[1].id,'help','ev4');assert.ok(M.reviewList(s,c).some(x=>x.id===core[1].id));
});
test('V2: early action is a factual result without core award; resumed record is never independent',()=>{
 const s=M.fresh(c);M.begin(s,[core[0].id]);s.session.task.earlyAct=true;assert.ok(M.settle(s,core[0],'completed','find'));assert.equal(s.session.task.outcome.condition,'early');assert.equal(s.session.task.outcome.xp,0);assert.deepEqual(s.awards,{});
});

test('V2: already-held object cannot be recorded as another independent pickup',()=>{
 const s=M.fresh(c),k=c.tasks.find(k=>k.id==='X-lift-book');M.begin(s,[k.id],'random');s.session.positions.book={held:true,prior:{destination:'desk',relation:'on'}};s.session.task.heard=true;
 assert.equal(M.settle(s,k,'completed','pickup'),false);assert.equal(s.session.task.outcome,null);
});
