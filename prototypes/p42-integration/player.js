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
 resume(){const p=this.current;if(!p||p.status!=='paused')return false;p.status='requested';this.start(p);return true;}
 start(p){
  // Pausing before playback starts rejects play(); a later resume owns its own promise.
  const request=p.el.play();p.request=request;
  request.catch(()=>{if(p.request===request&&p.status!=='paused')this.fail(p);});
 }
 fail(p){if(p!==this.current)return;this.current=null;p.el.onplaying=p.el.onended=p.el.onerror=null;this.notify('failed',p);}
 play(id,rate,scope,token,source='user',loop=false){
  this.stop('replaced');const el=new Audio();const p={id,el,rate,scope,token,source,loop,status:'requested',started:false};this.current=p;
  this.notify('requested',p);
  if(!this.map[id]){this.fail(p);return;}
  el.preload='auto';
  // Loading a new source can reset playbackRate to defaultPlaybackRate in Edge.
  el.defaultPlaybackRate=rate;
  el.onplaying=()=>{if(p!==this.current)return;if(el.playbackRate!==rate){el.pause();this.fail(p);return;}const once=!p.started;p.started=true;p.status='playing';this.notify(once?'started':'resumed',p);};
  el.onended=()=>{if(p!==this.current)return;this.current=null;p.el.onerror=p.el.onplaying=p.el.onended=null;if(!p.started){this.notify('failed',p);return;}this.notify('finished',p);if(p.loop&&this.allowLoop?.(p))this.play(id,rate,scope,token,source,true);};
  el.onerror=()=>this.fail(p);el.src=this.map[id];el.playbackRate=rate;this.start(p);
 }
}