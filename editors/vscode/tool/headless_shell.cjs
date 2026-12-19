// Serves twk's emulator without a page to a twk app through the extension's
// shell (out/core/shell.js: `npm run compile` first; the emulator is
// out/test/headless/, written by `npm run build:terminal`), types keys once
// an app connected, and prints the screen when asked ("screen") and when the
// app went away; "resize" makes it 50x10. It prints the TWK_SHELL to start
// the app with, without a tty:
//
//   node tool/headless_shell.cjs $PWD 'twk' \
//       '["\u001b[A","screen","resize","screen","q"]' 1500 &
//   (cd ../../packages/twk && TWK_SHELL='<printed>' dart run example/counter.dart </dev/null)
//
// The preset is one of core/capabilities.ts's (twk, everything, no
// answers...); the requests the app makes of the editor are printed.
//
// node headless_shell.cjs <ext dir> <preset> <keys-json> <ms-before-keys>
const [ext, presetName, keysJson, delay] = process.argv.slice(2);
const os = require('node:os');
const fs = require('node:fs');
const { pathToFileURL } = require('node:url');
const { TerminalShell } = require(ext + '/out/core/shell.js');
const { answersOf, declarationOf, environmentOf, presetNamed } = require(ext + '/out/core/capabilities.js');
const capabilities = presetNamed(presetName).capabilities;
let shell;
const loadTerminal = async () => {
  const dir = ext + '/out/test/headless';
  const loader = await import(pathToFileURL(dir + '/headless.mjs').href);
  const wasm = new Response(fs.readFileSync(dir + '/headless.wasm'), { headers: { 'content-type': 'application/wasm' } });
  await (await (await loader.compileStreaming(Promise.resolve(wasm))).instantiate({})).invokeMain();
  const t = globalThis.twkHeadless.create({ columns: 60, rows: 12 });
  t.onInput((d, binary) => shell?.input(Buffer.from(d, binary ? 'latin1' : 'utf8')));
  t.onRequest((r) => console.log('request', JSON.stringify(r)));
  return t;
};
const screen = (t) => `[${t.bufferType()} buffer]\n` + t.rows().join('\n');
(async () => {
  const t = await loadTerminal();
  const pane = { get columns() { return t.columns; }, get lines() { return t.lines; },
    write: (b) => { t.write(b); return Promise.resolve(); } };
  const onEvent = async (e) => {
    console.log('event', e);
    if (e === 'connected') {
      await new Promise((r) => setTimeout(r, Number(delay)));
      for (const k of JSON.parse(keysJson)) {
        if (k === 'resize') { t.resize(50, 10); shell.resized(); }
        else if (k === 'screen') { console.log(screen(t)); }
        else shell.input(Buffer.from(k, 'latin1'));
        await new Promise((r) => setTimeout(r, 400));
      }
    } else {
      console.log(screen(t));
      await shell.stop();
      process.exit(0);
    }
  };
  shell = await TerminalShell.start(pane, {
    welcome: () => {
      t.configure(answersOf(capabilities));
      return { environment: environmentOf(capabilities), declares: declarationOf(capabilities) };
    },
    onEvent: (e) => void onEvent(e),
    temporaryRoot: os.tmpdir(),
    tcp: process.platform === 'win32',
  });
  console.log(`TWK_SHELL=${shell.variable}`);
  setTimeout(async () => { console.log('timeout'); await shell.stop(); process.exit(1); }, 60000);
})();
