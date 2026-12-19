// TwkSurface (webview/twk_surface.ts) beside what the contract test holds
// it to: what it hands the widget (the theme as numbers, the options, the
// answers), the policy that is the page's (which links are opened), the
// order of opening, and the loading of the module. Over a fake of the
// widget's module; the widget itself is tested in twk_web.
import * as assert from 'node:assert/strict';

import { answersOf, presetNamed } from '../../../core/capabilities';
import { TerminalRequest } from '../../../core/emulation';
import { TwkLoading, TwkModule, TwkSurface, loadTwkModule, rgbOf, twkTheme } from '../../../webview/twk_surface';
import { FakeTwkModule } from './fake_twk_module';

const hack = (size: number) => ({ family: 'Hack', size, lineHeight: 1, letterSpacing: 0, weight: 400, boldWeight: 700 });
const options = { fontFamily: 'Fira Code', fontSize: 13, theme: { background: '#102030', foreground: '#ccc', red: 'rgb(255, 0, 0)' } };
const host = { id: 'terminal' } as unknown as HTMLElement;

function opened(extra: Partial<typeof options & { readOnly: boolean; screenReader: boolean; colorScheme: 'dark' | 'light' }> = {}) {
  const module = new FakeTwkModule();
  const surface = new TwkSurface({ ...options, ...extra }, module);
  surface.open(host);
  return { module, surface, terminal: module.created[0] };
}

describe('the CSS colours of the page as the widget takes them', () => {
  it('reads hex in every length, rgb() and rgba() in both syntaxes, and drops the alpha', () => {
    assert.equal(rgbOf('#1e1e1e'), 0x1e1e1e);
    assert.equal(rgbOf('#FFF'), 0xffffff);
    assert.equal(rgbOf('#abcd'), 0xaabbcc, 'rgba in four digits');
    assert.equal(rgbOf('#11223380'), 0x112233);
    assert.equal(rgbOf('rgb(1, 2, 3)'), 0x010203);
    assert.equal(rgbOf('rgba(255,128,0,0.5)'), 0xff8000);
    assert.equal(rgbOf('rgb(255 128 0 / 50%)'), 0xff8000);
    assert.equal(rgbOf('rgb(100%, 0%, 0%)'), 0xff0000);
    assert.equal(rgbOf('rgb(300, 0, 0)'), 0xff0000, 'clamped');
  });

  it('is undefined for what is no colour, and the theme leaves such a key out', () => {
    assert.equal(rgbOf(undefined), undefined);
    assert.equal(rgbOf(''), undefined);
    assert.equal(rgbOf('var(--x)'), undefined);
    assert.equal(rgbOf('#12'), undefined);
    const theme = twkTheme({ background: 'nonsense', foreground: '#fff', blue: '#0000ff' });
    assert.equal('background' in theme, false);
    assert.equal(theme.foreground, 0xffffff);
    assert.equal(theme.ansi.length, 16);
    assert.equal(theme.ansi[4], 0x0000ff, 'blue is the fifth of the ansi colours');
    assert.equal(theme.ansi[0], -1, 'one left out is -1');
  });

  it('orders the 16 colours as the palette: the normal eight, then the bright ones', () => {
    const names = ['black', 'red', 'green', 'yellow', 'blue', 'magenta', 'cyan', 'white'] as const;
    const theme = Object.fromEntries([...names.map((n, i) => [n, `#0000${i}0`]), ...names.map((n, i) => [`bright${n[0].toUpperCase()}${n.slice(1)}`, `#0001${i}0`])]);
    const ansi = twkTheme(theme).ansi;
    assert.deepEqual(
      ansi,
      [...names.map((_, i) => i * 16), ...names.map((_, i) => 0x100 + i * 16)],
    );
  });
});

describe('TwkSurface', () => {
  it('makes its terminal when opened, in the host, with the font and the theme as numbers', () => {
    const { terminal } = opened();
    assert.equal(terminal.host, host);
    assert.deepEqual(
      { ...terminal.options, theme: undefined },
      { fontFamily: 'Fira Code', fontSize: 13, readOnly: false, columns: 80, rows: 24, ambiguousWidth: 1, screenReader: false, colorScheme: undefined, theme: undefined },
    );
    assert.deepEqual(terminal.fonts, [], 'the options are the font when none was set');
    assert.equal(terminal.options.theme.background, 0x102030);
    assert.equal(terminal.options.theme.foreground, 0xcccccc);
    assert.equal(terminal.options.theme.ansi[1], 0xff0000);
  });

  it('has the screen reader\'s mirror made only where the options say', () => {
    assert.equal(opened({ screenReader: true }).terminal.options.screenReader, true);
  });

  it('is read-only where the options say: the trace viewer\'s', () => {
    assert.equal(opened({ readOnly: true }).terminal.options.readOnly, true);
  });

  it('does nothing before it is open, and says so', () => {
    const surface = new TwkSurface(options, new FakeTwkModule());
    assert.throws(() => surface.write('x'), /not open/);
    assert.equal(surface.cellGeometry(), undefined);
    surface.dispose();
  });

  it('makes the terminal with the ambiguous width: the answers\' if given before it opened, else the page\'s, else 1', () => {
    const made = (answers: 1 | 2 | undefined, page?: 1 | 2) => {
      const module = new FakeTwkModule();
      const surface = new TwkSurface({ ...options, ...(page ? { ambiguousWidth: page } : {}) }, module);
      if (answers) {
        surface.configure({ ...answersOf(presetNamed('twk').capabilities), ambiguousWidth: answers });
      }
      surface.open(host);
      return module.created[0].options.ambiguousWidth;
    };
    assert.equal(made(undefined), 1);
    assert.equal(made(undefined, 2), 2);
    assert.equal(made(2), 2);
    assert.equal(made(1, 2), 1, 'what the app taken was told is what it is');
  });

  it('keeps what was asked before it was open, and gives it to the terminal made', () => {
    const module = new FakeTwkModule();
    const surface = new TwkSurface(options, module);
    const input: string[] = [];
    const keys = () => true;
    const answers = answersOf(presetNamed('twk').capabilities);
    surface.onInput((d) => input.push(d));
    surface.beforeKey(keys);
    surface.configure(answers);
    surface.setTheme({ background: '#000001' });
    surface.setFont(hack(11));
    surface.open(host);
    const t = module.created[0];
    assert.equal(t.options.theme.background, 1);
    assert.deepEqual([t.options.fontFamily, t.options.fontSize], ['Hack', 11]);
    assert.deepEqual(t.fonts, [hack(11)], 'a font set before it was open gives the rest of it (line height, spacing, weights) once it is');
    assert.equal(t.keyHandler, keys);
    assert.deepEqual(t.configured, [answers]);
    surface.paste('p');
    assert.deepEqual(input, ['p']);
  });

  it('gives the widget the theme kind: at its making where it was known, later as it changes, and kept from before it was open', () => {
    const plain = opened();
    assert.equal(plain.terminal.options.colorScheme, undefined);
    assert.deepEqual(plain.terminal.schemes, []);
    plain.surface.setColorScheme('light');
    assert.deepEqual(plain.terminal.schemes, ['light']);

    const made = opened({ colorScheme: 'light' });
    assert.equal(made.terminal.options.colorScheme, 'light');

    const module = new FakeTwkModule();
    const surface = new TwkSurface(options, module);
    surface.setColorScheme('dark');
    surface.open(host);
    assert.equal(module.created[0].options.colorScheme, 'dark');
  });

  it('sends text as UTF-8 and bytes as they are, and says when parsed', async () => {
    const { surface, terminal } = opened();
    await new Promise<void>((resolve) => surface.write('é', resolve));
    surface.write(Uint8Array.of(1, 2));
    assert.deepEqual(
      terminal.writes.map((w) => [...w]),
      [[0xc3, 0xa9], [1, 2]],
    );
  });

  it('gives the terminal a new theme and font', () => {
    const { surface, terminal } = opened();
    surface.setTheme({ foreground: '#010203' });
    surface.setFont({ ...hack(20), lineHeight: 1.5, weight: 300 });
    assert.equal(terminal.themes.at(-1)?.foreground, 0x010203);
    assert.deepEqual(terminal.fonts, [{ ...hack(20), lineHeight: 1.5, weight: 300 }]);
  });

  it('replaces the page\'s key handler on a second call, and passes the terminal its own', () => {
    const { surface, terminal } = opened();
    const first = () => true;
    const second = () => false;
    surface.beforeKey(first);
    surface.beforeKey(second);
    assert.equal(terminal.keyHandler, second);
  });

  it('says where the screen is, undefined where the widget says none', () => {
    const { surface, terminal } = opened();
    assert.equal(surface.cellGeometry(), undefined);
    terminal.geometry = { left: 1, top: 2, width: 80, height: 48, columns: 10, lines: 2 };
    assert.deepEqual(surface.cellGeometry(), terminal.geometry);
  });

  it('takes the terminal out when disposed', () => {
    const { surface, terminal } = opened();
    surface.dispose();
    assert.equal(terminal.disposed, true);
    assert.equal(surface.cellGeometry(), undefined);
  });

  describe('the links the widget says were activated', () => {
    const open = (uri: string, links = true) => {
      const { surface, terminal } = opened();
      const requests: TerminalRequest[] = [];
      surface.requests((r) => requests.push(r));
      surface.configure({ ...answersOf(presetNamed('twk').capabilities), links });
      terminal.activateLink(uri);
      return requests;
    };

    it('are asked of the extension where they are http, https, mailto or a file of this machine', () => {
      assert.deepEqual(open('https://example.com/'), [{ type: 'openLink', uri: 'https://example.com/' }]);
      assert.deepEqual(open('mailto:a@b.c'), [{ type: 'openLink', uri: 'mailto:a@b.c' }]);
      assert.equal(open('file:///home/me/a.dart#L3').length, 1);
    });

    it('are not where they could run a command, or links are off', () => {
      assert.deepEqual(open('command:workbench.action.reload'), []);
      assert.deepEqual(open('javascript:alert(1)'), []);
      assert.deepEqual(open('file://elsewhere/etc/passwd'), []);
      assert.deepEqual(open('https://example.com/', false), []);
    });

    it('a file the text names, relative or package:, is asked of the extension where links are on', () => {
      const asked = (links: boolean) => {
        const { surface, terminal } = opened();
        const requests: TerminalRequest[] = [];
        surface.requests((r) => requests.push(r));
        surface.configure({ ...answersOf(presetNamed('twk').capabilities), links });
        terminal.activateFile('lib/a.dart', 3, 5);
        return requests;
      };
      assert.deepEqual(asked(true), [{ type: 'openFile', path: 'lib/a.dart', line: 3, column: 5 }]);
      assert.deepEqual(asked(false), []);
    });

    it('are the page\'s to allow before it has been told what to: links are on', () => {
      const { surface, terminal } = opened();
      const requests: TerminalRequest[] = [];
      surface.requests((r) => requests.push(r));
      terminal.activateLink('https://example.com/');
      assert.equal(requests.length, 1);
    });
  });
});

describe('loading the widget\'s module', () => {
  const files = { loader: 'media/terminal/terminal.mjs', wasm: 'media/terminal/terminal.wasm' };
  const response = {} as Response;

  afterEach(() => {
    delete (globalThis as { twkTerminal?: TwkModule }).twkTerminal;
  });

  it('imports the loader, compiles the wasm as it streams, runs main, and gives what main put on the page', async () => {
    const steps: string[] = [];
    const module = new FakeTwkModule();
    const loading: TwkLoading = {
      importLoader: async (url) => {
        steps.push(`import ${url}`);
        return {
          compileStreaming: async (source: Promise<Response>) => {
            steps.push(`compile ${(await source) === response}`);
            return {
              instantiate: async () => ({
                invokeMain: () => {
                  steps.push('main');
                  (globalThis as { twkTerminal?: TwkModule }).twkTerminal = module;
                },
              }),
            };
          },
        };
      },
      fetch: async (url) => {
        steps.push(`fetch ${url}`);
        return response;
      },
    };
    assert.equal(await loadTwkModule(files, loading), module);
    assert.deepEqual(steps, ['import media/terminal/terminal.mjs', 'fetch media/terminal/terminal.wasm', 'compile true', 'main']);
  });

  it('rejects where the browser cannot run it, or main put nothing', async () => {
    await assert.rejects(
      loadTwkModule(files, {
        importLoader: async () => ({
          compileStreaming: async () => {
            throw new Error('no WasmGC');
          },
        }),
        fetch: async () => response,
      }),
      /no WasmGC/,
    );
    await assert.rejects(
      loadTwkModule(files, {
        importLoader: async () => ({ compileStreaming: async () => ({ instantiate: async () => ({ invokeMain: () => undefined }) }) }),
        fetch: async () => response,
      }),
      /made no twkTerminal/,
    );
  });
});

describe('the widget\'s selection, find and menu members (not on the port)', () => {
  it('are on the widget a page reaches by its module, and the fake of it records them: the port stays what the xterm adapter has', () => {
    const module = new FakeTwkModule();
    const surface = new TwkSurface({ fontFamily: 'monospace', fontSize: 14, theme: {} }, module);
    surface.open({} as HTMLElement);
    const terminal = module.created[0];
    const seen: string[] = [];
    terminal.onCopy((t) => seen.push(`copy ${t}`));
    terminal.onContextMenu((x, y, s) => seen.push(`menu ${x} ${y} ${s}`));
    terminal.onFind((i, c) => seen.push(`find ${i}/${c}`));
    terminal.matches.set('hello', 3);
    assert.equal(terminal.findText('hello', { caseSensitive: true }), 3);
    assert.equal(terminal.findText('nothing'), 0);
    terminal.selectAll();
    terminal.findNext();
    terminal.findPrevious();
    terminal.clearFind();
    terminal.clearSelection();
    terminal.copied('abc');
    terminal.rightClick(4, 5, true);
    assert.deepEqual(seen, ['find 2/3', 'find -1/0', 'copy abc', 'menu 4 5 true']);
    assert.deepEqual(terminal.selectionCalls.slice(2), ['selectAll', 'findNext', 'findPrevious', 'clearFind', 'clearSelection']);
  });
});
