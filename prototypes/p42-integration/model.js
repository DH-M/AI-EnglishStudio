'use strict';
// Browser-only simulation. No formal GRDB, bookmark, recording or prototype storage is accessed.
const P42Model=(()=>{
 const fmtDay=(d)=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
 const fresh=(c)=>({schema:1,course:c.courseID,version:c.version,rev:0,prefs:{goal:2,growth:true},session:null,awards:{},history:[]});
 const uid=()=>globalThis.crypto?.randomUUID?.()||('p'+Date.now().toString(36)+Math.random().toString(36).slice(2));
 const blank=(id)=>({id,attempt:uid(),heard:false,assists:[],wrong:0,replays:0,slow:false,corrected:0,lastWrong:null,picked:null,outcome:null,facts:[]});
 const begin=(s,ids,mode='core')=>{if(!ids.length)throw Error('No tasks in this segment');s.session={id:uid(),mode,ids:[...ids],index:0,task:blank(ids[0]),positions:{},outcomes:[],done:false};};
 function checked(s,c){
  if(!s||s.schema!==1||s.version!==c.version||s.course!==c.courseID||!Number.isSafeInteger(s.rev)||s.rev<0||!Array.isArray(s.history)||typeof s.prefs?.growth!=='boolean'||!Number.isInteger(s.prefs.goal)||s.prefs.goal<0||s.prefs.goal>4||!s.awards||typeof s.awards!=='object'||Array.isArray(s.awards))throw Error('Unrecognized browser record');
  if(s.session){const a=s.session,ks=new Set(c.tasks.map(t=>t.id));if(!Array.isArray(a.ids)||!a.ids.length||a.ids.some(x=>!ks.has(x))||!Array.isArray(a.outcomes)||!Number.isInteger(a.index)||a.index<0||a.index>=a.ids.length||a.task?.id!==a.ids[a.index]||typeof a.done!=='boolean'||!Array.isArray(a.task.assists)||!Array.isArray(a.task.facts)||!a.positions||typeof a.positions!=='object')throw Error('Unrecognized session');}
  return s;
 }
 function add(t,kind,detail={}){const now=new Date();t.facts.push({id:uid(),at:now.toISOString(),kind,...detail});}
 function help(t,kind){if(!t.assists.includes(kind))t.assists.push(kind);add(t,'help.shown',{type:kind});}
 function settle(s,task,kind,detail,now=new Date()){
  const a=s.session,t=a.task;if(t.outcome||a.done||t.id!==task.id)return false;
  if(kind==='completed'&&!t.heard&&!t.assists.some(h=>['keyword','english','chinese','demo'].includes(h)))return false;
  let condition=kind;if(kind==='completed') condition=!t.heard?'visual':t.assists.includes('demo')?'afterDemo':t.assists.length?'assisted':t.corrected?'corrected':t.wrong?'retry':t.replays?'reheard':t.slow?'slow':'independent';
  const day=fmtDay(now),today=s.awards[day]||[],badges=(s.badges??={}),won=[];
  // Only a valid user action counts for practice XP. Reading alone is not an action. Visual-only assistance does not imply auditory evidence.
  const earn=task.group==='core'&&kind==='completed'&&(t.heard||condition==='visual'&&t.assists.length>0)&&!today.includes(task.id);
  if(earn)s.awards[day]=[...today,task.id];
  function award(id){if(!badges[id]){badges[id]={day,attempt:t.attempt};won.push(id);}}
  if(task.group==='core'&&kind==='completed'){if(task.action==='find'&&condition==='independent')award('初次找对');if(task.id==='S05')award('整理书桌');if(Object.keys(s.awards).filter(d=>s.awards[d].length).length>=3)award('坚持练习');}
  const wasDone=s.history.some(h=>h.day===day&&h.ids.includes(task.id));
  t.outcome={id:task.id,kind,condition,action:detail||null,wrong:t.wrong,assists:[...t.assists],heard:t.heard,replays:t.replays,slow:t.slow,corrected:t.corrected,day,zone:Intl.DateTimeFormat().resolvedOptions().timeZone||'unknown',xp:earn?5:0,newBadges:won,repeat:wasDone};
  a.outcomes.push(t.outcome);if(kind==='completed'&&task.action==='place')a.positions[task.target]={destination:task.destination,relation:task.relation};
  if(kind==='completed'&&task.action==='pickup')a.positions[task.target]={held:true,prior:a.positions[task.target]?.held?a.positions[task.target].prior||null:a.positions[task.target]||null};
  add(t,kind);return true;
 }
 function next(s){const a=s.session;if(a.done||!a.task.outcome)return false;if(a.index+1<a.ids.length){a.index++;a.task=blank(a.ids[a.index]);return true;}
  a.done=true;const day=a.outcomes[a.outcomes.length-1].day;s.history.push({id:a.id,day,mode:a.mode,ids:a.outcomes.filter(o=>o.kind==='completed').map(o=>o.id),count:a.outcomes.length});return true;
 }
 return {fresh,checked,begin,settle,next,add,help,fmtDay,uid};
})();
if(typeof module==='object')module.exports=P42Model;