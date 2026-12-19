// The parity run of the twk widget (DESIGN.md 2i.7, S9), driven as a person
// would: the browser's own input events (cdp.ts) sent to the webview of a
// twk terminal in the real VS Code, and what the app (or the terminal's
// listeners) receives, and what the page shows, read back.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import * as vscode from 'vscode';

import { Cdp, Modifier } from './cdp';
import { edit, newest, scratchCounter, shows, status, until } from './support';
import type { Api } from '../../vscode/extension';
import type { TwkTerminal } from '../../app/terminal';
import type { HotStatus } from '../../core/hot';

const project = path.resolve(__dirname, '../../../../../packages/twk');

interface Place {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** The webview page of the one twk terminal open, and the bytes it sends the app. */
class Page {
  private constructor(
    readonly cdp: Cdp,
    readonly session: string,
    readonly terminal: TwkTerminal,
    private readonly url: string,
  ) {}

  /** What the terminal sent its app since the last [take]. */
  readonly sent: string[] = [];

  /** Connects to the webview of [terminal], the only twk terminal open. */
  static async of(terminal: TwkTerminal): Promise<Page> {
    const userData = process.env.TWK_VSCODE_USER_DATA;
    assert.ok(userData, 'runTest.ts passes the user-data directory');
    const cdp = await Cdp.connect(userData);
    const probe = `(() => {
      const f = document.getElementById('active-frame');
      const t = f?.contentDocument?.getElementById('terminal');
      return t && t.getBoundingClientRect().width > 0 ? true : null;
    })()`;
    const found = await until("the twk terminal's webview", async () => {
      for (const t of (await cdp.targets()).filter((t) => t.url.startsWith('vscode-webview://'))) {
        const s = await cdp.attach(t.targetId);
        if (await cdp.evaluate<boolean | null>(s, probe).catch(() => null)) {
          return { session: s, url: t.url };
        }
      }
      return undefined;
    }, 20000);
    const page = new Page(cdp, found.session, terminal, found.url);
    terminal.onDidInput((bytes) => page.sent.push(Buffer.from(bytes).toString('utf8')));
    return page;
  }

  /** Runs [body] in the widget's document with `d` the document and `t` the `#terminal` element; its returned value. */
  inPage<T>(body: string): Promise<T> {
    return this.cdp.evaluate<T>(
      this.session,
      `(() => { const f = document.getElementById('active-frame'); const d = f.contentDocument; const t = d.getElementById('terminal'); ${body} })()`,
    );
  }

  /** The centre, in the page's coordinates, of the cell at column [x], row [y] (0 based). */
  async cell(x: number, y: number): Promise<{ x: number; y: number }> {
    const screen = await this.screen();
    const w = screen.width / this.terminal.columns;
    const h = screen.height / this.terminal.lines;
    return { x: screen.x + (x + 0.5) * w, y: screen.y + (y + 0.5) * h };
  }

  /** The box of the drawn screen: the canvas that is as wide as the columns. */
  async screen(): Promise<Place> {
    return this.inPage<Place>(
      `const cs = [...t.querySelectorAll('canvas')].filter((c) => c.getBoundingClientRect().width > 0); const c = cs[0]; const r = c.getBoundingClientRect(); const o = f.getBoundingClientRect(); return { x: o.x + r.x, y: o.y + r.y, width: r.width, height: r.height };`,
    );
  }

  /** A wheel of exactly [lines] whole lines (and half a line over, which the widget keeps for the next wheel): the reports it makes are that many, so a test waits for all of them and none arrives after it has looked. */
  async wheelLines(x: number, y: number, lines: number, modifiers = 0): Promise<void> {
    const cellHeight = (await this.screen()).height / this.terminal.lines;
    await this.cdp.wheel(this.session, x, y, Math.sign(lines) * (Math.abs(lines) + 0.5) * cellHeight, modifiers);
  }

  /** The workbench's window: its page target's session. */
  private async workbench(): Promise<string> {
    return until("the workbench's window", async () => {
      const t = (await this.cdp.targets()).find((t) => t.type === 'page' && t.url.includes('workbench'));
      return t ? this.cdp.attach(t.targetId) : undefined;
    }, 20000);
  }

  /** Waits until [body], a function body run in the workbench's window, returns true. */
  async workbenchUntil(what: string, body: string): Promise<void> {
    const session = await this.workbench();
    await until(what, async () => ((await this.cdp.evaluate<boolean>(session, `(() => { ${body} })()`).catch(() => false)) ? true : undefined), 15000);
  }

  /** The colour as composited at [x], [y] of the webview's page: seen from the workbench's window, the only one a screenshot can be taken of. */
  async pixel(x: number, y: number): Promise<[number, number, number]> {
    const workbench = await this.workbench();
    const id = /[?&]id=([^&]+)/.exec(this.url)?.[1] ?? '';
    const at = await this.cdp.evaluate<{ x: number; y: number } | null>(
      workbench,
      `(() => { const f = [...document.querySelectorAll('iframe.webview')].find((f) => f.getBoundingClientRect().width > 0 && (!${JSON.stringify(id)} || f.id === ${JSON.stringify(id)} || f.src.includes(${JSON.stringify(id)}))); if (!f) return null; const r = f.getBoundingClientRect(); return { x: r.x, y: r.y }; })()`,
    );
    assert.ok(at, "the webview's frame in the workbench");
    return this.cdp.pixel(workbench, at.x + x, at.y + y);
  }

  /** Takes the bytes sent since the last call, as one string, the focus reports (mode 1004, which the app's start asks) left out. */
  take(): string {
    return this.sent.splice(0).join('').replace(/\x1b\[[IO]/g, '');
  }

  /** Waits for the bytes sent to be [expected], or contain it where [prefix] says so. */
  async sends(expected: string, what: string): Promise<string> {
    let got = '';
    try {
      return await until(`${what}: ${JSON.stringify(expected)}`, async () => {
        got += this.take();
        return got === expected || (got.length >= expected.length && got.startsWith(expected)) ? got : undefined;
      }, 15000);
    } catch (e) {
      throw new Error(`${String(e)}; got ${JSON.stringify(got)}`);
    }
  }

  close(): void {
    this.cdp.close();
  }
}

describe('the twk widget, driven by the real input of the browser', () => {
  let api: Api;
  const twk = () => vscode.workspace.getConfiguration('twk');
  let page: Page | undefined;
  let terminal: TwkTerminal;

  before(async () => {
    api = await vscode.extensions.getExtension<Api>('pro100dev.twk-vscode')!.activate();
    await Promise.all(api.hots().map((h) => h.stop()));
    await Promise.all(api.terminals().map((t) => t.dispose()));
    await twk().update('terminal.profile', 'twk', vscode.ConfigurationTarget.Global);
  });

  after(async () => {
    await twk().update('terminal.profile', undefined, vscode.ConfigurationTarget.Global);
    await vscode.commands.executeCommand('workbench.action.closeAllEditors');
  });

  /** A bare terminal (no app), on the widget, its page connected; the screen is the test's to write. */
  async function open(): Promise<Page> {
    terminal = await vscode.commands.executeCommand<TwkTerminal>('twk.openTerminal');
    page = await Page.of(terminal);
    await page.inPage<void>('d.querySelector("textarea").focus();');
    return page;
  }

  /** The counter app in a terminal of the widget, its page connected: the app's answers (what the preset allows) are given to the terminal as it starts. */
  async function openApp(): Promise<Page> {
    await Promise.all(api.hots().map((h) => h.stop()));
    await vscode.commands.executeCommand('twk.runFile', vscode.Uri.file(path.join(project, 'example', 'counter.dart')));
    terminal = newest(api);
    page = await Page.of(terminal);
    await page.inPage<void>('d.querySelector("textarea").focus();');
    await shows(terminal, 'Count: 0', 'alternate');
    return page;
  }

  afterEach(async () => {
    // the cases that run another adapter leave this one's profile as the file's
    await twk().update('terminal.profile', 'twk', vscode.ConfigurationTarget.Global);
    page?.close();
    page = undefined;
    await Promise.all(api.terminals().map((t) => t.dispose()));
    await vscode.commands.executeCommand('workbench.action.closeAllEditors');
  });

  const ESC = '\x1b';

  it('Cyrillic: typed text, a key of the Russian layout as its place, a dead key and the letter it makes (rows 5, 9)', async () => {
    const p = await open();
    await p.cdp.insertText(p.session, 'привет, мир');
    assert.equal(await p.sends('привет, мир', 'Cyrillic text'), 'привет, мир');
    // keys of the Russian layout as a person types them: the letter once (the key's own text, not again as an input), upper case with Shift, Alt as ESC
    await p.cdp.key(p.session, { key: 'п', code: 'KeyG', keyCode: 71, text: 'п' });
    assert.equal(await p.sends('п', 'the key п'), 'п');
    await p.cdp.key(p.session, { key: 'П', code: 'KeyG', keyCode: 71, text: 'П', modifiers: Modifier.shift });
    assert.equal(await p.sends('П', 'the key П'), 'П');
    await p.cdp.key(p.session, { key: 'р', code: 'KeyH', keyCode: 72, text: 'р', modifiers: Modifier.alt });
    assert.equal(await p.sends(`${ESC}р`, 'Alt+р'), `${ESC}р`);
    // the key "ф" on the place of KeyA: Ctrl+ф is Ctrl+A for the app (F5), not nothing and not a Cyrillic byte
    await p.cdp.key(p.session, { key: 'ф', code: 'KeyA', keyCode: 65, modifiers: Modifier.ctrl });
    assert.equal(await p.sends('\x01', 'Ctrl+ф'), '\x01');
    // a dead key sends nothing; the letter the layout then makes arrives as text
    await p.cdp.key(p.session, { key: 'Dead', code: 'Quote', keyCode: 222 });
    await p.cdp.insertText(p.session, 'é');
    assert.equal(await p.sends('é', 'the letter after a dead key'), 'é');
  });

  it('an input method: the composition shows nothing to the app until it is committed, a cancelled one nothing at all (row 9)', async () => {
    const p = await open();
    await p.cdp.compose(p.session, 'に');
    await p.cdp.compose(p.session, 'にほん');
    // the keys of the composition (key "Process") are the method's
    await p.cdp.key(p.session, { key: 'Process', code: 'KeyN', keyCode: 229 });
    assert.equal(p.take(), '', 'nothing while composing');
    await p.cdp.insertText(p.session, '日本');
    assert.equal(await p.sends('日本', 'the committed text'), '日本');
    // cancelled: composed, then the composition emptied
    await p.cdp.compose(p.session, 'ご');
    await p.cdp.compose(p.session, '');
    await p.cdp.key(p.session, { key: 'x', code: 'KeyX', keyCode: 88, text: 'x' });
    assert.equal(await p.sends('x', 'a key after the cancelled composition'), 'x', 'only the key after it');
  });

  it('keys: Ctrl letters, Alt as ESC, arrows plain, with Ctrl, and application cursor keys, Enter, Tab, Backspace (rows 5, 6)', async () => {
    const p = await open();
    const press = (spec: Parameters<Cdp['key']>[1]) => p.cdp.key(p.session, spec);
    await press({ key: 'a', code: 'KeyA', keyCode: 65, modifiers: Modifier.ctrl });
    assert.equal(await p.sends('\x01', 'Ctrl+A'), '\x01');
    await press({ key: 'b', code: 'KeyB', keyCode: 66, text: 'b', modifiers: Modifier.alt });
    assert.equal(await p.sends(`${ESC}b`, 'Alt+B'), `${ESC}b`);
    await press({ key: 'ArrowUp', code: 'ArrowUp', keyCode: 38 });
    assert.equal(await p.sends(`${ESC}[A`, 'Up'), `${ESC}[A`);
    await press({ key: 'ArrowRight', code: 'ArrowRight', keyCode: 39, modifiers: Modifier.ctrl });
    assert.equal(await p.sends(`${ESC}[1;5C`, 'Ctrl+Right'), `${ESC}[1;5C`);
    await terminal.write(Buffer.from(`${ESC}[?1h`));
    await press({ key: 'ArrowUp', code: 'ArrowUp', keyCode: 38 });
    assert.equal(await p.sends(`${ESC}OA`, 'Up in application mode'), `${ESC}OA`);
    await press({ key: 'Enter', code: 'Enter', keyCode: 13, text: '\r' });
    assert.equal(await p.sends('\r', 'Enter'), '\r');
    await press({ key: 'Tab', code: 'Tab', keyCode: 9 });
    assert.equal(await p.sends('\t', 'Tab'), '\t');
    await press({ key: 'Backspace', code: 'Backspace', keyCode: 8 });
    assert.equal(await p.sends('\x7f', 'Backspace'), '\x7f');
  });

  it('more keys: Alt, Shift and Ctrl with arrows, function and editing keys, Alt+Backspace, Shift+Tab, Ctrl+Space; kitty flags change the encodings (rows 5, 6)', async () => {
    const p = await open();
    const { alt, ctrl, shift } = Modifier;
    const table: [string, string, number, number, string][] = [
      ['ArrowLeft', 'ArrowLeft', 37, alt, `${ESC}[1;3D`],
      ['ArrowUp', 'ArrowUp', 38, shift, `${ESC}[1;2A`],
      ['ArrowDown', 'ArrowDown', 40, ctrl | shift, `${ESC}[1;6B`],
      ['Home', 'Home', 36, 0, `${ESC}[H`],
      ['End', 'End', 35, 0, `${ESC}[F`],
      ['PageUp', 'PageUp', 33, 0, `${ESC}[5~`],
      ['Delete', 'Delete', 46, 0, `${ESC}[3~`],
      // not F1, F5, F6: VS Code runs the palette, the debugger, the next part, as in its own terminal, and takes the focus
      ['F2', 'F2', 113, 0, `${ESC}OQ`],
      ['F2', 'F2', 113, ctrl, `${ESC}[1;5Q`],
      ['F8', 'F8', 119, 0, `${ESC}[19~`],
      ['Backspace', 'Backspace', 8, alt, `${ESC}\x7f`],
      ['Tab', 'Tab', 9, shift, `${ESC}[Z`],
      [' ', 'Space', 32, ctrl, '\x00'],
      ['[', 'BracketLeft', 219, ctrl, '\x1b'],
      ['Escape', 'Escape', 27, 0, '\x1b'],
    ];
    for (const [key, code, keyCode, modifiers, want] of table) {
      await p.cdp.key(p.session, { key, code, keyCode, modifiers });
      assert.equal(await p.sends(want, `${key} with ${modifiers}`), want, `${key} with modifiers ${modifiers}`);
    }
  });

  it("kitty's keyboard protocol: an app that asked (twk pushes flags 5) gets Escape and Ctrl+I as escape codes, and the key's place after the layout's letter (row 5)", async () => {
    const p = await openApp();
    const { ctrl } = Modifier;
    await asked(p, `${ESC}[c`, `${ESC}[?`, /c$/); // what the app's start asked is answered by now
    p.take();
    // the widget answers the app's kitty keyboard (the preset's), whose flags come with it
    await p.cdp.key(p.session, { key: 'Escape', code: 'Escape', keyCode: 27 });
    assert.equal(await p.sends(`${ESC}[27u`, 'Escape under kitty'), `${ESC}[27u`);
    await p.cdp.key(p.session, { key: 'i', code: 'KeyI', keyCode: 73, modifiers: ctrl });
    assert.equal(await p.sends(`${ESC}[105;5u`, 'Ctrl+I under kitty'), `${ESC}[105;5u`);
    // the layout's own letter and the key's place (flag 4, alternate keys): Ctrl+ф on KeyA
    await p.cdp.key(p.session, { key: 'ф', code: 'KeyA', keyCode: 65, modifiers: ctrl });
    assert.equal(await p.sends(`${ESC}[1092::97;5u`, 'Ctrl+ф under kitty'), `${ESC}[1092::97;5u`);
  });

  it("the input method's candidate window follows the cursor cell, and a drag's selection is drawn (row 9, 10)", async () => {
    const p = await open();
    await terminal.write(Buffer.from(`${ESC}[6;11Habc`));
    const [cell, screen] = [await p.cell(10, 5), await p.screen()];
    const area = await p.inPage<{ left: number; top: number }>("const a = t.querySelector('textarea'); return { left: parseFloat(a.style.left), top: parseFloat(a.style.top) };");
    const w = screen.width / terminal.columns;
    const h = screen.height / terminal.lines;
    // the textarea sits at the cell the cursor is on (after "abc": column 13, row 5)
    assert.ok(Math.abs(area.left - 13 * w) < 2 && Math.abs(area.top - 5 * h) < 2, `the textarea at ${area.left},${area.top}, the cursor cell at ${13 * w},${5 * h}`);
    // a selection by drag is drawn: a selected cell differs in colour from the same cell before
    const before = await p.pixel(cell.x, cell.y - h / 2 + 2);
    await p.cdp.drag(p.session, { x: cell.x - 2, y: cell.y }, { x: cell.x + 2 * w, y: cell.y });
    const after = await until('the selection drawn', async () => {
      const px = await p.pixel(cell.x, cell.y - h / 2 + 2);
      return px.join() !== before.join() ? px : undefined;
    }, 15000);
    assert.ok(after);
  });

  it('the paste key: a clipboard of several lines is pasted, bracketed when the app asked for it, and a drag selection copies by the copy key (rows 7, 10)', async () => {
    const p = await open();
    const saved = await vscode.env.clipboard.readText();
    try {
      await vscode.env.clipboard.writeText('one\ntwo');
      const paste = () => p.cdp.key(p.session, { key: 'V', code: 'KeyV', keyCode: 86, modifiers: Modifier.ctrl | Modifier.shift });
      await paste();
      assert.equal(await p.sends('one\rtwo', 'the paste'), 'one\rtwo');
      await terminal.write(Buffer.from(`${ESC}[?2004h`));
      await paste();
      assert.equal(await p.sends(`${ESC}[200~one\rtwo${ESC}[201~`, 'the bracketed paste'), `${ESC}[200~one\rtwo${ESC}[201~`);

      // a selection by drag over the cells, then the copy key
      await terminal.write(Buffer.from(`${ESC}[6;1Hhello world`));
      await vscode.env.clipboard.writeText('before the copy');
      const from = await p.cell(0, 5);
      const to = await p.cell(10, 5);
      await p.cdp.drag(p.session, { x: from.x - 2, y: from.y }, { x: to.x + 2, y: to.y });
      assert.equal(p.take(), '', 'the app (no mouse mode) was told nothing of the drag');
      await p.cdp.key(p.session, { key: 'C', code: 'KeyC', keyCode: 67, modifiers: Modifier.ctrl | Modifier.shift });
      const copied = await until('the clipboard changed', async () => {
        const t = await vscode.env.clipboard.readText();
        return t !== 'before the copy' ? t : undefined;
      }, 15000);
      assert.equal(copied, 'hello world');
    } finally {
      await vscode.env.clipboard.writeText(saved);
    }
  });

  it('mouse: clicks and the wheel reach an app that asked, a drag too, and Shift+drag selects instead (rows 10, 11)', async () => {
    const p = await open();
    await terminal.write(Buffer.from(`${ESC}[?1000h${ESC}[?1002h${ESC}[?1006h${ESC}[6;1Hhello world`));
    const c = await p.cell(5, 3);
    await p.cdp.click(p.session, c.x, c.y, 'left');
    assert.equal(await p.sends(`${ESC}[<0;6;4M${ESC}[<0;6;4m`, 'a click at column 6 row 4'), `${ESC}[<0;6;4M${ESC}[<0;6;4m`);
    // three lines: three reports, all of them waited for (a wheel of 100 pixels made five or six, which came on after the drag began)
    await p.wheelLines(c.x, c.y, 3);
    assert.equal(await p.sends(`${ESC}[<65;6;4M`.repeat(3), 'the wheel down, three lines'), `${ESC}[<65;6;4M`.repeat(3));
    // a drag: the press, a move with the button, the release
    const from = await p.cell(0, 5);
    const to = await p.cell(4, 5);
    await p.cdp.drag(p.session, from, to, 0, 2);
    let drag = '';
    await until('the whole drag', async () => {
      drag += p.take();
      return drag.endsWith(`${ESC}[<0;5;6m`) ? true : undefined;
    }, 15000).catch((e) => {
      throw new Error(`${String(e)}; got ${JSON.stringify(drag)}`);
    });
    assert.ok(drag.startsWith(`${ESC}[<0;1;6M`), drag);
    assert.match(drag, /\x1b\[<32;\d+;6M/, drag);
    // Shift+drag: the terminal's selection, the app told nothing
    const saved = await vscode.env.clipboard.readText();
    try {
      await vscode.env.clipboard.writeText('before the copy');
      await p.cdp.drag(p.session, { x: from.x - 2, y: from.y }, { x: (await p.cell(10, 5)).x + 2, y: from.y }, Modifier.shift);
      assert.equal(p.take(), '', 'nothing reported');
      await p.cdp.key(p.session, { key: 'C', code: 'KeyC', keyCode: 67, modifiers: Modifier.ctrl | Modifier.shift });
      const copied = await until('the clipboard changed', async () => {
        const t = await vscode.env.clipboard.readText();
        return t !== 'before the copy' ? t : undefined;
      }, 15000);
      assert.equal(copied, 'hello world');
    } finally {
      await vscode.env.clipboard.writeText(saved);
    }
  });

  /** What the terminal answers to [query] (a sequence the app writes), of the bytes that start with [prefix]. */
  async function asked(p: Page, query: string, prefix: string, end = /[\x07\\]$/): Promise<string> {
    p.take();
    await terminal.write(Buffer.from(query));
    let got = '';
    return until(`the answer to ${JSON.stringify(query)}`, async () => {
      got += p.take();
      const at = got.indexOf(prefix);
      return at >= 0 && end.test(got.slice(at)) ? got.slice(at) : undefined;
    }, 15000);
  }

  /** The colour drawn at [x], [y] of the screen's canvas, in CSS pixels from its top left, as the browser composited it. */
  async function pixel(p: Page, x: number, y: number): Promise<[number, number, number]> {
    const at = await p.screen();
    return p.pixel(at.x + x, at.y + y);
  }

  it('draws cells: the 24-bit colour of a glyph cell, a 256 and a 16 colour background, reverse and wide glyphs (row 1)', async () => {
    const p = await open();
    // three cells of a background of their own each, on row 2: 24-bit, 256, 16
    await terminal.write(Buffer.from(`${ESC}[2;1H${ESC}[48;2;10;200;30m ${ESC}[48;5;196m ${ESC}[41m ${ESC}[0m${ESC}[3;1H${ESC}[7m ${ESC}[0m${ESC}[4;1H日本`));
    const at = async (x: number, y: number) => {
      const c = await p.cell(x, y);
      return p.pixel(c.x, c.y);
    };
    // the composited screenshot is of the display's colour profile, a few levels off
    const near = (got: number[], want: number[], what: string) => assert.ok(got.every((c, i) => Math.abs(c - want[i]) <= 16), `${what}: ${got} for ${want}`);
    near(await at(0, 1), [10, 200, 30], '24-bit');
    near(await at(1, 1), [255, 0, 0], '256 colour 196');
    const c16 = await at(2, 1);
    assert.ok(c16[0] > 150 && c16[1] < 60 && c16[2] < 60, `red of the 16: ${c16}`);
    // reverse of the default: the foreground colour as the background
    assert.notDeepEqual(await at(0, 2), await at(5, 6), 'reverse differs from the background');
    // wide glyphs take two cells each: the cursor after 日本 is at column 4
    assert.equal((await terminal.snapshot()).rows[3].trimEnd(), '日本');
  });

  it("the light and dark theme: the OSC 11 answer, the drawn background and DEC 2031's report follow VS Code's colour theme live (rows 3, 4)", async () => {
    const config = vscode.workspace.getConfiguration('workbench');
    const was = config.get<string>('colorTheme');
    try {
      await config.update('colorTheme', 'Default Dark Modern', vscode.ConfigurationTarget.Global);
      const p = await open();
      const luma = (answer: string) => {
        const m = /rgb:([0-9a-f]{2,4})\/([0-9a-f]{2,4})\/([0-9a-f]{2,4})/.exec(answer);
        assert.ok(m, answer);
        const [r, g, b] = [m[1], m[2], m[3]].map((h) => parseInt(h.slice(0, 2), 16));
        return 0.299 * r + 0.587 * g + 0.114 * b;
      };
      const dark = await asked(p, `${ESC}]11;?${ESC}\\`, `${ESC}]11;`);
      assert.ok(luma(dark) < 100, `a dark background: ${dark}`);
      const darkPixel = await pixel(p, 3, 3);
      assert.ok(darkPixel[0] < 100, `drawn dark: ${darkPixel}`);
      await terminal.write(Buffer.from(`${ESC}[?2031h`));
      p.take();
      await config.update('colorTheme', 'Default Light Modern', vscode.ConfigurationTarget.Global);
      // DEC 2031: the terminal tells the app the scheme changed (light is 2), without being asked
      const told = await until('the colour scheme report', async () => {
        const got = p.take();
        return got.includes(`${ESC}[?997;2n`) ? got : undefined;
      }, 20000);
      assert.ok(told);
      const light = await asked(p, `${ESC}]11;?${ESC}\\`, `${ESC}]11;`);
      assert.ok(luma(light) > 180, `a light background: ${light}`);
      const lightPixel = await until('the canvas drawn light', async () => {
        const px = await pixel(p, 3, 3);
        return px[0] > 180 ? px : undefined;
      }, 20000);
      assert.ok(lightPixel);
    } finally {
      await config.update('colorTheme', was, vscode.ConfigurationTarget.Global);
    }
  });

  it('a resize of the panel reaches the app as a new size (DEC 2048) and the screen is the new size, cleanly (row 2)', async () => {
    const p = await open();
    await terminal.write(Buffer.from(`${ESC}[?2048h`));
    const [columns, lines] = [terminal.columns, terminal.lines];
    await terminal.write(Buffer.from(`${ESC}[1;1H${'X'.repeat(columns)}`));
    p.take();
    // the side bar hidden or shown: the editor's width changes by a fixed bar's
    await vscode.commands.executeCommand('workbench.action.toggleSidebarVisibility');
    const report = await until('the in-band size report', async () => {
      const got = p.take();
      return /\x1b\[48;\d+;\d+;\d+;\d+t/.test(got) ? got : undefined;
    }, 20000);
    const m = /\x1b\[48;(\d+);(\d+);/.exec(report)!;
    assert.notEqual(`${m[2]}x${m[1]}`, `${columns}x${lines}`, 'a new size');
    assert.equal(terminal.columns, Number(m[2]));
    assert.equal(terminal.lines, Number(m[1]));
    const s = await terminal.snapshot();
    assert.equal(s.rows.length, terminal.lines);
    assert.ok(s.rows.every((r) => [...r].length <= terminal.columns), 'no row wider than the screen');
    await vscode.commands.executeCommand('workbench.action.toggleSidebarVisibility');
    await until('the size back', async () => (terminal.columns === columns ? true : undefined), 20000);
  });

  it('twk: a save reloads the counter with its count kept, Ctrl+Alt+R in the widget reloads, Hot Restart starts it afresh; the keys come from the widget (rows 8, 23)', async () => {
    await Promise.all(api.hots().map((h) => h.stop()));
    const file = scratchCounter();
    await vscode.commands.executeCommand('twk.runFile', file);
    terminal = newest(api);
    page = await Page.of(terminal);
    const p = page;
    await p.inPage<void>('d.querySelector("textarea").focus();');
    await shows(terminal, 'Count: 0', 'alternate');
    await status(api, 'running');
    await p.cdp.key(p.session, { key: 'ArrowUp', code: 'ArrowUp', keyCode: 38 });
    await shows(terminal, 'Count: 1', 'alternate');
    await edit(file, "'Count: '", "'Clicks: '");
    await shows(terminal, 'Clicks: 1', 'alternate');
    await status(api, 'reloaded');
    // the chord, as a person presses it in the widget: the widget leaves it to VS Code
    const seen: HotStatus[] = [];
    const listening = api.onStatus((st) => seen.push(st));
    try {
      await p.cdp.key(p.session, { key: 'r', code: 'KeyR', keyCode: 82, modifiers: Modifier.ctrl | Modifier.alt });
      await until('a reload by the chord', async () => (seen.some((st) => st.state === 'reloaded') ? true : undefined), 60000);
      await p.cdp.key(p.session, { key: 'R', code: 'KeyR', keyCode: 82, modifiers: Modifier.ctrl | Modifier.alt | Modifier.shift });
      await shows(terminal, 'Clicks: 0', 'alternate');
    } finally {
      listening.dispose();
    }
    await p.cdp.key(p.session, { key: 'q', code: 'KeyQ', keyCode: 81, text: 'q' });
    await shows(terminal, 'the app went away', 'normal');
  });

  it('the screen-reader mirror carries the screen text, kept to what a reader needs (row 27)', async () => {
    // the page of a terminal has the mirror where VS Code's own accessibility support is on
    const editor = vscode.workspace.getConfiguration('editor');
    await editor.update('accessibilitySupport', 'on', vscode.ConfigurationTarget.Global);
    try {
      const p = await open();
      await terminal.write(Buffer.from(`${ESC}[3;1Hmirror line one\r\nmirror line two`));
      const text = await until('the mirror', async () => {
        const t = await p.inPage<string>("const l = t.querySelector('[role=log]'); return l ? l.textContent : '';");
        return t.includes('mirror line two') ? t : undefined;
      }, 15000);
      assert.ok(text.includes('mirror line one'), text);
      assert.equal(await p.inPage<string>("return t.querySelector('[role=log]').getAttribute('aria-label');"), 'Terminal output');
    } finally {
      await editor.update('accessibilitySupport', undefined, vscode.ConfigurationTarget.Global);
    }
  });

  it("the keys VS Code would take go to the app: Ctrl+W, Ctrl+F and Ctrl+R reach it and close nothing; VS Code's own Ctrl+P stays VS Code's (row 8)", async () => {
    const p = await open();
    const press = (key: string, code: string, keyCode: number) => p.cdp.key(p.session, { key, code, keyCode, modifiers: Modifier.ctrl });
    await press('w', 'KeyW', 87);
    assert.equal(await p.sends('\x17', 'Ctrl+W'), '\x17');
    await press('f', 'KeyF', 70);
    assert.equal(await p.sends('\x06', 'Ctrl+F'), '\x06');
    await press('r', 'KeyR', 82);
    assert.equal(await p.sends('\x12', 'Ctrl+R'), '\x12');
    assert.equal(api.terminals().includes(terminal), true, 'the terminal was not closed by Ctrl+W');
    // VS Code's own (commandsToSkipShell): it reaches the app too, as in 2d, and VS Code runs its command: the quick open is shown
    await press('p', 'KeyP', 80);
    assert.equal(await p.sends('\x10', 'Ctrl+P'), '\x10');
    await p.workbenchUntil('the quick open shown', "const w = document.querySelector('.quick-input-widget'); return !!w && getComputedStyle(w).display !== 'none';");
    await vscode.commands.executeCommand('workbench.action.closeQuickOpen');
  });

  it('the wheel without a mouse mode scrolls the history, a double click selects a word and a triple click the line (rows 10, 11)', async () => {
    const p = await open();
    await terminal.write(Buffer.from(Array.from({ length: 120 }, (_, i) => `line ${i}`).join('\r\n')));
    const before = await terminal.snapshot();
    const mid = await p.cell(10, 10);
    await p.cdp.wheel(p.session, mid.x, mid.y, -200);
    const scrolled = await until('the history shown', async () => {
      const s = await terminal.snapshot();
      return s.rows[0] !== before.rows[0] ? s : undefined;
    }, 15000);
    assert.ok(scrolled);
    assert.equal(p.take(), '', 'the app was told nothing');
    await p.cdp.wheel(p.session, mid.x, mid.y, 2000);
    await until('the screen back at the end', async () => ((await terminal.snapshot()).rows[0] === before.rows[0] ? true : undefined), 15000);
    // selections by clicks: a word, then the line
    await terminal.write(Buffer.from(`${ESC}[2J${ESC}[3;1Hone two-words three`));
    const word = await p.cell(5, 2);
    const copy = async () => {
      await vscode.env.clipboard.writeText('before the copy');
      await p.cdp.key(p.session, { key: 'C', code: 'KeyC', keyCode: 67, modifiers: Modifier.ctrl | Modifier.shift });
      return until('the clipboard changed', async () => {
        const t = await vscode.env.clipboard.readText();
        return t !== 'before the copy' ? t : undefined;
      }, 15000);
    };
    const saved = await vscode.env.clipboard.readText();
    try {
      await p.cdp.mouse(p.session, 'mouseMoved', word.x, word.y);
      await p.cdp.mouse(p.session, 'mousePressed', word.x, word.y, { clickCount: 2 });
      await p.cdp.mouse(p.session, 'mouseReleased', word.x, word.y, { clickCount: 2 });
      assert.equal(await copy(), 'two-words');
      await p.cdp.mouse(p.session, 'mousePressed', word.x, word.y, { clickCount: 3 });
      await p.cdp.mouse(p.session, 'mouseReleased', word.x, word.y, { clickCount: 3 });
      assert.equal(await copy(), 'one two-words three');
    } finally {
      await vscode.env.clipboard.writeText(saved);
    }
  });

  it('the wheel rules: arrows on the alternate screen with 1007, the history with Shift while the app has the mouse; Alt+drag selects a rectangle, Shift+click extends (rows 10, 11)', async () => {
    const p = await open();
    // the alternate screen, alternate scroll on: the wheel is the arrow keys
    await terminal.write(Buffer.from(`${ESC}[?1049h${ESC}[?1007h`));
    const mid = await p.cell(10, 10);
    p.take();
    await p.wheelLines(mid.x, mid.y, 3);
    // three arrows, all of them waited for: a late one would be taken for what the app was told by the Shift wheel below
    let arrows = '';
    await until('three arrows', async () => {
      arrows += p.take();
      return /^(\x1b\[B|\x1bOB){3}$/.test(arrows) ? true : undefined;
    }, 15000).catch((e) => {
      throw new Error(`${String(e)}; got ${JSON.stringify(arrows)}`);
    });
    await terminal.write(Buffer.from(`${ESC}[?1049l${ESC}[?1007l`));

    // mouse reporting on, Shift+wheel: the viewport scrolls instead, the app is told nothing
    await terminal.write(Buffer.from(Array.from({ length: 120 }, (_, i) => `row ${i}`).join('\r\n') + `${ESC}[?1000h${ESC}[?1006h`));
    const before = await terminal.snapshot();
    p.take();
    await p.cdp.wheel(p.session, mid.x, mid.y, -300, Modifier.shift);
    await until('the history shown with Shift', async () => ((await terminal.snapshot()).rows[0] !== before.rows[0] ? true : undefined), 15000);
    assert.equal(p.take(), '', 'the app was told nothing');
    await terminal.write(Buffer.from(`${ESC}[?1000l${ESC}[?1006l`));
    await p.cdp.wheel(p.session, mid.x, mid.y, 3000);
    await until('the end of the history', async () => ((await terminal.snapshot()).rows[0] === before.rows[0] ? true : undefined), 15000);

    // a rectangle by Alt+drag, and Shift+click extending a selection
    await terminal.write(Buffer.from(`${ESC}[2J${ESC}[3;1Habcdef\r\nghijkl\r\nmnopqr`));
    const saved = await vscode.env.clipboard.readText();
    const copy = async () => {
      await vscode.env.clipboard.writeText('before the copy');
      await p.cdp.key(p.session, { key: 'C', code: 'KeyC', keyCode: 67, modifiers: Modifier.ctrl | Modifier.shift });
      return until('the clipboard changed', async () => {
        const t = await vscode.env.clipboard.readText();
        return t !== 'before the copy' ? t : undefined;
      }, 15000);
    };
    try {
      const a = await p.cell(1, 2);
      const b = await p.cell(3, 4);
      await p.cdp.drag(p.session, a, b, Modifier.alt);
      assert.equal(await copy(), 'bcd\nhij\nnop');
      await p.cdp.drag(p.session, { x: a.x - 2, y: a.y }, await p.cell(2, 2), 0, 2);
      assert.equal(await copy(), 'bc');
      const far = await p.cell(4, 2);
      await p.cdp.mouse(p.session, 'mouseMoved', far.x, far.y, { modifiers: Modifier.shift });
      await p.cdp.mouse(p.session, 'mousePressed', far.x, far.y, { modifiers: Modifier.shift });
      await p.cdp.mouse(p.session, 'mouseReleased', far.x, far.y, { modifiers: Modifier.shift });
      assert.equal(await copy(), 'bcde');
    } finally {
      await vscode.env.clipboard.writeText(saved);
    }
  });

  it('the panel resize with an app: the counter is drawn again at the new size, wider and then narrower, with nothing left of the old (row 2)', async () => {
    const p = await openApp();
    void p;
    const rule = (rows: readonly string[]) => {
      const top = rows[0];
      return [...top].length === terminal.columns && top.startsWith('╭') && top.endsWith('╮');
    };
    const first = await terminal.snapshot();
    assert.ok(rule(first.rows), first.rows[0]);
    const was = terminal.columns;
    await vscode.commands.executeCommand('workbench.action.toggleSidebarVisibility');
    const wider = await until('the counter drawn at the new size', async () => {
      const s = await terminal.snapshot();
      return terminal.columns !== was && rule(s.rows) ? s : undefined;
    }, 20000);
    assert.ok(wider.rows.every((r) => [...r].length <= terminal.columns));
    await vscode.commands.executeCommand('workbench.action.toggleSidebarVisibility');
    const narrower = await until('the counter drawn at the old size', async () => {
      const s = await terminal.snapshot();
      return terminal.columns === was && rule(s.rows) ? s : undefined;
    }, 20000);
    // nothing of the wider drawing is left to the right of the box
    assert.ok(narrower.rows.every((r) => [...r].length <= was), narrower.rows.map((r) => r.length).join(','));
    assert.equal(narrower.rows.filter((r) => r.includes('Count: 0')).length, 1, 'the counter once');
  });

  it("the editor's font: a larger terminal font size makes cells larger and the screen fewer columns, told to the app (row 4)", async () => {
    const terminalConfig = vscode.workspace.getConfiguration('terminal.integrated');
    const was = terminalConfig.get<number>('fontSize');
    try {
      await terminalConfig.update('fontSize', 12, vscode.ConfigurationTarget.Global);
      const p = await open();
      await terminal.write(Buffer.from(`${ESC}[?2048h`));
      const small = terminal.columns;
      p.take();
      await terminalConfig.update('fontSize', 24, vscode.ConfigurationTarget.Global);
      await until('fewer columns', async () => (terminal.columns < small ? true : undefined), 20000);
      const report = await until('the size told', async () => {
        const got = p.take();
        return /\x1b\[48;\d+;(\d+);/.exec(got)?.[1];
      }, 20000);
      assert.equal(Number(report), terminal.columns);
    } finally {
      await terminalConfig.update('fontSize', was, vscode.ConfigurationTarget.Global);
    }
  });

  it("the terminal's line height and letter spacing: a larger line height makes fewer lines, a larger letter spacing fewer columns, told to the app", async () => {
    const terminalConfig = vscode.workspace.getConfiguration('terminal.integrated');
    const was = { lineHeight: terminalConfig.get<number>('lineHeight'), letterSpacing: terminalConfig.get<number>('letterSpacing') };
    try {
      await terminalConfig.update('lineHeight', 1, vscode.ConfigurationTarget.Global);
      await terminalConfig.update('letterSpacing', 0, vscode.ConfigurationTarget.Global);
      const p = await open();
      await terminal.write(Buffer.from(`${ESC}[?2048h`));
      const lines = terminal.lines;
      const columns = terminal.columns;
      p.take();
      await terminalConfig.update('lineHeight', 2, vscode.ConfigurationTarget.Global);
      await until('fewer lines', async () => (terminal.lines < lines ? true : undefined), 20000);
      const told = await until('the size told', async () => /\x1b\[48;(\d+);(\d+);/.exec(p.take())?.slice(1).map(Number), 20000);
      assert.deepEqual(told, [terminal.lines, terminal.columns]);
      assert.equal(terminal.columns, columns, 'the line height does not change the columns');
      await terminalConfig.update('letterSpacing', 6, vscode.ConfigurationTarget.Global);
      await until('fewer columns', async () => (terminal.columns < columns ? true : undefined), 20000);
    } finally {
      await terminalConfig.update('lineHeight', was.lineHeight, vscode.ConfigurationTarget.Global);
      await terminalConfig.update('letterSpacing', was.letterSpacing, vscode.ConfigurationTarget.Global);
    }
  });

  it("the app's requests: OSC 52 writes VS Code's clipboard, OSC 9;4 the status bar's progress, OSC 22 the pointer, and the answers are the emulator's (rows 13, 14, 15)", async () => {
    const p = await openApp();
    const saved = await vscode.env.clipboard.readText();
    try {
      await vscode.env.clipboard.writeText('before the osc');
      await terminal.write(Buffer.from(`${ESC}]52;c;${Buffer.from('from the app').toString('base64')}${ESC}\\`));
      assert.equal(await until('the clipboard written', async () => {
        const t = await vscode.env.clipboard.readText();
        return t !== 'before the osc' ? t : undefined;
      }, 15000), 'from the app');
      // never read: a query is answered with nothing of the clipboard
      p.take();
      await terminal.write(Buffer.from(`${ESC}]52;c;?${ESC}\\${ESC}[c`));
      const answer = await until('DA1', async () => {
        const got = p.take();
        return got.includes('c') ? got : undefined;
      }, 15000);
      assert.ok(!answer.includes('from the app'), 'the clipboard is never read by an app');
    } finally {
      await vscode.env.clipboard.writeText(saved);
    }
    await terminal.write(Buffer.from(`${ESC}]9;4;1;40${ESC}\\`));
    await until('the progress', async () => (api.progressOf(terminal)?.includes('40%') ? true : undefined), 15000);
    await terminal.write(Buffer.from(`${ESC}]9;4;0;0${ESC}\\`));
    await until('the progress gone', async () => (api.progressOf(terminal) === undefined ? true : undefined), 15000);
    // OSC 22: the pointer's shape, over the widget's host
    await terminal.write(Buffer.from(`${ESC}]22;crosshair${ESC}\\`));
    await until('the crosshair', async () => ((await p.inPage<string>("return [...t.querySelectorAll('canvas')].map((c) => c.style.cursor).join(',');")).includes('crosshair') ? true : undefined), 15000);
    // DECRQM: 2026 synchronized output yes, 2027 graphemes (the emulator's) answered
    const mode = async (n: number) => asked(p, `${ESC}[?${n}$p`, `${ESC}[?${n};`, /\$y$/);
    assert.match(await mode(2026), /\x1b\[\?2026;[12]\$y/);
    assert.match(await mode(2027), /\x1b\[\?2027;\d\$y/);
    assert.match(await asked(p, `${ESC}[>q`, `${ESC}P>|`), /twk-vscode/);
  });

  it('sixel images, where the capabilities say so, are drawn by the widget as pixels (row 17)', async () => {
    const twk = vscode.workspace.getConfiguration('twk');
    await twk.update('terminal.capabilities', { graphics: 'sixel' }, vscode.ConfigurationTarget.Global);
    try {
      const p = await openApp();
      // a 6x6 pixel red block at the top left, cells 1 to 2
      await terminal.write(Buffer.from(`${ESC}[1;1H${ESC}Pq#0;2;100;0;0#0!8~${ESC}\\`));
      const at = await p.cell(0, 0);
      const px = await until('the image drawn', async () => {
        const c = await p.pixel(at.x - 3, at.y - 8);
        return c[0] > 200 && c[1] < 60 ? c : undefined;
      }, 15000);
      assert.ok(px);
    } finally {
      await twk.update('terminal.capabilities', undefined, vscode.ConfigurationTarget.Global);
    }
  });

  it('the pick mode: a click picks its cell and nothing else gets it, Escape ends it telling none (row 18)', async () => {
    const p = await open();
    const picks: (unknown | null)[] = [];
    const listening = terminal.onDidPick((cell) => picks.push(cell));
    try {
      await terminal.write(Buffer.from(`${ESC}[?1000h${ESC}[?1006h`));
      p.take();
      terminal.pick(true);
      const at = await p.cell(7, 4);
      await p.cdp.click(p.session, at.x, at.y, 'left');
      const picked = await until('the cell picked', async () => picks[0] as { x: number; y: number } | undefined);
      assert.deepEqual([picked.x, picked.y], [7, 4]);
      assert.equal(p.take(), '', 'the app got no click while picking');
      await p.cdp.wheel(p.session, at.x, at.y, 100);
      assert.equal(p.take(), '', 'nor the wheel');
      await p.cdp.key(p.session, { key: 'Escape', code: 'Escape', keyCode: 27 });
      await until('the pick ended with none', async () => (picks.includes(null) ? true : undefined));
      await p.cdp.click(p.session, at.x, at.y, 'left');
      assert.equal(await p.sends(`${ESC}[<0;8;5M${ESC}[<0;8;5m`, 'a click after the pick'), `${ESC}[<0;8;5M${ESC}[<0;8;5m`);
    } finally {
      listening.dispose();
    }
  });

  it(`Developer: Reload Webviews: the terminal comes back, the app draws again and takes keys, the status bar names the profile (rows 24, 26)`, async () => {
    await twk().update('terminal.profile', 'twk', vscode.ConfigurationTarget.Global);
    await openApp();
    assert.match(api.terminalStatus() ?? '', /^twk \d+x\d+ · twk/);
    page!.close();
    await vscode.commands.executeCommand('workbench.action.webview.reloadWebviewAction');
    page = await Page.of(terminal);
    await page.inPage<void>('d.querySelector("textarea").focus();');
    // the new page starts empty: the extension replays the modes the app had set (the alternate screen first), then the app, told the size again, draws it there
    await shows(terminal, 'Count: 0', 'alternate');
    await page.cdp.key(page.session, { key: 'ArrowUp', code: 'ArrowUp', keyCode: 38 });
    await shows(terminal, 'Count: 1');
    await page.cdp.key(page.session, { key: 'q', code: 'KeyQ', keyCode: 81, text: 'q' });
    await shows(terminal, 'the app went away', 'normal');
  });

  // last: a file opened by a link in the window, and VS Code's accessibility setting changed after it ends the run (as does no other case here)
  it('an OSC 8 link is clicked in the widget: a file of the workspace is opened at its line, one outside it refused (row 12)', async () => {
    const p = await open();
    const inside = path.join(path.dirname(scratchCounter().fsPath), 'link.dart');
    fs.writeFileSync(inside, 'a\nb\nc\n');
    const uri = `${vscode.Uri.file(inside).toString()}#2`;
    await terminal.write(Buffer.from(`${ESC}[2;1H${ESC}]8;;${uri}${ESC}\\the link${ESC}]8;;${ESC}\\`));
    const at = await p.cell(2, 1);
    await p.cdp.mouse(p.session, 'mouseMoved', at.x, at.y);
    const cursor = await until('the pointer over the link', async () => {
      const c = await p.inPage<string>('return t.style.cursor;');
      return c === 'pointer' ? c : undefined;
    }, 15000);
    assert.ok(cursor);
    assert.equal(await p.inPage<string>('return t.title;'), uri, 'the uri as the tooltip');
    await p.cdp.click(p.session, at.x, at.y, 'left');
    await until('the editor at line 2', async () =>
      vscode.window.visibleTextEditors.find((e) => e.document.uri.fsPath === inside && e.selection.active.line === 1),
    );
    // a file outside the workspace: the click is refused (isSafeLink), the inside link after it still opens
    const outsideDir = fs.mkdtempSync(path.join(os.tmpdir(), 'twk-outside-'));
    try {
      const outside = path.join(outsideDir, 'secret.dart');
      fs.writeFileSync(outside, 'x\ny\n');
      await terminal.write(Buffer.from(`${ESC}[4;1H${ESC}]8;;${vscode.Uri.file(outside).toString()}#2${ESC}\\the outside${ESC}]8;;${ESC}\\`));
      const out = await p.cell(2, 3);
      await p.cdp.mouse(p.session, 'mouseMoved', out.x, out.y);
      await p.cdp.click(p.session, out.x, out.y, 'left');
      await p.cdp.click(p.session, at.x, at.y, 'left');
      // the text editor closed (the terminal is an editor too, and stays)
      const tab = vscode.window.tabGroups.all.flatMap((g) => g.tabs).find((t) => (t.input as { uri?: vscode.Uri })?.uri?.fsPath === inside);
      assert.ok(tab && (await vscode.window.tabGroups.close(tab)));
      await p.cdp.click(p.session, out.x, out.y, 'left');
      await p.cdp.click(p.session, at.x, at.y, 'left');
      await until('the inside file again', async () => vscode.window.visibleTextEditors.find((e) => e.document.uri.fsPath === inside));
      assert.ok(
        !vscode.window.visibleTextEditors.some((e) => e.document.uri.fsPath === outside) && !vscode.workspace.textDocuments.some((d) => d.uri.fsPath === outside),
        'the file outside the workspace was not opened',
      );
    } finally {
      fs.rmSync(outsideDir, { recursive: true, force: true });
    }
  });
});
