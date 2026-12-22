'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),M=require('./model.js');
const c=JSON.parse(fs.readFileSync(path.resolve(__dirname,'../../ios/Resources/Courses/p42-formal/course.json'))),core=c.tasks.filter(q=>q.group==='core'),ext=c.tasks.filter(q=>q.group==='extension');
function run(s,t,{date=new Date(2026,11,19,10),heard=true,skip=false,help=[],slow=false,wrong=0}={}){M.begin(s,[t.id]);const step=s.session.task;step.heard=heard;step.assists=help;step.slow=slow;step.wrong=wrong;M.settle(s,t,skip?'skipped':'completed',t.action,date);const o=step.outcome;M.next(s);return o;}
test('same day, stable task; explicit visual assisted action rewarded, listening not inferred; all four capped; extension and skip separate',()=>{
 const s=M.fresh(c);let o=run(s,core[0],{heard:false,help:['english']});assert.equal(o.condition,'visual');assert.equal(o.xp,5);assert.deepEqual(o.newBadges,[]);
 assert.equal(run(s,core[0]).xp,0);assert.deepEqual(Object.keys(s.badges),['初次找对']);for(const k of core.slice(1)){assert.equal(run(s,k).xp,5);}
 assert.equal(run(s,ext[0]).xp,0);assert.equal(run(s,core[3],{skip:true}).xp,0);assert.equal(s.awards['2026-12-19'].length,4);assert.ok(s.badges['整理书桌']);
});
test('slow first, wrong, assistance do not grant first-independent; practice days need not be consecutive',()=>{
 const s=M.fresh(c);run(s,core[0],{slow:true});assert.equal(Object.keys(s.badges).length,0);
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