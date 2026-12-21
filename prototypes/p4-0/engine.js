/* AI English Studio · P4.0 offline design prototype only.
 * Deliberately independent from the app, GRDB and production LearningEvent.
 * Actions are plain data; the adapter alone plays media and stores checkpoints.
 */
(function (root, factory) {
  const lesson = factory();
  if (typeof module === 'object' && module.exports) module.exports = lesson;
  else root.RoomLesson = lesson;
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';
  const W = 'word-cup', L = 'phrase-on-the-desk', P = 'pattern-i-see';
  const SHOW = 'room.findcup.show'; // the one canonical identity for script S07b
  const names = {cup:'杯子',book:'书',desk:'书桌',lamp:'灯'};
  const objectWord = {cup:'A cup.',book:'A book.',desk:'A desk.'};
  const objectFeedback = {cup:"That's a cup.",book:"That's a book.",desk:"That's a desk.",lamp:"That's a lamp."};
  const stages = {};
  function add(id, mode, title, instruction, prompt, zh, keys, extra) {
    stages[id] = Object.assign({mode,title,instruction,prompt:Array.isArray(prompt)?prompt:[prompt].filter(Boolean),zh,keys},extra);
  }
  add('S01','welcome','初次来访','听听 Sam 想说什么。', ['Hi! Come in.','This is my room.','Can you help me?'],'嗨，进来吧。这是我的房间。你能帮我一下吗？',[]);
  add('S02','introduce','看看这里','跟着 Sam 的声音观察。', ['Look!','A desk.','A book.','A cup.'],'看！一张书桌，一本书，一个杯子。',[W],{highlights:[null,'desk','book','cup'],auto:'S03'});
  add('S03','explore','自己看看','点房间里的物品，听听它叫什么。',[],'点一个物品听发音。',[W]);
  add('S04a','identify','听声音找一找','听 Sam 的请求，点房间里的物品。','Find the book.','找到书。',[],{target:'book',next:'S04b',ok:"Yes! That's the book."});
  add('S04b','identify','再找一样','听 Sam 的请求，直接在房间里指出来。','Find the cup.','找到杯子。',[W],{target:'cup',next:'S04c',ok:"Yes! That's the cup."});
  add('S04c','identify','轮到你指出来','听一听，再点你想指的地方。','Show me the desk.','指给我看书桌。',[],{target:'desk',next:'S05',ok:"That's the desk."});
  add('S05','place','帮 Sam 一个忙','听请求，再拖动物品；也可以先点物品、再点放置处。','Put the book on the desk.','把书放在书桌上。',[L],{target:'book',next:'S06a',ok:'The book is on the desk.'});
  add('S06a','imitate','跟 Sam 说一句','先听示范，再按自己的节奏试试。','I see a cup.','我看到一个杯子。',[W,P],{target:'cup',next:'S06b',highlights:['cup']});
  add('S06b','imitate','再说一句','听听换了物品以后，Sam 怎么说。','I see a book.','我看到一本书。',[P],{target:'book',next:'S07a',highlights:['book']});
  add('S07a','dialogue','稍后 · Sam 在找东西','听 Sam 的问题，你可以先说，也可以直接指给他看。',"Where's my cup?",'我的杯子在哪儿？',[W],{target:'cup',next:'S07c'});
  add(SHOW,'identify','指给 Sam 看','点你想指给 Sam 看的物品。','Can you show me?','能指给我看吗？',[W],{target:'cup',next:'S07c'});
  add('S07c','reply','Sam 看到了','听听 Sam 的回应。','Oh, there it is!','哦，在那儿！',[],{auto:'S07d'});
  add('S07d','express','说说它在哪里','试着告诉 Sam。一个词、一个短语都可以。','Where is it?','它在哪儿？',[L],{next:'S07f'});
  add('S07f','thanks','Sam 的回应','你可以回应 Sam，也可以直接换角色。','Thank you!','谢谢你！',[],{next:'S08a'});
  add('S08a','ask','换你来问','这次你来找书，试着问 Sam。',"Let's switch.",'现在换你来。可以问：我的书在哪里？',[]);
  add('S08b','confirm','你想问 Sam 什么？','请确认要问的事。Sam 不会分析你刚才说的话。',[],'确认后，Sam 才会回答。',[]);
  add('S08c','identify','听 Sam 的回答','听 Sam 说物品在哪里，再在房间里指出来。',"It's on the desk.",'在书桌上。',[L],{target:'book',next:'S08d'});
  add('S08d','thank','你们找到了','可以向 Sam 道谢，或继续到另一个房间。','There it is!','在那儿！',[]);
  add('S09','transfer','另一个房间','房间变了。听听 Sam 这次想找什么。','Can you find the cup?','你能找到杯子吗？',[W],{target:'cup',next:'S10',ok:'You found it!'});
  add('S10','reality','看看身边','看一眼你自己周围，试着说一个词或一句话。',['Look around you.','What can you see?'],'看看你身边，你看到了什么？',[P]);
  add('S11','summary','这一次，你做了什么','这里仅回顾本次做过的事。',[],'',[]);
  const helpLabels={repeat:'重听',slow:'慢速',range:'看范围或手势',keyword:'看关键词',subtitle:'英文字幕',zh:'中文帮助',model:'听完整示范'};
  const MODELS={
    S01:['Can you help me?'],S02:['A desk.','A book.','A cup.'],S04a:['A book.'],S04b:['A cup.'],S04c:['A desk.'],S05:['The book is on the desk.'],
    S06a:['I see a cup.'],S06b:['I see a book.'],S07a:['A cup.'],[SHOW]:['A cup.'],S07d:['On the desk.', "It's on the desk."],
    S07f:["You're welcome."],S08a:["Where's my book?"],S08b:["Where's my book?"],S08c:["It's on the desk."],S08d:['Thank you!'],S09:['A cup.'],S10:['A book.','I see a cup.']
  };
  const hintText={
    S04a:['book','留意椅面和桌面。'],S04b:['cup','留意椅面和桌面。'],S04c:['desk','把视线移向书桌和椅子的区域。'],
    S05:['on','看看椅面和桌面。'],S07a:['cup','留意椅面和桌面。'],[SHOW]:['cup','留意椅面和桌面。'],
    S07d:["It's …",'用一个位置短语试试。'],S08a:["Where's …?",'想象翻开一本书，然后提问。'],S08b:["Where's …?",'想象翻开一本书，然后提问。'],
    S08c:['book','看看桌面和窗台。'],S09:['cup','留意矮柜和书的周围。'],S10:['I see …','先看看伸手可及的地方。']
  };
  const layouts={A:{cup:'desk',book:'chair'},A1:{cup:'desk',book:'desk'},B:{cup:'desk',book:'chair'},C:{cup:'sill',book:'desk'},D:{cup:'cabinet',book:'other'}};
  const id=()=>typeof crypto!=='undefined'&&crypto.randomUUID?crypto.randomUUID():Date.now().toString(36)+'-'+Math.random().toString(36).slice(2);
  function fresh(start) {
    const role=start==='roleplay';
    return {v:1,id:id(),node:role?'S07a':'S01',layout:role?'B':'A',selected:null,placed:false,exploreFirst:false,status:'active',
      round:1,attempt:1,counter:0,audio:null,pending:null,heard:false,help:[],wrong:0,intent:false,events:[],seq:0};
  }
  function controls(s) {
    const b=(id,label,primary=false)=>({id,label,primary});
    if(s.node==='S11') return [b('rehearse','重练这段对话',true),b('home','结束')];
    if(s.pending) return [b('next','继续',true)];
    const skip=b('skip', ['S07a',SHOW].includes(s.node)?'跳过这段对话':'跳过');
    switch(s.node) {
      case 'S01':return [b('accept','好呀',true),b('explore','先自己看看')];
      case 'S02':return [b('next','自己探索',true)];
      case 'S03':return [b('next',s.exploreFirst?'跟 Sam 学':'跟 Sam 继续',true)];
      case 'S06a':case 'S06b':return [b('said','我跟读了',true),b('simulate','模拟录音'),skip];
      case 'S07a':return [b('said','我说完了'),b('simulate','模拟录音'),skip];
      case 'S07c':return [b('next','继续',true)];
      case 'S07d':return [b('said','我说完了',true),b('already','刚才说过了'),b('simulate','模拟录音'),skip];
      case 'S07f':return [b('next','继续换角色',true),b('said','我回应了'),skip];
      case 'S08a':return [b('said','我说完了',true),b('intent','我想找书'),b('simulate','模拟录音'),skip];
      case 'S08b':return [b('ask','问 Sam 书在哪儿',true),b('again','再说一次'),skip];
      case 'S08d':return [b('thanks','向 Sam 道谢'),b('next','继续',true)];
      case 'S10':return [b('said','我说完了',true),b('simulate','模拟录音'),b('skip','结束，不记录表达')];
      default:return [skip];
    }
  }
  function spec(s) {
    const d=stages[s.node], hide=['S08a','S08b'].includes(s.node);
    const hintIDs=s.pending||['S11','S03'].includes(s.node)?[]:
      Object.keys(helpLabels).filter(k=>(k==='zh'||k==='subtitle'?true:k==='model'?!!MODELS[s.node]:k==='range'||k==='keyword'?!!hintText[s.node]:!!d.prompt.length));
    return {node:s.node,mode:d.mode,title:d.title,instruction:d.instruction,actor:['ask','confirm','reality','express'].includes(d.mode)?'你':'Sam',
      layout:s.layout,obscure:hide,subdued:s.node==='S10',allowObjects:!s.pending&&!hide&&(['explore','identify','place','transfer','dialogue'].includes(d.mode)),
      controls:controls(s),prompt:d.prompt.slice(),hints:hintIDs.map(id=>({id,label:helpLabels[id]})),selected:s.selected};
  }
  function reduce(old,a) {
    if (!a||!old||!stages[old.node]) return {state:old,effects:[]};
    if(a.type==='audioEnd'||a.type==='audioFail') {
      if(!old.audio||old.audio.token!==a.token) return {state:old,effects:[]};
    }
    const s={...old,help:old.help.slice(),events:old.events.slice()};
    const effects=[],d=stages[s.node];
    function ev(type,extra={}) {
      const seq=++s.seq;
      s.events.push({id:s.id+':'+seq,seq,t:Date.now(),node:s.node,layout:s.layout,round:s.round,attempt:s.attempt,
        knowledge:stages[s.node].keys.slice(),type,...extra});
    }
    function stop(reason) {
      if(s.audio) {ev('play_interrupted',{token:s.audio.token,purpose:s.audio.purpose,reason});s.audio=null;}
      effects.push({type:'stop'});
    }
    function speak(lines, {purpose='prompt',rate=1,highlights,auto=null}={}) {
      if(!lines||!lines.length) return;
      stop('replacement');
      const token=++s.counter; s.audio={token,purpose,auto};
      if(purpose==='prompt')s.heard=false;
      ev('play_requested',{token,purpose,rate,lines:lines.slice()});
      effects.push({type:'speech',token,lines:lines.slice(),rate,highlights:highlights||lines.map(()=>null)});
    }
    function lineOK(n) {
      return (n!=='S08c'||(s.intent&&s.layout==='C'&&layouts[s.layout].book==='desk'))&&
        (n!=='S07d'||(s.layout==='B'&&layouts[s.layout].cup==='desk'));
    }
    function start() {
      const t=stages[s.node];
      if(s.pending){effects.push({type:'notice',text:'刚才的操作已保存，可以继续。'});return;}
      if(!lineOK(s.node)){effects.push({type:'notice',text:'房间状态和台词不一致。请跳过或重新练习。'});return;}
      speak(t.prompt,{highlights:t.highlights,auto:t.auto||null});
    }
    function goto(next) {
      if(!stages[next]) return;
      const carry=(s.node==='S07a'&&next===SHOW)||(s.node==='S08a'&&next==='S08b')||(s.node==='S08b'&&next==='S08a');
      stop('node_changed');s.node=next;s.round++;
      if(!carry){s.attempt=1;s.wrong=0;s.help=[];} else if(next==='S08a'){s.attempt++;}
      s.heard=false;s.selected=null;s.pending=null;
      if(next==='S07a')s.layout='B';
      if(next==='S08a'||next==='S08b')s.layout='B'; // room is obscured until explicit intent
      if(next==='S08c')s.layout='C';
      if(next==='S09')s.layout='D';
      if(next==='S11')s.status='done';
      ev('arrived');start();
    }
    function help(id,content,reveals=false) {
      ev('help',{help:id,content,reveals});
      if(!s.help.includes(id))s.help.push(id);
    }
    function response(type,extras) {
      ev(type,{heard:s.heard,assisted:s.help.some(k=>k!=='repeat'&&k!=='slow'),aids:s.help.slice(),priorWrong:s.wrong,...extras});
    }
    function feedback(lines,next){
      s.pending=next; speak(lines,{purpose:'feedback',auto:next});
    }
    function input(v) {return ['touch','drag','keyboard','accessibility'].includes(v)?v:'touch';}
    function wrong(o,lines,extra={}) {
      response('selection',{object:o,correct:false,input:input(a.input),...extra});s.wrong++;s.attempt++;
      effects.push({type:'notice',text:s.wrong>=2?'可以再听慢速，或打开范围提示。':'Sam 会说出你刚才指的物品。',object:o});
      speak(lines,{purpose:'prompt',highlights:lines.map((_,i)=>i===0&&o!=='blank'?o:null)});
    }
    function place(o,target) {
      if(o!=='book'){if(objectFeedback[o])wrong(o,[objectFeedback[o],...d.prompt]);return;}
      if(target!=='desk') {
        response('placement',{object:'book',target:'other',correct:false,input:input(a.input||'drag')});
        s.wrong++;s.attempt++;s.selected=null;help('position','On the desk.');
        effects.push({type:'notice',text:'书已回到原位。再听听放在哪里。'});speak(['On the desk.'],{purpose:'feedback'});return;
      }
      if(s.layout!=='A')return;
      response('placement',{object:'book',target:'desk',correct:true,input:input(a.input||(a.type==='drop'?'drag':'touch'))});
      s.placed=true;s.layout='A1';s.selected=null;feedback([d.ok],d.next);
    }
    function pick(o) {
      if(!spec(s).allowObjects) return;
      if(d.mode==='explore') {
        if(objectWord[o]){s.selected=o;ev('explored',{object:o});speak([objectWord[o]],{purpose:'explore',highlights:[o]});}
        return;
      }
      if(d.mode==='place'){
        if(s.selected==='book') {if(o==='book')return;place('book',o);return;}
        if(o==='book'){s.selected='book';ev('selected_to_place',{object:'book',input:input(a.input)});effects.push({type:'notice',text:'已选中。再点你想放置的位置。'});return;}
        if(o==='desk'){effects.push({type:'notice',text:'先点要移动的物品。'});return;}
        if(objectFeedback[o])place(o,null);
        return;
      }
      const visible=s.layout==='D'?['book','lamp','cup']:['cup','book','desk'];
      if(!visible.includes(o)){effects.push({type:'notice',text:'这里不是本轮可点的物品，试试房间里的物件。'});return;}
      if(o!==d.target){
        if(s.node==='S08c'&&o==='desk')wrong(o,["That's the desk.",'Can you find the book?']);
        else wrong(o,[objectFeedback[o],...d.prompt]);return;
      }
      response('selection',{object:o,correct:true,input:input(a.input)});
      if(s.node==='S07a'||s.node===SHOW||s.node==='S08c')goto(d.next);
      else feedback([d.ok],d.next);
    }
    function skip(){
      ev('skipped',{aids:s.help.slice()});
      const next={S07a:'S08a',[SHOW]:'S08a',S07d:'S07f',S07f:'S08a',S08a:'S09',S08b:'S09',S08c:'S09',S09:'S10',S10:'S11'}[s.node]||d.next;
      if(next)goto(next);
    }
    function act(id) {
      if(!controls(s).some(b=>b.id===id))return;
      if(s.pending&&id==='next'){goto(s.pending);return;}
      if(id==='skip'){skip();return;}
      if(id==='simulate'||id==='said'||id==='already') {
        response(id==='said'?'self_reported':id==='already'?'earlier_expression_reported':'recording_simulated',{input:id==='simulate'?'simulation':'explicit_tap'});
        // Simulation creates no file, listening evidence, transcript or claim about correctness.
        const next={S07a:SHOW,S08a:'S08b',S10:'S11'}[s.node]||d.next;
        if(next)goto(next);return;
      }
      if(id==='intent'||id==='ask'){
        response('book_intent_confirmed',{input:'explicit_tap',afterSelfReport:id==='ask'});
        s.intent=true;goto('S08c');return;
      }
      if(id==='again'){ev('question_retried');goto('S08a');return;}
      if(id==='thanks'){ev('thanks_intent_confirmed',{input:'explicit_tap'});feedback(["You're welcome."],'S09');return;}
      if(s.node==='S01'){
        if(id==='explore'){s.exploreFirst=true;goto('S03');}else if(id==='accept')goto('S02');
        return;
      }
      if(id==='next'){
        if(s.node==='S03'){const next=s.exploreFirst?'S02':'S04a';s.exploreFirst=false;goto(next);return;}
        const next=d.auto||d.next||({S08d:'S09'}[s.node]);if(next)goto(next);
      }
    }
    function aid(k) {
      if(!spec(s).hints.some(h=>h.id===k))return;
      if(k==='repeat'||k==='slow'){
        help(k,k==='slow'?'0.8x':'1x');if(lineOK(s.node))speak(d.prompt,{rate:k==='slow'?0.8:1,highlights:d.highlights,auto:d.auto||null});return;
      }
      let tx='',object=null,lines=null,demo=false;
      if(k==='zh'){tx=d.zh;}
      else if(k==='subtitle'){tx=d.prompt.join(' ');if(!tx)return;}
      else if(k==='range'||k==='keyword'){const h=hintText[s.node];if(h)tx=h[k==='range'?1:0];}
      else if(k==='model'){
        lines=MODELS[s.node];if(!lines||!lineOK(s.node))return;
        tx=lines.join(' ');object=d.target||null;demo=s.node==='S05';
      } else return;
      if(!tx)return;
      // Text actually seen before selection/expression taints this turn, even if the UI then hides it.
      const disclosure=Boolean(d.target&&(k==='model'||k==='keyword'||k==='subtitle'||k==='zh'))||
        ((d.mode==='express'||d.mode==='ask'||d.mode==='confirm'||d.mode==='reality')&&(k==='model'||k==='zh'&&s.node==='S08a'));
      // Automatic subtitle display can re-render; only record it once per round.
      if(k==='subtitle'&&a.silent&&s.help.includes('subtitle'))return;
      help(k,tx,disclosure);
      if(!a.silent)effects.push({type:'hint',id:k,text:tx,object,demo});
      if(lines)speak(lines,{purpose:'example',highlights:lines.map(()=>object)});
    }
    switch(a.type){
      case 'enter':if(s.status!=='done')start();break;
      case 'act':act(a.id);break;
      case 'pick':pick(a.object);break;
      case 'drop':if(s.node==='S05'&&!s.pending)place(a.object,a.target);break;
      case 'word':if(s.node==='S03'&&objectWord[a.object]){
        const o=a.object,k=a.kind||'base',line=k==='mine'?'My '+o+'.':k==='example'?'I see a '+o+'.':objectWord[o];
        s.selected=o;ev('word_practiced',{object:o,kind:k});speak([line],{purpose:'explore',highlights:[o]});
      }break;
      case 'help':aid(a.id);break;
      case 'interrupt':if(a.token==null||s.audio?.token===a.token)stop('paused');break;
      case 'audioEnd':{
        const au=s.audio;s.audio=null;ev('play_ended',{token:au.token,purpose:au.purpose});
        if(au.purpose==='prompt')s.heard=true;
        if(au.auto)goto(au.auto);break;
      }
      case 'audioFail':{
        const au=s.audio;s.audio=null;ev('play_failed',{token:au.token,purpose:au.purpose});
        effects.push({type:'notice',text:'这段声音未播完。可以重听、看文字或继续。'});break;
      }
    }
    return {state:s,effects};
  }
  function summary(s) {
    const es=s.events, facts=[];
    const last=(where,type)=>es.filter(e=>where.includes(e.node)&&e.type===type&&e.correct!==false).at(-1);
    const says=(node)=>es.some(e=>e.node===node&&e.type==='self_reported');
    const skipCount=es.filter(e=>e.type==='skipped').length;
    const aided=e=>e&&(e.assisted||e.priorWrong>0||e.input==='accessibility');
    const found=last(['S07a',SHOW],'selection'),asked=last(['S08a','S08b'],'book_intent_confirmed'),located=last(['S08c'],'selection');
    const transfer=last(['S09'],'selection'),placed=last(['S05'],'placement'),ordinary=last(['S04a','S04b','S04c'],'selection');
    if(asked)facts.push(located?'你向 Sam 查询了书的位置，并'+(aided(located)?'在提示或重试后找到了书。':'找到了书。'):'你明确选择了向 Sam 询问书的位置。');
    if(found)facts.push((aided(found)?'在提示或重试后，':'')+'你指出了 Sam 的杯子。'+(says('S07d')?'你也标记了自己尝试说出位置。':''));
    if(transfer)facts.push((aided(transfer)?'在提示或重试后，':'')+'换了一个房间，你也找到了杯子。');
    if(placed)facts.push((placed.aids.includes('model')?'看过示范后，':aided(placed)?'在提示或重试后，':'')+'你把书放到了桌上。');
    if(ordinary)facts.push((aided(ordinary)?'在提示或重试后，':ordinary.heard?'听完指令后，':'')+'你指出了'+names[ordinary.object]+'。');
    if(says('S10'))facts.push('你标记了自己试着描述身边的物品。');
    if(!facts.length&&['S06a','S06b'].some(says))facts.push('你标记了自己尝试跟 Sam 说英语。');
    const aids=[...new Set(es.filter(e=>e.type==='help').map(e=>helpLabels[e.help]||'位置提示'))];
    return {facts:facts.slice(0,3),suggestion:facts.length?(asked&&found?'再试一次：不看字幕，换你主动问 Sam。':'下次可以和 Sam 换角色，试着主动提问。'):'随时可以回来试试。',
      details:{helps:aids,skipped:skipCount,simulated:es.filter(e=>e.type==='recording_simulated').length}};
  }
  const plain=o=>o!==null&&typeof o==='object'&&!Array.isArray(o);
  function validate(s) {
    if(!plain(s)||s.v!==1||typeof s.id!=='string'||s.id.length===0||s.id.length>160||!Object.hasOwn(stages,s.node)||
      !Object.hasOwn(layouts,s.layout)||!Array.isArray(s.events)||!Array.isArray(s.help)||
      !s.help.every(k=>Object.hasOwn(helpLabels,k)||k==='position')||
      ![s.round,s.attempt,s.counter,s.seq,s.wrong].every(n=>Number.isSafeInteger(n)&&n>=0)||!s.round||!s.attempt||
      ![s.placed,s.heard,s.exploreFirst,s.intent].every(n=>typeof n==='boolean')||
      !(s.selected===null||Object.hasOwn(objectWord,s.selected))||!(s.pending===null||Object.hasOwn(stages,s.pending))||
      !['active','done'].includes(s.status)||(s.node==='S11')!==(s.status==='done'))return false;
    const lExpected=['S07a',SHOW,'S07c','S07d','S07f','S08a','S08b'].includes(s.node)?['B']:
      ['S08c','S08d'].includes(s.node)?['C']:['S09','S10','S11'].includes(s.node)?['D']:['A','A1'];
    if(!lExpected.includes(s.layout)||(s.layout==='C'&&!s.intent)||(s.layout==='A1'&&!s.placed))return false;
    if(!(s.audio===null||(plain(s.audio)&&s.audio.token===s.counter&&typeof s.audio.purpose==='string'&&(s.audio.auto===null||Object.hasOwn(stages,s.audio.auto)))))return false;
    return s.seq===s.events.length&&s.events.every((e,i)=>plain(e)&&e.seq===i+1&&e.id===s.id+':'+(i+1)&&Number.isFinite(e.t)&&
      Object.hasOwn(stages,e.node)&&Object.hasOwn(layouts,e.layout)&&typeof e.type==='string'&&Array.isArray(e.knowledge)&&Number.isInteger(e.attempt)&&e.attempt>0);
  }
  function restore(raw) {
    try {
      const s=typeof raw==='string'?JSON.parse(raw):JSON.parse(JSON.stringify(raw));
      if(!validate(s))return null;
      return s.audio?reduce(s,{type:'interrupt',token:s.audio.token}).state:s;
    }catch{return null;}
  }
  return Object.freeze({fresh,reduce,spec,summary,restore,validate,layouts});
});
