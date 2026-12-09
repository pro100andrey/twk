// The extension's shell against an app's end of the wire written here
// (what twk_core's SocketLink sends), over a real local socket (a Unix
// domain socket, or TCP on 127.0.0.1 on Windows, as the extension's); the
// address TWK_SHELL holds.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import { fromVariable, toVariable } from '../../../core/address';
import { TerminalPane, TerminalShell, Welcome, shellTemporaryRoot } from '../../../core/shell';
import { AppFrame, ShellFrame, Wire, frame } from '../../../core/wire';
import { App, connectLocal, shellOnTcp } from '../fakes';

class FakePane implements TerminalPane {
  columns = 100;
  lines = 30;
  readonly written: Buffer[] = [];
  write(bytes: Uint8Array): Promise<void> {
    this.written.push(Buffer.from(bytes));
    return Promise.resolve();
  }
  get text(): string {
    return Buffer.concat(this.written).toString('latin1');
  }
}

describe('TerminalShell', () => {
  let root: string;
  let pane: FakePane;
  let shell: TerminalShell;
  const xterm: Welcome = { environment: { TERM: 'xterm-256color', COLORTERM: 'truecolor' }, declares: {} };
  let welcomes: Welcome[] = [];
  const events: string[] = [];
  const logged: string[] = [];
  const start = (temporaryRoot = root, tcp = shellOnTcp) =>
    TerminalShell.start(pane, {
      welcome: () => welcomes.shift() ?? xterm,
      onEvent: (e) => events.push(e),
      temporaryRoot,
      tcp,
      log: (m) => logged.push(m),
    });

  beforeEach(async () => {
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'twk-vscode-'));
    pane = new FakePane();
    welcomes = [];
    events.length = 0;
    logged.length = 0;
    shell = await start();
  });

  afterEach(async () => {
    await shell.stop();
    fs.rmSync(root, { recursive: true, force: true });
  });

  it('welcomes an app with the size and the environment, and passes output and input', async () => {
    const app = await App.connect(shell.variable);
    const welcome = JSON.parse((await app.next(ShellFrame.welcome)).toString());
    assert.equal(welcome.columns, 100);
    assert.equal(welcome.lines, 30);
    assert.equal(welcome.eraseChar, 0x7f);
    assert.equal(welcome.environment.COLORTERM, 'truecolor');
    assert.deepEqual(events, ['connected']);

    app.socket.write(frame(AppFrame.output, Buffer.from('hello')));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    assert.equal(pane.text, 'hello');

    shell.input(Buffer.from('q'));
    assert.equal((await app.next(ShellFrame.input)).toString(), 'q');

    pane.columns = 50;
    shell.resized();
    assert.deepEqual(JSON.parse((await app.next(ShellFrame.size)).toString()), { columns: 50, lines: 30 });
    app.socket.destroy();
  });

  it('refuses a wrong token', async () => {
    const app = await App.connect(shell.variable, 'nope');
    assert.equal((await app.next(ShellFrame.refused)).toString(), 'not the token of this shell');
    assert.equal(shell.serving, false);
    app.socket.destroy();
  });

  it('cuts off, at its header, a first frame longer than a hello can be', async () => {
    const socket = await connectLocal(fromVariable(shell.variable)!.where);
    const closed = new Promise<void>((resolve) => socket.on('close', () => resolve()));
    socket.on('error', () => {});
    const header = Buffer.alloc(5);
    header[0] = AppFrame.hello;
    header.writeUInt32BE(Wire.maxHello + 1, 1);
    socket.write(header);
    await closed;
    assert.deepEqual(events, []);
  });

  it('lets an app that said hello send frames up to the maximum of the wire', async () => {
    const app = await App.connect(shell.variable);
    await app.next(ShellFrame.welcome);
    const big = Buffer.alloc(Wire.maxHello * 4, 0x61);
    app.socket.write(frame(AppFrame.output, big));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    assert.equal(pane.text, big.toString());
    app.socket.destroy();
  });

  it('keeps the cap of a hello on a connection it refused, and destroys it', async () => {
    const app = await App.connect(shell.variable, 'nope');
    const closed = new Promise<void>((resolve) => app.socket.on('close', () => resolve()));
    assert.equal((await app.next(ShellFrame.refused)).toString(), 'not the token of this shell');
    await closed;
    assert.equal(shell.serving, false);
  });

  it('puts the terminal back with the lost bytes when the app goes away', async () => {
    const app = await App.connect(shell.variable);
    await app.next(ShellFrame.welcome);
    app.socket.write(frame(AppFrame.lost, Buffer.from('\x1b[?1049l')));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    const gone = new Promise<void>((r) => {
      const poll = () => (shell.serving ? setImmediate(poll) : r());
      poll();
    });
    app.socket.destroy();
    await gone;
    assert.equal(pane.text, '\x1b[?1049l');
    assert.deepEqual(events, ['connected', 'disconnected']);
  });

  it('a newer app takes the terminal over: the older one cut off, and no "went away" between them', async () => {
    const first = await App.connect(shell.variable);
    await first.next(ShellFrame.welcome);
    first.socket.write(frame(AppFrame.lost, Buffer.from('\x1b[?1049l')));
    first.socket.write(frame(AppFrame.flush));
    await first.next(ShellFrame.flushed);
    const closed = new Promise((r) => first.socket.once('close', r));
    const second = await App.connect(shell.variable);
    await second.next(ShellFrame.welcome);
    await closed;
    assert.deepEqual(events, ['connected', 'connected']);
    assert.equal(pane.text, '\x1b[?1049l', "the older one's terminal put back all the same");
    second.socket.destroy();
  });

  it('ignores and logs a frame of a type it does not know: the app keeps the terminal', async () => {
    const app = await App.connect(shell.variable);
    await app.next(ShellFrame.welcome);
    app.socket.write(frame(99, Buffer.from('later')));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    assert.equal(shell.serving, true);
    assert.deepEqual(events, ['connected']);
    assert.equal(logged.length, 1);
    assert.match(logged[0], /type 99/);
    app.socket.destroy();
  });

  it('logs a frame of a type it does not know once per type and connection', async () => {
    const app = await App.connect(shell.variable);
    await app.next(ShellFrame.welcome);
    // one type twice, another once
    app.socket.write(frame(99, Buffer.from('later')));
    app.socket.write(frame(99));
    app.socket.write(frame(98));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    assert.equal(logged.length, 2);
    assert.match(logged[0], /type 99/);
    assert.match(logged[1], /type 98/);
    app.socket.destroy();
    // another connection counts anew
    const other = await App.connect(shell.variable);
    await other.next(ShellFrame.welcome);
    other.socket.write(frame(99));
    other.socket.write(frame(99));
    other.socket.write(frame(AppFrame.flush));
    await other.next(ShellFrame.flushed);
    assert.equal(logged.length, 3);
    assert.match(logged[2], /type 99/);
    other.socket.destroy();
  });

  it('listens on a socket of its own, in a new directory or on a port of 127.0.0.1, which no project knows of; two shells, two sockets', async () => {
    const address = fromVariable(shell.variable);
    assert.ok(address, shell.variable);
    assert.equal(toVariable(address), shell.variable);
    assert.deepEqual(address, shell.address);
    if (shellOnTcp) {
      assert.match(address.where, /^tcp:127\.0\.0\.1:\d+$/);
      assert.deepEqual(fs.readdirSync(root), []);
    } else {
      const socket = address.where.substring('unix:'.length);
      assert.equal(path.dirname(path.dirname(socket)), root);
      assert.ok(fs.lstatSync(socket).isSocket());
    }
    const other = await start();
    try {
      assert.notEqual(other.variable, shell.variable);
      assert.notEqual(other.address.token, shell.address.token);
    } finally {
      await other.stop();
    }
  });

  it('a listen that fails leaves no directory behind', async () => {
    // longer than a Unix domain socket's path may be: listen fails (EINVAL)
    const deep = path.join(root, 'x'.repeat(120));
    fs.mkdirSync(deep);
    await assert.rejects(
      // a shell that listened after all is stopped, or it keeps the run alive
      // a Unix domain socket's, which the length check refuses on Windows too
      start(deep, false).then(async (s) => {
        await s.stop();
        return s;
      }),
      /EINVAL|ENAMETOOLONG|too long/,
    );
    assert.deepEqual(fs.readdirSync(deep), []);
  });

  it('welcomes each app with what its welcome is as it is taken: the environment, and what the terminal declares, left out where nothing', async () => {
    const welcome = async (): Promise<Record<string, unknown>> => {
      const app = await App.connect(shell.variable);
      const json = JSON.parse((await app.next(ShellFrame.welcome)).toString()) as Record<string, unknown>;
      app.socket.destroy();
      return json;
    };
    welcomes = [
      { environment: { TERM: 'xterm', TWK_SCREEN_READER: '1' }, declares: { repeatChar: true, graphics: 'sixel' } },
      { environment: { TERM: 'xterm-256color' }, declares: {} },
    ];
    const first = await welcome();
    assert.deepEqual(first.environment, { TERM: 'xterm', TWK_SCREEN_READER: '1' });
    assert.deepEqual(first.declares, { repeatChar: true, graphics: 'sixel' });
    const second = await welcome();
    assert.deepEqual(second.environment, { TERM: 'xterm-256color' });
    assert.equal('declares' in second, false);
  });

  it("passes the app's queries to the terminal as they are: what it answers is the webview's", async () => {
    const app = await App.connect(shell.variable);
    await app.next(ShellFrame.welcome);
    app.socket.write(frame(AppFrame.output, Buffer.from('\x1b[?2026$p\x1b[?2027$p\x1b[c')));
    app.socket.write(frame(AppFrame.flush));
    await app.next(ShellFrame.flushed);
    assert.equal(pane.text, '\x1b[?2026$p\x1b[?2027$p\x1b[c');
    app.socket.destroy();
  });

  it('removes its socket and its directory when stopped', async () => {
    const where = shell.address.where;
    await shell.stop();
    if (!shellOnTcp) {
      assert.equal(fs.existsSync(path.dirname(where.substring('unix:'.length))), false);
    }
    assert.deepEqual(fs.readdirSync(root), []);
    await assert.rejects(connectLocal(where));
  });

  it('shellTemporaryRoot falls back to /tmp on darwin when TMPDIR would exceed the 103-byte socket limit', () => {
    const longMac = '/var/folders/xx/12345678901234567890123456789012345678901234567890123456789012345678901234/T';
    assert.equal(shellTemporaryRoot(longMac, 'darwin'), '/tmp');
    assert.equal(shellTemporaryRoot('/tmp', 'darwin'), '/tmp');
    assert.equal(shellTemporaryRoot(longMac, 'linux'), longMac);
  });
});
