'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { pathToFileURL } = require('node:url');

async function openEdge({ edge, profileDir, html, mobile = true }) {
  const profile = fs.mkdtempSync(path.join(profileDir, 'edge-'));
  const proc = spawn(edge, [
    '--headless=new', '--disable-background-networking', '--no-first-run',
    '--no-default-browser-check', '--disable-extensions', '--remote-debugging-port=0',
    '--user-data-dir=' + profile, 'about:blank'
  ], { windowsHide: true, stdio: 'ignore' });
  let launchError;
  proc.on('error', e => { launchError = e; });
  try {
    const portFile = path.join(profile, 'DevToolsActivePort');
    for (let i = 0; !fs.existsSync(portFile) && i < 350; ++i) {
      if (launchError || (proc.exitCode !== null && proc.exitCode !== 0)) throw launchError || new Error('Browser launcher failed: '+proc.exitCode); // Edge may hand off to a second process.
      await delay(100);
    }
    const port = Number(fs.readFileSync(portFile, 'utf8').split(/\r?\n/)[0]);
    const tabs = await (await fetch('http://127.0.0.1:' + port + '/json/list')).json();
    const ws = new WebSocket(tabs.find(entry => entry.type === 'page').webSocketDebuggerUrl);
    let seq = 0;
    const pending = new Map();
    const events = new Map();
    ws.onmessage = ({ data }) => {
      const m = JSON.parse(data);
      const cb = pending.get(m.id);
      if (cb) {
        clearTimeout(cb.timeout);
        pending.delete(m.id);
        m.error ? cb.reject(new Error(JSON.stringify(m.error))) : cb.resolve(m.result);
      }
      for (const handler of events.get(m.method) || []) handler(m.params);
    };
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Edge debugging connection timed out')), 6000);
      ws.onopen = () => { clearTimeout(timer); resolve(); };
      ws.onerror = () => { clearTimeout(timer); reject(new Error('Could not connect to Edge debugging')); };
    });
    const send = (method, params = {}) => new Promise((resolve, reject) => {
      const id = ++seq;
      const timeout = setTimeout(() => { pending.delete(id); reject(new Error('CDP timed out: ' + method)); }, 25000);
      pending.set(id, { resolve, reject, timeout });
      ws.send(JSON.stringify({ id, method, params }));
    });
    function on(method, handler) {
      const handlers = events.get(method) || [];
      handlers.push(handler);
      events.set(method, handlers);
    }
    const errors = [];
    const attemptedNetwork = [];
    on('Runtime.exceptionThrown', evt => errors.push(evt.exceptionDetails.exception?.description || evt.exceptionDetails.text));
    on('Network.requestWillBeSent', evt => {
      if (/^https?:/i.test(evt.request.url)) attemptedNetwork.push(evt.request.url);
    });
    await send('Runtime.enable');
    await send('Page.enable');
    await send('Network.enable');
    await send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0 });
    await send('Emulation.setDeviceMetricsOverride', {
      width: mobile ? 390 : 1440, height: mobile ? 844 : 900, deviceScaleFactor: 1, mobile
    });
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 1 });
    const url = pathToFileURL(html).href;
    await send('Page.navigate', { url });
    async function evaluate(expression) {
      const value = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
      if (value.exceptionDetails) throw new Error(value.exceptionDetails.exception?.description || value.exceptionDetails.text);
      return value.result.value;
    }
    async function until(expression, timeout = 20000) {
      const untilAt = Date.now() + timeout;
      while (Date.now() < untilAt) {
        let result;
        try { result = await evaluate(expression); } catch (err) {
          if (!/context|navigat/i.test(err.message)) throw err;
        }
        if (result) return result;
        await delay(110);
      }
      const body = await evaluate("document.body?.innerText?.slice(0, 500)");
      throw new Error('Timed out: ' + expression + '\n' + body);
    }
    async function tap(selector) {
      const sel = JSON.stringify(selector);
      const rect = await until('(() => {const e=document.querySelector(' + sel + ');if(!e||e.disabled||!e.getClientRects().length)return null;e.scrollIntoView({block:"nearest",inline:"nearest"});const r=e.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2};})()');
      if (mobile) {
        await send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [rect] });
        await send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      } else {
        await send('Input.dispatchMouseEvent', { type: 'mousePressed', button: 'left', clickCount: 1, ...rect });
        await send('Input.dispatchMouseEvent', { type: 'mouseReleased', button: 'left', clickCount: 1, ...rect });
      }
    }
    async function screenshot(file) {
      const png = await send('Page.captureScreenshot', { format: 'png' });
      fs.writeFileSync(file, Buffer.from(png.data, 'base64'));
    }
    async function close() { try { await send('Browser.close'); } catch {} finally { ws.close(); proc.kill(); } }
    return { send, evaluate, until, tap, screenshot, close, errors, attemptedNetwork, profile };
  } catch (err) { proc.kill(); throw err; }
}

module.exports = { openEdge };
