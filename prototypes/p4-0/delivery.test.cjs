'use strict';
const assert = require('node:assert/strict');
const { once } = require('node:events');
const { test } = require('node:test');
const { isPrivate, createPreview } = require('./preview-iphone.cjs');

test('the LAN bind filter accepts only RFC 1918 IPv4 ranges', () => {
  for (const ip of ['10.4.5.6','172.16.0.1','172.31.255.1','192.168.1.10']) assert.equal(isPrivate(ip), true, ip);
  for (const ip of ['0.0.0.0','127.0.0.1','172.15.4.5','172.32.4.5','192.0.2.1','10.5','::1','::ffff:10.0.0.5']) assert.equal(isPrivate(ip), false, ip);
});

test('the iPhone route only serves the designated HTML; no listing, posts or arbitrary files', async t => {
  const sample = Buffer.from('<!doctype html><h1>My Room</h1>');
  const route = '/abc123/My-Room';
  const server = createPreview(sample, route);
  server.listen(0, '127.0.0.1');
  t.after(() => {
    server.closeAllConnections();
    return new Promise(resolve => server.close(resolve));
  });
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port;
  const response = await fetch(base + route);
  assert.equal(response.status, 200);
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), sample);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.match(response.headers.get('content-security-policy'), /default-src 'none'/);
  assert.equal(response.headers.get('permissions-policy'), 'camera=(), microphone=(), geolocation=()');
  const head = await fetch(base + route, { method: 'HEAD' });
  assert.equal(head.status, 200);
  assert.equal(await head.text(), '');
  for (const url of ['/', '/My-Room', route + '?x=1', '/%2e%2e/README.md', '/%2f.git%2fconfig']) {
    assert.equal((await fetch(base + url)).status, 404, url);
  }
  assert.equal((await fetch(base + route, { method: 'POST' })).status, 404);
});
