/* My Room • original vector artwork and geometry. No remote assets. */
(function (global) {
'use strict';
const ids=['desk','book','cup','lamp'];
const rect=(x,y,w,h,fill,extra='')=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="${fill}" ${extra}/>`;
const line=(x,y,X,Y,col,width=1)=>`<path d="M${x} ${y}L${X} ${Y}" fill="none" stroke="${col}" stroke-width="${width}"/>`;
const layouts={
 A:{wall:'#dfd3bd',wall2:'#f2e7d1',floor:'#a27c62',wood:'#ab6e48',window:[18,17,158,190],desk:[33,253,221],chair:[316,246],cup:[104,248],book:[309,285],accent:'#ac7153'},
 A1:{wall:'#dfd3bd',wall2:'#f2e7d1',floor:'#a27c62',wood:'#ab6e48',window:[18,17,158,190],desk:[33,253,221],chair:[316,246],cup:[104,248],book:[203,250],accent:'#ac7153'},
 B:{wall:'#c5c7b1',wall2:'#e5dcc8',floor:'#ad8564',wood:'#a36c43',window:[202,10,169,179],desk:[149,246,211],chair:[69,242],cup:[299,240],book:[64,281],accent:'#47675d'},
 C:{wall:'#dbcec1',wall2:'#f0e6d5',floor:'#a08065',wood:'#a27351',window:[243,27,136,174],desk:[28,254,200],chair:[285,280],cup:[319,198],book:[106,249],accent:'#907154'},
 D:{wall:'#aeb8a9',wall2:'#d8dfcd',floor:'#a5937c',wood:'#a36e4a',cup:[80,291],book:[292,241],lamp:[245,291],accent:'#37534b'}
};
function windowArt(a) {
 const [x,y,w,h]=a;return `<g transform="translate(${x} ${y})">
 <rect x="-8" y="-8" width="${w+16}" height="${h+18}" fill="#ac9980"/><rect x="-5" y="-6" width="${w+10}" height="${h+12}" fill="#f0dbc1"/>
 <svg width="${w}" height="${h}" viewBox="0 0 160 190" preserveAspectRatio="none"><rect width="160" height="190" fill="#c3d1c3"/><path d="M0 105Q36 52 65 86T160 46V190H0Z" fill="#a4baa8"/><path d="M-10 130Q48 93 71 118T164 86V190H-10Z" fill="#7f9a86"/><path d="M10 190q24-59 44-94m-19 50l-18-19m25-3l23-9m52 75q-8-61 8-95m-13 54l-19-12" stroke="#78917a" stroke-width="2" fill="none"/><path d="M-15 44Q24 67 53 33m-10 12l-2-12m-8 16l-9-3" stroke="#91a58b" stroke-width="2" fill="none"/></svg>
 ${rect(w*.48,0,5,h,'#ebe0c9')}${rect(0,h*.50,w,5,'#e8d9bc')}<path d="M-10 ${h+1}h${w+20}l4 6h-${w+28}Z" fill="#c4aa86"/>${rect(-13,h+7,w+26,4,'#90765e')}</g>`;
}
function chair(x,y){
 return `<g transform="translate(${x} ${y})"><ellipse cx="0" cy="114" rx="39" ry="7" fill="#40352d" opacity=".13"/><g stroke-linecap="round"><path d="M-23 38l-6 72m49-72l8 71M-27 -27l6 77m46-77l-5 75" stroke="#654e3a" stroke-width="6"/><path d="M-25 -31q27-5 50 1l-2 27q-24-5-47 1z" fill="#aa7952" stroke="#7f6048" stroke-width="2"/><path d="M-21 -25q20-3 40 0m-37 7q16-2 33-1" stroke="#c9a077"/><path d="M-24 31q23-4 49 0l8 12q-32 9-65 0z" fill="#b7926b" stroke="#775c43" stroke-width="2"/><path d="M-31 44q30 7 63 0" stroke="#73563f" stroke-width="4"/></g></g>`;
}
function artFrame(x,y,w=51,h=65){
 return `<g transform="translate(${x} ${y})"><rect x="3" y="3" width="${w}" height="${h}" fill="#756651" opacity=".25"/><rect width="${w}" height="${h}" fill="#8a6a50"/><rect x="3" y="3" width="${w-6}" height="${h-6}" fill="#eee0c6"/><svg x="9" y="9" width="${w-18}" height="${h-18}" viewBox="0 0 40 53" preserveAspectRatio="none"><rect width="40" height="53" fill="#ddbd9c"/><circle cx="27" cy="15" r="8" fill="#b76f50"/><path d="M-3 52V40Q5 14 19 32T42 23V54" fill="#6f816c"/><path d="M0 51Q16 30 43 42V54" fill="#435950"/></svg></g>`;
}
function desk(x,y,w,wood) {
 return `<g transform="translate(${x} ${y})"><path d="M7 1l${w-15} 0 12 70 17 14 -${w-18} -5z" fill="#574035" opacity=".09"/><path d="M14 6h8l-5 94h-6zM${w-21} 6h8l8 94h-6z" fill="#80563e"/><path d="M32 0h5l2 78h-5zM${w-34} 2h5l3 80h-6z" fill="#8d674b"/><path d="M0 0l13 -7h${w-23}l10 7v7H0z" fill="${wood}" stroke="#715441" stroke-width="1.5"/><path d="M2 0h${w-4}" stroke="#d0a17b" stroke-width="2"/><path d="M${w*.5} 9h${w*.41}v17h-${w*.41}z" fill="#a67c58"/><path d="M${w*.65} 17h16" stroke="#795a43" stroke-width="2" stroke-linecap="round"/></g>`;
}
function cup(x,y,green){
 const col=green?'#588777':'#dfae42',light=green?'#83a191':'#f3ce77',edge=green?'#385e53':'#ad7d26';
 return `<g transform="translate(${x} ${y})"><ellipse cx="1" cy="1" rx="22" ry="3.8" fill="#473927" opacity=".19"/><path d="M10 -24c18 -5 18 16 1 17" stroke="${edge}" stroke-width="6" fill="none"/><path d="M10 -25c15 -4 15 13 3 15" stroke="${light}" stroke-width="3" fill="none"/><path d="M-16 -29Q-2 -34 14 -28l-3 23q-1 6-12 6q-11 0-13-6z" fill="${col}" stroke="${edge}" stroke-width="1.5"/><path d="M-11 -25l2 17" stroke="${light}" stroke-width="4" stroke-linecap="round"/><ellipse cx="-1" cy="-28" rx="14" ry="3.5" fill="${edge}" stroke="${light}" stroke-width="2"/><path d="M-10 -28q8-2 17 0" fill="none" stroke="#594836" opacity=".5"/></g>`;
}
function book(x,y){
 return `<g data-figure="book" transform="translate(${x} ${y})"><ellipse cx="0" cy="1" rx="32" ry="4" fill="#473927" opacity=".18"/><path d="M-25 -12l34-8 18 14 -35 10z" fill="#345367"/><path d="M-25 -13l32-7 18 11v4L-7 2l-18-9z" fill="#d3c9aa" stroke="#547184"/><path d="M-27 -15l34-8 20 14-35 9z" fill="#537b91" stroke="#36556b"/><path d="M-22 -16l19 14M-6 -15l14-3m-10 6l12-3" fill="none" stroke="#a4b5ae" stroke-width="1.3"/><path d="M13 -4l5-1 2 8-4-2-2 2z" fill="#a85d47"/></g>`;
}
function lamp(x,y){return `<g transform="translate(${x} ${y})"><ellipse cy="1" rx="25" ry="3" fill="#383a2d" opacity=".15"/><path d="M0 -60v57m-15 0q15-8 31 0" stroke="#72664b" stroke-width="4" fill="#bba17a"/><path d="M-13-83h26l11 28q-25 7-49 0z" fill="#dfc594" stroke="#ab946c"/><path d="M-9-78l-6 20m23-20 5 20" stroke="#ead6b4"/></g>`;}
function cabinet(){return `<g><path d="M22 294h261l-10-7H32Z" fill="#c0996b"/><path d="M22 294h261v50H22Z" fill="#946f51" stroke="#6e593f"/><path d="M28 300h115v38H28zM149 300h128v38H149z" fill="#b28d65" stroke="#8a694b"/><path d="M34 345v16m234-16v16" stroke="#695840" stroke-width="5"/><circle cx="133" cy="319" r="2" fill="#67583f"/><circle cx="157" cy="319" r="2" fill="#67583f"/></g>`;}
function objectBox(l,k) {
 if(!l[k])return null;const [x,y,w]=l[k];
 if(k==='desk')return [x,y-8,w,39];if(k==='lamp')return [x-26,y-86,54,90];
 return k==='cup'?[x-24,y-42,55,51]:[x-34,y-34,68,45];
}
function render(layout,opts={}) {
 const l=layouts[layout]||layouts.A;const d=layout==='D';
 const prefix=String(opts.id||'scene').replace(/[^a-z0-9-]/gi,'');const lab={cup:'杯子',book:'书',desk:'书桌',lamp:'灯'};const hidden=!!opts.hide;
 const defs=`<defs><linearGradient id="${prefix}wall" x2=".95" y2="1" gradientUnits="objectBoundingBox"><stop stop-color="${l.wall2}"/><stop offset="1" stop-color="${l.wall}"/></linearGradient><pattern id="${prefix}grain" width="13" height="15" patternUnits="userSpaceOnUse"><circle cx="2" cy="5" r=".55" fill="#745d46" opacity=".11"/><circle cx="11" cy="11" r=".55" fill="#fff" opacity=".19"/></pattern></defs>`;
 const bg=`${rect(-15,-210,420,530,`url(#${prefix}wall)`)}${rect(-15,320,420,330,l.floor)}${rect(0,316,390,6,'#b69b7d')}${[0,1,2,3,4,5,6].map(i=>line(i*85-50,321,i*157-260,620,'#70563d',.8)).join('')}${line(0,356,390,356,'#79644d',.5)}${line(0,396,390,396,'#79644d',.5)}${line(0,452,390,452,'#79644d',.5)}${line(0,526,390,526,'#79644d',.5)}<path d="M-10 342l232-13 57 51-275 20z" fill="#c2b29a" opacity=".78"/><path d="M-7 350l231-14m-207 56 249-17" stroke="#ede0c5" stroke-width="2" opacity=".55"/>`;
 const bed=`<g aria-hidden="true" pointer-events="none"><path d="M-23 358l45-9 42 29v42h-87Z" fill="#bda383"/><path d="M-18 351l37-7 46 27-4 10-79-12Z" fill="#ecddc6"/><path d="M-14 366l40-9 38 23-3 32-75-15Z" fill="#afa487"/><path d="M-12 369l41-8m-28 19 29-6" fill="none" stroke="#daceb5" stroke-width="2"/></g>`; const shapes=d?`${artFrame(33,46,83,102)}${artFrame(126,69,54,66)}<path d="M266 0h124v206l-124-43Z" fill="#eee4c5" opacity=".42"/><path d="M283 0l-1 162m34-162v177m-49-116 123 36" stroke="#bcbca3" stroke-width="5" opacity=".7"/>${cabinet()}<path d="M270 246h71v5h-71zM277 251h5v8h-5zM330 251h4v8h-4z" fill="#896d53"/>${lamp(...l.lamp)}`:`${windowArt(l.window)}${artFrame(layout==='B'?45:(layout==='C'?135:263),layout==='C'?50:45)}<path d="M${l.window[0]} ${l.window[1]+l.window[3]+10}l${l.window[2]} 0 108 117-206 17z" fill="#fff5cf" opacity=".30"/>${chair(...l.chair)}${desk(...l.desk,l.wood)}`;
 const regions=!opts.broad?[]:d?[[18,241,252,66],[256,200,90,58]]:layout==="C"?[[l.desk[0]-7,l.desk[1]-58,l.desk[2]+14,82],[l.window[0]-7,l.window[1]+l.window[3]-58,l.window[2]+14,84]]:[[l.desk[0]-7,l.desk[1]-58,l.desk[2]+14,82],[l.chair[0]-45,l.chair[1]-6,90,66]]; const zones=regions.map(([x,y,w,h])=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="13" fill="#ffffd0" fill-opacity=".18" stroke="#345347" stroke-width="2" stroke-dasharray="5 4" pointer-events="none"/>`).join(""); const hs=ids.filter(k=>l[k]).map(k=>{const b=objectBox(l,k);const active=opts.mark===k;const range=(opts.range||[]).includes(k);return `<g ${opts.interactive?`tabindex="0" role="button" aria-label="${lab[k]}" data-object="${k}"`:''} class="hot ${active?'mark':''} ${range?'range':''}">${k==="desk"?`<path d="M${l.desk[0]+17} ${l.desk[1]+5}l-4 94m${l.desk[2]-32} -94l7 94" fill="none" stroke="transparent" stroke-width="14"/>`:""}<rect x="${b[0]}" y="${b[1]}" width="${b[2]}" height="${b[3]}" rx="8" fill="transparent" class="toucharea" vector-effect="non-scaling-stroke"/>${active?`<path d="M${b[0]+b[2]-10} ${b[1]+2}l4 4 8-9" stroke="#385a49" stroke-width="4" fill="none"/>`:''}</g>`}).join('');
 return `<svg class="room-art" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 390 420" preserveAspectRatio="xMidYMid meet" role="${opts.interactive?'group':'img'}" aria-label="${hidden?'轮到你向 Sam 发问，房间尚未展示':d?'另一间房里的生活场景':'日光中的书房'}">${defs}${hidden?`${rect(-15,-210,420,860,'#ccd4c2')}<circle cx="195" cy="205" r="78" fill="#e6e8d8"/><circle cx="195" cy="205" r="66" fill="#eff0e3"/>${book(185,222)}<text x="210" y="200" font-size="36" fill="#496555" font-family="Georgia">?</text>`:`${bg}${shapes}${book(...l.book)}${cup(...l.cup,d)}${!d?bed:""}${rect(-15,-210,420,860,`url(#${prefix}grain)`,'pointer-events="none"')}${zones}${hs}`}</svg>`;
}
global.RoomArt={render,layouts,objectBox};
})(window);
