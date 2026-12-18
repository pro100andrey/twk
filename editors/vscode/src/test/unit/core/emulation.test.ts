// What the webview makes of what an app writes (core/emulation.ts): the
// answers it gives, and the requests it parses.
import * as assert from 'node:assert/strict';

import { answersOf, presetNamed } from '../../../core/capabilities';
import {
  cellSizeReply,
  clipboardOf,
  isColorQuery,
  fileLinkOf,
  isSafeLink,
  modeReply,
  cwdOf,
  localPathOf,
  titleOf,
  notificationOf,
  pointerOf,
  progressOf,
  progressText,
  versionReply,
} from '../../../core/emulation';

const xterm = answersOf(presetNamed('xterm.js').capabilities);
const none = answersOf(presetNamed('no answers').capabilities);

describe("the webview's emulation", () => {
  it('answers DECRQM of a denied mode "not recognised", leaves the rest to xterm.js', () => {
    assert.equal(modeReply(2026, xterm), undefined);
    assert.equal(modeReply(2026, none), '\x1b[?2026;0$y');
    assert.equal(modeReply(69, none), '\x1b[?69;0$y');
    assert.equal(modeReply(1049, none), undefined, 'no capability of it');
  });

  it("answers XTVERSION with its name, a cell's size in whole pixels, each only where it answers", () => {
    assert.equal(versionReply(xterm), '\x1bP>|twk-vscode(0.1.0)\x1b\\');
    assert.equal(versionReply(none), undefined);
    assert.equal(cellSizeReply(xterm, { width: 8.6, height: 17.2 }), '\x1b[6;17;9t');
    assert.equal(cellSizeReply(xterm, undefined), undefined, 'not known');
    assert.equal(cellSizeReply(xterm, { width: 0, height: 17 }), undefined, 'not laid out');
    assert.equal(cellSizeReply(none, { width: 8, height: 17 }), undefined);
  });

  it('tells a colour query from a colour set', () => {
    assert.ok(isColorQuery('?'));
    assert.ok(isColorQuery('0;?;1;?'));
    assert.equal(isColorQuery('rgb:00/00/00'), false);
    assert.equal(isColorQuery('1;rgb:ff/00/00'), false);
  });

  it("parses an app's notification, progress, clipboard and pointer shape as twk writes them", () => {
    assert.deepEqual(notificationOf('notify;Build;done, 3 tests'), { type: 'notify', title: 'Build', body: 'done, 3 tests' });
    assert.deepEqual(notificationOf('notify;Only'), { type: 'notify', title: 'Only', body: '' });
    assert.equal(notificationOf('preexec'), undefined);
    assert.deepEqual(progressOf('4;1;40'), { type: 'progress', state: 1, percent: 40 });
    assert.deepEqual(progressOf('4;3'), { type: 'progress', state: 3, percent: null });
    assert.deepEqual(progressOf('4;0;50'), { type: 'progress', state: 0, percent: null }, 'none takes no percent');
    assert.deepEqual(progressOf('4;2;250'), { type: 'progress', state: 2, percent: 100 });
    assert.equal(progressOf('Build done'), undefined, "iTerm2's OSC 9 notification");
    assert.equal(progressOf('4;7'), undefined);
    assert.deepEqual(clipboardOf(`c;${Buffer.from('héllo').toString('base64')}`), { type: 'clipboard', text: 'héllo' });
    assert.deepEqual(clipboardOf('c;'), { type: 'clipboard', text: '' });
    assert.equal(clipboardOf('c;?'), undefined, 'a query: never read');
    assert.equal(clipboardOf('c;not base64!'), undefined);
    assert.equal(clipboardOf(`c;${Buffer.from([0xff, 0xfe]).toString('base64')}`), undefined, 'no UTF-8');
    assert.equal(clipboardOf('nothing'), undefined);
    assert.equal(pointerOf('pointer'), 'pointer');
    assert.equal(pointerOf('zoom-in'), 'zoom-in');
    assert.equal(pointerOf(''), null);
    assert.equal(pointerOf('url(x)'), undefined);
  });

  it('opens links to the web and mail only', () => {
    for (const ok of ['https://dart.dev', 'http://localhost:8080/x', 'mailto:a@b.c', 'HTTPS://X']) {
      assert.ok(isSafeLink(ok), ok);
    }
    for (const no of ['command:workbench.action.quit', 'file:///etc/passwd', 'vscode://x', 'javascript:alert(1)', ' https://x']) {
      assert.equal(isSafeLink(no), false, no);
    }
  });

  it('reads a file: link of this machine and its place', () => {
    assert.deepEqual(fileLinkOf('file:///a/b.dart'), { path: '/a/b.dart', line: 1, column: 1 });
    assert.deepEqual(fileLinkOf('file://localhost/a/b%20c.dart#L12'), { path: '/a/b c.dart', line: 12, column: 1 });
    assert.deepEqual(fileLinkOf('file:///a/b.dart#L12C3'), { path: '/a/b.dart', line: 12, column: 3 });
    assert.deepEqual(fileLinkOf('file:///a/b.dart#7:2'), { path: '/a/b.dart', line: 7, column: 2 });
    assert.deepEqual(fileLinkOf('file:///C:/a/b.dart'), { path: 'C:/a/b.dart', line: 1, column: 1 });
    for (const no of ['file://host/a', 'file:a/b', 'https://x/a', 'file:///a%00b', 'file:///a%zz', 'file:///a#nonsense', 'vscode://file/a']) {
      assert.equal(fileLinkOf(no), undefined, no);
    }
  });

  it("says an app's progress in the status bar by its state", () => {
    assert.equal(progressText('a.dart', 1, 40), '$(loading~spin) a.dart 40%');
    assert.equal(progressText('a.dart', 3, null), '$(loading~spin) a.dart');
    assert.equal(progressText('a.dart', 2, 10), '$(error) a.dart 10%');
    assert.equal(progressText('a.dart', 4, null), '$(debug-pause) a.dart');
    assert.equal(progressText('a.dart', 0, null), undefined);
  });

  it("takes an OSC 0 or 2 title as the app's, without control characters, cut at 200 characters", () => {
    assert.deepEqual(titleOf('My app'), { type: 'title', title: 'My app' });
    assert.deepEqual(titleOf('a\x01b\x7fc\u0085d\ne'), { type: 'title', title: 'abcde' });
    assert.deepEqual(titleOf(''), { type: 'title', title: '' }, 'an empty one takes the app\'s title away');
    assert.equal(titleOf('x'.repeat(500)).type === 'title' && (titleOf('x'.repeat(500)) as { title: string }).title.length, 200);
  });

  it("takes an OSC 7 working directory only as a file: URI", () => {
    assert.deepEqual(cwdOf('file://host/home/a%20b'), { type: 'cwd', uri: 'file://host/home/a%20b' });
    assert.deepEqual(cwdOf('file:///tmp'), { type: 'cwd', uri: 'file:///tmp' });
    assert.equal(cwdOf('http://x/y'), undefined);
    assert.equal(cwdOf('/home/a'), undefined);
    assert.equal(cwdOf('file:///a\x07b'), undefined, 'a control character');
    assert.equal(cwdOf('file:///' + 'a'.repeat(5000)), undefined, 'too long');
  });

  it("reads the path of an OSC 7 URI of this machine: no host, localhost or the machine's own name", () => {
    assert.equal(localPathOf('file:///home/a%20b', 'me'), '/home/a b');
    assert.equal(localPathOf('file://localhost/home/a', 'me'), '/home/a');
    assert.equal(localPathOf('file://me/home/a', 'me'), '/home/a');
    assert.equal(localPathOf('file://ME/home/a', 'me'), '/home/a', 'host names are not case sensitive');
    assert.equal(localPathOf('file://other/home/a', 'me'), undefined);
    assert.equal(localPathOf('file:///a%zz', 'me'), undefined, 'a bad escape');
    assert.equal(localPathOf('file:///a%00b', 'me'), undefined, 'a NUL');
  });
});
