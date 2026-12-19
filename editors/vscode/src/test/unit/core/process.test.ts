// The node process of a run (core/process.ts), with real child processes.
import * as assert from 'node:assert/strict';

import { cmdLineOf, resolveOnWindows, startNodeProcess } from '../../../core/process';

/** What these tests get: each starts a real node, which on a loaded machine takes seconds. */
const startsNode = 30000;

describe('startNodeProcess', function () {
  this.timeout(startsNode);

  it('a character whose UTF-8 bytes come in two reads is one character', async () => {
    // U+2500, e2 94 80: two bytes, then the last one once the first are read
    const script = `process.stdout.write(Buffer.from([0xe2, 0x94]), () => setTimeout(() => process.stdout.write(Buffer.from([0x80, 0x0a])), 200));`;
    const p = startNodeProcess(process.execPath, ['-e', script], { cwd: process.cwd(), env: process.env });
    let out = '';
    p.onOutput((t) => (out += t));
    await p.exited;
    assert.equal(out, '─\n');
  });

  it("a command that can't be started: the error told, and it has ended", async () => {
    const p = startNodeProcess('/nonexistent/twk-dart', [], { cwd: process.cwd(), env: process.env });
    const errors: Error[] = [];
    p.onError((e) => errors.push(e));
    const exit = await p.exited;
    assert.match(String(errors[0]), /ENOENT/);
    assert.ok(p.hasExited);
    assert.notEqual(exit.code, 0);
  });
});

describe('startNodeProcess, written to once the app closed its stdin', function () {
  this.timeout(startsNode);

  it('the broken pipe (EPIPE) ends nothing: no error thrown at the extension host', async () => {
    const script = `require('fs').closeSync(0); console.log('closed'); setTimeout(() => {}, 300);`;
    const p = startNodeProcess(process.execPath, ['-e', script], { cwd: process.cwd(), env: process.env });
    let out = '';
    const said = new Promise<void>((resolve) => p.onOutput((t) => (out += t).includes('closed') && resolve()));
    const uncaught: unknown[] = [];
    const listener = (e: unknown) => uncaught.push(e);
    process.on('uncaughtException', listener);
    try {
      await said;
      p.write('x\n');
      p.write('y'.repeat(100000));
      await p.exited;
    } finally {
      process.off('uncaughtException', listener);
    }
    assert.deepEqual(uncaught, []);
  });
});

describe('a command on Windows', () => {
  const has = (...files: string[]) => (f: string) => files.includes(f);
  const pathVar = 'C:\\tools\\flutter\\bin;C:\\Windows\\system32';
  const ext = '.COM;.EXE;.BAT;.CMD';

  it('a bare name is the first file PATH and PATHEXT give: Flutter\'s dart.bat where there is no dart.exe', () => {
    assert.equal(resolveOnWindows('dart', pathVar, ext, has('C:\\tools\\flutter\\bin\\dart.bat')), 'C:\\tools\\flutter\\bin\\dart.bat');
  });

  it('a directory earlier on the PATH wins over a later one, an extension earlier in PATHEXT over a later one', () => {
    assert.equal(
      resolveOnWindows('dart', 'C:\\a;C:\\b', ext, has('C:\\b\\dart.exe', 'C:\\a\\dart.bat', 'C:\\a\\dart.cmd')),
      'C:\\a\\dart.bat',
    );
    assert.equal(resolveOnWindows('dart', 'C:\\a', ext, has('C:\\a\\dart.cmd', 'C:\\a\\dart.exe')), 'C:\\a\\dart.exe');
  });

  it('a name with a directory or an extension is left as it is, and so is one nothing has', () => {
    const everything = () => true;
    assert.equal(resolveOnWindows('C:\\x\\dart', pathVar, ext, everything), 'C:\\x\\dart');
    assert.equal(resolveOnWindows('dart.exe', pathVar, ext, everything), 'dart.exe');
    assert.equal(resolveOnWindows('dart', pathVar, ext, () => false), 'dart');
  });

  it('a batch file runs as cmd.exe /d /s /c says: every word in quotes, so that spaces in the file and the arguments hold', () => {
    assert.equal(
      cmdLineOf('C:\\Program Files\\flutter\\bin\\dart.bat', ['run', 'C:\\проект тест\\a b.dart']),
      '"\"C:\\Program Files\\flutter\\bin\\dart.bat\" \"run\" \"C:\\проект тест\\a b.dart\""',
    );
  });
});
