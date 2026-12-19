// Each switch of the twk terminal against twk itself: a twk app
// (packages/twk_core/test/terminal/info_app.dart, in a Dart VM of its own)
// opens the terminal its TWK_SHELL names, served by core's shell over twk's
// emulator without a page (headless.ts) with the answers the switches say,
// welcomed as app/terminal.ts welcomes it, and prints what twk found out:
// it is held to what the switch says. Then keys, encoded as kitty's
// keyboard protocol where the app pushed it, read back as the keys they are.
import * as assert from 'node:assert/strict';
import { ChildProcess, execFile, spawn } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import { Capabilities, answersOf, choiceOf, declarationOf, environmentOf } from '../../../core/capabilities';
import { TerminalShell } from '../../../core/shell';
import { loadHeadless, headlessTerminal } from '../headless';
import { shellOnTcp } from '../fakes';

/** From out/test/unit/webview, where this runs compiled, to the repository's root. */
const root = path.resolve(__dirname, '../../../../../..');
const appSource = path.join(root, 'packages', 'twk_core', 'test', 'terminal', 'info_app.dart');

/** What info_app.dart prints of `TerminalInfo`. */
interface Found {
  colorMode: string;
  answeredQueries: boolean;
  synchronizedOutput: boolean;
  kittyKeyboard: boolean;
  kittyKeyboardFlags: number;
  graphics: string;
  cellPixelWidth: number;
  cellPixelHeight: number;
  notifications: string;
  progressReports: boolean;
  pointerShapes: boolean;
  repeatChar: boolean;
  ambiguousWidth: number;
  bidi: string;
}

/** A key as the emulator takes it: a `KeyCode`'s name, the text of a `char` key, the `Mod` bits, a `KeyKind`'s name. */
interface Key {
  readonly code: string;
  readonly char?: string;
  readonly modifiers?: number;
  readonly kind?: 'press' | 'repeat' | 'release';
  readonly kittyCode?: number;
}

const shift = 1;
const alt = 2;
const ctrl = 4;

/** A twk terminal of the emulator without a page, as the extension makes one of a webview. */
class HeadlessTwkTerminal {
  readonly term = headlessTerminal(60, 12);
  shell: TerminalShell | undefined;

  constructor(private readonly capabilities: Capabilities) {
    // the terminal's own answers (DECRQM, DA1, CPR, the colours) come as its input
    this.term.onInput((d, binary) => this.shell?.input(Buffer.from(d, binary ? 'latin1' : 'utf8')));
  }

  async start(temporaryRoot: string): Promise<void> {
    const term = this.term;
    this.shell = await TerminalShell.start(
      {
        columns: term.columns,
        lines: term.lines,
        write: (bytes) => {
          term.write(bytes);
          return Promise.resolve();
        },
      },
      {
        welcome: () => {
          this.term.configure(answersOf(this.capabilities));
          return { environment: environmentOf(this.capabilities), declares: declarationOf(this.capabilities) };
        },
        onEvent: () => {},
        temporaryRoot,
        tcp: shellOnTcp,
      },
    );
  }

  /** Types [key], encoded by the emulator as the app pushed kitty's keyboard flags. */
  press(key: Key): void {
    this.term.sendKey(key.code, key.char ?? '', key.modifiers ?? 0, key.kind ?? 'press', key.kittyCode ?? 0);
  }

  private disposed = false;

  async dispose(): Promise<void> {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    await this.shell?.stop();
  }
}

/** The environment of the app: this process's, none of twk's own variables in it but its TWK_SHELL, and not CI's (an app in CI writes plain text). */
function appEnvironment(variable: string): NodeJS.ProcessEnv {
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith('TWK_') && k !== 'NO_COLOR'));
  return { ...env, CI: 'false', TWK_SHELL: variable };
}

describe('what twk finds out about the twk terminal, switch by switch', function () {
  this.timeout(180000);
  let dir: string;
  let kernel: string;
  /** The apps started and their terminals: what a test that failed left is ended after it. */
  const running: { readonly app: ChildProcess; readonly terminal: HeadlessTwkTerminal }[] = [];

  before(loadHeadless);

  before(async () => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'twk-probe-'));
    kernel = path.join(dir, 'info_app.dill');
    await new Promise<void>((resolve, reject) =>
      execFile('dart', ['compile', 'kernel', appSource, '-o', kernel], { cwd: root, timeout: 150000 }, (e, _out, err) =>
        e ? reject(new Error(`${e.message}\n${err}`)) : resolve(),
      ),
    );
  });

  afterEach(async () => {
    for (const { app, terminal } of running.splice(0)) {
      if (app.exitCode === null && app.signalCode === null) {
        app.kill();
      }
      await terminal.dispose();
    }
  });

  after(() => fs.rmSync(dir, { recursive: true, force: true }));

  /** Starts info_app.dart on a terminal of [capabilities]; [lines], what it prints, line by line. */
  async function run(capabilities: Capabilities, args: string[] = []) {
    const t = new HeadlessTwkTerminal(capabilities);
    await t.start(dir);
    const p = spawn('dart', [kernel, ...args], { cwd: root, env: appEnvironment(t.shell!.variable), stdio: ['ignore', 'pipe', 'pipe'] });
    running.push({ app: p, terminal: t });
    let out = '';
    let err = '';
    p.stdout!.on('data', (b: Buffer) => (out += b.toString('utf8')));
    p.stderr!.on('data', (b: Buffer) => (err += b.toString('utf8')));
    const ended = new Promise<number | null>((r) => p.on('exit', (code) => r(code)));
    const lines = async (n: number): Promise<string[]> => {
      const end = Date.now() + 20000;
      while (out.split('\n').length <= n) {
        if (Date.now() > end) {
          throw new Error(`no ${n} lines from the app in 20 s; out:\n${out}\nerr:\n${err}`);
        }
        await new Promise((r) => setTimeout(r, 20));
      }
      return out.split('\n').slice(0, n);
    };
    const found = async (): Promise<Found> => {
      const [line] = await lines(1);
      return JSON.parse(line) as Found;
    };
    const done = async () => assert.equal(await ended, 0, `the app's exit; err:\n${err}`);
    /** Resolves once the app's push of kitty's keyboard flags reached the terminal, so that what is typed after is encoded by them. */
    const kittyPushed = async (): Promise<void> => {
      const end = Date.now() + 20000;
      while (t.term.keyboardFlags() === 0) {
        if (Date.now() > end) {
          throw new Error(`no kitty keyboard flags pushed by the app in 20 s; out:\n${out}\nerr:\n${err}`);
        }
        await new Promise((r) => setTimeout(r, 20));
      }
    };
    return { t, found, lines, done, kittyPushed };
  }

  async function foundWith(preset: string, changes: object = {}): Promise<Found> {
    const app = await run(choiceOf(preset, changes).capabilities);
    const f = await app.found();
    await app.done();
    return f;
  }

  it('twk: 24-bit color, synchronized output, a cell of 9x18 pixels, notifications by OSC 777, progress, pointer shapes and REP as declared, kitty keyboard and images', async () => {
    const f = await foundWith('twk');
    assert.equal(f.colorMode, 'trueColor');
    assert.equal(f.answeredQueries, true);
    assert.equal(f.synchronizedOutput, true);
    assert.deepEqual([f.cellPixelWidth, f.cellPixelHeight], [9, 18]);
    assert.equal(f.notifications, 'osc777');
    assert.equal(f.progressReports, true);
    assert.equal(f.pointerShapes, true);
    assert.equal(f.repeatChar, true);
    assert.equal(f.kittyKeyboard, true);
    assert.equal(f.graphics, 'kitty');
    assert.equal(f.ambiguousWidth, 1);
    assert.equal(f.bidi, 'app');
  });

  it('the colours: 256, 16, none', async () => {
    assert.equal((await foundWith('256 colors')).colorMode, 'ansi256');
    assert.equal((await foundWith('16 colors')).colorMode, 'ansi16');
    assert.equal((await foundWith('no color')).colorMode, 'none');
  });

  it('everything: kitty keyboard with disambiguation and alternate keys, sixel images', async () => {
    const f = await foundWith('everything');
    assert.equal(f.kittyKeyboard, true);
    assert.equal(f.kittyKeyboardFlags, 5);
    assert.equal(f.graphics, 'sixel');
  });

  it("iTerm2's images, as declared", async () => {
    assert.equal((await foundWith('twk', { graphics: 'iterm2' })).graphics, 'iterm2');
  });

  it('no synchronized output; no cell size', async () => {
    assert.equal((await foundWith('no synchronized output')).synchronizedOutput, false);
    // CSI 16 t is the one the switch holds back: the emulator still answers CSI 14 t, from which twk's probe has the cell too
    await foundWith('twk', { cellSize: false });
  });

  it('bare: none of notifications, progress, pointer shapes or REP, though TERM would say xterm', async () => {
    const f = await foundWith('bare');
    assert.equal(f.notifications, 'none');
    assert.equal(f.progressReports, false);
    assert.equal(f.pointerShapes, false);
    assert.equal(f.repeatChar, false);
    assert.equal(f.synchronizedOutput, false);
    assert.equal(f.answeredQueries, true);
  });

  it('no answers: the probe timed out, nothing that has to be asked', async () => {
    const f = await foundWith('no answers');
    assert.equal(f.answeredQueries, false);
    assert.equal(f.synchronizedOutput, false);
    assert.equal(f.kittyKeyboard, false);
  });

  it("kitty keyboard: Escape, Ctrl and Alt keys encoded as the app pushed, read back as those keys", async () => {
    const app = await run(choiceOf('everything', {}).capabilities, ['keys']);
    assert.equal((await app.found()).kittyKeyboard, true);
    await app.kittyPushed();
    app.t.press({ code: 'escape' });
    app.t.press({ code: 'char', char: 'c', modifiers: ctrl });
    app.t.press({ code: 'char', char: 'x', modifiers: alt });
    app.t.press({ code: 'enter', modifiers: shift });
    app.t.press({ code: 'char', char: 'a' });
    app.t.press({ code: 'char', char: 'q', modifiers: ctrl });
    const lines = await app.lines(7);
    await app.done();
    assert.deepEqual(lines.slice(1), ['key escape "" 0', 'key char "c" 4', 'key char "x" 2', 'key enter "" 1', 'key char "a" 0', 'key char "q" 4']);
  });

  it('kitty keyboard, all flags pushed over twk: the text, its release, Enter, a release of an arrow and a shortcut as escape codes, read back as those keys', async () => {
    const app = await run(choiceOf('everything', {}).capabilities, ['keys']);
    assert.equal((await app.found()).kittyKeyboard, true);
    await app.kittyPushed();
    // the app pushed disambiguation, and the person's terminal setting pushes the rest on it
    app.t.term.write(Buffer.from('\x1b[>31u'));
    app.t.press({ code: 'modifier', modifiers: shift, kittyCode: 57441 });
    app.t.press({ code: 'char', char: 'A', modifiers: shift });
    app.t.press({ code: 'char', char: 'A', modifiers: shift, kind: 'release' });
    app.t.press({ code: 'enter' });
    app.t.press({ code: 'up', kind: 'release' });
    app.t.press({ code: 'char', char: 'c', modifiers: ctrl });
    app.t.press({ code: 'char', char: 'q', modifiers: ctrl });
    const lines = await app.lines(8);
    await app.done();
    // Shift itself is a key now (flag 8 reports it), with its own bit held
    assert.deepEqual(lines.slice(1), ['key modifier "" 1', 'key char "A" 0', 'key char "A" 0', 'key enter "" 0', 'key up "" 0', 'key char "c" 4', 'key char "q" 4']);
  });
});
