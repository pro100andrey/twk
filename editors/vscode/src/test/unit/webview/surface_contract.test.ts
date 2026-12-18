// What the port (webview/surface.ts) promises a page, held to the fake the
// pages' tests use and to its adapter on xterm.js (headless here: the
// members that need a page's DOM are in xterm_surface.test.ts) and to
// TwkSurface over a fake of the widget's module (the widget itself is held
// to the same promises by twk_web's facade test, in Chrome). A surface
// that passes this is one main.ts and the trace viewer can be given.
import * as assert from 'node:assert/strict';

import { answersOf, presetNamed } from '../../../core/capabilities';
import { TerminalRequest } from '../../../core/emulation';
import { TerminalSurface } from '../../../webview/surface';
import { XtermSurface } from '../../../webview/xterm_surface';
import { TwkSurface } from '../../../webview/twk_surface';
import { FakeSurface } from './fake_surface';
import { FakeTwkModule } from './fake_twk_module';
import { headlessLibrary } from './headless_library';

const options = { fontFamily: 'monospace', fontSize: 14, theme: {} };

/** A TwkSurface over a fake of the widget's module, opened. */
const twkSurface = (): TerminalSurface => {
  const surface = new TwkSurface(options, new FakeTwkModule());
  surface.open({} as HTMLElement);
  return surface;
};

const makers: readonly [string, () => TerminalSurface][] = [
  ['the fake', () => new FakeSurface()],
  ['XtermSurface', () => new XtermSurface(options, headlessLibrary().library)],
  ['TwkSurface over a fake of the widget', twkSurface],
];

for (const [name, make] of makers) {
  describe(`the terminal surface: ${name}`, () => {
    let surface: TerminalSurface;
    const input: [string, boolean][] = [];
    const requests: TerminalRequest[] = [];
    const sizes: [number, number][] = [];
    const write = (text: string) => new Promise<void>((resolve) => surface.write(text, resolve));

    beforeEach(() => {
      surface = make();
      input.length = requests.length = sizes.length = 0;
      surface.onInput((data, binary) => input.push([data, binary]));
      surface.onResize((c, l) => sizes.push([c, l]));
      surface.requests((r) => requests.push(r));
      surface.resize(20, 5);
      sizes.length = 0;
    });

    afterEach(() => surface.dispose());

    it("gives the cells' screen at the size shown (the cells themselves: the adapters' own tests, the widget's in Chrome)", async () => {
      await write('hi');
      const screen = surface.screenCells();
      assert.deepEqual([screen.columns, screen.lines], [20, 5]);
    });

    it('takes the theme kind without a change to the screen', async () => {
      await write('hi');
      surface.setColorScheme('light');
      surface.setColorScheme('dark');
      assert.deepEqual(surface.snapshot().rows[0], 'hi');
      assert.deepEqual(input, []);
    });

    it('parses what is written, and says so once it is parsed', async () => {
      await write('hello\r\nworld');
      assert.deepEqual(surface.snapshot().rows.slice(0, 2), ['hello', 'world']);
    });

    it('acknowledges the writes in the order they were made', async () => {
      const order: number[] = [];
      surface.write('a', () => order.push(1));
      surface.write('b', () => order.push(2));
      await write('c');
      assert.deepEqual(order, [1, 2]);
    });

    it('takes bytes as well as text', async () => {
      await new Promise<void>((resolve) => surface.write(new TextEncoder().encode('bytes'), resolve));
      assert.equal(surface.snapshot().rows[0], 'bytes');
    });

    it('is the size it was resized to, and tells it once', () => {
      surface.resize(30, 8);
      assert.deepEqual([surface.columns, surface.lines], [30, 8]);
      assert.deepEqual(sizes, [[30, 8]]);
    });

    it('shows an empty screen again once reset', async () => {
      await write('gone');
      surface.reset();
      assert.deepEqual(surface.snapshot().rows, ['', '', '', '', '']);
    });

    it("gives an app's query its answer as input", async () => {
      await write('\x1b[5n');
      assert.deepEqual(input, [['\x1b[0n', false]]);
    });

    it('pastes plain, and bracketed where the app asked, with its lines ended by CR', async () => {
      surface.paste('a\nb');
      assert.deepEqual(input.splice(0), [['a\rb', false]]);
      await write('\x1b[?2004h');
      surface.paste('a\nb');
      assert.deepEqual(input.splice(0), [['\x1b[200~a\rb\x1b[201~', false]]);
    });

    it('snapshots its rows, the cells with a background of their own, and the cursor row', async () => {
      await write('ab\r\n\x1b[44m c\x1b[0m\r\nd');
      const s = surface.snapshot();
      assert.equal(s.buffer, 'normal');
      assert.deepEqual(s.rows.slice(0, 3), ['ab', ' c', 'd']);
      assert.deepEqual(s.backgrounds.slice(0, 3), ['', '##', '']);
      assert.equal(s.cursorRow, 2);
      assert.equal(surface.cursorRow(), 2, 'the row alone, as the snapshot has it');
    });

    it('has nothing selected before a selection is made', () => {
      assert.equal(surface.selection(), '');
    });

    it("passes the app's title and working directory on, whatever its answers are", async () => {
      surface.configure(answersOf(presetNamed('bare').capabilities));
      await write('\x1b]0;One\x07\x1b]7;file://host/home/a\x07');
      assert.deepEqual(requests, [
        { type: 'title', title: 'One' },
        { type: 'cwd', uri: 'file://host/home/a' },
      ]);
    });

    it("passes an app's request on where its answers allow it, and not where they do not", async () => {
      const notify = '\x1b]777;notify;title;body\x07';
      surface.configure(answersOf(presetNamed('xterm.js').capabilities));
      await write(notify);
      assert.deepEqual(requests, [{ type: 'notify', title: 'title', body: 'body' }]);
      surface.configure(answersOf(presetNamed('bare').capabilities));
      await write(notify);
      assert.equal(requests.length, 1);
    });
  });
}
