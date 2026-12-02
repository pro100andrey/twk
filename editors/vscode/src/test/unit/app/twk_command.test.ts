// Running twk (app/twk_command.ts) with real processes: a deadline or a
// cancel ends the whole group the command started, by SIGKILL where SIGTERM
// is ignored.
import * as assert from 'node:assert/strict';

import { runTwk } from '../../../app/twk_command';
import { AppProcess, Exit, startNodeProcess } from '../../../core/process';
import { FakeClock, FakeLog } from '../fakes';

/** Whether process [pid] exists. */
function alive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

/**
 * A parent that starts a child ignoring SIGTERM, tells its pid once the child
 * has said its handler is installed (a node that has not got that far dies of
 * SIGTERM), and waits; the parent ignores SIGTERM too.
 */
const parent = `
  const { spawn } = require('node:child_process');
  process.on('SIGTERM', () => {});
  const child = spawn(process.execPath, ['-e', "process.on('SIGTERM', () => {}); console.log('up'); setInterval(() => {}, 1000)"], { stdio: ['ignore', 'pipe', 'ignore'] });
  child.stdout.on('data', () => console.log('child ' + child.pid));
  setInterval(() => {}, 1000);`;

/** The grace of the real-process tests: long against the stalls of a loaded machine. */
const GRACE_MS = 2000;

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** Polls [done] every 20 ms until it holds; fails after [limitMs], an upper bound only. */
async function until(done: () => boolean, what: string, limitMs = 20000): Promise<void> {
  const end = Date.now() + limitMs;
  while (!done()) {
    assert.ok(Date.now() < end, `timed out waiting for ${what}`);
    await sleep(20);
  }
}

describe('runTwk over real processes', function () {
  this.timeout(30000);

  (process.platform === 'win32' ? it.skip : it)('a cancel ends the group: SIGTERM ignored by both, SIGKILL reaches the child too', async () => {
    const abort = new AbortController();
    let seen = '';
    const start: typeof startNodeProcess = (c, a, o) => {
      const p = startNodeProcess(c, a, o);
      p.onOutput((t) => (seen += t));
      return p;
    };
    const run = runTwk({ start, command: () => [process.execPath, '-e', parent, '--'], env: process.env, log: new FakeLog() }, [], {
      cwd: process.cwd(),
      label: 'x',
      cancel: abort.signal,
      graceMs: 200,
    });
    // what is awaited is a real process's start
    await until(() => /child \d+/.test(seen), 'the child');
    const pid = Number(/child (\d+)/.exec(seen)![1]);
    assert.ok(alive(pid));
    abort.abort();
    const r = await run;
    assert.ok(r.cancelled);
    assert.ok(!r.timedOut);
    assert.equal(r.exit.signal, 'SIGKILL');
    await until(() => !alive(pid), 'the child to end');
  });

  (process.platform === 'win32' ? it.skip : it)('a child that ignores SIGTERM does not outlive a leader that exited on it: SIGKILL to the group after the grace', async () => {
    const leader = parent.replace("process.on('SIGTERM', () => {});\n  const child", "process.on('SIGTERM', () => process.exit(0));\n  const child");
    assert.notEqual(leader, parent);
    const abort = new AbortController();
    let seen = '';
    const start: typeof startNodeProcess = (c, a, o) => {
      const p = startNodeProcess(c, a, o);
      p.onOutput((t) => (seen += t));
      return p;
    };
    const run = runTwk({ start, command: () => [process.execPath, '-e', leader, '--'], env: process.env, log: new FakeLog() }, [], { cwd: process.cwd(), label: 'x', cancel: abort.signal, graceMs: GRACE_MS });
    await until(() => /child \d+/.test(seen), 'the child');
    const pid = Number(/child (\d+)/.exec(seen)![1]);
    abort.abort();
    const r = await run;
    assert.equal(r.exit.code, 0);
    // the leader is gone; the child ignored SIGTERM and lives until the grace is over
    // (the grace is long against a loaded machine's stalls, so it is not over yet)
    assert.ok(alive(pid));
    // bounded: a child that stays would otherwise keep this loop, and mocha, running after the failure
    await until(() => !alive(pid), 'the group kill', GRACE_MS + 10000).catch(() => {});
    const stays = alive(pid);
    if (stays) {
      process.kill(pid, 'SIGKILL');
    }
    assert.ok(!stays, 'the child outlived the group kill');
  });

  /** A fake whose leader exits on SIGTERM; [alive] says whether its group has a member. */
  function leaderExitingOnTerm(alive: { value: boolean }, sent: string[]): AppProcess {
    let exited = false;
    let finish!: (e: Exit) => void;
    const done = new Promise<Exit>((r) => (finish = r));
    return {
      pid: 1,
      get hasExited() {
        return exited;
      },
      exited: done,
      onOutput: () => {},
      onError: () => {},
      write: () => {},
      groupAlive: () => alive.value,
      signal(sig) {
        sent.push(sig);
        if (sig === 'SIGTERM') {
          exited = true;
          finish({ code: null, signal: 'SIGTERM' });
        }
      },
    };
  }

  async function cancelled(fake: AppProcess, clock: FakeClock, graceMs: number): Promise<void> {
    const abort = new AbortController();
    const run = runTwk({ start: () => fake, command: () => ['twk'], env: {}, log: new FakeLog(), clock }, [], { cwd: '.', label: 'x', cancel: abort.signal, graceMs, pollMs: 5 });
    abort.abort();
    await run;
  }

  it('the leader exited on SIGTERM and its group is empty: no SIGKILL, the id may be another group\'s', async () => {
    const sent: string[] = [];
    const clock = new FakeClock();
    await cancelled(leaderExitingOnTerm({ value: false }, sent), clock, 40);
    // a negative: the grace has to pass for it to show
    clock.elapse(120);
    assert.deepEqual(sent, ['SIGTERM']);
    assert.equal(clock.pending, 0);
  });

  it('the group empties after the leader exited, before the grace is over: no SIGKILL', async () => {
    const sent: string[] = [];
    const alive = { value: true };
    const clock = new FakeClock();
    await cancelled(leaderExitingOnTerm(alive, sent), clock, 150);
    clock.elapse(5);
    alive.value = false;
    clock.elapse(5);
    assert.equal(clock.pending, 0, 'the poll and the grace are both dropped');
    clock.elapse(300);
    assert.deepEqual(sent, ['SIGTERM']);
  });

  it('the group still has a member when the grace is over: SIGKILL to it, and the polling ends', async () => {
    const sent: string[] = [];
    const clock = new FakeClock();
    await cancelled(leaderExitingOnTerm({ value: true }, sent), clock, 30);
    clock.elapse(30);
    assert.deepEqual(sent, ['SIGTERM', 'SIGKILL']);
    assert.equal(clock.pending, 0);
  });

  /** A fake that exits at once, whose stdout still holds [late] for after the exit; [drained] settles when it is delivered. */
  function exitingWithLate(late: string, delivers: boolean): { fake: AppProcess; deliver: () => void } {
    let out: (t: string) => void = () => {};
    let delivered!: () => void;
    const drained = delivers ? new Promise<void>((r) => (delivered = r)) : new Promise<void>(() => {});
    const fake: AppProcess = {
      pid: 1,
      hasExited: true,
      exited: Promise.resolve({ code: 0, signal: null }),
      drained,
      onOutput: (f) => (out = f),
      onError: () => {},
      write: () => {},
      groupAlive: () => false,
      signal: () => {},
    };
    return {
      fake,
      deliver: () => {
        out(late);
        delivered();
      },
    };
  }

  it('what stdout still holds when the process exits is part of the output', async () => {
    const { fake, deliver } = exitingWithLate('tail\n', true);
    const clock = new FakeClock();
    const run = runTwk({ start: () => fake, command: () => ['twk'], env: {}, log: new FakeLog(), clock }, [], { cwd: '.', label: 'x' });
    // the exit is known, the pipes are not drained yet
    await Promise.resolve();
    deliver();
    assert.equal((await run).output, 'tail\n');
    assert.equal(clock.pending, 0, 'the bound is dropped');
  });

  it('a pipe a child holds open delays the result by the bound only', async () => {
    const { fake } = exitingWithLate('never', false);
    const clock = new FakeClock();
    let done = false;
    const run = runTwk({ start: () => fake, command: () => ['twk'], env: {}, log: new FakeLog(), clock }, [], { cwd: '.', label: 'x', drainMs: 100 }).then((r) => ((done = true), r));
    for (let i = 0; i < 10; i++) {
      await Promise.resolve();
    }
    assert.equal(done, false);
    clock.elapse(100);
    assert.equal((await run).output, '');
  });

  it('a deadline ends the run by SIGTERM, on the clock', async () => {
    const sent: string[] = [];
    const clock = new FakeClock();
    const fake = leaderExitingOnTerm({ value: false }, sent);
    const run = runTwk({ start: () => fake, command: () => ['twk'], env: {}, log: new FakeLog(), clock }, [], { cwd: '.', label: 'x', timeoutMs: 1000, graceMs: 50 });
    clock.elapse(999);
    assert.deepEqual(sent, []);
    clock.elapse(1);
    const r = await run;
    assert.ok(r.timedOut);
    assert.deepEqual(sent, ['SIGTERM']);
  });
});
