// The page's font change and the notice of a terminal that did not start
// (webview/font.ts).
import * as assert from 'node:assert/strict';

import { fontChanged, startFailure } from '../../../webview/font';

describe('fontChanged', () => {
  it('sets the font and then lays the grid out again: a new size is new columns and lines, and no resize event says so', () => {
    const calls: string[] = [];
    const font = { family: "'Fira Code'", size: 15, lineHeight: 1.5, letterSpacing: 1, weight: 300, boldWeight: 800 };
    fontChanged({ setFont: (f) => calls.push(`font ${JSON.stringify(f)}`) }, font, () => calls.push('layout'));
    assert.deepEqual(calls, [`font ${JSON.stringify(font)}`, 'layout']);
  });
});

describe('startFailure', () => {
  it('says why the widget could not be made, from an Error or from what else was thrown', () => {
    assert.equal(startFailure(new Error('WebAssembly.compileStreaming(): expected magic word 00 61 73 6d')), 'The twk terminal could not start (WebAssembly.compileStreaming(): expected magic word 00 61 73 6d).');
    assert.equal(startFailure('no WasmGC'), 'The twk terminal could not start (no WasmGC).');
  });
});
