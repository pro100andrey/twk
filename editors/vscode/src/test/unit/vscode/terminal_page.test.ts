// The webview's page for a twk terminal (vscode/terminal_page.ts): what it
// loads for each terminal, and the content security policy the widget's
// WebAssembly needs.
import * as assert from 'node:assert/strict';

import { terminalPage } from '../../../vscode/terminal_page';

const page = (terminal: 'xterm' | 'twk', ambiguousWidth: 1 | 2 = 1, screenReader?: boolean) =>
  terminalPage({ cspSource: 'https://csp.test', uri: (...p) => `https://res.test/${p.join('/')}`, nonce: 'N0NCE', terminal, ambiguousWidth, screenReader });
const csp = (html: string) => /http-equiv="Content-Security-Policy" content="([^"]*)"/.exec(html)?.[1] ?? '';
const scripts = (html: string) => [...html.matchAll(/<script [^>]*src="([^"]*)"/g)].map((m) => m[1]);

describe('the terminal page', () => {
  it('of xterm.js: its three scripts, then the webview module, and nothing of the widget', () => {
    const html = page('xterm');
    assert.deepEqual(scripts(html), [
      'https://res.test/node_modules/@xterm/xterm/lib/xterm.js',
      'https://res.test/node_modules/@xterm/addon-fit/lib/addon-fit.js',
      'https://res.test/node_modules/@xterm/addon-image/lib/addon-image.js',
      'https://res.test/out/media/webview/main.js',
    ]);
    assert.ok(!html.includes('data-terminal'), 'main.ts makes xterm.js where the page says nothing');
    assert.ok(!html.includes('data-ambiguous-width'), 'xterm.js has no way to count two');
    assert.ok(!csp(html).includes('connect-src'), 'no fetch');
    assert.match(csp(html), /script-src 'nonce-N0NCE' 'wasm-unsafe-eval' https:\/\/csp.test;/, 'the image addon decodes sixel in WebAssembly');
  });

  it("of the twk widget: the webview module alone, told where the widget's files and xterm.js's are, and allowed the fetch of the wasm", () => {
    const html = page('twk');
    assert.deepEqual(scripts(html), ['https://res.test/out/media/webview/main.js']);
    const body = /<body([^>]*)>/.exec(html)?.[1] ?? '';
    const attribute = (name: string) => new RegExp(` ${name}="([^"]*)"`).exec(body)?.[1];
    assert.equal(attribute('data-terminal'), 'twk');
    assert.equal(attribute('data-ambiguous-width'), '1');
    assert.equal(new RegExp(' data-ambiguous-width="([^"]*)"').exec(page('twk', 2))?.[1], '2', 'the setting, fixed when the terminal is made');
    assert.equal(attribute('data-screen-reader'), 'false');
    assert.equal(new RegExp(' data-screen-reader="([^"]*)"').exec(page('twk', 1, true))?.[1], 'true', 'editor.accessibilitySupport on');
    assert.equal(attribute('data-twk-loader'), 'https://res.test/out/media/terminal/terminal.mjs');
    assert.equal(attribute('data-twk-wasm'), 'https://res.test/out/media/terminal/terminal.wasm');
    // the attribute is escaped HTML; its text is the JSON list the module loads on a fall back
    const fallback = (attribute('data-xterm-scripts') ?? '').replace(/&#(\d+);/g, (_, c: string) => String.fromCharCode(Number(c)));
    assert.deepEqual(JSON.parse(fallback), [
      'https://res.test/node_modules/@xterm/xterm/lib/xterm.js',
      'https://res.test/node_modules/@xterm/addon-fit/lib/addon-fit.js',
      'https://res.test/node_modules/@xterm/addon-image/lib/addon-image.js',
    ]);
    assert.match(csp(html), /connect-src https:\/\/csp.test;/, 'compileStreaming fetches the wasm');
    assert.match(csp(html), /script-src 'nonce-N0NCE' 'wasm-unsafe-eval' https:\/\/csp.test;/, 'WebAssembly.instantiate of the wasm');
    assert.match(csp(html), /^default-src 'none';/);
  });
});
