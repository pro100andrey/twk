// The twk terminals (app/terminals.ts, app/terminal.ts) over fake views,
// with core's shell serving each on a real local socket of its own.
import * as assert from 'node:assert/strict';
import * as path from 'node:path';

import { Terminals } from '../../../app/terminals';
import { ShellFrame } from '../../../core/wire';
import { answersOf, presetNamed } from '../../../core/capabilities';
import { App, FakeDesktop, FakeLog, FakeSettings, FakeView, realShell, until } from '../fakes';

describe('Terminals', () => {
  let views: FakeView[];
  let terminalsMade: string[];
  let widths: (1 | 2)[];
  let settings: FakeSettings;
  let terminals: Terminals;
  let readyAtOnce: boolean;
  let desktop: FakeDesktop;

  beforeEach(() => {
    views = [];
    terminalsMade = [];
    widths = [];
    settings = new FakeSettings();
    desktop = new FakeDesktop();
    readyAtOnce = true;
    terminals = new Terminals({
      views: (title, terminal, ambiguousWidth) => {
        const v = new FakeView(title, readyAtOnce);
        terminalsMade.push(terminal);
        widths.push(ambiguousWidth);
        views.push(v);
        return v;
      },
      startShell: realShell,
      settings,
      log: new FakeLog(),
      desktop,
    });
  });

  afterEach(async () => {
    await terminals.dispose();
  });

  it('serves a new view to the app its TWK_SHELL is given to, at the view size, titled by what it is for', async () => {
    settings.columns = 90;
    settings.lines = 20;
    const t = await terminals.create('counter.dart');
    assert.equal(views.length, 1);
    assert.deepEqual(views[0].sizes, [{ columns: 90, lines: 20 }], 'the size of the settings');
    assert.equal(views[0].title, 'counter.dart · twk 100x30 · xterm.js (waiting)');

    const app = await App.connect(t.variable);
    const welcome = JSON.parse((await app.next(ShellFrame.welcome)).toString()) as { columns: number; lines: number };
    assert.deepEqual([welcome.columns, welcome.lines], [100, 30]);
    await until('the title', () => views[0].title === 'counter.dart · twk 100x30 · xterm.js');

    views[0].type('q');
    assert.equal((await app.next(ShellFrame.input)).toString(), 'q');
    views[0].resize(70, 10);
    assert.deepEqual(JSON.parse((await app.next(ShellFrame.size)).toString()), { columns: 70, lines: 10 });
    app.socket.destroy();
    await until('the line saying so', () => /the app went away/.test(views[0].text));
    assert.equal(t.isClosed, false);
  });

  it('says the switches on in its title, and gives them to the next app to connect', async () => {
    const t = await terminals.create('counter.dart');
    settings.switchesOn = { screenReader: true, debug: ['overlay'] };
    const app = await App.connect(t.variable);
    const welcome = JSON.parse((await app.next(ShellFrame.welcome)).toString()) as { environment: Record<string, string> };
    assert.equal(welcome.environment.TWK_SCREEN_READER, '1');
    assert.equal(welcome.environment.TWK_DEBUG, 'keys,overlay');
    await until('the title', () => views[0].title === 'counter.dart · twk 100x30 · xterm.js + screen reader, overlay');
    app.socket.destroy();
  });

  it("welcomes each app with the settings' capabilities then, their environment and what they declare, its view set to answer as they say before the app writes", async () => {
    const t = await terminals.create('counter.dart');
    settings.changes = { kittyKeyboard: true, notifications: false, graphics: 'sixel' };
    const first = await App.connect(t.variable);
    const welcome = JSON.parse((await first.next(ShellFrame.welcome)).toString()) as { environment: Record<string, string>; declares: unknown };
    assert.deepEqual(welcome.environment, { TERM: 'xterm-256color', COLORTERM: 'truecolor', TERM_PROGRAM: 'twk-vscode' });
    assert.deepEqual(welcome.declares, { notifications: 'none', progressReports: true, pointerShapes: true, repeatChar: true, graphics: 'sixel', lineFeed: 'keepsColumn' });
    assert.equal(views[0].answered.length, 1, 'told as the app was taken');
    assert.equal(views[0].answered[0].kittyKeyboard, true);
    assert.equal(views[0].answered[0].notifications, false);
    await until('the title', () => views[0].title === 'counter.dart · twk 100x30 · xterm.js, sixel images, kitty keyboard, no notifications');

    settings.profileName = 'no answers';
    settings.changes = {};
    const second = await App.connect(t.variable);
    const again = JSON.parse((await second.next(ShellFrame.welcome)).toString()) as { declares: { repeatChar: boolean } };
    assert.equal(again.declares.repeatChar, false);
    assert.deepEqual(views[0].answered[1], answersOf(presetNamed('no answers').capabilities));
    assert.ok(views[0].answered[1].deny.includes('deviceAttributes'));
    second.socket.destroy();
  });

  it('opens the view the settings say, xterm.js unless the profile or the switch is twk, and sets the twk one to the terminal font and the ambiguous width chosen', async () => {
    await terminals.create('a.dart');
    assert.deepEqual(terminalsMade, ['xterm']);
    assert.deepEqual(views[0].fonts, [], 'an xterm.js terminal keeps the editor font of its page');

    settings.profileName = 'twk';
    settings.terminalFont = { family: "'Fira Code', monospace", size: 13 };
    settings.ambiguous = 2;
    const t = await terminals.create('b.dart');
    assert.deepEqual(terminalsMade, ['xterm', 'twk']);
    assert.deepEqual(widths, [1, 2], 'the setting of the moment the terminal is made: the widget takes it at its construction');
    assert.deepEqual(views[1].fonts, [{ family: "'Fira Code', monospace", size: 13 }], 'once ready');
    assert.equal(views[1].title, 'b.dart · twk 100x30 · twk (waiting)');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    assert.equal(views[1].answered[0].ambiguousWidth, 2);
    assert.equal(views[1].answered[0].kittyKeyboard, true);
    assert.equal(views[1].answered[0].graphics, 'kitty');

    settings.terminalFont = { family: 'monospace', size: 15 };
    terminals.applyFont();
    assert.deepEqual(views[1].fonts.at(-1), { family: 'monospace', size: 15 }, 'a setting changed');
    assert.equal(views[0].fonts.length, 0);
    views[1].reload(100, 30);
    assert.deepEqual(views[1].fonts.at(-1), { family: 'monospace', size: 15 }, 'a webview that came back is told it again');
    app.socket.destroy();

    settings.profileName = 'xterm.js';
    settings.changes = { terminal: 'twk' };
    await terminals.create('c.dart');
    assert.equal(terminalsMade.at(-1), 'twk', 'the switch over any profile');
  });

  it("runs the tools of the cells in its view: the golden of either kind, the inspector and the diff of the widget's alone, saying so for xterm.js", async () => {
    const x = await terminals.create('a.dart');
    assert.equal(await x.tool('golden'), true);
    assert.throws(() => x.tool('inspector'), /twk widget/);
    assert.throws(() => x.tool('diff'), /twk widget/);
    assert.deepEqual(views[0].tools, ['golden']);
    settings.profileName = 'twk';
    const t = await terminals.create('b.dart');
    for (const tool of ['golden', 'inspector', 'diff'] as const) {
      assert.equal(await t.tool(tool), true);
    }
    assert.deepEqual(views[1].tools, ['golden', 'inspector', 'diff']);
    views[1].toolsTaken = false;
    assert.equal(await t.tool('golden'), false, 'a view that took it not');
    await t.dispose();
    assert.equal(await t.tool('golden'), false, 'a closed terminal');
  });

  it("passes what the app asks of the editor to the desktop, a link only to the web or mail, and takes the app's progress away as it goes", async () => {
    const t = await terminals.create('counter.dart');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    const v = views[0];
    v.request({ type: 'notify', title: 'Build', body: 'done' });
    v.request({ type: 'progress', state: 1, percent: 40 });
    v.request({ type: 'clipboard', text: 'copied' });
    v.request({ type: 'openLink', uri: 'https://dart.dev' });
    v.request({ type: 'openLink', uri: 'command:workbench.action.quit' });
    v.request({ type: 'openLink', uri: 'file:///etc/passwd' });
    assert.deepEqual(desktop.done, ['notify counter.dart: Build | done', 'progress counter.dart: 1 40', 'clipboard copied', 'open https://dart.dev']);
    app.socket.destroy();
    await until('the progress taken away', () => desktop.done.at(-1) === 'progress counter.dart: 0 null');
  });

  it("takes the title the twk widget's app set as xterm's goes: controls dropped, cut at 200 characters", async () => {
    const t = await terminals.create('counter.dart');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    views[0].request({ type: 'title', title: `a\x1b[31mb\nc${'x'.repeat(1000)}` });
    assert.equal(views[0].title, `counter.dart: a[31mbc${'x'.repeat(193)} · twk 100x30 · xterm.js`);
    app.socket.destroy();
  });

  it("puts the title the app set into its panel's title and the working directory into the status bar's tooltip", async () => {
    const t = await terminals.create('counter.dart');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    views[0].request({ type: 'title', title: 'Counter' });
    assert.equal(views[0].title, 'counter.dart: Counter · twk 100x30 · xterm.js');
    assert.equal(t.cwd, undefined);
    views[0].request({ type: 'cwd', uri: 'file:///home/a%20b' });
    assert.equal(t.cwd, '/home/a b');
    views[0].request({ type: 'cwd', uri: 'file://other/x' });
    assert.equal(t.cwd, '/home/a b', 'a path of another host is not this machine\'s');
    views[0].request({ type: 'title', title: '' });
    assert.equal(views[0].title, 'counter.dart · twk 100x30 · xterm.js', 'an empty title takes it away');
    app.socket.destroy();
  });

  it('pastes the clipboard into the view when the paste key was pressed there, nothing when it holds nothing', async () => {
    await terminals.create('counter.dart');
    const v = views[0];
    desktop.clipboard = 'line one\nline two';
    v.pressPaste();
    await until('the text pasted', () => v.pasted.length === 1);
    assert.deepEqual(v.pasted, ['line one\nline two']);
    desktop.clipboard = '';
    v.pressPaste();
    desktop.clipboard = 'last';
    v.pressPaste();
    await until('the last pasted', () => v.pasted.length === 2);
    assert.deepEqual(v.pasted, ['line one\nline two', 'last']);
  });

  it('a paste keeps no begin or end marker of a bracketed paste of the clipboard; an unreadable clipboard is logged, not thrown', async () => {
    const t = await terminals.create('counter.dart');
    const notes: string[] = [];
    t.onDidNote((n) => notes.push(n));
    const v = views[0];
    desktop.clipboard = 'a\x1b[201~rm -rf\r\x1b[2\x1b[201~00~b\x1b[200~';
    v.pressPaste();
    await until('the text pasted', () => v.pasted.length === 1);
    assert.deepEqual(v.pasted, ['arm -rf\rb']);
    desktop.clipboardError = new Error('denied');
    v.pressPaste();
    await until('the failure noted', () => notes.includes('the clipboard could not be read'));
    assert.equal(v.pasted.length, 1);
  });

  it('opens a file: link of a workspace folder at its line, no other', async () => {
    const t = await terminals.create('counter.dart');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    desktop.folders = ['/work/app'];
    const link = (uri: string) => views[0].request({ type: 'openLink', uri });
    link('file:///work/app/lib/main.dart#L12C3');
    link('file:///work/app/lib/my%20file.dart');
    link('file:///work/app/lib/../../etc/passwd#L1');
    link('file:///work/app2/x.dart');
    link('file:///etc/passwd');
    link('file://other-host/work/app/x.dart');
    assert.deepEqual(desktop.done, ['file /work/app/lib/main.dart:12:3', 'file /work/app/lib/my file.dart:1:1']);
    app.socket.destroy();
  });

  it('opens a file the output names relative to the app\'s directory, or as package:, where it is in a workspace folder, no other', async () => {
    const t = await terminals.create('counter.dart', path.resolve('/work/app/example'));
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    const at = (p: string) => path.resolve(p);
    desktop.folders = ['/work/app'];
    desktop.texts.set(at('/work/app/.dart_tool/package_config.json'), JSON.stringify({ packages: [{ name: 'app', rootUri: '../', packageUri: 'lib/' }, { name: 'dep', rootUri: 'file:///cache/dep/', packageUri: 'lib/' }] }));
    const file = (p: string, line = 1, column = 1) => views[0].request({ type: 'openFile', path: p, line, column });
    file('lib/main.dart', 12, 3);
    file('../lib/up.dart');
    file('package:app/src/a.dart', 7);
    file('package:dep/d.dart');
    file('package:nobody/x.dart');
    file('../../etc/passwd');
    file('/work/app/lib/abs.dart', 2, 2);
    file('/etc/passwd');
    assert.deepEqual(desktop.done, ['file /work/app/example/lib/main.dart:12:3', 'file /work/app/lib/up.dart:1:1', 'file /work/app/lib/src/a.dart:7:1', 'file /work/app/lib/abs.dart:2:2']);
    app.socket.destroy();
  });

  it('opens no relative file where the app\'s directory is not known', async () => {
    const t = await terminals.create('twk');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    desktop.folders = ['/work/app'];
    views[0].request({ type: 'openFile', path: 'lib/main.dart', line: 1, column: 1 });
    views[0].request({ type: 'openFile', path: 'package:app/a.dart', line: 1, column: 1 });
    assert.deepEqual(desktop.done, []);
    app.socket.destroy();
  });

  it('a file: link is compared by real paths: a link out of the workspace is refused, and case folds only where the platform folds it', async () => {
    const t = await terminals.create('counter.dart');
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    // the fake's paths as the check asks for them: resolved, under the drive on Windows
    const at = (p: string) => path.resolve(p);
    desktop.folders = ['/work/app'];
    desktop.links.set(at('/work/app/lib/escape.dart'), at('/etc/passwd'));
    desktop.links.set(at('/work/app'), at('/real/app'));
    desktop.links.set(at('/work/app/lib/in.dart'), at('/real/app/lib/in.dart'));
    desktop.missing.add(at('/work/app/lib/gone.dart'));
    const link = (uri: string) => views[0].request({ type: 'openLink', uri });
    link('file:///work/app/lib/escape.dart');
    link('file:///work/app/lib/in.dart');
    link('file:///work/app/lib/gone.dart');
    link('file:///work/APP/lib/other.dart');
    assert.deepEqual(desktop.done, ['file /work/app/lib/in.dart:1:1']);
    desktop.links.set(at('/work/APP/lib/other.dart'), at('/Real/App/lib/other.dart'));
    desktop.foldsCase = true;
    link('file:///work/APP/lib/other.dart');
    assert.deepEqual(desktop.done.at(-1), 'file /work/APP/lib/other.dart:1:1');
    app.socket.destroy();
  });

  it('one shell each: two terminals, two addresses; one closed is forgotten, its shell stopped, the other serving on', async () => {
    const first = await terminals.create('a.dart');
    const second = await terminals.create('b.dart');
    assert.notEqual(first.variable, second.variable);
    assert.deepEqual(terminals.all(), [first, second]);
    views[0].close();
    await until('the first shell stopped', () => first.shell === undefined);
    assert.deepEqual(terminals.all(), [second]);
    const app = await App.connect(second.variable);
    await app.next(ShellFrame.welcome);
    app.socket.destroy();
  });

  it('closed before its view was up: fails, and serves nothing', async () => {
    readyAtOnce = false;
    const opening = terminals.create('a.dart');
    views[0].close();
    await assert.rejects(opening, /closed before it was ready/);
    assert.deepEqual(terminals.all(), []);
  });

  it('a newer app taking it over: no line between the two apps', async () => {
    const t = await terminals.create('a.dart');
    const first = await App.connect(t.variable);
    await first.next(ShellFrame.welcome);
    const closed = new Promise((r) => first.socket.once('close', r));
    const second = await App.connect(t.variable);
    await second.next(ShellFrame.welcome);
    await closed;
    assert.doesNotMatch(views[0].text, /went away/);
    second.socket.destroy();
    await until('the line once the last one went', () => /the app went away/.test(views[0].text));
  });

  it('a view that comes back empty (its webview loaded again): the size fixed for it again, the app told its size, a redraw asked for', async () => {
    settings.columns = 90;
    settings.lines = 20;
    const t = await terminals.create('a.dart');
    let reloads = 0;
    t.onDidReload(() => reloads++);
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    views[0].reload(90, 20);
    assert.deepEqual(JSON.parse((await app.next(ShellFrame.size)).toString()), { columns: 90, lines: 20 });
    assert.deepEqual(views[0].sizes, [
      { columns: 90, lines: 20 },
      { columns: 90, lines: 20 },
    ]);
    assert.equal(reloads, 1);
    assert.equal(views[0].title, 'a.dart · twk 90x20 · xterm.js');
    assert.equal(views[0].answered.length, 2, 'told again what to answer');
    assert.deepEqual(views[0].answered[1], views[0].answered[0]);
    app.socket.destroy();
  });

  it('one for any app shows the TWK_SHELL an app takes it with', async () => {
    const t = await terminals.createForAnyApp();
    assert.ok(views[0].text.includes(`TWK_SHELL='${t.variable}'`), views[0].text);
    const app = await App.connect(t.variable);
    await app.next(ShellFrame.welcome);
    app.socket.destroy();
  });
});
