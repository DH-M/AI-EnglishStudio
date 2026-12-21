'use strict';
const fs = require('node:fs');
const os = require('node:os');
const net = require('node:net');
const http = require('node:http');
const { randomBytes } = require('node:crypto');
const { OUTPUT, POLICY } = require('./build-offline.cjs');
const SESSION_MS = 20 * 60 * 1000;

function isPrivate(ip) {
  return net.isIPv4(ip) && /^(?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.)/.test(ip);
}

function createPreview(html, route) {
  return http.createServer({ requestTimeout: 8000, headersTimeout: 4000, keepAliveTimeout: 2000 }, (req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
    // There is exactly one in-memory artifact, no URL-to-filesystem mapping.
    if (req.url !== route || !['HEAD', 'GET'].includes(req.method)) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Not found');
      return;
    }
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Content-Security-Policy': POLICY,
      'Content-Length': html.length,
    });
    res.end(req.method === 'HEAD' ? undefined : html);
  });
}

function main() {
  const choices = Object.values(os.networkInterfaces()).flat().filter(i => i && isPrivate(i.address) && !i.internal);
  const available = [...new Set(choices.map(i => i.address))];
  const ip = process.argv[2];
  if (process.argv.length !== 3 || !available.includes(ip)) {
    console.error('Usage: node preview-iphone.cjs <one exact private IPv4 address from below>');
    for (const address of available) console.error('  ' + address);
    process.exitCode = 1;
    return;
  }
  if (!fs.existsSync(OUTPUT)) {
    console.error('Build the offline HTML first: node prototypes/p4-0/build-offline.cjs');
    process.exitCode = 1;
    return;
  }
  const html = fs.readFileSync(OUTPUT);
  const route = '/' + randomBytes(16).toString('hex') + '/My-Room';
  const server = createPreview(html, route);
  server.once('error', err => {
    console.error('Could not start the preview: ' + err.message);
    process.exitCode = 1;
  });
  server.listen(0, ip, () => {
    console.log('Open this local link in iPhone Safari on the same trusted Wi-Fi:');
    console.log('http://' + ip + ':' + server.address().port + route);
    console.log('Only this HTML is available. Press Ctrl+C to stop; auto-stops after 20 minutes.');
    setTimeout(() => server.close(), SESSION_MS).unref();
  });
}

if (require.main === module) main();
module.exports = { isPrivate, createPreview };
