// Runs the twk terminal widget, as compiled for the extension, in a headless
// Chrome through the extension's own loader and surface: loadTwkModule and
// TwkSurface (out/media/webview/twk_surface.js), the files of
// out/media/terminal/ served from a loopback port as the webview's resource
// roots serve them. It checks what only the real module can: it loads and
// instantiates, a write is parsed and drawn (acknowledged), the snapshot
// reads the cells back, the app's device-attributes query is answered on the
// input, the cell geometry is the canvas's and a resize reaches the grid.
// xtask's vscode-webview runs it in the gate's copy (.dart_tool/vscode):
//
//   node tool/webview_check.cjs <chrome executable>
//
// Exit 0: every check passed. No dependency but node and Chrome.
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

const chrome = process.argv[2];
if (!chrome) {
  console.error('webview_check: give the Chrome executable');
  process.exit(2);
}
const media = path.join(__dirname, '..', 'out', 'media');
const limitMs = 60_000;

/** The page: the widget through loadTwkModule and TwkSurface, what it did posted to /result. */
const page = `<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>html,body{margin:0;background:#1e1e1e}#host{width:800px;height:480px}</style></head>
<body><div id="host"></div>
<script type="module">
import { loadTwkModule, TwkSurface } from '/webview/twk_surface.js';
import { answersOf, presetNamed } from '/core/capabilities.js';
const checks = [];
const check = (name, ok, detail) => checks.push({ name, ok: Boolean(ok), detail: String(detail ?? '') });
const finish = (error) => fetch('/result', { method: 'POST', body: JSON.stringify({ checks, error: error ? String(error.stack ?? error) : null }) });
try {
  const base = location.origin + '/terminal/';
  const module = await loadTwkModule({ loader: base + 'terminal.mjs', wasm: base + 'terminal.wasm' });
  check('loadTwkModule loads and runs the compiled widget', typeof module.create === 'function', typeof module.create);
  const surface = new TwkSurface({ fontFamily: 'monospace', fontSize: 14, theme: { background: '#1e1e1e', foreground: '#cccccc' } }, module);
  const received = [];
  surface.onInput((data) => received.push(data));
  surface.configure(answersOf(presetNamed('xterm.js').capabilities));
  surface.open(document.getElementById('host'));
  surface.fit();
  const parsed = (text) => new Promise((resolve) => surface.write(text, resolve));
  const settled = (promise, ms) => Promise.race([promise, new Promise((resolve) => setTimeout(() => resolve('timeout'), ms))]);

  check('the terminal has a size after fit', surface.columns > 10 && surface.lines > 5, surface.columns + 'x' + surface.lines);
  const wrote = await settled(parsed('hello twk\\r\\nsecond line \\x1b[1;31mred\\x1b[0m\\r\\n'), 10_000);
  check('a write is parsed and acknowledged', wrote !== 'timeout', wrote);
  const shot = surface.snapshot();
  check('the snapshot reads the cells back', shot.rows[0] === 'hello twk' && shot.rows[1] === 'second line red', JSON.stringify(shot.rows.slice(0, 3)));
  check('the cursor row follows the output', shot.cursorRow === 2, shot.cursorRow);
  received.length = 0;
  await settled(parsed('\\x1b[c'), 10_000);
  const deadline = Date.now() + 10_000;
  while (!received.some((d) => d.includes('\\x1b[?')) && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  check('the device attributes query is answered on the input', received.some((d) => d.startsWith('\\x1b[?') && d.endsWith('c')), JSON.stringify(received));
  const box = surface.cellGeometry();
  check('the cell geometry is the canvas box and the grid', box && box.width > 0 && box.height > 0 && box.columns === surface.columns && box.lines === surface.lines, JSON.stringify(box));
  const resized = new Promise((resolve) => surface.onResize((columns, lines) => resolve([columns, lines])));
  surface.resize(40, 10);
  check('a resize reaches the grid', surface.columns === 40 && surface.lines === 10, surface.columns + 'x' + surface.lines);
  check('the resize is told to the listener', JSON.stringify(await settled(resized, 5_000)) === '[40,10]', '');
  surface.dispose();
  await finish();
} catch (e) {
  await finish(e);
}
</script></body></html>`;

const types = { '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html' };

let done;
const finished = new Promise((resolve) => (done = resolve));

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (req.method === 'POST' && url.pathname === '/result') {
    let body = '';
    req.on('data', (d) => (body += d));
    req.on('end', () => {
      res.end('ok');
      done(JSON.parse(body));
    });
    return;
  }
  if (url.pathname === '/') {
    res.setHeader('content-type', 'text/html');
    res.end(page);
    return;
  }
  const file = path.normalize(path.join(media, url.pathname));
  if (!file.startsWith(media + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {
    res.statusCode = 404;
    res.end('not found');
    return;
  }
  res.setHeader('content-type', types[path.extname(file)] ?? 'application/octet-stream');
  res.end(fs.readFileSync(file));
});

async function main() {
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'twk-webview-check-'));
  const browser = spawn(
    chrome,
    ['--headless=new', '--no-sandbox', '--disable-gpu', '--no-first-run', '--disable-extensions', `--user-data-dir=${profile}`, '--window-size=900,600', `http://127.0.0.1:${port}/`],
    { stdio: ['ignore', 'ignore', 'pipe'] },
  );
  let log = '';
  browser.stderr.on('data', (d) => (log += d));
  browser.on('exit', (code) => done({ checks: [], error: `Chrome exited (${code}) before the page answered\n${log.slice(-2000)}` }));
  const timer = setTimeout(() => done({ checks: [], error: `no answer from the page in ${limitMs / 1000} s\n${log.slice(-2000)}` }), limitMs);
  const result = await finished;
  clearTimeout(timer);
  browser.removeAllListeners('exit');
  browser.kill();
  server.close();
  fs.rmSync(profile, { recursive: true, force: true, maxRetries: 3 });
  let failed = result.error !== null;
  for (const c of result.checks) {
    console.log(`${c.ok ? 'ok  ' : 'FAIL'} ${c.name}${c.ok ? '' : `: ${c.detail}`}`);
    failed ||= !c.ok;
  }
  if (result.error) {
    console.log(`FAIL the page threw: ${result.error}`);
  }
  console.log(failed ? 'webview_check: failed' : `webview_check: ${result.checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}

main();
