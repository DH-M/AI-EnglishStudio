/* Node 20+; test through the same action/effect boundary the UI uses. */
'use strict';
const test = require('node:test'), assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const room = require('../engine.js');
const load = name => fs.readFileSync(path.join(__dirname,name),'utf8');
const norm = str => str.toLowerCase().replace(/[\u2018\u2019]/g,"'").replace(/[.?!,]/g,"").replace(/\s+/g," ").trim();
test('all reachable scripted audio, wrong-object replies, hints and optional vocabulary use embedded bytes', () => {
  const w = {window:{}}; vm.runInNewContext(load('../audio.js'),w);
  const files = new Map();
  for(const [line,uri] of Object.entries(w.window.P4AUDIO)) {
    const key=norm(line);
    assert.ok(!files.has(key),key);
    assert.match(uri,/^data:audio\/mp4;base64,[a-zA-Z0-9+/]+=*$/);files.set(key,uri);
  }
  const source=JSON.parse(load('voice-lines.json')), published=JSON.parse(load('audio-index.json'));
  assert.equal(source.length,files.size);
  const used = new Set(), seen = new Set(), reached = new Set(), slowRates = new Set(), q=[room.fresh()];
  const offer = res => {
    for(const e of res.effects.filter(e=>e.type==='speech')) {
      assert.ok(e.rate>0);
      if(e.rate<1) slowRates.add(e.rate);
      for(const line of e.lines) { assert.ok(files.has(norm(line)),line);used.add(norm(line)); }
    }
    q.push(res.state);
  };
  while(q.length) {
    const s=q.shift(), k=JSON.stringify([s.node,s.layout,s.pending,s.selected,s.audio?.purpose,s.audio?.auto,s.exploreFirst,Math.min(2,s.wrong)]);
    if(seen.has(k))continue;
    seen.add(k);reached.add(s.node); assert.ok(seen.size<1500,'unexpected unbounded script state');
    const spec=room.spec(s), act=a=>offer(room.reduce(s,a));
    if (!s.audio&&!s.pending)act({type:'enter'});
    if(s.audio)act({type:'audioEnd',token:s.audio.token});
    for(const e of spec.controls)act({type:'act',id:e.id});
    for(const e of spec.hints)act({type:'help',id:e.id});
    if(spec.allowObjects)for(const o of ['cup','book','desk','lamp','blank'])act({type:'pick',object:o});
    if(s.node==='S05')for(const [o,to] of [['cup','desk'],['book','blank'],['book','desk']])act({type:'drop',object:o,target:to});
    if(s.node==='S03')for(const o of ['book','desk','cup'])for(const kind of ['mine','example','base'])act({type:'word',object:o,kind});
  }
  for(const id of ['S01','S02','S03','S04a','S04b','S04c','S05','S06a','S06b','S07a','room.findcup.show','S07c','S07d','S07f','S08a','S08b','S08c','S08d','S09','S10','S11'])assert.ok(reached.has(id),id);
  for(const s of ['Can you find the book?', 'My book.', 'My cup.', 'My desk.', "Let's switch.", "You're welcome.",'The book is on the desk.', 'Look around you.', 'What can you see?'])assert.ok(used.has(norm(s)),s);
  assert.deepEqual([...slowRates],[published.slowRate]);
  console.log('Audio crosswalk: '+used.size+' distinct actual prompt/feedback/card lines in '+reached.size+' reachable nodes; '+files.size+' packaged clips.');
});
