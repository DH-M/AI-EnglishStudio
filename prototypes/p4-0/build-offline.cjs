'use strict';
const fs = require('node:fs');
const path = require('node:path');

const SOURCE = __dirname;
const OUTPUT = path.resolve(SOURCE, '../../artifacts/p4-0/AI-English-Studio-P4.0.html');
const POLICY = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; media-src data:; base-uri 'none'; form-action 'none'";

function build() {
  const readSource = name => {
    const file = path.join(SOURCE, name);
    if (!fs.lstatSync(file).isFile() || fs.realpathSync(file) !== path.join(fs.realpathSync(SOURCE), name)) {
      throw new Error('Expected a regular prototype source file: ' + name);
    }
    return fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
  };
  let js = 0;
  let css = 0;
  const html = readSource('index.html')
    .replace(/<head>/i, '<head>\n<meta http-equiv="Content-Security-Policy" content="' + POLICY + '">')
    .replace(/<link\s+rel="stylesheet"\s+href="([a-zA-Z0-9._-]+\.css)"\s*\/?>/g, (_, file) => {
      css++;
      const source = readSource(file);
      if (/<\/style\b/i.test(source)) throw new Error('Unexpected style closing tag in ' + file);
      return '<style>\n' + source + '\n</style>';
    })
    .replace(/<script\s+src="([a-zA-Z0-9._-]+\.js)"\s*>\s*<\/script>/g, (_, file) => {
      js++;
      const source = readSource(file);
      if (/<\/script\b/i.test(source)) throw new Error('Unexpected script closing tag in ' + file);
      return '<script>\n' + source + '\n</script>';
    });
  if (!js || !css || !html.includes(POLICY) || /<(?:script|link|img|source|audio|video)\b[^>]*(?:\bsrc|\bhref)\s*=\s*["'](?!data:|#)/i.test(html)) {
    throw new Error('Prototype sources must be classic local scripts, a stylesheet and inline media.');
  }
  fs.mkdirSync(path.dirname(OUTPUT), { recursive: true });
  fs.writeFileSync(OUTPUT, html, 'utf8');
  console.log(OUTPUT);
}

if (require.main === module) build();
module.exports = { OUTPUT, POLICY };
