// Hot reload and restart: HotApp against a VM service written here (what a
// reload asks, in which order), and HotRun with a real Dart VM, running an
// app written here that answers twk's two service extensions as a twk app
// does (`ext.twk.reassemble`, `ext.twk.log`) and says on its stdout what
// they did, with a counter the test moves on its stdin: its state.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import { realClock } from '../../../core/events';
import { HotApp, HotStatus, bindingCeiling, bindingPatience, dartStrings } from '../../../core/hot';
import { startNodeProcess } from '../../../core/process';
import { HotRun } from '../../../core/runner';
import { Vm, VmClient, webSocketUri } from '../../../core/vm';
import { FakeClock, FakeVm } from '../fakes';

/** Lets everything the FakeVm has pending run: it has no timers, only promises. */
const flush = () => new Promise<void>((r) => setImmediate(r));

/** Turns of the event loop until [done], at most 1000: no time is waited on. */
async function settled(done: () => boolean): Promise<void> {
  for (let i = 0; i < 1000 && !done(); i++) {
    await flush();
  }
}

describe('HotApp', () => {
  const statuses: HotStatus['state'][] = [];
  /** The pauses a restart resumed the app from. */
  const resumed: string[] = [];
  const clock = new FakeClock();
  const attach = (vm: Vm, restart = () => {}) =>
    HotApp.attach(
      vm,
      (s) => {
        statuses.push(s.state);
        if (s.state === 'restarting' && s.resumed) {
          resumed.push(s.resumed);
        }
      },
      restart,
      clock,
    );
  beforeEach(() => {
    statuses.length = 0;
    resumed.length = 0;
  });

  it('reloads the sources, then has the app reassemble, then says so in its log', async () => {
    const vm = new FakeVm();
    const app = await attach(vm);
    assert.equal(app.isolate, 'i/1', 'the isolate that registered ext.twk.reassemble before it was attached');
    const s = await app.reload();
    assert.equal(s.state, 'reloaded');
    assert.deepEqual(vm.calls.slice(2), ['reloadSources', 'ext.twk.reassemble', `log info hot reload: 2 libraries in ${(s as { ms: number }).ms} ms`]);
    assert.deepEqual(statuses, ['reloading', 'reloaded']);
  });

  it('a redraw asked for before the binding registered waits for it, then has the app reassemble', async () => {
    const vm = new FakeVm([]);
    const app = await attach(vm);
    assert.equal(app.isolate, undefined);
    let done = false;
    const redraw = app.redraw().then(() => (done = true));
    await flush();
    assert.ok(!done, 'it waits for the binding');
    assert.ok(!vm.calls.includes('ext.twk.reassemble'));
    vm.streams.get('Isolate')!({ kind: 'ServiceExtensionAdded', extensionRPC: 'ext.twk.reassemble', isolate: { id: 'i/1' } });
    await redraw;
    assert.ok(vm.calls.includes('ext.twk.reassemble'), vm.calls.join(', '));
  });

  it('a redraw with no binding in the time given, or the app gone, is nothing', async () => {
    const vm = new FakeVm([]);
    const app = await attach(vm);
    const late = app.redraw();
    clock.elapse(30000);
    await late;
    const gone = app.redraw();
    vm.close();
    await gone;
    assert.ok(!vm.calls.includes('ext.twk.reassemble'), vm.calls.join(', '));
  });

  it('a reload that fails to compile: no reassemble, the errors in the status and in the app log', async () => {
    const vm = new FakeVm();
    vm.report = { type: 'ReloadReport', success: false, notices: [{ type: 'ReasonForCancelling', message: "lib/a.dart:3:1: Error: Expected ';'" }] };
    const app = await attach(vm);
    const s = await app.reload();
    assert.deepEqual(s, { state: 'failed', errors: "lib/a.dart:3:1: Error: Expected ';'" });
    assert.ok(!vm.calls.includes('ext.twk.reassemble'), vm.calls.join(', '));
    assert.ok(vm.calls.includes('log warning hot reload failed'), vm.calls.join(', '));
  });

  it('one reload at a time: those asked for meanwhile are one more after it', async () => {
    const vm = new FakeVm();
    const app = await attach(vm);
    let open!: () => void;
    vm.gate = new Promise((r) => (open = r));
    const first = app.reload();
    const second = app.reload();
    const third = app.reload();
    vm.gate = undefined;
    open();
    await Promise.all([first, second, third]);
    assert.equal(vm.calls.filter((c) => c === 'reloadSources').length, 2);
  });

  it('a reload before the binding registered its extensions waits for it', async () => {
    const vm = new FakeVm([]);
    const app = await attach(vm);
    assert.equal(app.isolate, undefined);
    let done = false;
    const reload = app.reload().then((s) => ((done = true), s));
    await flush();
    assert.equal(done, false);
    assert.ok(!vm.calls.includes('reloadSources'));
    vm.streams.get('Isolate')!({ kind: 'ServiceExtensionAdded', extensionRPC: 'ext.twk.reassemble', isolate: { id: 'i/2' } });
    assert.equal((await reload).state, 'reloaded');
    assert.equal(app.isolate, 'i/2');
  });

  it('a restart in the process: the root kept the first time, the app before killed the next, the new binding followed', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    const app = await attach(vm);
    assert.equal(await app.restartInPlace([]), 'restarted');
    assert.equal(app.isolate, 'i/2');
    assert.ok(!vm.calls.includes('kill'), 'the root stays');
    vm.calls.length = 0;
    assert.equal(await app.restartInPlace(['a']), 'restarted');
    assert.equal(app.isolate, 'i/3');
    assert.deepEqual(vm.calls, ['getIsolate', 'reloadSources', 'getIsolate', 'getIsolate', 'invoke', 'ext.twk.teardown', 'kill', 'getAllocationProfile', 'evaluate', 'evaluate', 'invoke']);
    assert.deepEqual(statuses, ['restarting', 'restarting']);
  });

  it('a restart in the process of an app paused at a breakpoint resumes it first: paused, it would run its teardown only once the person resumed it', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    const app = await attach(vm);
    vm.paused.add('i/1');
    assert.equal(await app.restartInPlace([]), 'restarted');
    assert.deepEqual(vm.calls.slice(vm.calls.indexOf('reloadSources')), ['reloadSources', 'getIsolate', 'resume', 'invoke', 'ext.twk.teardown', 'getAllocationProfile', 'evaluate', 'invoke']);

    // the app restarted paused, the root running: the app alone resumed
    vm.paused.add('i/2');
    vm.calls.length = 0;
    assert.equal(await app.restartInPlace([]), 'restarted');
    assert.deepEqual(vm.calls, ['getIsolate', 'reloadSources', 'getIsolate', 'resume', 'getIsolate', 'invoke', 'ext.twk.teardown', 'kill', 'getAllocationProfile', 'evaluate', 'invoke']);
    assert.equal(vm.paused.size, 0);
    // said each time: the app's code ran on past its pause
    assert.deepEqual(statuses, ['restarting', 'restarting', 'restarting', 'restarting']);
    assert.deepEqual(resumed, ['breakpoint', 'breakpoint']);
  });

  it("a restart in the process: none from a twk without ext.twk.teardown; a compile error keeps the app; a change the VM refuses, a new process's", async () => {
    assert.equal(await (await attach(new FakeVm())).restartInPlace([]), 'unsupported');

    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    const app = await attach(vm);
    vm.report = { type: 'ReloadReport', success: false, notices: [{ type: 'ReasonForCancelling', message: "app.dart:2:15: Error: Expected ';'" }] };
    assert.equal(await app.restartInPlace([]), 'failed');
    assert.ok(!vm.calls.includes('ext.twk.teardown'), 'the app not ended');
    assert.ok(vm.calls.includes('log warning hot restart failed'));
    assert.equal(app.isolate, 'i/1');
    vm.report = { type: 'ReloadReport', success: false, notices: [{ type: 'ReasonForCancelling', class: { name: 'Shape' }, message: 'Shape changed' }] };
    assert.equal(await app.restartInPlace([]), 'refused');
    assert.ok(!vm.calls.includes('ext.twk.teardown'));
  });

  it('a restart in the process whose new main never binds: refused once bindingPatience passed, not waited for for ever', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const app = await attach(vm);
    let result: string | undefined;
    const restart = app.restartInPlace([]).then((r) => (result = r));
    await settled(() => clock.pending > 0);
    await flush();
    assert.equal(result, undefined, 'still waiting');
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
    assert.equal(app.isolate, undefined);
  });

  /** A FakeVm whose new main does not bind by itself, its pause at [kind] told on the Debug stream as the `_restartWith` is evaluated. */
  function pausedMain(kind: string) {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const call = vm.call.bind(vm);
    vm.call = async (method, params = {}) => {
      const r = await call(method, params);
      if (method === 'invoke' && params.selector === 'restartWith') {
        // as the VM tells it: the spawned isolate is started, then paused
        vm.streams.get('Isolate')?.({ kind: 'IsolateStart', isolate: { id: 'i/2', name: 'main, restart 1' } });
        vm.streams.get('Debug')?.({ kind, isolate: { id: 'i/2' } });
      }
      return r;
    };
    const bind = () => vm.streams.get('Isolate')!({ kind: 'ServiceExtensionAdded', extensionRPC: 'ext.twk.reassemble', isolate: { id: 'i/2' } });
    return { vm, bind };
  }

  it('a restart whose new main is paused (a breakpoint before runApp) for longer than bindingPatience, then resumed: still binds', async () => {
    const { vm, bind } = pausedMain('PauseBreakpoint');
    const app = await attach(vm);
    let result: string | undefined;
    const restart = app.restartInPlace([]).then((r) => (result = r));
    await settled(() => vm.calls.filter((c) => c === 'invoke').length === 2);
    await flush();
    assert.equal(clock.pending, 1, 'only the ceiling runs while it is paused');
    clock.elapse(bindingPatience * 3);
    await flush();
    assert.equal(result, undefined, 'still waiting');
    vm.streams.get('Debug')!({ kind: 'Resume', isolate: { id: 'i/2' } });
    assert.equal(clock.pending, 2, 'the patience counts again from the resume, the ceiling on');
    clock.elapse(bindingPatience - 1);
    await flush();
    assert.equal(result, undefined);
    bind();
    assert.equal(await restart, 'restarted');
    assert.equal(clock.pending, 0);
    assert.equal(app.isolate, 'i/2');
  });

  it('a restart whose new main is paused at its start, resumed and never binding: refused after the patience from the resume', async () => {
    const { vm } = pausedMain('PauseStart');
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => vm.calls.filter((c) => c === 'invoke').length === 2);
    await flush();
    clock.elapse(bindingPatience * 2);
    vm.streams.get('Debug')!({ kind: 'Resume', isolate: { id: 'i/2' } });
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
  });

  /** A FakeVm whose new main does not bind: the events of the spawned isolate are told by the test, once the restart waits for it. */
  function silentMain() {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    return vm;
  }
  const started = (vm: FakeVm, name = 'main, restart 1') => vm.streams.get('Isolate')!({ kind: 'IsolateStart', isolate: { id: 'i/2', name } });
  const paused = (vm: FakeVm, kind = 'PauseStart') => vm.streams.get('Debug')!({ kind, isolate: { id: 'i/2' } });

  it('the new main\'s PauseStart told before its IsolateStart (the streams are not ordered): the patience is off all the same', async () => {
    const vm = silentMain();
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending === 2);
    paused(vm);
    started(vm);
    await flush();
    assert.equal(clock.pending, 1, 'only the ceiling runs while it is paused');
    clock.elapse(bindingPatience * 3);
    await flush();
    vm.streams.get('Debug')!({ kind: 'Resume', isolate: { id: 'i/2' } });
    assert.equal(clock.pending, 2, 'the patience counts again from the resume');
    vm.streams.get('Isolate')!({ kind: 'ServiceExtensionAdded', extensionRPC: 'ext.twk.reassemble', isolate: { id: 'i/2' } });
    assert.equal(await restart, 'restarted');
    assert.equal(clock.pending, 0);
  });

  it('the new main\'s IsolateStart told before its PauseStart: the patience is off too', async () => {
    const vm = silentMain();
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending === 2);
    started(vm);
    paused(vm);
    await flush();
    assert.equal(clock.pending, 1);
    vm.streams.get('Debug')!({ kind: 'Resume', isolate: { id: 'i/2' } });
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
  });

  it('a new main whose name is not the expected one: its pause still suspends the patience', async () => {
    const vm = silentMain();
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending === 2);
    started(vm, 'main');
    paused(vm);
    await flush();
    assert.equal(clock.pending, 1, 'the pause of an isolate that was not paused before the restart');
    clock.elapse(bindingCeiling);
    assert.equal(await restart, 'refused');
  });

  it("a worker isolate stopped at a breakpoint does not switch the patience off: a new main that never binds is refused after it", async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const app = await attach(vm);
    vm.streams.get('Debug')!({ kind: 'PauseBreakpoint', isolate: { id: 'i/7' } });
    const call = vm.call.bind(vm);
    vm.call = async (method, params = {}) => {
      const r = await call(method, params);
      if (method === 'invoke' && params.selector === 'restartWith') {
        vm.streams.get('Isolate')?.({ kind: 'IsolateStart', isolate: { id: 'i/2', name: 'main, restart 1' } });
        vm.streams.get('Debug')?.({ kind: 'PauseBreakpoint', isolate: { id: 'i/8' } });
      }
      return r;
    };
    const restart = app.restartInPlace([]);
    await settled(() => vm.calls.filter((c) => c === 'invoke').length === 2);
    await flush();
    assert.equal(clock.pending, 2, 'the patience and the ceiling run');
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
  });

  it('the old root pausing in its teardown, before the new main is known: the patience stays on', async () => {
    const vm = silentMain();
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending === 2);
    vm.streams.get('Debug')!({ kind: 'PauseInterrupted', isolate: { id: 'i/1' } });
    await flush();
    assert.equal(clock.pending, 2, 'the patience and the ceiling run: i/1 existed before the restart');
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
  });

  it('a worker that existed before the restart pausing at a breakpoint before the new main is known: the patience stays on', async () => {
    const vm = silentMain();
    const app = await attach(vm);
    vm.streams.get('Isolate')!({ kind: 'IsolateStart', isolate: { id: 'i/7', name: 'worker' } });
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending === 2);
    vm.streams.get('Debug')!({ kind: 'PauseBreakpoint', isolate: { id: 'i/7' } });
    await flush();
    assert.equal(clock.pending, 2, 'the worker is not the new main');
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
  });

  it('the new main, not known before, pausing while a pre-existing worker is paused too: the patience is off, in either event order', async () => {
    for (const startedFirst of [true, false]) {
      const vm = silentMain();
      const app = await attach(vm);
      vm.streams.get('Isolate')!({ kind: 'IsolateStart', isolate: { id: 'i/7', name: 'worker' } });
      const restart = app.restartInPlace([]);
      await settled(() => clock.pending === 2);
      vm.streams.get('Debug')!({ kind: 'PauseBreakpoint', isolate: { id: 'i/7' } });
      if (startedFirst) {
        started(vm);
        paused(vm);
      } else {
        paused(vm);
        started(vm);
      }
      await flush();
      assert.equal(clock.pending, 1, `only the ceiling runs (started first: ${startedFirst})`);
      clock.elapse(bindingCeiling);
      assert.equal(await restart, 'refused');
      assert.equal(clock.pending, 0);
    }
  });

  it('a new main paused for ever: refused once bindingCeiling passed, whatever the pause', async () => {
    const { vm } = pausedMain('PauseBreakpoint');
    const app = await attach(vm);
    const restart = app.restartInPlace([]);
    await settled(() => vm.calls.filter((c) => c === 'invoke').length === 2);
    await flush();
    clock.elapse(bindingCeiling - 1);
    await flush();
    assert.equal(clock.pending, 1, 'only the ceiling');
    clock.elapse(1);
    assert.equal(await restart, 'refused');
    assert.equal(clock.pending, 0);
    assert.equal(app.isolate, undefined);
  });

  it('a binding that comes after the restart was refused is ignored: no isolate, no bound, no held reload', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const app = await attach(vm);
    const bound: string[] = [];
    app.onEvent((e) => bound.push(e.kind));
    const restart = app.restartInPlace([]);
    await settled(() => clock.pending > 0);
    clock.elapse(bindingPatience);
    assert.equal(await restart, 'refused');
    const calls = vm.calls.length;
    vm.streams.get('Isolate')!({ kind: 'ServiceExtensionAdded', extensionRPC: 'ext.twk.reassemble', isolate: { id: 'i/9' } });
    await flush();
    assert.equal(app.isolate, undefined);
    assert.deepEqual(bound, []);
    assert.equal(vm.calls.length, calls, 'nothing asked of the VM');
  });

  it('a restart in the process whose VM went away before a new binding came: refused, not reported restarted', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const app = await attach(vm);
    const call = vm.call.bind(vm);
    // the root died with the last invoke answered
    vm.call = async (method, params = {}) => {
      const r = await call(method, params);
      if (method === 'invoke' && params.selector === 'restartWith') {
        vm.close();
      }
      return r;
    };
    assert.equal(await app.restartInPlace([]), 'refused');
    assert.equal(clock.pending, 0, 'the bound dropped');
  });

  it('a restart whose spawn posts twk.restartFailed is refused right away without waiting bindingPatience', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    vm.binds = false;
    const app = await attach(vm);
    const call = vm.call.bind(vm);
    vm.call = async (method, params = {}) => {
      const r = await call(method, params);
      if (method === 'invoke' && params.selector === 'restartWith') {
        vm.streams.get('Extension')?.({ kind: 'Extension', extensionKind: 'twk.restartFailed', extensionData: { error: 'spawn failed' } });
      }
      return r;
    };
    assert.equal(await app.restartInPlace([]), 'refused');
    assert.equal(clock.pending, 0, 'timers cleared immediately');
  });

  it('a restart in the process that binds: the bound dropped', async () => {
    const vm = new FakeVm(['ext.twk.reassemble', 'ext.twk.log', 'ext.twk.teardown']);
    const app = await attach(vm);
    assert.equal(await app.restartInPlace([]), 'restarted');
    assert.equal(clock.pending, 0);
  });

  it('Dart string lists, quoted', () => {
    assert.equal(dartStrings([]), 'const <String>[]');
    assert.equal(dartStrings(["it's", '$x', 'a\\b', 'l\nm']), "const <String>['it\\'s', '\\$x', 'a\\\\b', 'l\\nm']");
  });

  it("the app's keys: twk.reload reloads, twk.restart is passed on", async () => {
    const vm = new FakeVm();
    let restarts = 0;
    await attach(vm, () => restarts++);
    vm.streams.get('Extension')!({ kind: 'Extension', extensionKind: 'twk.restart' });
    assert.equal(restarts, 1);
    vm.streams.get('Extension')!({ kind: 'Extension', extensionKind: 'twk.reload' });
    await settled(() => vm.calls.includes('reloadSources'));
    assert.ok(vm.calls.includes('reloadSources'));
  });

  it("passes on what the app posts and each reload done, and calls into the binding's isolate, for an inspector", async () => {
    const vm = new FakeVm();
    const app = await attach(vm);
    const events: string[] = [];
    app.onEvent((e) => events.push(e.kind === 'extension' ? `${e.name} ${JSON.stringify(e.data)}` : e.kind));
    vm.streams.get('Extension')!({ kind: 'Extension', extensionKind: 'twk.treeChanged', extensionData: { version: 1, rebuilds: 2 } });
    vm.streams.get('Extension')!({ kind: 'Extension', extensionKind: 'twk.select', extensionData: { version: 1, x: 1, y: 2 } });
    await app.reload();
    vm.report = { type: 'ReloadReport', success: false, notices: [] };
    await app.reload();
    assert.deepEqual(events, ['twk.treeChanged {"version":1,"rebuilds":2}', 'twk.select {"version":1,"x":1,"y":2}', 'reloaded'], 'a failed reload is none');

    const asked: Record<string, unknown>[] = [];
    const call = vm.call.bind(vm);
    vm.call = (method, params = {}) => (asked.push({ method, ...params }), call(method, params));
    await app.extension('ext.twk.tree', { tree: 'element' });
    await app.vm('getClassList');
    assert.deepEqual(asked, [
      { method: 'ext.twk.tree', tree: 'element', isolateId: 'i/1' },
      { method: 'getClassList', isolateId: 'i/1' },
    ]);
    vm.streams.get('Isolate')!({ kind: 'IsolateExit', isolate: { id: 'i/1' } });
    await assert.rejects(app.vm('getClassList'), /binding is not there/);
    vm.close();
    await app.closed;
  });

  it("fails to attach: the VM service's connection closed, not left open", async () => {
    const vm = new FakeVm();
    vm.getVmFails = new Error('the service went away');
    await assert.rejects(attach(vm), /the service went away/);
    assert.ok(vm.isClosed);
  });

  it('the WebSocket address of a VM service', () => {
    assert.equal(webSocketUri('http://127.0.0.1:4040/abc=/'), 'ws://127.0.0.1:4040/abc=/ws');
    assert.equal(webSocketUri('http://127.0.0.1:4040/abc='), 'ws://127.0.0.1:4040/abc=/ws');
    assert.equal(webSocketUri('ws://127.0.0.1:4040/abc=/ws'), 'ws://127.0.0.1:4040/abc=/ws');
  });
});

const app = (word: string, broken = false) => `
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

String word() => '${word}'${broken ? '' : ';'}
var count = 0;

void main() {
  registerExtension('ext.twk.reassemble', (_, __) async {
    stdout.writeln('reassembled: \${word()} \$count');
    return ServiceExtensionResponse.result('{}');
  });
  registerExtension('ext.twk.log', (_, p) async {
    stdout.writeln('log \${p['level']}: \${p['message']}');
    return ServiceExtensionResponse.result('{}');
  });
  stdout.writeln('started \$pid \${Platform.environment['TWK_DEBUG']}');
  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
    switch (line) {
      case '+':
        count++;
        stdout.writeln('count \$count');
      case 'reload' || 'restart':
        postEvent('twk.\$line', {});
    }
  });
}
`;

describe('HotRun, with a Dart VM', function () {
  this.timeout(120000);
  let dir: string;
  let file: string;
  let out = '';
  const statuses: HotStatus[] = [];
  let run: HotRun | undefined;

  async function until(what: string, f: () => boolean, ms = 60000): Promise<void> {
    const end = Date.now() + ms;
    while (!f()) {
      if (Date.now() > end) {
        throw new Error(`no ${what} in ${ms} ms; output:\n${out}`);
      }
      await new Promise((r) => setTimeout(r, 20));
    }
  }

  beforeEach(() => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'twk_hot_test_'));
    file = path.join(dir, 'app.dart');
    fs.writeFileSync(file, app('first'));
    out = '';
    statuses.length = 0;
  });

  afterEach(async () => {
    await run?.stop();
    run = undefined;
    fs.rmSync(dir, { recursive: true, force: true });
  });

  const start = () =>
    (run = HotRun.start({
      file,
      cwd: dir,
      env: { TWK_DEBUG: 'keys' },
      onOutput: (t) => (out += t),
      onStatus: (s) => statuses.push(s),
    }, { startProcess: startNodeProcess, connectVm: (uri) => VmClient.connect(uri, realClock), env: process.env, clock: realClock }));
  const type = (line: string) => run!.process!.write(`${line}\n`);

  it('reloads with the state kept, reports a failed one with the app going on, restarts afresh', async () => {
    start();
    await until('the VM service', () => statuses.some((s) => s.state === 'running'));
    const pid = run!.process!.pid;
    await until('the app with its debug keys on', () => /started \d+ keys/.test(out));
    type('+');
    await until('count 1', () => out.includes('count 1'));

    fs.writeFileSync(file, app('second'));
    const reloaded = await run!.reload();
    assert.equal(reloaded.state, 'reloaded', JSON.stringify(reloaded));
    assert.match(out, /reassembled: second 1/, 'the new code, the state kept');
    assert.match(out, /log info: hot reload: 1 library in \d+ ms/);

    fs.writeFileSync(file, app('third', true));
    const failed = await run!.reload();
    assert.equal(failed.state, 'failed');
    assert.match((failed as { errors: string }).errors, /Expected ';'/);
    assert.match(out, /log warning: hot reload failed/);
    type('+');
    await until('count 2: the app runs on', () => out.includes('count 2'));

    fs.writeFileSync(file, app('fourth'));
    await run!.restart();
    await until('a new app', () => run!.process?.pid !== pid && /started \d+ keys[\s\S]*started \d+ keys/.test(out));
    await until('its VM service', () => statuses.filter((s) => s.state === 'running').length === 2);
    assert.ok(statuses.some((s) => s.state === 'restarting'));
    type('+');
    await until('count 1 again: the state is new', () => out.split('count 1').length === 3);
    const again = await run!.reload();
    assert.equal(again.state, 'reloaded');
    assert.match(out, /reassembled: fourth 1/);
  });

  it("the app's own keys: twk.reload reloads it, twk.restart restarts it", async () => {
    start();
    await until('the VM service', () => statuses.some((s) => s.state === 'running'));
    const pid = run!.process!.pid;
    fs.writeFileSync(file, app('second'));
    type('reload');
    await until('the reload', () => out.includes('reassembled: second 0'));
    type('restart');
    await until('a new app', () => run!.process !== undefined && run!.process.pid !== pid && statuses.filter((s) => s.state === 'running').length === 2);
  });

  it("a dart that can't be started: the run ends, and says why", async function () {
    this.timeout(10000);
    run = HotRun.start(
      { file, cwd: dir, dart: path.join(dir, 'no-dart'), onOutput: (t) => (out += t), onStatus: (s) => statuses.push(s) },
      { startProcess: startNodeProcess, connectVm: (uri) => VmClient.connect(uri, realClock), env: process.env, clock: realClock },
    );
    await run.ended;
    assert.match(out, /ENOENT/);
    assert.equal(statuses.at(-1)?.state, 'ended');
    assert.equal(run.process, undefined);
    await run.stop();
  });

  it('stop ends the app it started, and the run', async () => {
    start();
    await until('the VM service', () => statuses.some((s) => s.state === 'running'));
    const app = run!.process!;
    await run!.stop();
    assert.ok(app.hasExited, 'the app ended');
    assert.equal(statuses.at(-1)?.state, 'ended');
    assert.equal(run!.process, undefined);
  });
});
