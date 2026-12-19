// The modes a reloaded webview is told again (core/screen_modes.ts) on the
// twk emulator without a page (headless.ts): DEC 2031 replayed is not a
// change of the colour scheme, so the app gets no report it did not ask for.
import * as assert from 'node:assert/strict';

import { answersOf, presetNamed } from '../../../core/capabilities';
import { ScreenModes } from '../../../core/screen_modes';
import { headlessTerminal, loadHeadless } from '../headless';

describe('DEC 2031 replayed to a new view', () => {
  before(loadHeadless);

  it('sends no report of the scheme; the next change of it is told, once', () => {
    const modes = new ScreenModes();
    modes.feed(Buffer.from('\x1b[?2031h'));
    const term = headlessTerminal(80, 24);
    let sent = '';
    term.onInput((data) => (sent += data));
    term.configure(answersOf(presetNamed('twk').capabilities));
    // the page is made with the theme's scheme, then told the modes
    term.setColorScheme('light');
    term.write(Buffer.from(modes.replay(), 'latin1'));
    assert.equal(sent, '', 'nothing the app did not ask for');
    term.setColorScheme('dark');
    assert.equal(sent, '\x1b[?997;1n');
  });
});
