'use strict';
// Browser-only simulation. No formal GRDB, bookmark, recording or prototype storage is accessed.
const P42Model=(()=>{
 const fmtDay=(d)=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
 const fresh=(c)=>({schema:1,course:c.courseID,version:c.version,rev:0,prefs:{goal:2,growth:true},session:null,awards:{},history:[],exploration:[],review:{},activeMs:0});
 const uid=()=>globalThis.crypto?.randomUUID?.()||('p'+Date.now().toString(36)+Math.random().toString(36).slice(2));
 const blank=(id)=>({id,attempt:uid(),heard:false,assists:[],wrong:0,replays:0,slow:false,corrected:0,lastWrong:null,picked:null,outcome:null,facts:[]});
 function finalizeFacts(a){const t=a.task;if(!t.outcome)return;const o=a.outcomes.find(o=>o.attempt===t.attempt);if(o)o.facts=t.facts.map(f=>({...f}));}
 function archive(s){const a=s.session;if(!a||a.done||!a.outcomes.length||s.history.some(h=>h.id===a.id))return;finalizeFacts(a);s.history.push({id:a.id,day:a.outcomes[a.outcomes.length-1].day,mode:a.mode,ids:a.outcomes.filter(o=>o.kind==='completed'&&o.condition!=='early').map(o=>o.id),count:a.outcomes.length,partial:true,outcomes:a.outcomes,activeMs:a.activeMs||0});}
 const begin=(s,ids,mode='core',preserve=true)=>{if(!ids.length)throw Error('No tasks in this segment');if(preserve)archive(s);s.session={id:uid(),mode,ids:[...ids],index:0,task:blank(ids[0]),positions:{},outcomes:[],done:false,activeMs:0};if(mode==='review')help(s.session.task,'knownReviewTarget');if(mode==='card')help(s.session.task,'knownCardTarget');};
 function checked(s,c){
  if(!s||s.schema!==1||s.version!==c.version||s.course!==c.courseID||!Number.isSafeInteger(s.rev)||s.rev<0||!Array.isArray(s.history)||typeof s.prefs?.growth!=='boolean'||!Number.isInteger(s.prefs.goal)||s.prefs.goal<0||s.prefs.goal>4||!s.awards||typeof s.awards!=='object'||Array.isArray(s.awards))throw Error('Unrecognized browser record');
  if(s.session){const a=s.session,ks=new Set([...c.tasks,...(c.wordTasks||[])].map(t=>t.id));if(!Array.isArray(a.ids)||!a.ids.length||a.ids.some(x=>!ks.has(x))||!Array.isArray(a.outcomes)||!Number.isInteger(a.index)||a.index<0||a.index>=a.ids.length||a.task?.id!==a.ids[a.index]||typeof a.done!=='boolean'||!Array.isArray(a.task.assists)||!Array.isArray(a.task.facts)||!a.positions||typeof a.positions!=='object')throw Error('Unrecognized session');}
  if(s.parent){checked({...s,parent:null,session:s.parent},c);if(s.session?.mode!=='card')throw Error('Invalid card return');}
  if(s.review!==undefined&&(!s.review||typeof s.review!=='object'||Array.isArray(s.review)))throw Error('Invalid review queue');
  return s;
 }
 function add(t,kind,detail={}){const now=new Date();t.facts.push({id:uid(),at:now.toISOString(),kind,...detail});}
 function help(t,kind){if(!t.assists.includes(kind))t.assists.push(kind);add(t,'help.shown',{type:kind});}
 function settle(s,task,kind,detail,now=new Date()){
  const a=s.session,t=a.task;if(t.outcome||a.done||t.id!==task.id)return false;
  if(kind==='completed'&&task.action==='pickup'&&a.positions[task.target]?.held)return false;
  if(kind==='completed'&&!t.heard&&!t.earlyAct&&!t.assists.some(h=>['keyword','english','chinese','demo'].includes(h)))return false;
  let condition=kind;if(kind==='completed') condition=t.earlyAct?'early':!t.heard?'visual':t.facts.some(f=>f.kind==='demo.finished')?'afterDemo':t.assists.length?'assisted':t.corrected?'corrected':t.wrong?'retry':t.replays?'reheard':t.slow?'slow':'independent';
  const day=fmtDay(now),today=s.awards[day]||[],badges=(s.badges??={}),won=[];
  // Only a valid user action counts for practice XP. Reading alone is not an action. Visual-only assistance does not imply auditory evidence.
  const earn=a.mode==='core'&&task.group==='core'&&kind==='completed'&&!t.earlyAct&&(t.heard||condition==='visual'&&t.assists.length>0)&&!today.includes(task.id);
  if(earn)s.awards[day]=[...today,task.id];
  function award(id){if(!badges[id]){badges[id]={day,attempt:t.attempt};won.push(id);}}
  if(a.mode==='core'&&task.group==='core'&&kind==='completed'&&!t.earlyAct){if(task.action==='find'&&condition==='independent')award('初次找对');if(task.id==='S05')award('整理书桌');}
  if(kind==='completed'&&!t.earlyAct){const days=s.practiceDays??=Object.keys(s.awards).filter(d=>s.awards[d].length);if(!days.includes(day))days.push(day);if(days.length>=3)award('坚持练习');}
  const wasDone=s.history.some(h=>h.day===day&&h.ids.includes(task.id));
  t.outcome={id:task.id,kind,condition,action:detail||null,wrong:t.wrong,assists:[...t.assists],heard:t.heard,replays:t.replays,slow:t.slow,corrected:t.corrected,day,zone:Intl.DateTimeFormat().resolvedOptions().timeZone||'unknown',xp:earn?5:0,newBadges:won,repeat:wasDone,attempt:t.attempt,early:!!t.earlyAct};
  a.outcomes.push(t.outcome);if(kind==='completed'&&task.action==='place')a.positions[task.target]={destination:task.destination,relation:task.relation};
  if(kind==='completed'&&task.action==='pickup')a.positions[task.target]={held:true,prior:a.positions[task.target]?.held?a.positions[task.target].prior||null:a.positions[task.target]||null};
  if(kind==='completed'&&!t.earlyAct){const reason=t.facts.some(f=>f.kind==='demo.finished')?'demo':t.wrong?'correction':(t.slow||t.assists.some(h=>!['knownCardTarget','knownReviewTarget'].includes(h)))?'help':t.replays>=2?'replay':null;if(reason)mark(s,task.id,reason,t.attempt);}
  add(t,kind);return true;
 }
 function next(s){const a=s.session;if(a.done||!a.task.outcome)return false;finalizeFacts(a);if(a.index+1<a.ids.length){a.index++;a.task=blank(a.ids[a.index]);if(a.mode==='review')help(a.task,'knownReviewTarget');if(a.mode==='card')help(a.task,'knownCardTarget');return true;}
  a.done=true;const day=a.outcomes[a.outcomes.length-1].day;s.history.push({id:a.id,day,mode:a.mode,ids:a.outcomes.filter(o=>o.kind==='completed'&&o.condition!=='early').map(o=>o.id),count:a.outcomes.length,outcomes:a.outcomes,activeMs:a.activeMs||0});return true;
 }
 function mark(s,id,reason,source=uid()){
  const q=s.review??={},rank={marked:0,demo:1,correction:2,help:3,replay:4};if(!(reason in rank))return;
  const old=q[id];if(old?.source===source||old?.active&&rank[old.reason]<rank[reason])return;
  q[id]={reason,source,active:true};
 }
 function remove(s,id){if(s.review?.[id])s.review[id].active=false;}
 function reviewList(s,c){const rank={marked:0,demo:1,correction:2,help:3,replay:4},ids=new Set([...c.tasks,...(c.wordTasks||[])].map(t=>t.id));return Object.entries(s.review||{}).filter(([id,v])=>v.active&&ids.has(id)).sort((a,b)=>rank[a[1].reason]-rank[b[1].reason]||a[0].localeCompare(b[0])).map(([id,v])=>({id,...v}));}
 function challenge(s,c,random=Math.random,max=6,preset=s.session?.preset||'morning',positions=s.session?.positions||{}){
  const learned=new Set([...s.history.flatMap(h=>h.ids),...(s.session?.outcomes||[]).filter(o=>o.kind==='completed'&&o.condition!=='early').map(o=>o.id)]);
  const layout={...(c.layoutPresets.find(p=>p.id===preset)?.placements||c.initialState)},audio=new Set(c.audio.map(a=>a.id)),items=[...c.tasks,...(c.wordTasks||[])],list=[];for(const [id,pos] of Object.entries(positions||{})){if(pos.held)layout[id]='held';else {const z=c.zones.find(z=>z.destination===pos.destination&&z.relation===pos.relation);if(z)layout[id]=z.id;}}
  const pool=items.filter(k=>learned.has(k.id)&&audio.has(k.audioID)&&audio.has(k.correctFeedbackAudioID));
  while(pool.length&&list.length<max){const valid=pool.filter(k=>{if(k.action==='find')return true;if(!c.objects.some(o=>o.id===k.target&&o.movable))return false;if(k.action==='pickup')return layout[k.target]!=='held';const z=c.zones.find(z=>z.destination===k.destination&&z.relation===k.relation);return z&&layout[k.target]!==z.id;});if(!valid.length)break;
   const k=valid[Math.min(valid.length-1,Math.floor(Math.max(0,random())*valid.length))];pool.splice(pool.indexOf(k),1);list.push(k.id);if(k.action==='pickup')layout[k.target]='held';else if(k.action==='place')layout[k.target]=c.zones.find(z=>z.destination===k.destination&&z.relation===k.relation).id;
  }return list;
 }
 function enterCard(s,ids){if(s.session?.mode==='card'||!ids.length)return false;s.parent=s.session;begin(s,ids,'card',false);return true;}
 function leaveCard(s){if(s.session?.mode!=='card')return false;archive(s);s.session=s.parent||null;delete s.parent;return true;}
 return {fresh,checked,begin,settle,next,add,help,fmtDay,uid,mark,remove,reviewList,challenge,enterCard,leaveCard};
})();
if(typeof module==='object')module.exports=P42Model;