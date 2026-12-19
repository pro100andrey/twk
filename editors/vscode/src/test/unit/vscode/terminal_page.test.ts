// The webview's page for a twk terminal (vscode/terminal_page.ts): what it
// loads, and the content security policy the widget's
// WebAssembly needs.
import * as assert from 'node:assert/strict';

import { terminalPage } from '../../../vscode/terminal_page';

const page = (ambiguousWidth: 1 | 2 = 1, screenReader?: boolean) =>
  terminalPage({ cspSource: 'https://csp.test', uri: (...p) => `https://res.test/${p.join('/')}`, nonce: 'N0NCE', ambiguousWidth, screenReader });
const csp = (html: string) => /http-equiv="Content-Security-Policy" content="([^"]*)"/.exec(html)?.[1] ?? '';
const scripts = (html: string) => [...html.matchAll(/<script [^>]*src="([^"]*)"/g)].map((m) => m[1]);

describe('the terminal page', () => {
  it("is the webview module alone, told where the widget's files are, and allowed the fetch of the wasm", () => {
    const html = page();
    assert.deepEqual(scripts(html), ['https://res.test/out/media/webview/main.js']);
    const body = /<body([^>]*)>/.exec(html)?.[1] ?? '';
    const attribute = (name: string) => new RegExp(` ${name}="([^"]*)"`).exec(body)?.[1];
    assert.equal(attribute('data-ambiguous-width'), '1');
    assert.equal(new RegExp(' data-ambiguous-width="([^"]*)"').exec(page(2))?.[1], '2', 'the setting, fixed when the terminal is made');
    assert.equal(attribute('data-screen-reader'), 'false');
    assert.equal(new RegExp(' data-screen-reader="([^"]*)"').exec(page(1, true))?.[1], 'true', 'editor.accessibilitySupport on');
    assert.equal(attribute('data-twk-loader'), 'https://res.test/out/media/terminal/terminal.mjs');
    assert.equal(attribute('data-twk-wasm'), 'https://res.test/out/media/terminal/terminal.wasm');
    assert.ok(!html.includes('xterm'), 'nothing of xterm.js');
    assert.match(csp(html), /connect-src https:\/\/csp.test;/, 'compileStreaming fetches the wasm');
    assert.match(csp(html), /script-src 'nonce-N0NCE' 'wasm-unsafe-eval' https:\/\/csp.test;/, 'WebAssembly.instantiate of the wasm');
    assert.match(csp(html), /^default-src 'none';/);
  });
});
