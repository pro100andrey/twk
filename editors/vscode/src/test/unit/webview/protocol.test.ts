// The checks of the messages between the extension and the webview.
import * as assert from 'node:assert/strict';

import { answersOf, presetNamed } from '../../../core/capabilities';
import { isFromLog, isToLog } from '../../../webview/log_protocol';
import { isFromWebview, isToWebview } from '../../../webview/protocol';

describe('the webview protocol', () => {
  it("takes the webview's messages", () => {
    for (const m of [
      { type: 'ready', columns: 80, lines: 24 },
      { type: 'resize', columns: 1, lines: 1 },
      { type: 'input', data: 'q', binary: false },
      { type: 'written', id: 3 },
      { type: 'snapshot', id: 4, buffer: 'alternate', rows: ['a', ''] },
      { type: 'snapshot', id: 4, buffer: 'alternate', rows: ['a', ''], backgrounds: [' #', ''] },
      { type: 'request', request: { type: 'notify', title: 't', body: '' } },
      { type: 'request', request: { type: 'progress', state: 1, percent: 40 } },
      { type: 'request', request: { type: 'progress', state: 3, percent: null } },
      { type: 'request', request: { type: 'clipboard', text: 'x' } },
      { type: 'request', request: { type: 'openLink', uri: 'https://dart.dev' } },
      { type: 'request', request: { type: 'openFile', path: 'lib/a.dart', line: 3, column: 1 } },
      { type: 'request', request: { type: 'openFile', path: 'package:app/a.dart', line: 12, column: 5 } },
      { type: 'request', request: { type: 'title', title: 'My app' } },
      { type: 'request', request: { type: 'title', title: '' } },
      { type: 'request', request: { type: 'cwd', uri: 'file:///home/a' } },
      { type: 'picked', cell: { x: 0, y: 3, cursorY: 7 } },
      { type: 'picked', cell: { x: 0, y: 3, cursorY: -2 } },
      { type: 'picked', cell: null },
      { type: 'control', control: 'toggle' },
      { type: 'control', control: 'restart' },
      { type: 'control', control: 'test' },
      { type: 'control', control: 'input' },
      { type: 'control', control: 'nextMarker' },
      { type: 'control', control: 'previousMarker' },
      { type: 'marker', marker: 2 },
      { type: 'paste' },
      { type: 'failed', message: 'The twk terminal could not start (no wasm).' },
    ]) {
      assert.ok(isFromWebview(m), JSON.stringify(m));
    }
  });

  it('refuses a title that is no text and a working directory that is no file: URI', () => {
    for (const request of [{ type: 'title', title: 3 }, { type: 'title' }, { type: 'cwd', uri: 'http://x' }, { type: 'cwd', uri: 3 }, { type: 'cwd' }]) {
      assert.ok(!isFromWebview({ type: 'request', request }), JSON.stringify(request));
    }
  });

  it('refuses an openFile without a path or a place', () => {
    const file = (r: object) => ({ type: 'request', request: { type: 'openFile', path: 'lib/a.dart', line: 1, column: 1, ...r } });
    for (const m of [file({ path: '' }), file({ path: 3 }), file({ path: 'a\0b' }), file({ path: 'x'.repeat(5000) }), file({ line: 0 }), file({ column: 0 }), file({ line: 1.5 }), file({ column: '2' }), file({ line: undefined })]) {
      assert.ok(!isFromWebview(m), JSON.stringify(m));
    }
  });

  it('refuses anything else from it', () => {
    for (const m of [
      undefined,
      null,
      'ready',
      {},
      { type: 'ready', columns: '80', lines: 24 },
      { type: 'resize', columns: -1, lines: 24 },
      { type: 'input', data: 7, binary: false },
      { type: 'input', data: 'q' },
      { type: 'written', id: 1.5 },
      { type: 'snapshot', id: 1, buffer: 'other', rows: [] },
      { type: 'snapshot', id: 1, buffer: 'normal', rows: [1] },
      { type: 'snapshot', id: 1, buffer: 'normal', rows: [], backgrounds: [1] },
      { type: 'output', id: 1, data: new Uint8Array() },
      { type: 'request', request: { type: 'notify', title: 't' } },
      { type: 'request', request: { type: 'progress', state: 5, percent: null } },
      { type: 'request', request: { type: 'progress', state: 1, percent: 101 } },
      { type: 'request', request: { type: 'clipboard', text: 1 } },
      { type: 'request', request: { type: 'run', command: 'x' } },
      { type: 'request' },
      { type: 'picked' },
      { type: 'picked', cell: { x: -1, y: 0 } },
      { type: 'picked', cell: { x: 1 } },
      { type: 'picked', cell: { x: 0, y: 3 } },
      { type: 'picked', cell: { x: 0, y: 3, cursorY: 1.5 } },
      { type: 'control', control: 'eject' },
      { type: 'control' },
      { type: 'marker', marker: 0 },
      { type: 'marker', marker: 1.5 },
      { type: 'marker' },
      { type: 'failed' },
      { type: 'failed', message: 7 },
    ]) {
      assert.equal(isFromWebview(m), false, JSON.stringify(m));
    }
  });

  it("takes the extension's messages, and refuses anything else", () => {
    assert.ok(isToWebview({ type: 'output', id: 1, data: new Uint8Array([65]) }));
    assert.ok(isToWebview({ type: 'size', columns: null, lines: null }));
    assert.ok(isToWebview({ type: 'size', columns: 80, lines: 24 }));
    assert.ok(isToWebview({ type: 'snapshot', id: 2 }));
    assert.ok(isToWebview({ type: 'focus' }));
    assert.ok(isToWebview({ type: 'paste', text: 'a\nb' }));
    assert.equal(isToWebview({ type: 'paste' }), false);
    assert.equal(isToWebview({ type: 'paste', text: 3 }), false);
    assert.ok(isToWebview({ type: 'pick', on: true }));
    assert.equal(isToWebview({ type: 'pick', on: 'yes' }), false);
    for (const tool of ['golden', 'inspector', 'diff']) {
      assert.ok(isToWebview({ type: 'tool', tool }), tool);
    }
    assert.equal(isToWebview({ type: 'tool', tool: 'bell' }), false);
    assert.equal(isToWebview({ type: 'tool' }), false);
    assert.ok(isToWebview({ type: 'player', state: null }));
    assert.ok(isToWebview({ type: 'player', state: { playing: true, frame: 0, frames: 3, time: 0, duration: 1.5 } }));
    assert.equal(isToWebview({ type: 'player', state: { playing: true, frame: 0, frames: 3, time: -1, duration: 1.5 } }), false);
    assert.equal(isToWebview({ type: 'player', state: { playing: 'yes', frame: 0, frames: 3, time: 0, duration: 1 } }), false);
    const marked = { playing: true, frame: 0, frames: 3, time: 0, duration: 1.5, markers: [{ label: 'a', time: 0.5 }], marker: 1 };
    assert.ok(isToWebview({ type: 'player', state: marked }));
    assert.equal(isToWebview({ type: 'player', state: { ...marked, marker: 2 } }), false);
    assert.equal(isToWebview({ type: 'player', state: { ...marked, marker: undefined } }), false);
    assert.equal(isToWebview({ type: 'player', state: { ...marked, markers: [{ label: 1, time: 0 }] } }), false);
    assert.equal(isToWebview({ type: 'player' }), false);
    assert.equal(isToWebview({ type: 'output', id: 1, data: [65] }), false);
    assert.equal(isToWebview({ type: 'size', columns: 'x', lines: null }), false);
    assert.equal(isToWebview({ type: 'ready', columns: 80, lines: 24 }), false);
    const font = { type: 'font', family: "'Fira Code', monospace", size: 13, lineHeight: 1.2, letterSpacing: 1, weight: 300, boldWeight: 800 };
    assert.ok(isToWebview(font));
    const { lineHeight, letterSpacing, weight, boldWeight, ...bare } = font;
    assert.equal(isToWebview(bare), false, 'every number is there');
    for (const wrong of [
      { family: '' },
      { size: 0 },
      { size: NaN },
      { size: '13' },
      { family: undefined },
      { lineHeight: 0 },
      { lineHeight: '1' },
      { letterSpacing: -1 },
      { letterSpacing: NaN },
      { weight: 0 },
      { weight: 1001 },
      { boldWeight: 'bold' },
    ]) {
      assert.equal(isToWebview({ ...font, ...wrong }), false, JSON.stringify(wrong));
    }
    for (const p of ['xterm.js', 'twk', 'sixel images', 'no answers', 'bare']) {
      assert.ok(isToWebview({ type: 'answers', answers: answersOf(presetNamed(p).capabilities) }), p);
    }
    const answers = answersOf(presetNamed('twk').capabilities);
    for (const wrong of [
      { ...answers, deny: ['everything'] },
      { ...answers, graphics: 'regis' },
      { ...answers, version: 7 },
      { ...answers, links: 'yes' },
      { ...answers, ambiguousWidth: 3 },
      { ...answers, ambiguousWidth: undefined },
      { deny: [] },
    ]) {
      assert.equal(isToWebview({ type: 'answers', answers: wrong }), false, JSON.stringify(wrong));
    }
  });

  it("the sequence log's messages, each way, and nothing else", () => {
    const entry = { id: 0, time: 1, direction: 'out', kind: 'frame', name: 'frame 1', raw: '9 bytes', bytes: 9, children: [{ id: 1, time: 1, direction: 'out', kind: 'csi', name: 'CUP', raw: 'ESC [H', bytes: 3 }] };
    assert.ok(isToLog({ type: 'reset', title: 't', entries: [entry] }));
    assert.ok(isToLog({ type: 'entries', entries: [] }));
    assert.ok(isToLog({ type: 'ended' }));
    for (const wrong of [
      { ...entry, direction: 'up' },
      { ...entry, kind: 'other' },
      { ...entry, time: -1 },
      { ...entry, children: [{ id: 'x' }] },
      { ...entry, name: 1 },
    ]) {
      assert.equal(isToLog({ type: 'entries', entries: [wrong] }), false, JSON.stringify(wrong));
    }
    assert.equal(isToLog({ type: 'reset', entries: [] }), false);
    assert.equal(isToLog({ type: 'ready' }), false);
    assert.ok(isFromLog({ type: 'ready' }));
    assert.ok(isFromLog({ type: 'clear' }));
    assert.ok(isFromLog({ type: 'shown', rows: 3, held: 0, last: ['a'] }));
    assert.equal(isFromLog({ type: 'shown', rows: 3, held: 0, last: [1] }), false);
    assert.ok(isFromLog({ type: 'save' }));
    const filter = { out: true, in: false, note: true, text: true, word: 'cup' };
    assert.ok(isFromLog({ type: 'shown', rows: 3, held: 0, last: [], filter }));
    assert.equal(isFromLog({ type: 'shown', rows: 3, held: 0, last: [], filter: { ...filter, word: 1 } }), false);
    assert.equal(isFromLog({ type: 'shown', rows: 3, held: 0, last: [], filter: 'all' }), false);
    assert.equal(isFromLog({ type: 'entries', entries: [] }), false);
    assert.equal(isFromLog(null), false);
  });
});
