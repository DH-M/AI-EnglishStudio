/* Prototype adapter: no app, learner database, microphone, network or account access. */
(function(){
'use strict';
const $=id=>document.getElementById(id),screen=$('screen'),layers=$('overlays'),message=$('message');
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const svg=paths=>'<svg viewBox="0 0 24 24" aria-hidden="true">'+paths+'</svg>';
const icon={back:svg('<path d="M15 5l-7 7 7 7"/>'),more:svg('<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>'),audio:svg('<path d="M3 9h4l5-4v14l-5-4H3zM16 8q4 4 0 8m3-11q7 7 0 14"/>'),pause:svg('<path d="M8 5v14M16 5v14"/>'),home:svg('<path d="M3 10l9-7 9 7v10h-6v-7H9v7H3z"/>'),explore:svg('<circle cx="12" cy="12" r="9"/><path d="M16 8l-3 6-5 2 3-6z"/>'),help:svg('<circle cx="12" cy="12" r="9"/><path d="M9 9a3 3 0 1 1 5 2c-2 1-2 2-2 3m0 2v.2"/>'),close:svg('<path d="M6 6l12 12M18 6L6 18"/>'),arrow:svg('<path d="M3 12h16m-5-5 5 5-5 5"/>')};
const avatar='<span class="sam" aria-hidden="true"><svg viewBox="0 0 40 40"><rect width="40" height="40" fill="#c9d4b7"/><path d="M3 43q1-14 12-15h10q10 1 13 15" fill="#3f5b52"/><path d="M16 26v4q4 5 8 0v-6" fill="#b37a58"/><path d="M10 16q0-12 12-11 11 1 8 16-1 9-10 9-9-1-10-14" fill="#cf9872"/><path d="M9 19q-6-14 8-16 7-3 13 3 5 5 1 12l-3-3-1-5q-6 6-14 4l-1 6z" fill="#493e31"/><path d="M16 20h.3m8 0h.3m-7 5q3 1 5-1" stroke="#513a2f" stroke-width="1.4" fill="none" stroke-linecap="round"/></svg></span>';
const E=window.RoomLesson,A=window.RoomArt,key='enstudio.p40.sessions.1';
const normalize=s=>String(s).toLowerCase().replace(/[’‘]/g,"'").replace(/[\s.!?,…:;-]+/g,' ').trim();
const player=new Audio();player.preload='auto';let bank={};for(const [k,v] of Object.entries(window.P4AUDIO||{}))bank[normalize(k)]=v;
let page='today',s=null,history=[],free=false,word=null,stageBack='today',overlay=null,returnFocus=null, audio=null,run=0,soundLine='',mark=null,range=[],demoLayout=null,activeSound=false,storageFailed=false,hiddenResume=false,focusObj=null,wordsVisible=false,timer=0,markTimer=0,lastMenu=null;
function read(){try{const all=JSON.parse(localStorage.getItem(key)||'{}');history=Array.isArray(all.history)?all.history.filter(x=>x&&typeof x.id==='string'&&Array.isArray(x.facts)):[];s=all.current?E.restore(all.current):null;}catch{storageFailed=true;}}
function save(){try{localStorage.setItem(key,JSON.stringify({current:s,history}));}catch{storageFailed=true}}
function archive(){if(!s)return;const z=E.summary(s);const item={id:s.id,facts:z.facts,complete:s.node==='S11',lastNode:s.node,details:z.details,session:s};history=history.filter(x=>x.id!==s.id).concat(item);save();}
function flash(t){clearTimeout(timer);message.textContent=t||'';if(t)timer=setTimeout(()=>message.textContent='',5000)}
function cancel(){++run;if(audio){audio.onended=audio.onerror=null;audio.pause();audio=null;}activeSound=false;soundLine='';mark=null;range=[];demoLayout=null;clearTimeout(markTimer);}
function button(id,label,cl='secondary',i=''){return '<button type="button" class="'+cl+'" data-cmd="'+esc(id)+'">'+(i?icon[i]+'<span>'+esc(label)+'</span>':esc(label))+'</button>';}
function circle(id,label,i){return '<button type="button" data-cmd="'+id+'" class="icon" aria-label="'+esc(label)+'" title="'+esc(label)+'">'+icon[i]+'</button>';}
function nav(){return '<nav class="bottomnav" aria-label="主导航">'+['today','explore'].map((id,i)=>'<button data-cmd="'+id+'" '+(page===id?'aria-current="page"':'')+'>'+icon[i?'explore':'home']+(i?'探索':'今天')+'</button>').join('')+'</nav>'}
function art(l='A',o={}){return A.render(l,o)}
function cover(){return '<div class="heroArt">'+art('A',{id:'cover'})+'<span class="heroTag">FIELD LESSON &nbsp; 01</span></div>'}
function top(){return '<header class="top"><div class="brand">English Studio.</div>'+button('about','原型说明','chip')+'</header>'}
function start(role){archive();s=E.fresh(role?'roleplay':undefined);free=false;stageBack=page==='explore'?'explore':'today';page='room';resetEphemeral();save();dispatch({type:'enter'});}
function resetEphemeral(){cancel();word=null;wordsVisible=false;overlay=null;layers.innerHTML='';screen.inert=false;focusObj=null;hiddenResume=false;flash('')}
function openCurrent(){if(!s||s.node==='S11'){if(s&&s.node==='S11'){page='summary';render();}else start(false);return;}stageBack=page==='explore'?'explore':'today';page='room';free=false;resetEphemeral();dispatch({type:'enter'});}
function homePage(){
 const unfinished=s&&s.node!=='S11',done=s&&s.node==='S11';return '<div class="scroll page">'+top()+'<div class="kicker">THE EVERYDAY SERIES &nbsp; / &nbsp; 第一课</div><h1 class="heading" lang="en">My Room</h1>'+cover()+'<section class="intro"><div><span class="kicker">WITH SAM &nbsp; · &nbsp; 约 3–8 分钟</span><h2 class="zhTitle" style="margin:4px 0">朋友在找东西。</h2><p class="sub">听听 Sam 的请求，看看周围，再换你来问。</p></div>'+button(done?'summary':unfinished?'resume':'start',done?'查看本次回顾':unfinished?'继续学习':'开始学习','primary full','arrow')+(unfinished?'<div class="fine">上次停在：'+esc(E.spec(s).title)+' &nbsp; · &nbsp; '+button('redo','重新开始','chip')+'</div>':done?button('redo','再走一次','secondary full'):'')+(history.length?button('history','以往体验记录','chip'):'')+(storageFailed?'<p class="audionote">浏览器未允许保存，请先不要关闭页面。</p>':'')+'<div class="fine">离线原型 · 英文声音优先；字幕与中文由你打开。</div></section></div>'+nav();
}
function explorePage(){return '<div class="scroll page">'+top()+'<div class="kicker">THE SCENE INDEX</div><h1 class="heading">Explore</h1>'+cover()+'<div class="intro"><div class="zhTitle">同一个房间，两种走法。</div><p class="sub">跟 Sam 从一个小请求开始，或者自己四处看看。</p>'+button('guided','引导学习','primary','arrow')+button('free','自由探索','secondary')+'<hr class="divider"><div class="secondaryBox"><b>原课程与录音</b><p class="sub">请在已安装的 English Studio 使用原课程和录音入口。本原型没有连接或改动 App 数据。</p></div></div></div>'+nav()}
const wordName={cup:'cup',book:'book',desk:'desk'},wordZH={cup:'杯子',book:'书',desk:'书桌'};
const lex={cup:['c · u · p','/k/ · /ʌ/ · /p/','/kʌp/'],book:['b · oo · k','这里的 oo 读 /ʊ/。','/bʊk/'],desk:['d · e · s · k','在 desk 中，e 读 /ɛ/。','/dɛsk/']};
function roomStage(sp){let lh=sp.layout, label=free?'自由探索':({A:'晨光书房',A1:'晨光书房',B:'稍后 · 书房另一侧',C:'交换角色',D:'另一间房'}[lh]||'书房');if(sp.obscure) label='交换角色 · 轮到你';
 const marks=mark||sp.selected||null;const drawing=art(demoLayout||lh,{id:'live',interactive:!sp.obscure&&(free||sp.allowObjects),hide:sp.obscure,mark:marks,range:[],broad:range.length>0&&!sp.obscure});
 const spoken=(wordsVisible||sp.mode==='imitate')?(soundLine||sp.prompt?.join(' ')||''):'';
 return '<div class="scene '+(sp.mode==='place'?'placement':'')+'" id="scene"'+(sp.subdued?' style="filter:saturate(.48)"':'')+'>'+drawing+'<span class="sceneBadge">'+esc(label)+'</span><div class="sceneMessage">'+(spoken?'<span lang="en">'+esc(spoken)+'</span>':'')+'</div></div>';}
function spNow(){return free?{title:'按自己的节奏看看',instruction:'轻点物品，听它的声音。',mode:'explore',layout:'A',allowObjects:true,controls:[],hints:[],actor:'你'}:E.spec(s);}
function roomPage(){const sp=spNow();const n=free?0:Number((s.node.match(/^S(\d+)/)||['',7])[1]);const phase=n<4?'初识房间':n<7?'听与做':n<9?'情景对话':'换个情境';const title=free?'自由探索': 'My Room';const ctrls=sp.controls.filter(x=>x.id!=='skip');
 const actButtons=ctrls.map(c=>button('act:'+c.id,c.label,c.primary?'primary':'secondary minor')).join('');
 const wordActions=sp.mode==='explore'&&word?button('word:base','再听','secondary minor','audio')+button('wordCard','看单词','secondary minor')+button('word:example','跟读','secondary minor'):'';
 const skip=sp.controls.find(x=>x.id==='skip');
 return '<header class="roomtop">'+circle('back','保存并返回','back')+'<div class="titles"><b>'+title+'</b><small>'+(free?'随心看看': '第一课 · '+phase)+'</small></div>'+circle('menu','更多操作','more')+'</header>'+roomStage(sp)+'<section class="tray"><div class="tt">'+avatar+'<div><div class="kicker">'+(free?'YOUR ROOM':sp.actor==='你'?'YOUR TURN':'WITH SAM')+'</div><h2>'+esc(sp.title)+'</h2></div></div><p class="sub" style="margin:0">'+esc(sp.instruction)+'</p>'+((actButtons||wordActions)?'<div class="actions">'+wordActions+actButtons+'</div>':'')+'<div class="toolbar">'+(wordsVisible?button('captionOff','关字幕','bare'):'')+(free?button('back','返回探索','bare','back'):(sp.hints.some(x=>x.id==='repeat')?button('repeat','重听','bare','audio'):'')+(sp.hints.length?button('help','提示','bare','help'):'')+button('pause','暂停','bare','pause')+(skip?button('act:skip',skip.label,'bare'):''))+'</div></section>';
}
function summaryPage(){const z=E.summary(s);const tags={S04a:'听音找书',S04b:'听音找杯子',S04c:'指认书桌',S05:'帮忙放书',S06a:'杯子的跟读',S06b:'书的跟读',S07a:'帮 Sam 找杯子','room.findcup.show':'向 Sam 指认',S07d:'口头描述位置',S07f:'回应 Sam',S08a:'主动询问',S08b:'确认找书意图',S08c:'根据回应找书',S09:'换房间找物品',S10:'描述身边的物品'};const skipped=[...new Set(s.events.filter(e=>e.type==='skipped').map(e=>tags[e.node]||'当轮练习'))];return '<div class="scroll page">'+top()+'<div class="kicker">FIELD NOTES &nbsp; / &nbsp; 本次回顾</div><h1 class="heading">Your visit.</h1><div class="heroArt" style="height:146px">'+art('D',{id:'end'})+'</div><h2 class="zhTitle">'+(z.facts.length?'这一趟，你试过了什么？':'随时可以回来试试')+'</h2><ul class="facts">'+z.facts.map(t=>'<li>'+esc(t)+'</li>').join('')+ '</ul><details class="secondaryBox"><summary>本次帮助与未尝试项</summary><p class="sub">'+esc(z.details.helps.length?'使用过：'+z.details.helps.join('、'):'没有主动使用提示。')+'</p><p class="sub">跳过 '+esc(z.details.skipped)+' 次；模拟录音 '+esc(z.details.simulated)+' 次（没有录音文件）。</p>'+(skipped.length?'<p class="fine">本次跳过：'+skipped.map(esc).join('、')+'。</p>':'')+'</details><p class="sub">'+esc(z.suggestion||'下次可以从一个小请求开始。')+'</p><div class="intro">'+button('roleplay','重练这段对话','primary full')+button('freeFromEnd','回到房间','secondary full')+button('end','结束','raised full')+'</div></div>';}
function render(){screen.innerHTML=page==='today'?homePage():page==='explore'?explorePage():page==='room'?roomPage():summaryPage();screen.inert=!!overlay;}
function drawScene(){if(page!=='room'||drag)return;const box=$('scene');if(!box)return;if(document.activeElement&&document.activeElement.dataset.object)focusObj=document.activeElement.dataset.object;box.outerHTML=roomStage(spNow());if(focusObj){const g=screen.querySelector('[data-object="'+focusObj+'"]');if(g)g.focus({preventScroll:true});focusObj=null;}}

function sheet(id,title,body){
 if(!overlay)returnFocus=document.activeElement?.dataset.cmd||null;overlay=id;screen.inert=true;layers.innerHTML='<div class="veil"><section class="sheet" role="dialog" aria-modal="true" aria-labelledby="dialogTitle"><header><h2 id="dialogTitle">'+esc(title)+'</h2>'+circle('close','关闭','close')+'</header>'+body+'</section></div>';layers.querySelector('button').focus({preventScroll:true});
}
function closeSheet(){layers.innerHTML='';overlay=null;screen.inert=false;if(returnFocus){const b=Array.from(screen.querySelectorAll('[data-cmd]')).find(x=>x.dataset.cmd===returnFocus);b?.focus({preventScroll:true});}returnFocus=null;}
function play(e,standalone=false){
 cancel();const epoch=run;const lines=e.lines||[];let index=0;activeSound=true;
 function finish(good){if(run!==epoch)return;activeSound=false;audio=null;mark=null;soundLine='';drawScene();if(!standalone)dispatch({type:good?'audioEnd':'audioFail',token:e.token});else if(!good)flash('声音未播完。可再听或打开单词。');}
 function next(){if(run!==epoch)return;if(index>=lines.length){finish(true);return;}
 const line=lines[index],url=bank[normalize(line)];if(!url||!/^data:audio\//.test(url)){finish(false);return;}soundLine=line;mark=e.highlights?.[index]||null;drawScene();const a=player;audio=a;a.src=url;a.playbackRate=e.rate||1;a.onended=()=>{if(run===epoch&&a===audio&&a.ended&&a.currentSrc===url){index++;next();}};a.onerror=()=>{if(run===epoch&&a===audio&&a.error&&(a.currentSrc===url||!a.currentSrc))finish(false);};
 try{const promise=a.play();if(promise)promise.catch(()=>{if(run===epoch&&a===audio)finish(false);});}catch{finish(false);}
 }
 next();
}
function interrupt(){if(!free&&s&&page==='room')dispatch({type:'interrupt'});else{cancel();drawScene();}}
function dispatch(a){
 if(!s||free)return;const last=s.node;const ret=E.reduce(s,a);if(ret.state===s&&ret.effects.length===0)return;s=ret.state;
 if(last!==s.node){cancel();word=null;wordsVisible=false;if(overlay)closeSheet();flash('');}
 if(s.node==='S11'){page='summary';archive();}save();if(!(drag&&last===s.node&&(a.type==='audioEnd'||a.type==='audioFail')))render();
 const effects=ret.effects||[];const aux=[];for(const e of effects){if(e.type==='stop'){cancel();}else if(e.type==='speech'){play(e);}else aux.push(e);}
 for(const e of aux){if(e.type==='notice'){flash(e.text);}else if(e.type==='hint'){
 if(e.id==='model'&&e.object){if(e.demo){demoLayout='A1';mark='book';drawScene();clearTimeout(markTimer);markTimer=setTimeout(()=>{demoLayout=null;mark=null;drawScene()},1500);}
 else{mark=e.object;drawScene();clearTimeout(markTimer);markTimer=setTimeout(()=>{mark=null;drawScene()},1900);}
 flash('示范：'+e.text);}
 else if(e.id==='range'){if(!spNow().obscure&&!spNow().subdued){range=['zones'];drawScene();clearTimeout(markTimer);markTimer=setTimeout(()=>{range=[];drawScene()},6500);flash(e.text);}else sheet('result','范围提示','<p>'+esc(e.text)+'</p>'+button('close','回到房间','primary full'));}
 else if(e.id==='subtitle'){wordsVisible=true;render();sheet('captions','本轮英文字幕','<p class="en" lang="en">'+esc(e.text)+'</p><div class="stack">'+button('replayCaption','带字幕重听','primary')+button('close','保留字幕并返回','secondary')+button('captionOff','关闭字幕','raised')+'</div>');}
 else{sheet('result',e.id==='zh'?'中文帮助':e.id==='subtitle'?'英文字幕':e.id==='model'?'听示范':'关键词','<p class="'+(e.id==='zh'?'sub':'en')+'">'+esc(e.text)+'</p>'+button('close','回到房间','primary full'));}}}
}
function hit(o,input='touch'){if(page!=='room'||overlay)return;const sp=spNow();if(!sp.allowObjects)return;if(sp.mode==='explore'&&wordName[o])word=o;if(free){if(wordName[o]){render();play({lines:['A '+o+'.'],highlights:[o]},true);}return;}dispatch({type:'pick',object:o,input});}
function wordPlay(k){if(!word||!wordName[word])return;if(free){play({lines:[k==='example'?'I see a '+word+'.':k==='mine'?'My '+word+'.':'A '+word+'.'],highlights:[word]},true);}else dispatch({type:'word',object:word,kind:k});}
function wordCard(){if(!word||!wordName[word])return;interrupt();const l=lex[word];sheet('card','物品手记','<div class="kicker">OBJECT NOTES</div><p class="en" lang="en">a '+word+'</p><div class="chips">'+button('word:base','听词块','secondary','audio')+button('word:example','听跟读示范','secondary','audio')+'</div><details class="detail"><summary>拼读和音标</summary><p>'+l[0]+' &nbsp; '+l[1]+'</p><p class="mouth">'+l[2]+'</p><div class="fine">只播放整词，不单独播放分音。</div></details><details class="detail"><summary>生活表达</summary><p lang="en">my '+word+' · I see a '+word+'.</p>'+button('word:mine','听词块','chip','audio')+'</details><details class="detail"><summary>中文帮助</summary><p>'+wordZH[word]+'</p></details>');}
function helpSheet(){if(free||!s)return;interrupt();const sp=spNow();sheet('help','选一种帮助','<p class="sub">你可以直接选择，不必逐级解锁。</p><div class="hints">'+sp.hints.map(h=>button('hint:'+h.id,h.label,'chip')).join('')+'</div>');}
function menu(){interrupt();sheet('menu','这个房间','<div class="stack">'+(free?'':button('checkpoint','学习进度','secondary'))+button('about','原型说明','secondary')+button('back','保存并返回','primary')+'</div>');}
function showAbout(){if(page==='room')interrupt();sheet('about','原型说明','<span class="previewFlag">P4.0 · 互动设计评审</span><p>这是独立离线原型。Sam 的英文使用随包合成占位语音，不联网。录音是操作演示，不会申请麦克风、不保存声音，也不会评价发音。</p><p class="sub">进度仅保存在当前浏览器。切换浏览器或网址、隐私模式或清理浏览数据，可能无法续练。原 App 的课程、个人录音和学习档案均不受影响。</p>'+button('close','知道了','primary full'));}
function pause(){interrupt();sheet('pause','已经暂停','<p class="sub">房间和本轮操作已保留。回来时可以重新听 Sam 的提示。</p><div class="stack">'+button('unpause','继续体验','primary')+button('back','保存并返回','secondary')+'</div>');}
function leave(where){const wasRoom=page==='room';if(wasRoom)interrupt();resetEphemeral();page=where;free=false;render();}
function command(c){
 if(c==='close'){if(overlay==='card')interrupt();if(overlay==='pause'&&page==='room'){closeSheet();flash('已恢复。可点重听。');return;}closeSheet();return;}
 if(c==='today'||c==='explore'){leave(c);return;}
 if(c==='about'){showAbout();return;}if(c==='history'){sheet('history','以往体验记录','<p class="fine">只保存在这个浏览器，不会同步到正式 App。</p><div class="stack">'+history.slice().reverse().map((z,i)=>'<div class="secondaryBox"><b>第 '+(history.length-i)+' 次 · '+(z.complete?'已结束':'中途停下')+'</b><p class="sub">'+esc(z.facts.length?z.facts.join(' '):'没有可总结的已完成事实。')+'</p></div>').join('')+'</div>');return;}
 if(c==='redo'){sheet('redo','重练第一课？','<p>会创建一段新的体验记录，旧记录保留在本浏览器。</p>'+button('start','开始新一遍','primary full'));return;}
 if(c==='start'){closeSheet();start(false);return;}if(c==='roleplay'){closeSheet();start(true);return;}
 if(c==='guided'||c==='resume'){openCurrent();return;}if(c==='summary'){page='summary';render();return;}
 if(c==='free'||c==='freeFromEnd'){stageBack=c==='freeFromEnd'?'summary':'explore';resetEphemeral();free=true;page='room';render();return;}
 if(c==='back'){leave(stageBack);return;}if(c==='end'){leave('today');return;}
 if(c==='menu'){menu();return;}if(c==='pause'){pause();return;}if(c==='unpause'){closeSheet();if(!free)dispatch({type:'enter'});return;}
 if(c==='checkpoint'){sheet('progress','本次进度','<p>'+esc(spNow().title)+'</p><p class="sub">'+(storageFailed?'浏览器没有允许本地保存，本次退出后可能无法继续。':'当前操作已保存在此浏览器。')+'</p>'+button('close','继续体验','primary full'));return;}
 if(c==='captionOff'){wordsVisible=false;if(overlay)closeSheet();render();return;}if(c==='replayCaption'){closeSheet();dispatch({type:'help',id:'repeat'});return;}if(c==='help'){helpSheet();return;}if(c==='repeat'){dispatch({type:'help',id:'repeat'});return;}
 if(c.startsWith('hint:')){closeSheet();dispatch({type:'help',id:c.slice(5)});return;}
 if(c==='wordCard'){wordCard();return;}if(c.startsWith('word:')){wordPlay(c.slice(5));return;}
 if(c==='sim-go'){closeSheet();dispatch({type:'act',id:'simulate'});return;}
 if(c==='sim-deny'){closeSheet();flash('没有使用麦克风。可以直接说、跳过或继续。');return;}
 if(c.startsWith('act:')){const id=c.slice(4);if(id==='simulate'){interrupt();sheet('simulation','模拟录音','<p>此原型不使用麦克风，也不会产生可回放的录音。你可以模拟一次录制操作，或体验拒绝麦克风后怎样继续。</p><div class="stack">'+button('sim-go','模拟录完','primary')+button('sim-deny','模拟拒绝麦克风','secondary')+'</div>');return;}
 dispatch({type:'act',id});}
}
document.addEventListener('click',e=>{const b=e.target.closest('button[data-cmd]');if(b){command(b.dataset.cmd);return;}
 if(e.target.classList.contains('veil')){command('close');return;}
 if(!e.target.closest('#scene')||overlay)return;if(Date.now()<suppressClick){e.preventDefault();return;}
 const obj=e.target.closest('[data-object]');hit(obj?obj.dataset.object:'blank',e.detail===0?'accessibility':'touch');});
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&overlay){e.preventDefault();command('close');return;}if(overlay&&e.key==='Tab'){const els=[...layers.querySelectorAll('button,summary')].filter(n=>n.getClientRects().length);if(!els.length)return;const i=els.indexOf(document.activeElement);if(e.shiftKey&&i<=0){e.preventDefault();els.at(-1).focus();}else if(!e.shiftKey&&i===els.length-1){e.preventDefault();els[0].focus();}return;}const el=e.target.closest('[data-object]');if(el&&(e.key==='Enter'||e.key===' ')){e.preventDefault();focusObj=el.dataset.object;hit(el.dataset.object,'accessibility');}});
let drag=null,suppressClick=0;
document.addEventListener('pointerdown',e=>{if(e.button!==0||page!=='room'||free||!s||s.node!=='S05'||s.pending)return;const g=e.target.closest('[data-object]');if(!g||g.dataset.object!=='book')return;drag={id:e.pointerId,x:e.clientX,y:e.clientY,moved:false};});
document.addEventListener('pointermove',e=>{if(!drag||drag.id!==e.pointerId)return;if(Math.hypot(e.clientX-drag.x,e.clientY-drag.y)>8){drag.moved=true;const a=$('scene')?.querySelector('[data-object="book"]');if(a)a.classList.add('mark');const svg=$('scene')?.querySelector('svg.room-art'),f=svg?.querySelector('[data-figure="book"]');if(svg&&f){const t=svg.getScreenCTM().inverse();const p=new DOMPoint(e.clientX,e.clientY).matrixTransform(t),q=new DOMPoint(drag.x,drag.y).matrixTransform(t);f.setAttribute('transform','translate('+(A.layouts.A.book[0]+p.x-q.x)+' '+(A.layouts.A.book[1]+p.y-q.y)+')');}}});
document.addEventListener('pointerup',e=>{if(!drag||drag.id!==e.pointerId)return;const d=drag;drag=null;if(!d.moved)return;suppressClick=Date.now()+650;const g=document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-object]');dispatch({type:'drop',object:'book',target:g?.dataset.object==='desk'?'desk':'other',input:'drag'});});
document.addEventListener('pointercancel',()=>{if(drag?.moved){suppressClick=Date.now()+650;drawScene();}drag=null;});
document.addEventListener('visibilitychange',()=>{if(document.hidden&&page==='room'){drag=null;pause();hiddenResume=true;}});
window.addEventListener('pagehide',()=>{if(page==='room')interrupt();});
read();render();
})();
