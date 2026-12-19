// Copies the twk terminal widget's two compiled files, terminal.wasm and
// terminal.mjs (dart2wasm's output for packages/twk_web/web/vscode_terminal.dart),
// into out/media/terminal/, where the webview loads them from
// (src/vscode/panel.ts), and the emulator without a page that the unit tests
// run under node, headless.wasm and headless.mjs (packages/twk_web/web/
// headless_terminal.dart), into out/test/headless/. `npm run build:terminal`
// compiles them and runs
// this; xtask's `vscode-terminal` task compiles them for the gates, and the
// gate's compile and package steps run this over its copy.
//
// The files are read from TWK_TERMINAL_DIR, else ../../.dart_tool/vscode-terminal
// (the repository's, relative to editors/vscode and to its gate copy
// .dart_tool/vscode alike). The source map and terminal.support.js are left
// behind: the page does not load them.
const fs = require('node:fs');
const path = require('node:path');

const from = path.resolve(process.env.TWK_TERMINAL_DIR || path.join(__dirname, '..', '..', '..', '.dart_tool', 'vscode-terminal'));
// the widget is needed; the headless emulator only by the unit tests, so it is copied where it was compiled
const targets = [
  [path.join(__dirname, '..', 'out', 'media', 'terminal'), ['terminal.wasm', 'terminal.mjs']],
  [path.join(__dirname, '..', 'out', 'test', 'headless'), ['headless.wasm', 'headless.mjs'].filter((f) => fs.existsSync(path.join(from, f)))],
];
const files = targets[0][1];

const missing = files.filter((f) => !fs.existsSync(path.join(from, f)));
if (missing.length > 0) {
  console.error(`copy_terminal: ${missing.join(' and ')} not in ${from}: compile the widget first (npm run build:terminal, or xtask's vscode-terminal)`);
  process.exit(1);
}
for (const [to, names] of targets.filter(([, names]) => names.length > 0)) {
  fs.mkdirSync(to, { recursive: true });
  for (const f of names) {
    fs.copyFileSync(path.join(from, f), path.join(to, f));
  }
  console.log(`copy_terminal: ${names.join(', ')} from ${from} to ${to}`);
}
