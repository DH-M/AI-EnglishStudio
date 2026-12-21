// Run: node --test prototypes/p4-0/engine.test.cjs
// In-memory only: these checks never open the native data store or microphone.
'use strict';
const test=require('node:test'), A=require('node:assert/strict');
const L=require('./engine.js'), show='room.findcup.show';
function session(start) {
  let s=L.fresh(start), fx=[];
  const run=a=>{const out=L.reduce(s,a);s=out.state;fx=out.effects;A.ok(L.validate(s), 'valid checkpoint at '+s.node);return s;};
  const act=id=>run({type:'act',id}),pick=(object,input)=>run({type:'pick',object,input}),aid=id=>run({type:'help',id}),end=()=>{A.ok(s.audio,'expected actual pending audio');return run({type:'audioEnd',token:s.audio.token});};
  return {get s(){return s;},get fx(){return fx;},set s(v){s=v;},run,act,pick,aid,end};
}
function first(x) {x.run({type:'enter'});x.end();x.act('accept');x.end();x.act('next');}
function placed(x,withHelp=false) {
  first(x);for(const o of ['book','cup','desk']){x.end();x.pick(o);x.end();} if(withHelp)x.aid('model');
  x.pick('book');x.pick('desk');x.end();
}
function role(x) {x.run({type:'enter'});x.end();x.pick('cup');x.end();x.act('said');x.act('next');}
function foundBook(x){x.act('intent');x.end();x.pick('book');x.act('next');}
const filter=(x,t)=>x.s.events.filter(e=>e.type===t);
test('guided introduction and standalone exploration both reach listening; stable word playback last-write-wins',()=>{
 const x=session();x.run({type:'enter'});A.equal(x.fx.at(-1).lines.length,3);x.act('explore');A.equal(x.s.node,'S03');
 x.pick('cup');const t=x.s.audio.token;x.pick('book');A.deepEqual(x.fx.at(-1).lines,['A book.']);
 x.run({type:'audioEnd',token:t});A.equal(x.s.audio.token,t+1);x.end();x.act('next');A.equal(x.s.node,'S02');
 A.deepEqual(x.fx.at(-1).highlights,[null,'desk','book','cup']);x.end();x.act('next');A.equal(x.s.node,'S04a');A.equal(x.s.selected,null);A.deepEqual(x.fx.at(-1).highlights,[null]);
});
test('before, interrupted, and completed playback are distinct; repeats and callback handling are truthful',()=>{
 const before=session();first(before);before.pick('book');A.equal(filter(before,'selection').at(-1).heard,false);
 const interrupted=session();first(interrupted);const t=interrupted.s.audio.token;interrupted.run({type:'interrupt'});interrupted.run({type:'audioEnd',token:t});interrupted.pick('book');A.equal(filter(interrupted,'selection').at(-1).heard,false);
 const after=session();first(after);after.end();after.pick('book');A.equal(filter(after,'selection').at(-1).heard,true);
 const old=after.s.audio.token, len=after.s.seq;after.end();after.run({type:'audioEnd',token:old});A.equal(after.s.node,'S04b');A.equal(filter(after,'selection').length,1);A.equal(after.s.events.filter(e=>e.type==='play_ended'&&e.token===old).length,1);A.ok(after.s.seq>len);
});
test('wrong, help, retry, distinct attempt and first result retained; no silent pure listening with subtitle/VoiceOver',()=>{
 const x=session();first(x);x.end();x.pick('cup');A.equal(x.s.attempt,2);A.equal(filter(x,'selection')[0].correct,false);
 const t=x.s.audio.token;x.aid('slow');A.equal(x.fx.at(-1).rate,.8);x.run({type:'audioEnd',token:t});A.equal(x.s.heard,false);
 x.run({type:'help',id:'subtitle',silent:true});x.run({type:'help',id:'subtitle',silent:true});A.equal(filter(x,'help').filter(e=>e.help==='subtitle').length,1);
 x.end();x.pick('book','accessibility');const rec=filter(x,'selection').at(-1);A.ok(rec.heard&&rec.assisted);A.equal(rec.attempt,2);A.equal(rec.input,'accessibility');
 const summary=L.summary(x.s);A.ok(!summary.facts.some(f=>f.startsWith('听完指令后')));
});
test('exact placement by two taps OR drag; wrong object/destination/preview/skip do not place it',()=>{
 const x=session();first(x);for(let i=0;i<3;i++)x.act('skip');A.equal(x.s.node,'S05');
 x.pick('cup');A.equal(x.s.layout,'A');x.run({type:'drop',object:'book',target:'other'});A.equal(x.s.layout,'A');A.equal(filter(x,'placement').at(-1).correct,false);
 x.aid('model');A.ok(x.fx.some(e=>e.type==='hint'&&e.demo));A.equal(x.s.layout,'A');
 x.pick('book');x.pick('desk');A.equal(x.s.layout,'A1');A.equal(filter(x,'placement').at(-1).assisted,true);x.end();A.equal(x.s.layout,'A1');
 const y=session();first(y);for(let i=0;i<3;i++)y.act('skip');y.run({type:'drop',object:'book',target:'desk'});A.equal(y.s.layout,'A1');
 const z=session();first(z);for(let i=0;i<4;i++)z.act('skip');A.equal(z.s.layout,'A');A.equal(filter(z,'placement').length,0);
});
test('correct input is checkpointed once, reopens in A1, faulty audio recovers via Continue without repeating the action',()=>{
 const x=session();first(x);for(let i=0;i<3;i++)x.act('skip');x.pick('book');x.pick('desk');const token=x.s.audio.token;
 x.run({type:'audioFail',token});A.ok(x.s.pending);A.equal(x.s.audio,null);x.s=L.restore(JSON.stringify(x.s));x.pick('desk');A.equal(filter(x,'placement').length,1);
 x.act('next');A.equal(x.s.node,'S06a');A.equal(x.s.layout,'A1');
});
test('Sam requests pointing after simulated or self-reported speech but not after genuine pointing',()=>{
 for(const kind of ['simulate','said']){const x=session('roleplay');x.run({type:'enter'});x.act(kind);A.equal(x.s.node,show);x.pick('book');A.equal(x.s.node,show);x.pick('cup');A.equal(x.s.node,'S07c');A.equal(filter(x,'selection').length,2);A.ok(!x.s.events.some(e=>e.type==='speech_recognized'));}
 const y=session('roleplay');y.pick('cup');A.equal(y.s.node,'S07c');A.equal(y.s.events.filter(e=>e.node===show).length,0);y.end();A.equal(y.s.node,'S07d');A.deepEqual(L.spec(y.s).prompt,['Where is it?']);
 y.aid('model');A.ok(y.fx.some(e=>e.type==='hint'&&e.text.includes('on the desk')));y.act('said');A.equal(y.s.node,'S07f');
});
test('S08 no target or location before explicit intent, self-report/redo is not confirmation',()=>{
 const x=session('roleplay');role(x);A.equal(x.s.node,'S08a');A.ok(L.spec(x.s).obscure);A.notEqual(x.s.layout,'C');A.ok(!L.spec(x.s).prompt.includes("Where's my book?"));
 x.act('said');A.equal(x.s.node,'S08b');A.ok(L.spec(x.s).obscure);x.pick('book');A.equal(x.s.node,'S08b');x.act('again');A.equal(x.s.node,'S08a');
 x.act('simulate');A.equal(x.s.node,'S08b');x.act('ask');A.equal(x.s.layout,'C');A.deepEqual(x.fx.at(-1).lines,["It's on the desk."]);A.equal(L.spec(x.s).obscure,false);
 x.pick('desk');A.deepEqual(x.fx.at(-1).lines,["That's the desk.",'Can you find the book?']);x.pick('cup');A.deepEqual(x.fx.at(-1).lines,["That's a cup.","It's on the desk."]);
 x.pick('book');A.equal(x.s.node,'S08d');x.act('thanks');A.deepEqual(x.fx.at(-1).lines,["You're welcome."]);x.end();A.equal(x.s.layout,'D');
});
test('skip dialogue never emits found/thanks; green cup transfer, correct place/observed facts only, max 3',()=>{
 const x=session('roleplay');x.act('skip');A.equal(x.s.node,'S08a');foundBook(x);A.equal(x.s.layout,'D');x.end();x.pick('lamp');A.deepEqual(x.fx.at(-1).lines,["That's a lamp.",'Can you find the cup?']);x.end();x.pick('cup');x.end();x.act('skip');
 const r=L.summary(x.s);A.equal(x.s.status,'done');A.ok(r.facts.length<=3);A.ok(r.facts.some(t=>t.includes('查询了书')));A.ok(!r.facts.some(t=>t.includes('说出')));A.equal(r.details.skipped,2);
});
test('skip all / no microphone never manufactures achievement',()=>{
 const x=session();first(x);for(let i=0;i<30&&x.s.node!=='S11';i++){const options=L.spec(x.s).controls;const op=options.find(b=>b.id==='skip')||options.find(b=>b.id==='next');A.ok(op);x.act(op.id);}
 A.equal(x.s.node,'S11');A.deepEqual(L.summary(x.s).facts,[]);A.match(L.summary(x.s).suggestion,/随时/);
});
test('reopen mid audio or node: interruption, no microphone, no auto playback, invalid checkpoint rejected',()=>{
 const x=session('roleplay');x.run({type:'enter'});const t=x.s.audio.token;const resumed=L.restore(JSON.stringify(x.s));A.ok(resumed);A.equal(resumed.audio,null);A.equal(resumed.heard,false);
 A.equal(resumed.events.at(-1).type,'play_interrupted');A.deepEqual(L.reduce(resumed,{type:'audioEnd',token:t}).state,resumed);A.equal(L.restore('{'),null);A.equal(L.restore({...resumed,layout:'C'}),null);A.equal(L.restore({...resumed,node:'constructor'}),null);
 const x2=session();A.notEqual(x.s.id,x2.s.id);
});
test('normal path: complete actual prompt -> action; exact immutable knowledge references and IDs/sequence',()=>{
 const x=session();placed(x);x.act('said');x.act('said');role(x);foundBook(x);x.end();x.pick('cup');x.end();x.act('said');A.equal(x.s.node,'S11');A.equal(x.s.status,'done');
 const seq=x.s.events.map(e=>e.seq);A.equal(new Set(seq).size,seq.length);const manifest=require('../../ios/Resources/Courses/starter-en/manifest.json');const ids=new Set(manifest.knowledge.map(e=>e.id));A.ok(x.s.events.every(e=>e.knowledge.every(k=>ids.has(k))));A.ok(x.s.events.every(e=>!e.knowledge.includes('scene-locate-object')));A.ok(L.summary(x.s).facts.length<=3);
});
test('request followed by Can you show me? is not a clean new attempt after earlier reveals or mistakes',()=>{
 const x=session('roleplay');x.run({type:'enter'});x.pick('book');x.aid('model');x.act('said');A.equal(x.s.node,show);A.equal(x.s.heard,false);x.pick('cup');const selection=filter(x,'selection').at(-1);A.equal(selection.assisted,true);A.ok(selection.priorWrong>0);A.ok(selection.aids.includes('model'));A.ok(L.summary(x.s).facts.some(t=>t.includes('提示或重试后')));
});
