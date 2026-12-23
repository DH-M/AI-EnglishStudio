'use strict';
(()=>{
 const $=id=>document.getElementById(id), e=x=>String(x??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
 const btn=(cmd,text,cls='',extra='')=>'<button type="button" data-cmd="'+e(cmd)+'" class="'+cls+'" '+extra+'>'+e(text)+'</button>';
 const M=P42Model,key='englishStudio.p42.offlinePreview.v2.'+CFG.courseID;
 const tasks=Object.fromEntries([...CFG.tasks,...(CFG.wordTasks||[])].map(x=>[x.id,x])),objects=Object.fromEntries(CFG.objects.map(x=>[x.id,x])),chunks=Object.fromEntries(CFG.chunks.map(x=>[x.id,x]));
 const cardID=id=>CFG.cards.find(x=>x.id===id||x.objectID===id);
 const objName=id=>objects[id]?.label||id||'';
 const relationName=r=>({on:'上面',under:'下面',nextTo:'旁边','next-to':'旁边',next_to:'旁边'}[r]||r);
 const core=CFG.tasks.filter(t=>t.group==='core'),ext=CFG.tasks.filter(t=>t.group==='extension');
 const words=CFG.wordTasks||[], translations=CFG.translations||{}, zones=CFG.zones||[], desc=z=>(objName(z.destination)+' · '+relationName(z.relation));
 let state,raw,locked='',view='home',sheet='',disclosed='',note='',lastWord='',range=false,focusObject='',blockedSave=null,loop=false,from='';
 let demo=null,demoTimer=0,drag=null,swallowClick=false,activeSince=null,guideStep=0,guidePicked=false;
 try{raw=localStorage.getItem(key);state=raw===null?M.fresh(CFG):M.checked(JSON.parse(raw),CFG);}
 catch{state=M.fresh(CFG);locked='此浏览器的模拟记录不可读，已停止写入并保留原记录。请用新的浏览器配置文件体验。';}
 const a=()=>state.session,t=()=>a()?.task,task=()=>tasks[t()?.id],token=()=>a()?.id+'|'+t()?.attempt;
 function persist(f){
  if(locked||blockedSave)return false;
  const candidate=structuredClone(state);if(activeSince!==null&&candidate.session){candidate.session.activeMs=(candidate.session.activeMs||0)+Math.max(0,performance.now()-activeSince);activeSince=performance.now();}f(candidate);candidate.rev++;
  try{if(localStorage.getItem(key)!==raw)throw Error('conflict');const nextRaw=JSON.stringify(candidate);localStorage.setItem(key,nextRaw);state=candidate;raw=nextRaw;return true;}
  catch(err){blockedSave={candidate,raw,conflict:err?.message==='conflict'};sheet='';disclosed='';range=false;note=blockedSave.conflict?'另一个窗口更新了记录，请重新读取。':'未能保存模拟记录，页面没有推进。可先重试或重新读取。';render();return false;}
 }
 function reload(){location.reload();}
 const setNote=x=>{note=x;$('live').textContent=x;};
 function clearLocal(){sheet='';disclosed='';range=false;lastWord='';focusObject='';loop=false;clearDemo();}
 function clearDemo(){const interrupted=demo!==null&&!guidePicked;clearTimeout(demoTimer);demoTimer=0;demo=null;if(interrupted&&view==='run'&&t()&&!t().outcome)persist(s=>M.add(s.session.task,'demo.interrupted'));}
 // Only a live, saved answer may advance. Restored results wait for the learner.
 let follow=null;
 function cancelFollow(){
  if(follow)clearTimeout(follow.timer);
  follow=null;
 }
 function canFollow(step){
  return step&&step===follow&&step.key===token()&&view==='run'&&!sheet&&!document.hidden&&
   !blockedSave&&!locked&&!a().done&&t().outcome?.kind==='completed';
 }
 function queueNext(){
  const step=follow;
  if(!canFollow(step)){cancelFollow();render();return;}
  step.phase='gap';step.remaining=step.remaining??800;step.deadline=performance.now()+step.remaining;
  step.timer=setTimeout(()=>{
   if(canFollow(step)&&step.phase==='gap')advance(true);
  },step.remaining);
  render();
 }
 function toggleFollow(){
  const step=follow;
  if(!canFollow(step))return;
  if(activeSince!==null)persist(()=>{});if(step.phase==='gap'){clearTimeout(step.timer);step.remaining=Math.max(0,step.deadline-performance.now());step.phase='held';}
  else if(step.phase==='held')return queueNext();
  else if(step.phase==='audio'&&player.pause())step.phase='paused';
  else if(step.phase==='paused'&&player.resume())step.phase='audio';
  render();
 }
 function resultControls(){
  const last=a().index===a().ids.length-1,feedbackHelp=t().outcome.kind==='completed'?'<div class="row">'+btn('feedbackZh','译反馈','quiet')+btn('cards','词卡','quiet')+btn('listen','分段精听','quiet')+'</div>':'';
  if(!follow)return '<p>'+e(note||tag(t().outcome.condition))+'</p>'+(t().outcome.kind==='completed'?btn('feedbackReplay','重播反馈'):'')+btn('next',last?'查看本轮小结':'继续下一步','primary')+feedbackHelp;
  const paused=['paused','held'].includes(follow.phase);
  return '<p role="status">'+(paused?'已暂停，准备好后再继续。':last?'即将查看本轮小结。':'稍后自动播放下一题。')+'</p>'+btn('toggleFollow',paused?'继续练习':'暂停','primary')+feedbackHelp;
 }
 function resetMedia(reason){cancelFollow();loop=false;player.stop(reason);clearDemo();}
 function closeHelp(){resetMedia('sheet.closed');sheet='';disclosed='';range=false;render();}
 const player=new P42Media(MEDIA,(kind,p,reason)=>{
  if(p.scope==='feedback'&&view==='run'&&t()?.outcome&&p.token===token()&&!a().done){
   if(!persist(s=>M.add(s.session.task,'audio.'+kind,{id:p.id,scope:p.scope,source:p.source,rate:p.rate,reason:reason||undefined}))){cancelFollow();return;}
   if(!follow||follow.key!==p.token)return;
   if(kind==='finished')return queueNext();
   if(kind==='failed'||kind==='interrupted'){
    cancelFollow();note=kind==='failed'?'反馈音频未能播完，仍可继续。':'';render();return;
   }
  }
  const match=view==='run'&&t()&&p.token===token()&&!a().done&&!t().outcome;
  if(match){persist(s=>{const q=s.session.task;M.add(q,'audio.'+kind,{id:p.id,scope:p.scope,source:p.source,rate:p.rate,reason:reason||undefined});
    if(kind==='finished'&&p.scope==='detail'&&sheet==='guide'&&guideStep===3&&p.id===task()?.audioID){M.help(q,'demo');M.add(q,'demo.finished',{type:'guided'});}
    if(kind==='finished'&&p.scope==='detail'&&sheet==='help'&&disclosed==='demo'&&demo?.id===q.id&&p.id===task()?.audioID)M.add(q,'demo.finished',{type:'shown'});
    if(kind==='finished'&&p.scope==='instruction'){
     if(q.heard&&p.source==='user')q.replays++;q.heard=true;if(p.rate===.8)q.slow=true;
    }
  });}
  if(p.scope==='detail'&&(sheet==='guide'||sheet==='help'&&disclosed==='demo')&&['finished','failed','interrupted'].includes(kind)&&demo){if(kind!=='finished'&&match)persist(s=>M.add(s.session.task,'demo.interrupted'));demo=null;render();}
  if(match&&kind==='finished'&&p.scope==='wrongFeedback'&&!sheet){playInstruction(1,'system');return;}
  if(kind==='failed')setNote('未能播放这个离线片段。可重试、查看帮助或跳过；不会记为听完。');
  if(match&&kind==='finished'&&p.scope==='instruction')setNote('现在可以在房间里动手了。');
  // Never replace a room button between pointerdown/up just because feedback finished.
  if(view==='run'&&t()&&!t().outcome&&!blockedSave){const hear=document.querySelector('[data-cmd="hear"]'),pause=document.querySelector('[data-cmd="pause"]'),caption=document.querySelector('#screen .pad .muted'),now=player.current,ip=now?.scope==='instruction';
   if(hear)hear.textContent=ip?(now.status==='paused'?'继续播放':'停止播放'):(t().heard?'再听一次':note.includes('未能播放')?'重试播放':'听 Sam 说');
   if(pause)pause.hidden=!ip||now.status==='paused';
   if(caption&&note)caption.textContent=note;
  }
  const loopButton=document.querySelector('#sheet [data-cmd^="loop:"]');if(loopButton)loopButton.textContent=loop?'停止循环':'循环此段';

 });
 player.allowLoop=p=>loop&&p.scope==='detail'&&sheet.startsWith('listen')&&p.token===token();
 function playInstruction(rate=1,source='user'){if(!task()||view!=='run'||a().done||t().outcome)return;loop=false;player.play(task().audioID,rate,'instruction',token(),source);}
 function playDetail(id,rate=1){if(id)player.play(id,rate,'detail',token(), 'user',loop);}
 function freeze(reason){resetMedia(reason);clearLocal();}
 function page(next){if(activeSince!==null){persist(()=>{});activeSince=null;}freeze('navigation');view=next;note='';render();}
 function begin(ids,mode,preset='morning',positions={}){if(a()?.mode==='card')return;freeze('restart');if(!ids.length)return;if(!persist(s=>{M.begin(s,ids,mode);s.session.preset=preset;if(preset!=='morning'){for(const [id,zid] of Object.entries(CFG.layoutPresets.find(q=>q.id===preset)?.placements||{})){const z=zones.find(q=>q.id===zid);if(z)s.session.positions[id]={destination:z.destination,relation:z.relation};}}Object.assign(s.session.positions,positions);}))return;view='run';note='';render();}
 function summary(){page('summary');}
 function feedbackReplay(){if(!t()?.outcome||t().outcome.kind!=='completed')return;resetMedia('feedback.replay');follow={key:token(),phase:'audio'};render();player.play(task().correctFeedbackAudioID,1,'feedback',token(),'system');}
 function advance(autoplay=false){if(view!=='run'||!t()?.outcome||a().done)return;resetMedia('advance');if(!persist(s=>{M.next(s);const ss=s.session,k=tasks[ss.task.id];if(!ss.done&&ss.mode==='random'&&k.action==='pickup'&&ss.positions[k.target]?.held){const prior=ss.positions[k.target].prior,zone=zones.find(z=>z.id===CFG.initialState[k.target]);ss.positions[k.target]=prior?.destination?prior:{destination:zone.destination,relation:zone.relation};M.add(ss.task,'practice.layoutChanged');}if(!ss.done&&ss.mode==='random'&&k.action==='place'){const z=zones.find(z=>z.destination===k.destination&&z.relation===k.relation),pos=ss.positions[k.target],prior=pos?zones.find(z=>z.destination===pos.destination&&z.relation===pos.relation)?.id:CFG.initialState[k.target];if(z?.id===prior){const other=zones.find(x=>x.id!==prior);ss.positions[k.target]={destination:other.destination,relation:other.relation};M.add(ss.task,'practice.layoutChanged');}}}))return;clearLocal();note=t()?.facts.some(f=>f.kind==='practice.layoutChanged')?'新的练习布局已就绪。':'';view=a().done?'summary':'run';render();if(autoplay&&!a().done&&!document.hidden)playInstruction(1,'system');}
 function settle(kind,detail){
  if(!t()||t().outcome||a().done||blockedSave)return;player.stop('answered');
  const k=task();if(!persist(s=>M.settle(s,k,kind,detail)))return;clearLocal();setNote('');
  if(kind==='skipped'){advance(false);return;}if(document.hidden){render();return;}
  follow={key:token(),phase:'audio'};
  render();
  if(k.correctFeedbackAudioID)player.play(k.correctFeedbackAudioID,1,'feedback',token(),'system');
  else {cancelFollow();setNote('缺少反馈音频，可明确继续。');render();}
 }
 function rememberHelp(kind){
  if(view!=='run'||!t()||t().outcome)return true;
  return persist(s=>M.help(s.session.task,kind));
 }
 function gate(){if(t().heard||t().assists.some(x=>['english','chinese','demo','keyword'].includes(x)))return true;if(t().earlyAct)return true;if(player.current?.scope==='instruction'&&player.current.started&&!t().heard){return persist(s=>{s.session.task.earlyAct=true;M.add(s.session.task,'action.early');});}persist(s=>M.add(s.session.task,'action.beforeListen'));setNote('先点「听 Sam 说」，也可以求助或跳过。');render();return false;}
 function wrong(text,id){
  if(!persist(s=>{const q=s.session.task;M.add(q,'wrong',{choice:id});q.lastWrong=id;q.wrong++;q.picked=null;}))return;
  if(objects[id]?.feedbackAudioID)player.play(objects[id].feedbackAudioID,1,'wrongFeedback',token(),'system');setNote(text+(t().wrong>=2?' 可以邀请 Sam 慢一点，或打开帮助。':' 再听听 Sam 怎么说。'));render();
 }
 function choose(id,zoneID){
  const k=task();if(sheet==='guide'){if(guideStep===1){if(id==='book'){guidePicked=true;demo=tasks['X-lift-book'];if(persist(s=>M.add(s.session.task,'guide.practice',{choice:id,temporary:true})))render();}else{guidePicked=false;setNote('试着点一下书；这是临时示范，不计正式练习。');render();}}return;}if(sheet)return;if(view==='explore'){
   if(!objects[id])return;if(!persist(s=>{(s.exploration??=[]).push({id:M.uid(),objectID:id,at:new Date().toISOString()});if(a()&&!a().done&&!t().outcome&&[task()?.target,task()?.destination].includes(id))M.help(s.session.task,'exploredTarget');}))return;lastWord=id;focusObject=id;const c=cardID(id);setNote(objName(id));playDetail(c?.wordAudioID||objects[id].feedbackAudioID);render();return;
  }
  if(view!=='run'||!k||t().outcome||a().done||blockedSave||locked)return;
  if(!id&&!zoneID){setNote('这里没有可操作的物品，换个位置试试。');render();return;}
  if(!gate())return;
  if(k.action==='place'){
   if(!t().picked){
    if(!objects[id]?.movable){wrong('你点了 '+objName(id)+'。',id);return;}
    if(!persist(s=>{s.session.task.picked=id;M.add(s.session.task,'selected',{choice:id});}))return;
    setNote('已选中 '+objName(id)+'。点要放的位置，再点一次可取消。');render();return;
   }
   if(t().picked===id&&!zoneID){persist(s=>{s.session.task.picked=null;M.add(s.session.task,'selection.cancelled');});setNote('已取消选择，没有记错。');render();return;}
   const z=zones.find(x=>x.id===zoneID)||zones.find(x=>x.destination===id&&x.relation==='on');
   if(!z){if(!id){setNote('没有放在可用的位置，没有记错。');render();return;}wrong('你选的位置是 '+objName(id)+'。',id);return;}
   if(t().picked!==k.target){wrong('刚才拿的是 '+objName(t().picked)+'。',t().picked);return;}
   if(z.destination!==k.destination||z.relation!==k.relation){wrong('你选择了 '+desc(z)+'。',z.id);return;}
   const previous=a().positions[k.target];const initial=CFG.initialState?.[k.target];if((previous?.destination===z.destination&&previous?.relation===z.relation)||(!previous&&initial===z.id)){setNote('物品已经在那里，没有重复计为新动作。可换个起点再练，或跳过。');if(!persist(s=>{s.session.task.picked=null;s.session.task.needsSetup=true;M.add(s.session.task,'noMovement');}))return;render();return;}settle('completed','place');return;
  }
  if(!id)return;
  if(id===k.target){if(k.action==='pickup'&&a().positions[id]?.held){setNote('物品已拿起，不能重复记作新动作。先换个起点再试。');persist(s=>{s.session.task.needsSetup=true;M.add(s.session.task,'noMovement');});render();return;}settle('completed',k.action);}
  else wrong('你点了 '+objName(id)+'。',id);
 }
 const tag=(x)=>({independent:'完整听完后亲自完成',early:'听完前已操作，非独立听辨',slow:'慢速听完后亲自完成',afterDemo:'观看示范后亲自完成',reheard:'重听后亲自完成',assisted:'求助后亲自完成',visual:'借助画面或文字完成，非独立听辨',retry:'重试后亲自完成',corrected:'更正误触后完成',skipped:'已跳过'}[x]||x);
 function objectRect(o,p){const r={x:o.x,y:o.y,w:o.w,h:o.h};if(!p)return r;
  if(p.held){const b=objectRect(o,p.prior);b.y=Math.max(0,b.y-.10);return b;}const z=zones.find(z=>z.destination===p.destination&&z.relation===p.relation);if(z){r.x=z.anchorX-r.w/2;r.y=z.anchorY-r.h/2;}return r;
 }
 function posStyle(r){return 'left:'+100*r.x+'%;top:'+100*r.y+'%;width:'+100*r.w+'%;height:'+100*r.h+'%;';}
 const original=document.createElement('template');original.innerHTML=P42Art.render('A',{id:'p42'});const svg=original.content.querySelector('svg');svg.querySelectorAll('.hot,[data-figure="book"],g[transform="translate(104 248)"]').forEach(g=>g.remove());svg.setAttribute('viewBox','0 5 390 402');svg.setAttribute('role','presentation');svg.setAttribute('aria-hidden','true');svg.removeAttribute('aria-label');
 const baseSVG=svg.outerHTML;
 function room(interactive,hero=false){interactive=interactive&&(!sheet||sheet==='guide'&&guideStep===1);
  const ss=a(), positions={...(ss?.positions||{})};if(demo?.action==='place')positions[demo.target]={destination:demo.destination,relation:demo.relation};if(demo?.action==='pickup')positions[demo.target]={held:true};
  const sorted=[...CFG.objects].sort((a,b)=>a.layer-b.layer);let extra='',hit='';
  // Use the same separated rectangles for drawing, tapping, dragging and accessible controls.
  const bounds=Object.fromEntries(sorted.map(o=>[o.id,objectRect(o,positions[o.id])]));
  const rb=bounds.book,rc=bounds.cup;if(rb&&rc&&Math.abs(rb.x+rb.w/2-rc.x-rc.w/2)<(rb.w+rc.w)*.42&&Math.abs(rb.y+rb.h/2-rc.y-rc.h/2)<(rb.h+rc.h)*.37){
   const middle=(rb.x+rb.w/2+rc.x+rc.w/2)/2;rb.x=Math.max(0,middle-.08-rb.w/2);rc.x=Math.min(1-rc.w,middle+.08-rc.w/2);
  }
  for(const o of sorted){const r=bounds[o.id],dx=(r.x-o.x)*390,dy=(r.y-o.y)*402;
   if(o.id==='book'||o.id==='cup')extra+='<g data-moving="'+e(o.id)+'" transform="translate('+dx+' '+dy+')">'+(o.id==='book'?P42Art.book(309,285):P42Art.cup(104,248,false))+'</g>';
   if(!interactive&&view==='run'&&(t()?.outcome?.kind==='completed'&&task()?.target===o.id||demo?.target===o.id))hit+='<i aria-hidden="true" class="range" style="'+posStyle(r)+'"></i>';
   if(interactive)hit+='<button data-object="'+e(o.id)+'" data-sel="'+((focusObject===o.id||t()?.picked===o.id||demo?.target===o.id)?'yes':'no')+'" aria-label="'+e(objName(o.id))+'" style="'+posStyle(r)+'"></button>';
  }
  const image=baseSVG; // append actors only to outer room, never its nested window
  const pic=image.slice(0,-6)+extra+'</svg>';
  if(hero)return '<div class="hero" aria-hidden="true">'+pic+'</div>';
  const showZones=interactive&&view==='run'&&task()?.action==='place'&&!!t()?.picked;
  if(showZones)for(const z of zones)hit+='<button class="zone" data-zone="'+e(z.id)+'" aria-label="'+e(desc(z))+'" style="'+posStyle(z)+'"></button>';
  if(range&&task()?.group==='core')hit+='<i class="range" style="left:6%;top:48%;width:60%;height:23%"></i><i class="range" style="left:68%;top:48%;width:25%;height:25%"></i>';
  return '<div class="room" id="room" aria-label="晨光中的书房">'+pic+hit+'</div>';
 }
 function present(kind){
  if(kind==='demo')resetMedia('demo.restarted');if(!rememberHelp(kind))return;const k=task(),text={english:k.englishHelp||k.instruction,chinese:k.chineseHelp,keyword:k.keyword}[kind];if(text){const mentions=id=>!!id&&(text.toLowerCase().split(/[^a-z]+/).includes(id)||text.includes(objName(id))||(cardID(id)?.chinese&&text.includes(cardID(id).chinese)));const target=mentions(k.target),destination=mentions(k.destination);if((target||destination)&&!persist(s=>M.add(s.session.task,'help.answerRevealed',{type:kind,target,destination})))return;}sheet='help';disclosed=kind;if(kind==='range')range=true;
  if(kind==='demo'){demo=k;}
  render();$('sheet').scrollIntoView({block:'nearest'});if(kind==='demo')playDetail(k.audioID);
 }
 function overlay(){
  if(!sheet)return '';
  const k=task(), exit=btn('closeHelp','关闭');
  if(sheet==='help'){
   const h={range:k.rangeHelp,keyword:k.keyword,english:k.englishHelp||k.instruction,chinese:k.chineseHelp,demo:'观察这一次示范，之后请自己试一试。'};
   return '<div class="sheet"><h3>需要搭把手？</h3><p class="muted">按需查看，帮助不是扣分。示范不会替你完成。</p><div class="row">'+[['range','范围'],['keyword','关键词'],['english','英语字幕'],['chinese','中文解释'],['demo','示范动作']].map(([x,n])=>btn('hint:'+x,n)).join('')+'</div>'+ (disclosed?'<p class="hint">'+e(h[disclosed]||'再听听这一小段。')+'</p>'+(disclosed==='english'?btn('hint:chinese','译')+CFG.cards.filter(c=>k.instruction.toLowerCase().includes(c.word.toLowerCase())).map(c=>btn('card:'+c.id,c.word)).join(''):''):'')+btn('cards','看相关词卡')+btn('listen','分段精听')+exit+'</div>';
  }
  if(sheet==='feedbackZh'){const k=task();return '<div class="sheet"><h3>'+e(k.correctFeedback)+'</h3><p>'+e(translations[k.correctFeedbackAudioID]||'暂无本地译文')+'</p>'+exit+'</div>';}
  if(sheet==='guide'){const k=task(),steps=[['先认识书', 'sam-word-book'],['拿起书',tasks['X-lift-book']?.audioID],['桌面位置',chunks['on-desk']?.audioID],['完整动作',k.audioID]],step=steps[guideStep];return '<div class="sheet"><h3>先看一遍 · '+(guideStep+1)+' / 4</h3><p>'+e(step[0])+'</p>'+btn('guidePlay','听示范')+(guideStep===1?'<p>'+e(guidePicked?'已在临时场景拿起书，不计正式完成。':'听过示范后，可点房间中的书自己试一次。')+'</p>':'')+(guideStep<3?btn('guideNext','下一小步'):btn('closeHelp','归位，自己试试'))+exit+'</div>';}
  if(sheet==='cards'){
   return '<div class="sheet"><h3>房间里的词</h3><p>选一个物品，听它怎样出现在句子里。</p>'+CFG.cards.map(c=>btn('card:'+c.id,c.word)).join('')+exit+'</div>';
  }
  if(sheet.startsWith('card:')){const c=cardID(sheet.slice(5));if(!c)return '';
   return '<div class="sheet"><span class="eyebrow">FIELD NOTES / '+e(objName(c.objectID))+'</span><h3><strong>'+e(c.word)+'</strong></h3><div>'+btn('sound:'+c.wordAudioID,'听整词')+btn('slowclip:'+c.wordAudioID,'0.8× 整词')+'</div>'+c.chunkIDs.map(id=>chunks[id]&&btn('sound:'+chunks[id].audioID,chunks[id].text)).filter(Boolean).join('')+ '<p>'+e(c.example)+'</p>'+btn('sound:'+c.exampleAudioID,'听短句')+btn('exampleZh','译')+btn('cardzh','按需中文')+btn('phonics','拼读与音标')+(disclosed==='exampleZh'?'<p class="hint">'+e(translations[c.exampleAudioID]||'暂无本地译文')+'</p>':disclosed==='cardzh'?'<p class="hint">'+e(c.chinese)+'</p>':disclosed==='phonics'?'<p class="hint">'+e(c.ipa)+' · '+e(c.phonics)+'</p>':'')+btn('cards','返回词卡')+(a()?.mode!=='card'?(words.find(w=>w.target===c.objectID)?btn('cardPractice:'+c.objectID,'听词练习'):'')+btn('cardSentence:'+c.objectID,'听句练习')+(objects[c.objectID]?.movable?btn('cardMove:'+c.objectID,'听动作练习'):''):'')+exit+'</div>';
  }
  if(sheet.startsWith('listen')){const active=sheet.slice(7),id=active||k.audioID;
   return '<div class="sheet"><h3>精听工作台</h3><p>'+e(k.instruction)+'</p>'+btn('detail:'+k.audioID,'听整句')+k.chunkIDs.map(cid=>chunks[cid]&&btn('detail:'+chunks[cid].audioID,chunks[cid].text+' · 独立示范')).filter(Boolean).join('')+btn('detail:'+k.audioID,'回到整句')+'<div>'+btn('slowclip:'+id,'0.8× 慢听')+btn('loop:'+id,loop?'停止循环':'循环此段')+'</div>'+exit+'</div>';
  }return '';
 }
 function summaryHTML(){const ss=a();if(!ss)return '';
  const actionLine=o=>{const k=tasks[o.id];if(o.kind==='skipped')return '跳过这一步';if(k.action==='place')return '把'+objName(k.target)+'放到'+objName(k.destination)+relationName(k.relation);if(k.action==='pickup')return '拿起'+objName(k.target);return '找到了'+objName(k.target);};
  const rows=ss.outcomes.map(o=>'<li><b>'+e(actionLine(o))+'</b><br><span>'+e(tasks[o.id].instruction)+'</span> '+btn('review:'+tasks[o.id].audioID,'重听英文','quiet')+' '+btn('summaryZh:'+o.id,'译','quiet')+' '+btn('mark:'+o.id,'标记再练','quiet')+(disclosed==='summary:'+o.id?'<p>'+e(translations[tasks[o.id].audioID]||tasks[o.id].chineseHelp)+'</p>':'')+'<br><small>'+e(tag(o.condition))+(o.slow?' · 用过慢速':'')+(o.repeat?' · 今日练过':'')+'</small></li>').join('');
  const assisted=o=>o.kind==='completed'&&['slow','reheard','assisted','afterDemo','visual'].includes(o.condition),done=ss.outcomes.filter(o=>o.kind==='completed').length,miss=ss.outcomes.find(o=>o.kind==='skipped'||o.condition!=='independent');
  const today=state.awards[M.fmtDay(new Date())]||[],days=Object.keys(state.awards).filter(d=>state.awards[d].length),hist=days.reduce((n,d)=>n+state.awards[d].length*5,0),newXP=ss.outcomes.reduce((n,o)=>n+o.xp,0);
  return room(false,true)+'<div class="pad summary"><span class="eyebrow">FIELD NOTES</span><h2>这一次，你做了什么</h2><p>'+done+' / '+ss.ids.length+' 项亲自完成'+(done===ss.ids.length?' · 本段完成':' · 可随时回来再试')+'。</p><p>有效练习约 '+Math.round((ss.activeMs||0)/1000)+' 秒 · 独立 '+ss.outcomes.filter(o=>o.condition==='independent').length+' 项 · 使用辅助 '+ss.outcomes.filter(assisted).length+' 项 · 提前操作 '+ss.outcomes.filter(o=>o.condition==='early').length+' 项 · 更正或重试 '+ss.outcomes.filter(o=>['corrected','retry'].includes(o.condition)).length+' 项。</p><ol>'+rows+'</ol><p class="hint">'+(miss?'下一步：重听刚才用过帮助或尚未独立完成的那条指令，再试一次。':'下一步：换一个物品或位置，在变化里继续听。')+'</p>'+
   (state.prefs.growth?'<p>练习记录：本轮 +'+newXP+' XP，今日 '+today.length*5+' XP，累计 '+hist+' XP。<br>本轮新徽章：'+e(ss.outcomes.flatMap(o=>o.newBadges||[]).join('、')||'无')+'；已获：'+e(Object.keys(state.badges||{}).join('、')||'无')+'。<br>练习等级 '+(1+Math.floor(hist/50))+'（不是英语等级）。</p>':'')+
   (state.prefs.goal?'<p>今日已完成 '+today.length+' 项；目标 '+state.prefs.goal+' 项'+(today.length>=state.prefs.goal?'（已达标）':'')+'。</p>':'')+
   (miss?btn('review:'+tasks[miss.id].audioID,'重听建议句：'+tasks[miss.id].instruction):'')+'<div class="row">'+(ext.length?btn('extension','再练一会儿','primary'):'')+(a()?.mode==='card'?btn('returnCard','返回原题','primary'):btn('reviewQueue','再练这几项')+btn('explore','自由探索')+btn('home','回到 Today'))+btn('settings','练习偏好')+'</div></div>';
 }
 function showRun(){const q=t(),k=task();if(!q||!k)return '';
  const playing=player.current?.scope==='instruction',paused=playing&&player.current?.status==='paused',progress=(a().index+1)+' / '+a().ids.length;
  const body=q.outcome?resultControls():('<div class="row">'+btn('hear',playing?(paused?'继续播放':'停止播放'):(q.heard?'再听一次':note.includes('未能播放')?'重试播放':'听 Sam 说'),'primary')+btn('slow','0.8× 慢速')+btn('pause','暂停','',playing&&!paused?'':'hidden')+'</div><p class="muted">'+e(note||'听完后操作房间中的物品。也可以随时找 Sam 帮忙。')+'</p>'+
   (k.id==='S05'?btn('guided','先看一遍','quiet'):'')+(q.needsSetup?btn('restage','换个起点再试'):'')+(q.lastWrong?btn('undo','刚才是误触','quiet'):'')+'<div class="pair">'+btn('help','找 Sam 帮忙')+btn('cards','词卡')+btn('listen','分段精听')+'</div>');
  return '<div class="bar">'+(a()?.mode==='card'?btn('returnCard','返回原题','quiet'):btn('home','返回 Today','quiet'))+'<small>MY ROOM &nbsp;/&nbsp; '+progress+'</small>'+btn('explore','自由探索','quiet')+'</div>'+room(!q.outcome)+'<div class="pad"><span class="eyebrow">'+(k.group==='core'?'GUIDED LISTENING':'ONE MORE MOMENT')+'</span><h2>'+(q.outcome?(q.outcome.kind==='completed'?'✓  做到了！':'已跳过'):'Listen to Sam')+'</h2>'+body+'</div>'+(!q.outcome?'<div class="strip">'+btn('skip','跳过这一步','quiet')+'</div>':'');
 }
 function render(){
  if(!$('screen'))return;const old=document.activeElement,field=old?.dataset?.cmd?'cmd':old?.dataset?.object?'object':null,focus=field&&old.dataset[field];
  let html='';
  if(locked){html='<div class="pad"><h2>保留原记录</h2><p>'+e(locked)+'</p></div>';}
  else if(blockedSave){html='<div class="pad"><h2>记录没有保存</h2><p>'+e(note||'为保护记录，未进入下一步。')+'</p>'+(!blockedSave.conflict?btn('retrySave','重试保存'):'')+btn('reload','重新读取')+'</div>';}
  else if(view==='home'){html=room(false,true)+'<div class="pad"><span class="eyebrow">TODAY &nbsp;/&nbsp; LESSON 01</span><h2>My Room</h2><p>走进 Sam 的书房。先认识房间，再用耳朵决定下一步。</p><div class="pair">'+(a()&&!a().done?btn('continue','继续上次位置','primary'):btn('welcome','进入 My Room','primary'))+btn('explore','Explore · 自由探索')+'</div>'+
   (a()?.mode==='card'?btn('returnCard','返回原题','quiet'):'')+(a()&&!a().done?btn('restart','从头体验','quiet'):'')+(a()?.done?btn('summary','上次小结','quiet'):'')+(words.length?btn('wordMode','听单词，点物品'):'')+btn('randomMode','随机挑战')+btn('reviewQueue','待练清单')+(ext.length?btn('segments','分段重练','quiet'):'')+btn('settings','练习偏好','quiet')+'<p class="muted">离线模拟，不连接正式学习记录。</p></div>';}
  else if(view==='welcome'){html=room(false,true)+'<div class="pad"><span class="eyebrow">MEET SAM</span><h2>Welcome in.</h2><p>Sam 想请你帮忙整理书房。可以先点点房间里的物品，也可以直接听他的第一句话。</p>'+btn('explore','先认识物品')+' '+btn('core','开始听力','primary')+(words.length?btn('wordMode','听单词，点物品'):'')+'</div>';}
  else if(view==='explore'){html='<div class="bar">'+btn('back','返回','quiet')+'<small>EXPLORE / MY ROOM</small></div>'+room(true)+'<div class="pad"><h2>Look around.</h2><p>'+e(note||'点一点房间里的物品，自由听、自由看。')+'</p>'+(lastWord&&cardID(lastWord)?btn('card:'+cardID(lastWord).id,'打开这张词卡'):'')+' '+(a()&&!a().done?btn('continue','回到刚才的练习','primary'):btn('core','开始听力','primary'))+'</div>';}
  else if(view==='run')html=showRun();
  else if(view==='summary')html=summaryHTML();
  else if(view==='reviewQueue'){const queue=M.reviewList(state,CFG),reason={marked:'主动标记',demo:'示范后操作',correction:'有效错答',help:'使用帮助',replay:'多次重听'};html='<div class="pad"><h2>待练清单</h2>'+(note?'<p class="hint">'+e(note)+'</p>':'')+(queue.length?queue.map(x=>'<p>'+e(tasks[x.id].instruction)+' · '+e(reason[x.reason])+' '+btn('reviewOne:'+x.id,'重练')+btn('remove:'+x.id,'移除')+'</p>').join('')+btn('reviewAll','重练清单','primary'):'<p>暂无待练任务。练习后可在小结标记。</p>')+(words.length?btn('wordMode','先听六词'):'')+btn('core','先练主线')+btn('home','返回')+'</div>';}
  else if(view==='extension'||view==='segments'){
   const sections=[['core','主线听力',core],['discover','认识房间',ext.filter(k=>k.stage==='discover')],['handle','拿起物品',ext.filter(k=>k.stage==='handle')],['position','摆放与位置',ext.filter(k=>k.stage==='position')],['transfer','换个位置与说法',ext.filter(k=>k.stage==='transfer')]].filter(x=>x[2].length&&(view==='segments'||x[0]!=='core'));
   html=room(false,true)+'<div class="pad"><span class="eyebrow">PRACTICE STUDIO</span><h2>One more moment.</h2><p>每次只选一小段。换个动作，再听听 Sam 在请你做什么。</p>'+sections.map(([id,name,tasks])=>btn('segment:'+id,name+' · '+tasks.length+' 项')).join(' ')+'<p class="muted">分段重练开启一个新模拟会话，不重复发放当天奖励。</p>'+btn('home','返回 Today')+'</div>';
  }else if(view==='settings'){html='<div class="pad"><h2>练习偏好</h2><p>每日目标和成长显示各自独立，仅保存在此浏览器。</p><label>每日目标 <select id="goal">'+Array.from({length:Math.min(4,core.length)+1},(_,i)=>'<option value="'+i+'" '+(state.prefs.goal===i?'selected':'')+'>'+(i?i+' 项':'关闭')+'</option>').join('')+'</select></label><p>'+btn('growth',state.prefs.growth?'隐藏练习成长':'显示练习成长')+'</p>'+btn('back','返回')+'</div>';}
  const active=view==='run'&&!sheet&&!document.hidden&&!locked&&!blockedSave&&!['paused','held'].includes(follow?.phase)&&player.current?.status!=='paused';if(active){activeSince??=performance.now();}else activeSince=null;
  $('screen').innerHTML=html;$('screen').inert=!!sheet&&!(sheet==='guide'&&guideStep===1);$('sheet').innerHTML=locked||blockedSave?'':overlay();
  if(focus){const dest=[...document.querySelectorAll('[data-'+field+']')].find(n=>n.dataset[field]===focus);dest?.focus({preventScroll:true});}
 }
 function command(cmd){const [x,...rest]=cmd.split(':'),v=rest.join(':');
  if(x==='reload')return reload();if(x==='retrySave'){const p=blockedSave;if(!p)return;try{if(localStorage.getItem(key)!==p.raw){p.conflict=true;render();return;}const b=JSON.stringify(p.candidate);localStorage.setItem(key,b);raw=b;state=p.candidate;blockedSave=null;clearLocal();view=a()?(a().done?'summary':'run'):'home';note='已保存。';render();}catch{render();}return;}
  if(blockedSave||locked)return;
  if(x==='home')return page('home');if(x==='welcome')return page('welcome');if(x==='summary')return summary();if(x==='segments'||x==='extension')return page(x);
  if(x==='settings'||x==='explore'){from=view;page(x);return;}if(x==='back')return page(from||'home');
  if(x==='continue')return page(a()?.done?'summary':'run');if(x==='core'||x==='restart')return begin(core.map(q=>q.id),'core');
  if(x==='segment')return begin((v==='core'?core:ext.filter(q=>q.stage===v)).map(q=>q.id),v==='core'?'core':'extension',v==='transfer'?'afternoon':'morning');
  if(x==='wordMode'){if(!words.length)return;const ids=words.map(w=>w.id);for(let i=ids.length-1;i>0;i--){const j=Math.floor(Math.random()*(i+1));[ids[i],ids[j]]=[ids[j],ids[i]];}return begin(ids,'word');}
  if(x==='randomMode'){const preset=a()?.preset||'morning',positions=structuredClone(a()?.positions||{}),ids=M.challenge(state,CFG,Math.random,6,preset,positions);if(!ids.length){page('reviewQueue');note='先完成一些听力任务，再来随机挑战。';render();return;}return begin(ids,'random',preset,positions);}
  if(x==='reviewQueue')return page('reviewQueue');if(x==='mark'){persist(s=>M.mark(s,v,'marked'));render();return;}if(x==='remove'){persist(s=>M.remove(s,v));render();return;}if(x==='reviewOne')return begin([v],'review');if(x==='reviewAll'){const ids=M.reviewList(state,CFG).map(x=>x.id);return begin(ids,'review');}
  if(x==='summaryZh'){disclosed=disclosed==='summary:'+v?'':'summary:'+v;render();return;}
  if(x==='cardPractice'||x==='cardSentence'||x==='cardMove'){if(a()?.mode==='card')return;const k=(x==='cardPractice'?words:CFG.tasks).find(w=>w.target===v&&w.action===(x==='cardMove'?'pickup':'find'));if(!k)return;freeze('linked-practice');if(persist(s=>M.enterCard(s,[k.id]))){view='run';render();}return;}
  if(x==='returnCard'){freeze('linked-practice.return');if(persist(s=>M.leaveCard(s))){view=a()?(a().done?'summary':'run'):'explore';render();}return;}
  if(x==='guided'){resetMedia('guide.opened');guideStep=0;guidePicked=false;sheet='guide';if(rememberHelp('keyword'))render();return;}
  if(x==='guideNext'){resetMedia('guide.step');guideStep=Math.min(3,guideStep+1);guidePicked=false;sheet='guide';render();return;}
  if(x==='guidePlay'){resetMedia('guide.replayed');guidePicked=false;const k=task(),ids=['sam-word-book',tasks['X-lift-book']?.audioID,chunks['on-desk']?.audioID,k.audioID];if(guideStep===1||guideStep===3){demo=guideStep===1?tasks['X-lift-book']:k;clearTimeout(demoTimer);demoTimer=0;}render();playDetail(ids[guideStep]);return;}
  if(x==='feedbackZh'){resetMedia('feedback.translation');sheet='feedbackZh';render();return;}if(x==='feedbackReplay')return feedbackReplay();
  if(x==='toggleFollow')return toggleFollow();if(x==='next')return advance(t()?.outcome?.kind==='completed');if(x==='skip')return settle('skipped');
  if(x==='hear'){if(player.current?.scope==='instruction'){if(player.current.status==='paused'){player.resume();render();}else player.stop('user.stop');}else playInstruction();return;}if(x==='slow')return playInstruction(.8);
  if(x==='pause'){const result=player.pause();if(result)render();return result;}if(x==='review'){player.play(v,1,'review','summary');return;}
  if(x==='help'||x==='cards'||x==='listen'){
   resetMedia('help.opened');if(x==='listen'&&!rememberHelp('english'))return;sheet=x;disclosed='';render();$('sheet').scrollIntoView({block:'nearest'});return;
  }if(x==='hint')return present(v);
  if(x==='card'){const nextCard=cardID(v);if(nextCard&&task()&&([task().target,task().destination].includes(nextCard.objectID)||task().instruction.toLowerCase().split(/[^a-z]+/).includes(nextCard.word.toLowerCase()))){if(view==='explore'&&a()&&!a().done&&!t().outcome){if(!persist(s=>M.help(s.session.task,'keyword')))return;}else if(!rememberHelp('keyword'))return;}resetMedia('card.opened');sheet='card:'+v;disclosed='';render();$('sheet').scrollIntoView({block:'nearest'});return;}
  if(x==='cardzh'||x==='phonics'||x==='exampleZh'){disclosed=disclosed===x?'':x;render();return;}if(x==='closeHelp')return closeHelp();
  if(x==='detail'){loop=false;sheet='listen:'+v;render();playDetail(v);return;}
  if(x==='sound'||x==='slowclip'){loop=false;playDetail(v,x==='slowclip'?.8:1);return;}
  if(x==='loop'){if(loop){loop=false;player.stop('loop.stopped');}else{loop=true;sheet='listen:'+v;playDetail(v);}return;}
  if(x==='restage'&&t().needsSetup){const q=task(),z=zones.find(z=>z.destination!==q.destination||z.relation!==q.relation);if(z&&persist(s=>{s.session.positions[q.target]={destination:z.destination,relation:z.relation};s.session.task.needsSetup=false;M.add(s.session.task,'student.requestedPracticeLayout');})){setNote('起点已更换。再听一次，亲自完成动作。');render();}return;}
  if(x==='undo'){if(!t().lastWrong)return;persist(s=>{const q=s.session.task;q.wrong=Math.max(0,q.wrong-1);q.lastWrong=null;q.corrected++;M.add(q,'wrong.withdrawn');});setNote('这次误触已更正，不计为有效错误。');playInstruction(1,'system');return;}
  if(x==='growth'){persist(s=>{s.prefs.growth=!s.prefs.growth;});render();return;}
 }
 document.addEventListener('change',ev=>{if(ev.target.id==='goal'){persist(s=>{s.prefs.goal=Number(ev.target.value);});render();}});
 document.addEventListener('click',ev=>{if(sheet&&!ev.target.closest('#sheet')&&!(sheet==='guide'&&guideStep===1&&ev.target.closest('#room')))return;if(swallowClick&&ev.target.closest('#room')){swallowClick=false;return;}const b=ev.target.closest('button');if(b?.dataset.cmd)return command(b.dataset.cmd);if(ev.target.closest('#room'))choose(b?.dataset.object,b?.dataset.zone);});
 document.addEventListener('pointerdown',ev=>{const b=ev.target.closest('[data-object]');if(!b||sheet||view!=='run'||task()?.action!=='place'||!objects[b.dataset.object]?.movable||!ev.isPrimary)return;
  drag={id:b.dataset.object,button:b,pointer:ev.pointerId,x:ev.clientX,y:ev.clientY,moved:false};b.setPointerCapture(ev.pointerId);
 });
 document.addEventListener('pointermove',ev=>{if(!drag||drag.pointer!==ev.pointerId)return;const dx=ev.clientX-drag.x,dy=ev.clientY-drag.y,r=$('room')?.getBoundingClientRect();if(!r)return;if(!drag.moved&&Math.hypot(dx,dy)<7)return;drag.moved=true;
  const n=$('room').querySelector('[data-moving="'+CSS.escape(drag.id)+'"]');if(n)n.style.translate=(dx*390/r.width)+'px '+(dy*402/r.height)+'px';
 });
 function release(ev,cancel){if(!drag||drag.pointer!==ev.pointerId)return;const d=drag;drag=null;if(d.button.hasPointerCapture(ev.pointerId))d.button.releasePointerCapture(ev.pointerId);if(!d.moved)return;
  swallowClick=true;setTimeout(()=>{swallowClick=false;},0);const roomEl=$('room');if(!roomEl)return;
  if(cancel){render();return;}const r=roomEl.getBoundingClientRect(),x=(ev.clientX-r.left)/r.width,y=(ev.clientY-r.top)/r.height;
  const z=zones.find(z=>x>=z.x&&y>=z.y&&x<=z.x+z.w&&y<=z.y+z.h);if(!z){setNote('没有落到放置区，原位置保留，没有记错。');render();return;}
  if(!gate())return;if(!persist(s=>{s.session.task.picked=d.id;M.add(s.session.task,'drag.selected',{choice:d.id});}))return;choose(null,z.id);
 }
 document.addEventListener('pointerup',ev=>release(ev,false));document.addEventListener('pointercancel',ev=>release(ev,true));
 window.addEventListener('pagehide',()=>{if(activeSince!==null){persist(()=>{});activeSince=null;}freeze('page.hidden');});document.addEventListener('visibilitychange',()=>{if(document.hidden){if(activeSince!==null){persist(()=>{});activeSince=null;}resetMedia('visibility.hidden');if(view==='run'&&t()?.outcome)render();}});
 render();
})();