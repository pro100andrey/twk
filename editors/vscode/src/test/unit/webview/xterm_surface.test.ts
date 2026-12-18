// What only the xterm.js adapter (webview/xterm_surface.ts) does: its
// terminal's options, the theme and the key handler it hangs on it, the
// image addon, the page's elements it measures. Over @xterm/headless with
// the page-only members stubbed (headless_library.ts); the port's contract
// is surface_contract.test.ts's.
import * as assert from 'node:assert/strict';

import * as fs from 'node:fs';
import * as path from 'node:path';

import { answersOf, presetNamed } from '../../../core/capabilities';
import { screenFileOf, writeScreenFile } from '../../../core/screen_file';
import { XtermSurface } from '../../../webview/xterm_surface';
import { Headless, StubTerminal, headlessLibrary } from './headless_library';

const options = { fontFamily: 'Fira', fontSize: 13, theme: { background: '#101010' } };

/** A page element that is as big as it is told, and keeps its cursor. */
function element(width = 0, height = 0, left = 0, top = 0) {
  return { style: { cursor: '' }, clientWidth: width, clientHeight: height, getBoundingClientRect: () => ({ left, top, width, height }) };
}

function keyEvent(init: Partial<KeyboardEvent>): KeyboardEvent & { prevented: number } {
  const e = {
    key: 'a',
    code: 'KeyA',
    type: 'keydown',
    ctrlKey: false,
    altKey: false,
    shiftKey: false,
    metaKey: false,
    repeat: false,
    location: 0,
    isComposing: false,
    prevented: 0,
    preventDefault() {
      this.prevented++;
    },
    getModifierState: () => false,
    ...init,
  };
  return e as unknown as KeyboardEvent & { prevented: number };
}

describe('the xterm.js surface', () => {
  let headless: Headless;
  let surface: XtermSurface;
  let term: StubTerminal;
  const input: [string, boolean][] = [];

  beforeEach(() => {
    headless = headlessLibrary();
    surface = new XtermSurface(options, headless.library);
    term = headless.terminals[0];
    input.length = 0;
    surface.onInput((data, binary) => input.push([data, binary]));
  });

  afterEach(() => surface.dispose());

  it('makes its terminal with the font and theme it is given, and takes a theme it is given later', () => {
    assert.equal(term.given.fontFamily, 'Fira');
    assert.equal(term.given.fontSize, 13);
    assert.deepEqual(term.given.theme, { background: '#101010' });
    surface.setTheme({ background: '#fafafa', red: '#ff0000' });
    assert.deepEqual(term.options.theme, { background: '#fafafa', red: '#ff0000' });
  });

  it('has no colour scheme reports to make: xterm.js has no mode 2031, so the kind changes nothing', () => {
    surface.setColorScheme('light');
    assert.deepEqual(term.options.theme, { background: '#101010' });
  });

  it('is a terminal with no keys, no blinking and no scrollback where it is read-only', () => {
    assert.equal(term.given.disableStdin, undefined);
    const readOnly = new XtermSurface({ ...options, readOnly: true }, headless.library);
    const given = headless.terminals[1].given;
    assert.equal(given.disableStdin, true);
    assert.equal(given.cursorBlink, false);
    assert.equal(given.scrollback, 0);
    readOnly.dispose();
  });

  it('is made by the page of a read-only surface, which loads xterm.js and no addon: neither is read before it is used', () => {
    const scope = globalThis as unknown as Record<string, unknown>;
    scope.Terminal = headless.library.Terminal;
    try {
      const page = new XtermSurface({ ...options, readOnly: true });
      assert.equal(headless.terminals.length, 2, 'the page library made its terminal');
      page.dispose();
    } finally {
      delete scope.Terminal;
    }
  });

  it('fits through the fit addon, and takes a fit that cannot be made yet', () => {
    surface.fit();
    assert.equal(headless.fits, 1);
  });

  it('sends the binary input of xterm.js as binary', () => {
    term.input('\xff', true);
    assert.deepEqual(input, [['\xff', true]]);
  });

  it('measures the screen element of the page it was opened in, and answers a cell size from it', async () => {
    const screen = element(200, 100, 5, 7);
    surface.open({ querySelector: (q: string) => (q === '.xterm-screen' ? screen : null) } as unknown as HTMLElement);
    assert.equal(term.opened !== undefined, true);
    surface.resize(20, 5);
    assert.deepEqual(surface.cellGeometry(), { left: 5, top: 7, width: 200, height: 100, columns: 20, lines: 5 });
    surface.configure(answersOf(presetNamed('xterm.js').capabilities));
    await new Promise<void>((r) => surface.write('\x1b[16t', r));
    assert.deepEqual(input, [['\x1b[6;20;10t', false]]);
  });

  it("takes a cell's size from the screen's bounding box, as the geometry does, not from its layout size", async () => {
    const screen = { ...element(200, 100), clientWidth: 100, clientHeight: 50 };
    surface.open({ querySelector: () => screen } as unknown as HTMLElement);
    surface.resize(20, 5);
    surface.configure(answersOf(presetNamed('xterm.js').capabilities));
    await new Promise<void>((r) => surface.write('\x1b[16t', r));
    assert.deepEqual(input, [['\x1b[6;20;10t', false]]);
  });

  it('has no geometry before it is opened', () => {
    assert.equal(surface.cellGeometry(), undefined);
  });

  it("sets the pointer's shape on the terminal's element and the screen's, and unsets it", () => {
    const screen = element();
    const root = element();
    term.element = root;
    surface.open({ querySelector: () => screen } as unknown as HTMLElement);
    surface.pointerShape('crosshair');
    assert.deepEqual([root.style.cursor, screen.style.cursor], ['crosshair', 'crosshair']);
    surface.pointerShape(null);
    assert.deepEqual([root.style.cursor, screen.style.cursor], ['', '']);
  });

  it("shows the images the answers say, the other protocol's addon replaced and none's dropped", () => {
    const sixel = answersOf(presetNamed('everything').capabilities);
    surface.configure(sixel);
    assert.deepEqual(headless.images.map((i) => i.options), [{ enableSizeReports: false, sixelSupport: true, iipSupport: false }]);
    surface.configure(sixel);
    assert.equal(headless.images.length, 1, 'the same protocol again loads nothing');
    surface.configure({ ...sixel, graphics: 'iterm2' });
    assert.equal(headless.images.length, 2);
    assert.equal(headless.images[0].disposed, true);
    surface.configure({ ...sixel, graphics: 'none' });
    assert.equal(headless.images[1].disposed, true);
  });

  describe('the key handler', () => {
    const kitty = answersOf(presetNamed('everything').capabilities);

    it('encodes the kitty keys of an app with no handler of the page given: the emulation is the surface\'s own', async () => {
      surface.configure(kitty);
      await new Promise<void>((r) => surface.write('\x1b[>1u', r));
      assert.equal(term.keyHandler?.(keyEvent({ key: 'Escape', code: 'Escape' })), false);
      assert.deepEqual(input, [['\x1b[27u', false]]);
    });

    it("takes the page's handler again: the last one is the page's, the kitty keys stay", async () => {
      const first = () => true;
      surface.beforeKey(first);
      surface.beforeKey(() => false);
      assert.equal(term.keyHandler?.(keyEvent({})), true, 'the first handler is replaced');
      surface.configure(kitty);
      await new Promise<void>((r) => surface.write('\x1b[>1u', r));
      assert.equal(term.keyHandler?.(keyEvent({ key: 'Escape', code: 'Escape' })), false);
      assert.deepEqual(input, [['\x1b[27u', false]]);
    });

    it("leaves a key the page took to the page: not xterm.js's, nothing sent", () => {
      surface.beforeKey(() => true);
      assert.equal(term.keyHandler?.(keyEvent({})), false);
      assert.deepEqual(input, []);
    });

    it("leaves a key to xterm.js where the app has no kitty keyboard", () => {
      surface.beforeKey(() => false);
      assert.equal(term.keyHandler?.(keyEvent({})), true);
      assert.deepEqual(input, []);
    });

    it('sends the key the emulation encodes where the app asked for the kitty keyboard, once, and stops the event', async () => {
      surface.beforeKey(() => false);
      surface.configure(kitty);
      await new Promise<void>((r) => surface.write('\x1b[>1u', r));
      const down = keyEvent({ key: 'Escape', code: 'Escape' });
      assert.equal(term.keyHandler?.(down), false);
      assert.deepEqual(input, [['\x1b[27u', false]]);
      assert.equal(down.prevented, 1);
      // its keypress is not sent again, nor stopped
      const press = keyEvent({ key: 'Escape', code: 'Escape', type: 'keypress' });
      assert.equal(term.keyHandler?.(press), false);
      assert.equal(input.length, 1);
      assert.equal(press.prevented, 0);
    });
  });
});

describe('the xterm.js surface: its cells', () => {
  /** From out/test/unit/webview, where this runs compiled, to twk_test's golden. */
  const golden = fs.readFileSync(path.resolve(__dirname, '../../../../../../packages/twk_test/test/screen_file.golden.txt'), 'utf8');
  let surface: XtermSurface;
  const write = (text: string) => new Promise<void>((resolve) => surface.write(text, resolve));

  beforeEach(() => {
    surface = new XtermSurface(options, headlessLibrary().library);
    surface.resize(14, 3);
  });
  afterEach(() => surface.dispose());

  it("writes the file twk_test's own test matches, from a screen drawn by escape sequences: the same golden for the same screen", async () => {
    await write('\x1b[?25l\x1b[1msent:\x1b[0m привет\r\n\x1b[31;48;2;1;2;3m[x]\x1b[39m \x1b[31m界\x1b[0m');
    assert.equal(writeScreenFile(screenFileOf(surface.screenCells())), golden);
  });

  it('says the cursor where it is shown, hides it for DECTCEM and shows it again after a reset', async () => {
    await write('ab\r\nc');
    assert.deepEqual(surface.screenCells().cursor, [1, 1]);
    await write('\x1b[?25l');
    assert.equal(surface.screenCells().cursor, null);
    await write('\x1b[?25h');
    assert.deepEqual(surface.screenCells().cursor, [1, 1]);
    await write('\x1b[?25l');
    surface.reset();
    assert.notEqual(surface.screenCells().cursor, null);
  });

  it('gives the attributes and the colours as twk values: palette, RGB and the default', async () => {
    await write('\x1b[3;4;9m\x1b[38;5;33;48;5;9mx\x1b[0m\x1b[2;5;7;8;53my');
    const [x, y] = surface.screenCells().cells[0];
    assert.deepEqual([x.text, x.width, x.fg, x.bg, x.attrs], ['x', 1, 0x2000000 | 33, 0x2000000 | 9, 4 | (1 << 3) | (1 << 9)]);
    assert.deepEqual([y.fg, y.bg, y.attrs], [0, 0, 2 | (1 << 6) | (1 << 7) | (1 << 8) | (1 << 10)]);
  });

  it('reads the screen shown: the rows after a scroll, not the first ones', async () => {
    await write('one\r\ntwo\r\nthree\r\nfour\r\nfive');
    assert.equal(surface.screenCells().cells[0][0].text, 't');
    assert.equal(surface.screenCells().cells[2][0].text, 'f');
  });
});
