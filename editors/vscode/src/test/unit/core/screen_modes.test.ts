// What a view that comes back empty is told the app had set (core/screen_modes.ts).
import * as assert from 'node:assert/strict';

import { ScreenModes } from '../../../core/screen_modes';

const feed = (m: ScreenModes, text: string) => m.feed(Buffer.from(text, 'latin1'));

describe('ScreenModes', () => {
  it('says nothing of an app that set nothing, and of text and other sequences', () => {
    const m = new ScreenModes();
    feed(m, 'plain \x1b[31mred\x1b[0m \x1b]0;title\x07 \x1b[2J\x1b[?2026h\x1b[?2026l');
    assert.equal(m.replay(), '');
  });

  it('the alternate screen first, then the modes set on it', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?1049h\x1b[?25l\x1b[?1000;1006h\x1b[?2004h');
    assert.equal(m.replay(), '\x1b[?1049h\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[?2004h');
  });

  it('a mode set and reset is not told; the alternate screen left is not told', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?1049h\x1b[?1000h\x1b[?1000l\x1b[?1049l\x1b[?25l\x1b[?25h');
    assert.equal(m.replay(), '');
  });

  it('the older alternate screen modes, 47 and 1047, count too', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?47h');
    assert.equal(m.replay(), '\x1b[?1049h');
    feed(m, '\x1b[?1047l');
    assert.equal(m.replay(), '');
  });

  it('a sequence cut between two reads, at each byte', () => {
    const text = '\x1b[?1049h\x1b[?2004h';
    for (let cut = 1; cut < text.length; cut++) {
      const m = new ScreenModes();
      feed(m, text.slice(0, cut));
      feed(m, text.slice(cut));
      assert.equal(m.replay(), '\x1b[?1049h\x1b[?2004h', `cut at ${cut}`);
    }
  });

  it('the kitty keyboard flags, a stack for each screen', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[>1u\x1b[?1049h\x1b[>5u\x1b[>9u\x1b[<u');
    assert.equal(m.replay(), '\x1b[>1u\x1b[?1049h\x1b[>5u');
    feed(m, '\x1b[<u\x1b[?1049l');
    assert.equal(m.replay(), '\x1b[>1u');
    feed(m, '\x1b[=3;1u');
    assert.equal(m.replay(), '\x1b[>3u');
  });

  it('a hard reset forgets all of it', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?1049h\x1b[?1000h\x1b[>1u\x1bc');
    assert.equal(m.replay(), '');
  });

  it("a soft reset (DECSTR) puts back the modes it resets, as twk's emulator does: cursor shown, wrap, cursor keys, keypad; not the screen, mouse, paste or kitty flags", () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[?1h\x1b[?66h\x1b[?1000h\x1b[?2004h\x1b[>1u');
    feed(m, '\x1b[!p');
    assert.equal(m.replay(), '\x1b[?1049h\x1b[>1u\x1b[?1000h\x1b[?2004h');
  });

  it('a soft reset with a parameter counts; one cut between reads too; other sequences ending in p do not', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?25l\x1b[?7l');
    feed(m, '\x1b[0!p');
    assert.equal(m.replay(), '');
    feed(m, '\x1b[?25l\x1b[?1h\x1b[');
    feed(m, '!');
    feed(m, 'p');
    assert.equal(m.replay(), '');
    feed(m, '\x1b[?25l\x1b[1p\x1b[?2p\x1b[!q\x1b[1$p');
    assert.equal(m.replay(), '\x1b[?25l');
  });

  it('something cut and never finished is dropped, not kept for ever', () => {
    const m = new ScreenModes();
    feed(m, '\x1b[?' + '1;'.repeat(100));
    feed(m, '\x1b[?1049h');
    assert.equal(m.replay(), '\x1b[?1049h');
  });
});
