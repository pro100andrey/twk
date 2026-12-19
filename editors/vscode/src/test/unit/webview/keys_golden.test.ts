// The extension's half of the shared key golden: packages/twk_web/test/
// terminal/keys.golden.json, whose `clipboard` vectors this holds
// clipboardAction (webview/clipboard_keys.ts) to, and twk_web's
// key_table_test.dart holds the widget's table to: which keys copy and paste
// is decided the same on both sides. A change to either side that the other
// does not follow fails here or there. Its `keys` vectors, the kitty
// encoding of each key, were written from the extension's own encoder, which
// went with xterm.js; they are the Dart widget's alone now.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import { ClipboardKey, clipboardAction } from '../../../webview/clipboard_keys';

/** From out/test/unit/webview, where this runs compiled, to the repository's root. */
const goldenPath = path.resolve(__dirname, '../../../../../../packages/twk_web/test/terminal/keys.golden.json');

interface ClipboardVector {
  readonly mac: boolean;
  readonly key: ClipboardKey;
  readonly action: 'copy' | 'paste' | null;
}

const golden = JSON.parse(fs.readFileSync(goldenPath, 'utf8')) as { clipboard: ClipboardVector[] };

describe('the key golden shared with the Dart widget', () => {
  it('holds enough clipboard vectors', () => {
    assert.ok(golden.clipboard.length > 100, `${golden.clipboard.length} clipboard cases`);
  });

  describe('the clipboard keys', () => {
    for (const [i, v] of golden.clipboard.entries()) {
      const k = v.key;
      it(`#${i} ${v.mac ? 'mac ' : ''}${k.code}${k.ctrl ? ' ctrl' : ''}${k.alt ? ' alt' : ''}${k.shift ? ' shift' : ''}${k.meta ? ' meta' : ''}`, () => {
        assert.equal(clipboardAction(k, v.mac) ?? null, v.action);
      });
    }
  });
});
