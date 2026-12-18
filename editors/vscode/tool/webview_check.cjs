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
  const { CellTools } = await import('/webview/cell_tools.js');
  const { createDomUi } = await import('/webview/dom_tools.js');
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
  // the tools on the cells, over the real widget: its cells, a menu in the DOM, a tip, outlines, a find bar
  surface.resize(40, 10);
  await settled(parsed('\\x1b[2J\\x1b[Hhello twk\\r\\n\\x1b[1;31mred\\x1b[0m bold\\r\\n'), 10_000);
  const hostEl = document.getElementById('host');
  const contextMenu = () => hostEl.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: 30, clientY: 30, button: 2 }));
  check('without the tools the browser\\'s own menu is left to show', contextMenu() === true, '');
  const cell = surface.cellAt(0, 1);
  check('cellAt tells the colour and attributes of a cell', cell && cell.text === 'r' && cell.attrs === 1 && cell.fg === (0x2000000 | 1) && cell.width === 1, JSON.stringify(cell));
  const posted = [];
  const tools = new CellTools(surface, createDomUi(() => surface.cellGeometry()), (m) => posted.push(m));
  const menuOpen = () => document.querySelector('.twk-menu');
  const take = (id) => document.querySelector('.twk-menu button[data-id="' + id + '"]').click();
  check('with the tools a right click shows their menu and not the browser\\'s', contextMenu() === false && menuOpen() !== null, '');
  const ids = [...document.querySelectorAll('.twk-menu button')].map((b) => b.dataset.id).join(',');
  check('the menu has copy, paste, select all, find, golden and the two switches', ids === 'copy,paste,selectAll,find,golden,inspector,diff', ids);
  check('copy is disabled with nothing selected', document.querySelector('.twk-menu button[data-id="copy"]').disabled === true, '');
  take('golden');
  const golden = posted.at(-1)?.request?.text ?? '';
  check('copy as golden puts the screen as a screen file on the clipboard', menuOpen() === null && /^screen 40×10, cursor at 0,2\\ntext\\n│hello twk +│\\n│red bold +│\\n/.test(golden) && /styles\\n/.test(golden) && /\\nlegend\\na bold red\\n/.test(golden), JSON.stringify(golden.slice(0, 200)));
  posted.length = 0;
  tools.run('golden');
  check('the palette\\'s golden (tools.run) is the menu\\'s: the same text on the clipboard', posted.length === 1 && posted[0].request.text === golden, JSON.stringify(posted.at(0)?.request?.text?.slice(0, 80)));
  contextMenu();
  take('inspector');
  const area = surface.cellGeometry();
  const over = (x, y) => tools.hover(area.left + (x + 0.5) * (area.width / area.columns), area.top + (y + 0.5) * (area.height / area.lines));
  over(1, 0);
  const tip = document.querySelector('.twk-cell-tip');
  check('the inspector shows the cell under the pointer', tip && tip.textContent.includes('cell 1,0') && tip.textContent.includes('U+0065'), tip?.textContent);
  tools.run('inspector');
  check('the palette\\'s switch (tools.run) turns the inspector off, and on again', tools.inspectorOn === false && (tools.run('inspector'), tools.inspectorOn === true), '');
  contextMenu();
  take('diff');
  await settled(parsed('\\x1b[3;1HZ'), 10_000);
  check('the frame diff outlines the cell a frame changed', document.querySelectorAll('.twk-diff').length === 1, document.querySelectorAll('.twk-diff').length);
  contextMenu();
  take('find');
  const input = document.querySelector('.twk-find input');
  input.value = 'hello';
  input.dispatchEvent(new Event('input'));
  check('the find bar searches the scrollback and the screen and counts', document.querySelector('.twk-find span').textContent === '1 of 1', document.querySelector('.twk-find span')?.textContent);
  input.value = '';
  input.dispatchEvent(new Event('input'));
  check('an empty query shows no count, not No results', document.querySelector('.twk-find span').textContent === '', document.querySelector('.twk-find span')?.textContent);
  input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  check('Escape closes the find bar', document.querySelector('.twk-find') === null, '');
  contextMenu();
  window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  check('Escape closes the menu', menuOpen() === null, '');
  // images: a sixel written to a terminal that is told graphics is drawn on its canvas (a Canvas 2D one here, where the GPU is off)
  surface.configure({ ...answersOf(presetNamed('twk').capabilities), graphics: 'sixel' });
  surface.resize(40, 10);
  await settled(parsed('\\x1b[2J\\x1b[H\\x1b[?25l\\x1bPq"1;1;16;12#0;2;0;100;0#0!16~\\x1b\\\\'), 10_000);
  const canvas = document.querySelector('#host canvas');
  const ctx = canvas.getContext('2d');
  const greens = () => {
    if (!ctx) return -1;
    const d = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
    let n = 0;
    for (let i = 0; i < d.length; i += 4) if (d[i] < 30 && d[i + 1] > 220 && d[i + 2] < 30) n++;
    return n;
  };
  // a frame painted: the next animation frame, or where the page is not visible and has none, a short bound
  const frame = () => new Promise((resolve) => {
    requestAnimationFrame(resolve);
    setTimeout(resolve, 50);
  });
  const until = Date.now() + 10_000;
  while (greens() === 0 && Date.now() < until) {
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  check('a sixel image escape produces drawn pixels', greens() > 20, 'green pixels: ' + greens());
  surface.configure(answersOf(presetNamed('bare').capabilities));
  await settled(parsed('\\x1b[2J\\x1b[H\\x1bPq"1;1;16;12#0;2;0;100;0#0!16~\\x1b\\\\'), 10_000);
  // the clear in the escape repaints the canvas without the image drawn before: wait for that frame (a deadline, no fixed delay), then for more frames, where a drawn image would show
  const gone = Date.now() + 10_000;
  while (greens() !== 0 && Date.now() < gone) {
    await frame();
  }
  for (let i = 0; i < 3; i++) {
    await frame();
  }
  check('with graphics none the same escape draws nothing', greens() === 0, 'green pixels: ' + greens());
  // only the protocol graphics names is drawn: a sixel under kitty is not
  surface.configure({ ...answersOf(presetNamed('twk').capabilities), graphics: 'kitty' });
  await settled(parsed('\\x1b[2J\\x1b[H\\x1bPq"1;1;16;12#0;2;0;100;0#0!16~\\x1b\\\\'), 10_000);
  for (let i = 0; i < 4; i++) {
    await frame();
  }
  check('with graphics kitty a sixel draws nothing', greens() === 0, 'green pixels: ' + greens());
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
