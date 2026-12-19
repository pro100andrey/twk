// What the extension makes of what an app asks of the editor
// (core/emulation.ts).
import * as assert from 'node:assert/strict';

import { fileLinkOf, isSafeLink, cwdOf, localPathOf, titleOf, progressText } from '../../../core/emulation';

describe("the extension's reading of an app's requests", () => {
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
