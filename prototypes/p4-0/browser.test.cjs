'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { OUTPUT } = require('./build-offline.cjs');
const { openEdge } = require('./edge-preview.cjs');

const folder = path.dirname(OUTPUT);
const profiles = path.join(folder, '.qa');
const edge = process.env.P4_EDGE || 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
const key = 'enstudio.p40.sessions.1';
const current = '(JSON.parse(localStorage.getItem(' + JSON.stringify(key) + ') || "{}").current || {})';
const button = id => '[data-cmd="' + id + '"]';
const object = id => '#scene [data-object="' + id + '"] .toucharea';

async function browser(t, mobile = true) {
  fs.mkdirSync(profiles, { recursive: true });
  const p = await openEdge({ edge, profileDir: profiles, html: OUTPUT, mobile });
  t.after(() => p.close());
  await p.until('document.readyState === "complete" && !!document.querySelector("#screen h1")');
  assert.equal(await p.evaluate('navigator.onLine'), false);
  return p;
}

const node = (p, id) => p.until(current + '.node === ' + JSON.stringify(id));
const heard = (p, id) => p.until('(' + current + '.node === ' + JSON.stringify(id) + ' && ' + current + '.heard === true)');
const save = p => p.evaluate(current);
const screenshot = (p, file) => p.screenshot(path.join(folder, file));
const quiet = p => {
  assert.deepEqual(p.errors, [], 'no JavaScript exceptions');
  assert.deepEqual(p.attemptedNetwork, [], 'no HTTP requests from the offline prototype');
};

test('Windows desktop launch: opens directly from HTML, with operable standalone exploration', {timeout:45000}, async t => {
  const p = await browser(t, false);
  await p.until('document.body.innerText.includes("My Room")');
  await screenshot(p, '01-Windows-Today.png');
  await p.tap(button('explore'));
  await p.tap(button('free'));
  await p.tap(object('cup'));
  await p.tap(button('wordCard'));
  await p.until('document.querySelector("#overlays").innerText.includes("cup")');
  assert.equal((await save(p)).node, undefined, 'free exploration does not create a main lesson session');
  quiet(p);
});

test('iPhone-sized touch browser: complete actual-audio route, wrong object, placement, dialogue, role swap and fresh layout', {timeout:180000}, async t => {
  const p = await browser(t);
  await p.tap(button('start'));
  await heard(p, 'S01');
  await p.tap(button('act:accept'));
  await node(p, 'S03');
  await p.tap(button('act:next'));
  await heard(p, 'S04a');
  assert.equal(await p.evaluate('document.querySelector(".sceneMessage").innerText.trim()'), '');
  await p.tap(object('cup'));
  await p.until(current + '.wrong === 1');
  await heard(p, 'S04a');
  await p.tap(object('book'));
  await heard(p, 'S04b');
  const early = (await save(p)).events.filter(e => e.node === 'S04a' && e.type === 'selection');
  assert.deepEqual(early.map(e => [e.object,e.correct,e.heard]), [['cup',false,true],['book',true,true]]);
  await p.tap(object('cup'));
  await heard(p, 'S04c');
  await p.tap(object('desk'));
  await heard(p, 'S05');
  await p.tap(object('book'));
  await p.tap(object('desk'));
  await p.until(current + '.layout === "A1"');
  await heard(p, 'S06a');
  await p.tap(button('act:said'));
  await heard(p, 'S06b');
  await p.tap(button('act:skip'));
  await heard(p, 'S07a');
  await screenshot(p, '02-iPhone-Help-Sam.png');
  await p.tap(object('desk'));
  await p.until(current + '.wrong === 1');
  await heard(p, 'S07a');
  await p.tap(object('cup'));
  await heard(p, 'S07d');
  assert.ok(!(await p.evaluate('document.querySelector("#screen").innerText')).includes("It's on the desk."));
  await p.tap(button('act:said'));
  await heard(p, 'S07f');
  await p.tap(button('act:next'));
  await heard(p, 'S08a');
  assert.equal(await p.evaluate('document.querySelectorAll("#scene [data-object]").length'), 0);
  assert.ok(!(await p.evaluate('document.querySelector("#screen").innerText')).includes("Where's my book?"));
  await screenshot(p, '03-iPhone-Your-Turn.png');
  await p.tap(button('act:said'));
  await node(p, 'S08b');
  assert.equal((await save(p)).intent, false);
  assert.equal(await p.evaluate('document.querySelectorAll("#scene [data-object]").length'), 0);
  await p.tap(button('act:ask'));
  await heard(p, 'S08c');
  assert.equal((await save(p)).layout, 'C');
  await p.tap(object('book'));
  await heard(p, 'S08d');
  await p.tap(button('act:thanks'));
  await heard(p, 'S09');
  assert.equal((await save(p)).layout, 'D');
  await p.tap(object('book'));
  await p.until(current + '.wrong === 1');
  await heard(p, 'S09');
  await p.tap(object('cup'));
  await heard(p, 'S10');
  await p.tap(button('act:skip'));
  await node(p, 'S11');
  await screenshot(p, '04-iPhone-Summary.png');
  const state = await save(p);
  assert.equal(state.events.filter(e => e.type === 'book_intent_confirmed').length, 1);
  assert.equal(state.events.find(e => e.type === 'book_intent_confirmed').input, 'explicit_tap');
  assert.ok(state.events.some(e => e.node === 'S05' && e.type === 'placement' && e.correct));
  assert.ok(state.events.some(e => e.node === 'S09' && e.type === 'selection' && e.correct));
  assert.ok(!state.events.some(e => /mastery|speech_correct|transcript/.test(e.type)));
  assert.ok(state.events.filter(e => e.type === 'play_ended').length >= 18);
  assert.ok(!state.events.some(e => e.type === 'play_failed'), 'all observed prompts and feedback decoded and completed');
  quiet(p);
});


test('browser fallbacks: blocked player, manual retry, reload, and all-optional-skips stay honest', {timeout:90000}, async t => {
  const p = await browser(t);
  await p.evaluate("window.p4OriginalPlay=HTMLMediaElement.prototype.play;HTMLMediaElement.prototype.play=function(){return Promise.reject(new DOMException('Synthetic autoplay denial','NotAllowedError'));};true");
  await p.tap(button('start'));
  await p.until(current + ".events.some(e=>e.type==='play_failed')");
  assert.equal((await save(p)).heard, false);
  assert.equal((await save(p)).events.filter(e => e.type === 'play_ended').length, 0);
  await p.evaluate("HTMLMediaElement.prototype.play=window.p4OriginalPlay;true");
  await p.tap(button('repeat'));
  await heard(p, 'S01');
  await p.tap(button('act:explore'));
  await node(p, 'S03');
  const sid = (await save(p)).id;
  await p.send('Page.reload');
  await p.until('!!document.querySelector(' + JSON.stringify(button('resume')) + ')');
  await p.tap(button('resume'));
  await node(p, 'S03');
  assert.equal((await save(p)).id, sid, 'resume no new session');
  await p.tap(button('act:next'));
  await node(p, 'S02');
  await p.tap(button('act:next'));
  await node(p, 'S03');
  await p.tap(button('act:next'));
  await node(p, 'S04a');
  for (const [from,to] of [
    ['S04a','S04b'],['S04b','S04c'],['S04c','S05'],['S05','S06a'],
    ['S06a','S06b'],['S06b','S07a'],['S07a','S08a'],['S08a','S09'],['S09','S10'],['S10','S11'],
  ]) {
    await node(p, from);
    await p.tap(button('act:skip'));
    await node(p, to);
  }
  const state = await save(p);
  assert.equal(state.placed, false);
  assert.equal(state.intent, false);
  assert.equal(state.events.filter(e => e.type === 'skipped').length, 10);
  assert.ok(!state.events.some(e => e.correct || e.type === 'self_reported'));
  assert.equal(await p.evaluate('document.querySelectorAll(".facts li").length'), 0, 'no fabricated achievement');
  await p.tap(button('roleplay'));
  await node(p, 'S07a');
  assert.notEqual((await save(p)).id, sid, 'rehearsal is a new session');
  quiet(p);
});


test('keyboard explanation and touch dragging: accessibility fact, misplaced book snaps back, valid drop sets A1', {timeout:65000}, async t => {
  const p = await browser(t);
  await p.send('Emulation.setEmulatedMedia', { features: [{name: 'prefers-reduced-motion', value: 'reduce'}] });
  await p.tap(button('start'));
  await node(p, 'S01');
  await p.tap(button('act:accept'));
  await node(p, 'S02');
  await p.tap(button('act:next'));
  await node(p, 'S03');
  await p.tap(button('act:next'));
  await heard(p, 'S04a');
  await p.evaluate('document.querySelector("#scene [data-object=book]").focus();true');
  await p.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await p.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await node(p, 'S04b');
  const first = (await save(p)).events.find(e => e.type === 'selection');
  assert.equal(first.input, 'accessibility');
  await p.tap(button('act:skip'));
  await node(p, 'S04c');
  await p.tap(button('act:skip'));
  await heard(p, 'S05');
  const bounds = selector => p.evaluate('(() => {const r=document.querySelector(' + JSON.stringify(selector) + ').getBoundingClientRect();return {x:r.x,y:r.y,w:r.width,h:r.height};})()');
  const center = r => ({x:r.x+r.w/2,y:r.y+r.h/2});
  async function drag(end) {
    const b = center(await bounds(object('book')));
    await p.send('Input.dispatchTouchEvent', {type:'touchStart',touchPoints:[b]});
    for (const f of [0.2,0.4,0.6,0.8,1]) {
      await p.send('Input.dispatchTouchEvent', {type:'touchMove',touchPoints:[{x:b.x+(end.x-b.x)*f,y:b.y+(end.y-b.y)*f}]});
    }
    await p.send('Input.dispatchTouchEvent', {type:'touchEnd',touchPoints:[]});
  }
  const scene = await bounds('#scene');
  await drag({x:scene.x+18,y:scene.y+65});
  await p.until(current + ".events.some(e=>e.type==='placement'&&!e.correct)");
  assert.equal((await save(p)).layout, 'A');
  await drag(center(await bounds(object('desk'))));
  await p.until(current + '.layout === "A1"');
  assert.deepEqual((await save(p)).events.filter(e => e.type === 'placement').map(e => [e.correct,e.input]),[[false,'drag'],[true,'drag']]);
  quiet(p);
});
