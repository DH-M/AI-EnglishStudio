'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),{test}=require('node:test');
const {openEdge}=require('./edge-preview.cjs'),E=require('./engine.js'),{OUTPUT}=require('./build-offline.cjs');
const key='enstudio.p40.sessions.1',state='JSON.parse(localStorage.getItem('+JSON.stringify(key)+')).current';
const btn=c=>'button[data-cmd="'+c+'"]',waitNode=(p,n)=>p.until(state+'.node === '+JSON.stringify(n));
function fixture(n){
 let s=E.fresh(),steps=[['S01','accept'],['S02','next'],['S03','next'],['S04a','skip'],['S04b','skip'],['S04c','skip'],['S05','skip']];
 for(const [node,id] of steps){if(s.node===n)break;assert.equal(s.node,node);s=E.reduce(s,{type:'act',id}).state;}assert.equal(s.node,n);return s;
}
async function setup(t,initial,muted=false){
 const output=path.dirname(OUTPUT),dir=path.join(output,'.qa');fs.mkdirSync(dir,{recursive:true});
 const p=await openEdge({edge:process.env.P4_EDGE||'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',profileDir:dir,html:OUTPUT});t.after(()=>p.close());
 await p.until('document.readyState==="complete" && document.querySelector("button[data-cmd=start]")!==null');
 if(muted)await p.send('Page.addScriptToEvaluateOnNewDocument',{source:'HTMLMediaElement.prototype.play=function(){return Promise.reject(new Error("test: audio unavailable"))}'});
 await p.evaluate('localStorage.setItem('+JSON.stringify(key)+','+JSON.stringify(JSON.stringify({current:initial,history:[]}))+');true');
 await p.send('Page.reload');await p.tap(btn('resume'));return p;
}
async function center(p,object){const sel='#scene [data-object="'+object+'"] .toucharea';
 return p.evaluate('(()=>{const r=document.querySelector('+JSON.stringify(sel)+').getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()');}
async function drag(p,target){const a=await center(p,'book'),b=target==='desk'?await center(p,'desk'):{x:15,y:a.y+72};
 await p.send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[a]});
 for(let i=1;i<=5;i++)await p.send('Input.dispatchTouchEvent',{type:'touchMove',touchPoints:[{x:a.x+(b.x-a.x)*i/5,y:a.y+(b.y-a.y)*i/5}]});
 await p.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
}
test('Offline Edge touch: visual hints have two regions, subtitles are opt-in, drag snaps back or lands on the actual tabletop', {timeout:45000},async t=>{
 const p=await setup(t,fixture('S05'));await waitNode(p,'S05');
 await p.tap(btn('help'));await p.tap(btn('hint:range'));
 assert.equal(await p.evaluate('document.querySelectorAll("#scene rect[stroke-dasharray]").length'),2);
 await p.tap(btn('help'));await p.tap(btn('hint:subtitle'));
 await p.tap(btn('replayCaption'));assert.match(await p.evaluate('document.querySelector(".sceneMessage").innerText'),/Put the book on the desk/);
 await p.tap(btn('captionOff'));assert.equal(await p.evaluate('document.querySelector(".sceneMessage").innerText'),'');
 await drag(p,'bad');await p.until(state+'.events.some(e=>e.type==="placement"&&!e.correct&&e.input==="drag")');
 assert.equal(await p.evaluate(state+'.layout'),'A');await drag(p,'desk');await p.until(state+'.placed===true');
 assert.equal(await p.evaluate(state+'.layout'),'A1');assert.equal(await p.evaluate(state+'.events.filter(e=>e.type==="placement"&&e.correct&&e.input==="drag").length'),1);
 assert.deepEqual(p.errors,[]);assert.deepEqual(p.attemptedNetwork,[]);
});
test('Explicitly failed audio, simulated microphone denial and a real browser reload do not invent speech or duplicate a saved choice',{timeout:45000},async t=>{
 const p=await setup(t,fixture('S06a'),true);
 await p.until(state+'.events.some(e=>e.type==="play_failed"&&e.node==="S06a")');
 await p.tap(btn('act:simulate'));await p.tap(btn('sim-deny'));assert.equal(await p.evaluate(state+'.node'),'S06a');assert.equal(await p.evaluate(state+'.heard'),false);
 await p.tap(btn('act:said'));await waitNode(p,'S06b');await p.send('Page.reload');await p.tap(btn('resume'));await waitNode(p,'S06b');
 assert.equal(await p.evaluate(state+'.events.filter(e=>e.node==="S06a"&&e.type==="self_reported").length'),1);assert.equal(await p.evaluate(state+'.events.filter(e=>e.type==="recording_simulated").length'),0);
 assert.equal(await p.evaluate(state+'.events.filter(e=>e.type==="play_ended"&&e.node==="S06a").length'),0);
 assert.deepEqual(p.errors,[]);assert.deepEqual(p.attemptedNetwork,[]);
});
