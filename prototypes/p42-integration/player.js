'use strict';
class P42Media {
 constructor(map,notify){this.map=map;this.notify=notify;this.current=null;}
 stop(reason='stop'){
  const p=this.current;if(!p)return;
  this.current=null;p.el.onplaying=p.el.onended=p.el.onerror=null;
  p.el.pause();p.el.removeAttribute('src');p.el.load();
  this.notify('interrupted',p,reason);
 }
 pause(){const p=this.current;if(!p||p.el.paused)return false;p.el.pause();p.status='paused';this.notify('paused',p);return true;}
 resume(){const p=this.current;if(!p||p.status!=='paused')return false;p.status='requested';p.el.play().catch(()=>this.fail(p));return true;}
 fail(p){if(p!==this.current)return;this.current=null;p.el.onplaying=p.el.onended=p.el.onerror=null;this.notify('failed',p);}
 play(id,rate,scope,token,source='user',loop=false){
  this.stop('replaced');const el=new Audio();const p={id,el,rate,scope,token,source,loop,status:'requested',started:false};this.current=p;
  this.notify('requested',p);
  if(!this.map[id]){this.fail(p);return;}
  el.preload='auto';el.playbackRate=rate;el.onplaying=()=>{if(p!==this.current)return;const once=!p.started;p.started=true;p.status='playing';this.notify(once?'started':'resumed',p);};
  el.onended=()=>{if(p!==this.current)return;this.current=null;p.el.onerror=p.el.onplaying=p.el.onended=null;if(!p.started){this.notify('failed',p);return;}this.notify('finished',p);if(p.loop&&this.allowLoop?.(p))this.play(id,rate,scope,token,source,true);};
  el.onerror=()=>this.fail(p);el.src=this.map[id];el.play().catch(()=>this.fail(p));
 }
}