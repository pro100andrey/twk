// The extension's half of the shared key golden: packages/twk_web/test/
// terminal/keys.golden.json, written from this side's own encodeKey
// (core/kitty_keyboard.ts) and clipboardAction (webview/clipboard_keys.ts)
// over a list of keys, which twk_web's key_table_test.dart holds the widget's
// key table to: what the extension sends for a key under kitty's flags, the
// widget sends the same. A change to either side that the other does not
// follow fails here or there.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import { KeyPress, encodeKey } from '../../../core/kitty_keyboard';
import { ClipboardKey, clipboardAction } from '../../../webview/clipboard_keys';

/** From out/test/unit/webview, where this runs compiled, to the repository's root. */
const goldenPath = path.resolve(__dirname, '../../../../../../packages/twk_web/test/terminal/keys.golden.json');

interface Vector {
  readonly name: string;
  readonly flags: number;
  readonly key: KeyPress;
  /** What the kitty encoder sends; null where the extension leaves the key to xterm.js. */
  readonly expected: string | null;
  /** What the widget sends where the extension leaves it. */
  readonly legacy?: string;
}

interface ClipboardVector {
  readonly mac: boolean;
  readonly key: ClipboardKey;
  readonly action: 'copy' | 'paste' | null;
}

const golden = JSON.parse(fs.readFileSync(goldenPath, 'utf8')) as { keys: Vector[]; clipboard: ClipboardVector[] };

describe('the key golden shared with the Dart widget', () => {
  it('holds the vectors of the extension, and enough of them', () => {
    assert.ok(golden.keys.length > 200, `${golden.keys.length} keys`);
    assert.ok(golden.keys.filter((k) => k.expected !== null).length > 150);
    assert.ok(golden.clipboard.length > 100, `${golden.clipboard.length} clipboard cases`);
  });

  describe('the kitty encoding of each key', () => {
    for (const v of golden.keys) {
      it(`${v.name} under flags ${v.flags}`, () => {
        // undefined is what the encoder says for a key it leaves to xterm.js
        assert.equal(encodeKey(v.key, v.flags) ?? null, v.expected);
        if (v.expected === null) {
          assert.equal(typeof v.legacy === 'string' || v.legacy === undefined, true);
        }
      });
    }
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
