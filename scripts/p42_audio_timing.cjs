'use strict';
// Timing probe for the actual offline preview player; it never listens or grades speech.
// Run: node scripts/p42_audio_timing.cjs [--edge <path-to-msedge.exe>] [--shard=1/3 | --only=id1,id2]
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const {openEdge}=require('../prototypes/p42-integration/edge-session.cjs');
const root=path.resolve(__dirname,'..'), dir=path.join(root,'ios','Resources','Courses');
const course=JSON.parse(fs.readFileSync(path.join(dir,'p42-formal','course.json')));
const edge=process.argv[2]==='--edge'?process.argv[3]:path.join(process.env['ProgramFiles(x86)']||process.env.ProgramFiles,'Microsoft','Edge','Application','msedge.exe');
const base=path.join(root,'artifacts','p42-word-timing');fs.mkdirSync(base,{recursive:true});
const scratch=fs.mkdtempSync(path.join(base,'measure-')),file=path.join(scratch,'test.html');
const live=course.audio.filter(a=>!a.uses.includes('historicalReceipt'));
assert.equal(course.version,3);assert.equal(live.filter(a=>a.voice==='Kristin').length,6);
for(const t of course.wordTasks) assert.equal(t.audioID,course.cards.find(c=>c.objectID===t.target).wordAudioID);
const shArg=process.argv.find(v=>v.startsWith('--shard=')),sh=(shArg?shArg.slice(8):'1/1').split('/').map(Number);
assert.ok(sh.length===2&&sh.every(Number.isInteger)&&sh[0]>=1&&sh[0]<=sh[1]&&sh[1]<=live.length);
const only=process.argv.find(v=>v.startsWith('--only='))?.slice(7).split(',');
if(only) assert.ok(!shArg&&only.length&&only.every(id=>live.some(a=>a.id===id))&&new Set(only).size===only.length);
const ids=only||live.filter((a,i)=>i%sh[1]===sh[0]-1).map(a=>a.id);
const map=Object.fromEntries(ids.map(id=>{
  const clip=course.audio.find(a=>a.id===id);
  const b=fs.readFileSync(path.join(dir,clip.path));
  assert.equal(require('node:crypto').createHash('sha256').update(b).digest('hex'),clip.sha256);
  return [id,'data:audio/mp4;base64,'+b.toString('base64')];
}));
const player=fs.readFileSync(path.join(root,'prototypes','p42-integration','player.js'),'utf8');
// 'requested' fires on the real player instance before media starts. Mute this
// diagnostic instance only; never change OS audio settings or the user's profile.
fs.writeFileSync(file,'<!doctype html><meta charset=utf-8><button id=start>Start</button><script>'+player+
  '\nconst map='+JSON.stringify(map)+'; let measured,started,fail,timer,points; const player=new P42Media(map,(event,p)=>{'+
  'if(event==="requested"){p.el.muted=true;} if(event==="started"){started=performance.now();points=[];timer=setInterval(()=>{const t=p.el.currentTime,d=p.el.duration;if(t>0.12*d&&t<0.84*d)points.push([t*1000,performance.now()]);},8);}'+
  'if(event==="finished"){clearInterval(timer);const ms=performance.now()-started;const n=points.length,a=points.reduce((sum,q)=>sum+q[0],0)/n,b=points.reduce((sum,q)=>sum+q[1],0)/n;const varX=points.reduce((sum,q)=>sum+(q[0]-a)**2,0);const slope=points.reduce((sum,q)=>sum+(q[0]-a)*(q[1]-b),0)/varX;measured({ms,mediaMs:1000*p.el.duration,middleSlope:slope,samples:n});}'+
  'if(event==="failed"||event==="interrupted") fail(new Error(p.id+":"+event));});'+
  'async function playOne(id,rate){return new Promise((resolve,reject)=>{measured=resolve;fail=reject;'+
  'player.play(id,rate,"timing",id+"-"+rate,"diagnostic");});} document.querySelector("#start").onclick=()=>window.ready=true;</script>');
(async()=>{
  const e=await openEdge({edge,profileDir:scratch,html:file,mobile:false});
  try {
    await e.until('typeof document.querySelector("#start")?.onclick === "function"');await e.tap('#start');await e.until('window.ready');
    const result={courseVersion:course.version,courseSha256:require('node:crypto').createHash('sha256').update(fs.readFileSync(path.join(dir,'p42-formal','course.json'))).digest('hex'),shard:sh,only:only||null,engine:await e.evaluate('navigator.userAgent'),offline:!(await e.evaluate('navigator.onLine')),repetitions:2,clips:[]};
    for(const id of ids){
      const runs=[];
      // Interleaved orders reduce warm-up bias across the 1x and 0.8x samples.
      for(const rate of [1,.8,.8,1]){
        const sample=await e.evaluate('playOne('+JSON.stringify(id)+','+rate+')');
        assert.ok(Number.isFinite(sample.ms)&&sample.ms>100);runs.push({rate,...sample});
      }
      const mean=r=>runs.filter(x=>x.rate===r).reduce((n,s)=>n+s.ms,0)/2;
      const ratio=mean(.8)/mean(1);
      // Estimate middle-of-utterance speed from actual wall vs. media time,
      // excluding event delivery, queued output and end-of-stream padding.
      assert.ok(runs.every(x=>x.samples>8 && Number.isFinite(x.middleSlope)));
      const slope=r=>runs.filter(x=>x.rate===r).reduce((n,s)=>n+s.middleSlope,0)/2;
      const middleRatio=slope(.8)/slope(1);
      result.clips.push({id,runs,ratio,middleRatio});
    }
    assert.deepEqual(e.attemptedNetwork,[]);assert.deepEqual(e.errors,[]);assert.ok(result.offline);
    result.noHTTP=true;
    result.weightedRatio=result.clips.reduce((n,c)=>n+c.runs.filter(s=>s.rate===.8).reduce((m,s)=>m+s.ms,0),0)/
      result.clips.reduce((n,c)=>n+c.runs.filter(s=>s.rate===1).reduce((m,s)=>m+s.ms,0),0);
    fs.writeFileSync(path.join(scratch,'result.json'),JSON.stringify(result,null,2));
    console.log(JSON.stringify({report:path.relative(root,path.join(scratch,'result.json')),weightedRatio:result.weightedRatio,ratios:result.clips.map(c=>[c.id,+c.ratio.toFixed(3),+c.middleRatio.toFixed(3)]),offline:result.offline}));
    assert.ok(result.clips.every(c=>c.middleRatio>1.14&&c.middleRatio<1.38),'middle-of-utterance speed did not approach 1.25');
    assert.ok(result.weightedRatio>=1.14&&result.weightedRatio<=1.38,'aggregate does not approximate 1.25');
    assert.ok(result.clips.every(c=>c.ratio>1.06&&c.ratio<1.50),'one or more individual comparisons did not slow down as expected');
  } finally {await e.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
