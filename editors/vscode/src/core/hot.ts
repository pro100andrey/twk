// Hot reload of a twk app over its VM service, as `twk run` does it
// (packages/twk_dev/lib/src/run.dart, HotRunner): the sources reloaded
// (`reloadSources`) in the isolate of the app's binding, the one that
// registered `ext.twk.reassemble`, then that extension called, so that the
// app rebuilds and repaints all of itself, each State kept; what it did
// told to the app's log (`ext.twk.log`; a failure as a warning, which
// leaves the app's console closed) and to [HotApp.onStatus]. The app's own hot keys (Ctrl+G h, Ctrl+G H with
// TWK_DEBUG=keys) post `twk.reload` and `twk.restart`: the first reloads,
// the second is given to whoever started the app ([HotApp.restart]), which
// alone can start it again. No vscode import: its tests run under plain node.
import { Clock, Disposable, Emitter } from './events';
import { AppEvent, AppService } from './inspect';
import { Vm, VmError, VmEvent } from './vm';

export type HotStatus =
  /** Connected, reload ready; after a restart, how long that took: from the restart asked to the new app's service attached. */
  | { state: 'running'; restartMs?: number }
  | { state: 'reloading' }
  | { state: 'reloaded'; libraries: number; ms: number }
  | { state: 'failed'; errors: string }
  /** Under way; [resumed], once the restart in the process resumed the app from a pause of that kind (`breakpoint`, `exception`...), its code run on before its end. */
  | { state: 'restarting'; resumed?: string }
  | { state: 'ended' };

/** The library of twk's hot restart in the process, reached by `evaluate` (twk's `platform/hot_restart.dart`). */
export const restartLibrary = 'package:twk/src/platform/hot_restart.dart';

/** How long a restart in place ([HotApp.restartInPlace]) waits for the binding of its new isolate at most: a `main` that never reaches `runApp` has none. */
export const bindingPatience = 30000;

/**
 * The most a restart in place waits for its binding in all, the pauses of
 * its new main (a breakpoint before `runApp`, the person's time) included:
 * past it the restart is `refused` and whoever started the app starts a new
 * process.
 */
export const bindingCeiling = 600000;

/** The debug name twk's restart in the process gives the isolate it spawns (`main, restart <n>`, hot_restart.dart). */
const restartedName = 'main, restart ';

/**
 * How a restart in place ([HotApp.restartInPlace]) ended: `restarted`, the
 * app's `main` running again in a new isolate; `failed`, the sources did not
 * compile, the app running on with the code it had (said as a status);
 * `refused`, the VM took no reload of the change (a class made an enum...),
 * or a step after the app was ended failed; `unsupported`, the app's twk
 * has no restart in the process (before 0.4.0). Only a new process restarts
 * it then, and should, but for `failed`.
 */
export type InPlace = 'restarted' | 'failed' | 'refused' | 'unsupported';

export class HotApp implements AppService {
  /** The isolate of the app's binding, once it registered `ext.twk.reassemble`. */
  isolate: string | undefined;
  /** The isolate the app's first binding was in: the root, which twk's restart in the process keeps and starts each new app from. */
  private root: string | undefined;
  /** Whether the binding ends the app for a restart in the process (`ext.twk.teardown`, twk 0.4.0). */
  private tearsDown = false;
  /** What waits for the binding of a restart's new isolate, or for the app's end. */
  private binding: (() => void)[] = [];
  private reloading: Promise<HotStatus> | undefined;
  private again = false;
  /** The isolates paused now, by the Debug stream's events (not at their end). */
  private readonly pausedNow = new Set<string>();
  /** The isolate the restart in place under way spawned: the one whose pause suspends its patience. */
  private restartedMain: string | undefined;
  /** The isolates of the VM as far as known: listed at the attach, started, found or paused outside a restart in place, until they exit. */
  private readonly knownIsolates = new Set<string>();
  /** The isolates that existed when the restart in place began (its old binding and root among them): none is the new main, whichever event of it comes first. */
  private existing = new Set<string>();
  /** Set while a restart in place waits for its binding: told when the pauses of the new isolate end. */
  private resumedWatch: (() => void) | undefined;
  /** A restart in place was given up on: a binding that comes later is not this app's. */
  private abandoned = false;
  /** A reload was asked for before the binding was there: done when it is. */
  private held: ((s: HotStatus) => void)[] = [];
  private last: HotStatus = { state: 'running' };
  private readonly events = new Emitter<AppEvent>();
  /** What the app posted on the `Extension` stream (its pick, its tree changed...), and each hot reload done: for an inspector. */
  readonly onEvent = this.events.event;

  private constructor(
    private readonly vmService: Vm,
    /** Each status the app goes through. */
    private readonly onStatus: (s: HotStatus) => void,
    /** The app asked for a restart (Ctrl+G H). */
    private readonly onRestart: () => void,
    private readonly clock: Clock,
  ) {}

  /** Listens to [vm]'s app, its binding found as it registers its extensions or as it had. */
  static async attach(vm: Vm, onStatus: (s: HotStatus) => void, onRestart: () => void, clock: Clock): Promise<HotApp> {
    const app = new HotApp(vm, onStatus, onRestart, clock);
    try {
      await vm.listen('Isolate', (e) => app.onIsolateEvent(e));
      await vm.listen('Extension', (e) => app.onExtensionEvent(e));
      await vm.listen('Debug', (e) => app.onDebugEvent(e));
      // registered before we listened
      const isolates = records((await vm.call('getVM')).isolates);
      for (const id of isolates.map((i) => i.id).filter((id) => typeof id === 'string')) {
        app.knownIsolates.add(id);
        try {
          const isolate = await vm.call('getIsolate', { isolateId: id });
          if (Array.isArray(isolate.extensionRPCs) && isolate.extensionRPCs.includes('ext.twk.reassemble')) {
            app.tearsDown ||= isolate.extensionRPCs.includes(teardown);
            app.found(id);
          }
        } catch {
          // gone meanwhile
        }
      }
    } catch (e) {
      // nobody else has the connection to close it
      vm.close();
      throw e;
    }
    void vm.closed.then(() => {
      app.events.dispose();
      app.status({ state: 'ended' });
      app.held.splice(0).forEach((f) => f(app.last));
      app.binding.splice(0).forEach((f) => f());
    });
    return app;
  }

  /** Settles once the connection is gone: the app ended, or [close]. */
  get closed(): Promise<void> {
    return this.vmService.closed;
  }

  /** Calls the binding's service extension [method] (`ext.twk.tree`...); fails while the binding isn't there. */
  extension(method: string, params: Readonly<Record<string, string>> = {}): Promise<Record<string, unknown>> {
    return this.vm(method, params);
  }

  /** Calls the VM service's [method] in the binding's isolate; fails while the binding isn't there. */
  vm(method: string, params: Readonly<Record<string, unknown>> = {}): Promise<Record<string, unknown>> {
    const isolate = this.isolate;
    if (isolate === undefined) {
      return Promise.reject(new Error("the app's binding is not there (yet)"));
    }
    return this.vmService.call(method, { ...params, isolateId: isolate });
  }

  /** The status last told. */
  get current(): HotStatus {
    return this.last;
  }

  /**
   * Reloads the sources and reassembles the app; one reload at a time, one
   * asked for meanwhile running after it. Settles with how the reload that
   * took this request in ended.
   */
  reload(): Promise<HotStatus> {
    if (this.isolate === undefined) {
      return new Promise((resolve) => this.held.push(resolve));
    }
    if (this.reloading) {
      // the running one goes round once more, with what changed since
      this.again = true;
      return this.reloading;
    }
    const run = (async () => {
      let s: HotStatus;
      do {
        this.again = false;
        s = await this.reloadOnce(this.isolate!);
      } while (this.again);
      this.reloading = undefined;
      return s;
    })();
    this.reloading = run;
    return run;
  }

  /**
   * Has the app build and paint all of itself again, no sources reloaded
   * (`ext.twk.reassemble`): its terminal came back empty (a webview that
   * loaded again). Waits for the binding while it is not there yet (the
   * app is connected before it registers its extensions); nothing when it
   * does not come in [bindingPatience], or the app went away.
   */
  async redraw(): Promise<void> {
    if (this.isolate === undefined) {
      await this.whenBound();
    }
    const isolate = this.isolate;
    if (isolate === undefined) {
      return;
    }
    try {
      await this.vmService.call('ext.twk.reassemble', { isolateId: isolate });
    } catch {
      // the app went away
    }
  }

  /** Settles once the binding is there, the connection is gone, or [bindingPatience] is out. */
  private whenBound(): Promise<void> {
    return new Promise((resolve) => {
      const done = () => {
        timer.dispose();
        this.binding = this.binding.filter((f) => f !== done);
        resolve();
      };
      const timer = this.clock.setTimeout(done, bindingPatience);
      this.binding.push(done);
    });
  }

  /** The app is restarted by whoever started it: told as a status. */
  restarting(): void {
    this.status({ state: 'restarting' });
  }

  /**
   * Restarts the app in its process: its sources reloaded into the isolate
   * group, the app ended as by its own quit (`ext.twk.teardown`: its states
   * disposed, the terminal handed back), its isolate killed where it is not
   * the root, a garbage collection run (what the killed isolate left open,
   * a server socket, is closed by its finalizer), and its `main` run again
   * in a new isolate of the group (twk's `_restartWith`, by `evaluate` in
   * the root isolate, with [args]): new statics, the new code, the app's
   * own `Platform.script`. Settles once that one's binding is there, or the
   * app ended. Whoever started the app restarts it as a new process where
   * this says `refused` or `unsupported`.
   */
  async restartInPlace(args: readonly string[]): Promise<InPlace> {
    const binding = this.isolate;
    const root = this.root;
    if (binding === undefined || root === undefined || !this.tearsDown) {
      return 'unsupported';
    }
    let rootLib: string | undefined;
    let restartLib: string | undefined;
    try {
      const isolate = await this.vmService.call('getIsolate', { isolateId: root });
      const [lib] = records([isolate.rootLib]);
      rootLib = typeof lib?.id === 'string' ? lib.id : undefined;
      const restart = records(isolate.libraries).find((l) => l.uri === restartLibrary);
      restartLib = typeof restart?.id === 'string' ? restart.id : undefined;
    } catch {
      // the root went away
    }
    if (rootLib === undefined || restartLib === undefined) {
      return 'unsupported';
    }
    this.status({ state: 'restarting' });
    let report: Record<string, unknown>;
    try {
      report = await this.vmService.call('reloadSources', { isolateId: root });
    } catch {
      return 'refused';
    }
    if (report.success !== true) {
      const notices = records(report.notices);
      // a change the VM can't reload names its class or library; a
      // compile error is a message alone
      if (notices.some((n) => 'class' in n || 'library' in n)) {
        return 'refused';
      }
      const messages = notices.map((n) => n.message).filter((m) => typeof m === 'string' && m);
      const errors = messages.join('\n') || JSON.stringify(report);
      await this.log(binding, 'hot restart failed', 'warning', errors);
      this.status({ state: 'failed', errors });
      return 'failed';
    }
    // The patience counts from the new main's start (`_restartWith` sent)
    // and not while the new isolate is paused (a breakpoint before runApp,
    // PauseStart): armed again, in full, on its resume. Only that isolate's
    // pause counts: a worker stopped at a breakpoint does not switch it
    // off. Whatever the pauses, `bindingCeiling` ends the wait.
    this.restartedMain = undefined;
    this.existing = new Set([...this.knownIsolates, binding, root]);
    let ceiling: Disposable | undefined;
    let timeout: Disposable | undefined;
    let sent = false;
    let giveUp!: () => void;
    const bound = new Promise<void>((resolve) => {
      giveUp = resolve;
      this.binding.push(resolve);
    });
    const giveUpAt = () => {
      this.binding = this.binding.filter((f) => f !== giveUp);
      giveUp();
    };
    const arm = () => {
      timeout?.dispose();
      timeout = undefined;
      // the Isolate and the Debug streams are not ordered with each other:
      // while the new main is not known (its IsolateStart not yet seen, or
      // not named as expected), a pause of an isolate that did not exist
      // when the restart began is taken as its; the old binding and root
      // pausing in their teardown, or a worker at a breakpoint, are not
      const paused =
        this.restartedMain === undefined
          ? [...this.pausedNow].some((id) => !this.existing.has(id))
          : this.pausedNow.has(this.restartedMain);
      if (sent && this.isolate === undefined && !paused) {
        timeout = this.clock.setTimeout(giveUpAt, bindingPatience);
      }
    };
    let torn = false;
    try {
      // an app paused (at a breakpoint) runs its teardown only once
      // resumed, and the root a new isolate only once it runs: resumed,
      // as Flutter's restart does
      for (const id of binding === root ? [root] : [binding, root]) {
        const resumed = await this.resumePaused(id);
        if (resumed) {
          this.status({ state: 'restarting', resumed });
        }
      }
      await this.invoke(root, restartLib, 'restartBegin');
      torn = true;
      await this.vmService.call(teardown, { isolateId: binding });
      this.isolate = undefined;
      if (binding !== root) {
        await this.vmService.call('kill', { isolateId: binding }).catch(() => undefined);
      }
      await this.vmService.call('getAllocationProfile', { isolateId: root, gc: true });
      const main = await this.evaluate(root, rootLib, 'main');
      this.resumedWatch = arm;
      if (args.length === 0) {
        await this.invoke(root, restartLib, 'restartWith', [main]);
      } else {
        const dartArgs = await this.evaluate(root, rootLib, dartStrings(args));
        await this.invoke(root, restartLib, 'restartWith', [main, dartArgs]);
      }
      sent = true;
      ceiling = this.clock.setTimeout(giveUpAt, bindingCeiling);
      arm();
    } catch {
      timeout?.dispose();
      ceiling?.dispose();
      this.restartedMain = undefined;
      this.resumedWatch = undefined;
      this.binding.splice(0).forEach((f) => f());
      this.abandoned ||= torn;
      return 'refused';
    }
    await bound;
    timeout?.dispose();
    ceiling?.dispose();
    this.restartedMain = undefined;
    this.resumedWatch = undefined;
    // no binding: the VM went away (the app ended), or the new `main` never
    // got to one; a new process is the caller's then, and a binding that
    // comes later is nobody's
    if (this.isolate === undefined) {
      this.abandoned = true;
      return 'refused';
    }
    return 'restarted';
  }

  /** The id of what [expression] evaluates to in [target] of [isolate]; an error of the VM's or of the expression thrown. */
  private async evaluate(isolate: string, target: string, expression: string, scope?: Record<string, string>): Promise<string> {
    const r = await this.vmService.call('evaluate', { isolateId: isolate, targetId: target, expression, ...(scope ? { scope } : {}) });
    if (r.type === '@Error' || r.type === 'Error' || typeof r.id !== 'string') {
      throw new Error(`evaluate ${expression}: ${JSON.stringify(r.message ?? r)}`);
    }
    return r.id;
  }

  /** Calls [selector] in [target] of [isolate] directly without expression compilation. */
  private async invoke(isolate: string, target: string, selector: string, argumentIds: readonly string[] = []): Promise<string> {
    const r = await this.vmService.call('invoke', { isolateId: isolate, targetId: target, selector, argumentIds });
    if (r.type === '@Error' || r.type === 'Error') {
      throw new Error(`invoke ${selector}: ${JSON.stringify(r.message ?? r)}`);
    }
    return typeof r.id === 'string' ? r.id : '';
  }

  close(): void {
    this.vmService.close();
  }

  private async reloadOnce(isolate: string): Promise<HotStatus> {
    this.status({ state: 'reloading' });
    const started = Date.now();
    let report: Record<string, unknown>;
    try {
      report = await this.vmService.call('reloadSources', { isolateId: isolate });
    } catch (e) {
      return this.failed(isolate, e instanceof VmError ? `${e.message}: ${JSON.stringify(e.data)}` : String(e));
    }
    if (report.success !== true) {
      const messages = records(report.notices).map((n) => n.message);
      return this.failed(isolate, messages.filter((m) => typeof m === 'string' && m).join('\n') || JSON.stringify(report));
    }
    try {
      await this.vmService.call('ext.twk.reassemble', { isolateId: isolate });
    } catch (e) {
      return this.failed(isolate, `reassemble: ${String(e)}`);
    }
    const [details] = records([report.details]);
    const libraries = typeof details?.loadedLibraryCount === 'number' ? details.loadedLibraryCount : 0;
    const s: HotStatus = { state: 'reloaded', libraries, ms: Date.now() - started };
    await this.log(isolate, `hot reload: ${s.libraries === 1 ? '1 library' : `${s.libraries} libraries`} in ${s.ms} ms`);
    this.events.fire({ kind: 'reloaded' });
    return this.status(s);
  }

  // A warning, not an error as `twk run` logs it: an error opens the app's
  // console, which covers the app and takes its keys, where the status bar
  // and the output say it already.
  private async failed(isolate: string, errors: string): Promise<HotStatus> {
    await this.log(isolate, 'hot reload failed', 'warning', errors);
    return this.status({ state: 'failed', errors });
  }

  private async log(isolate: string, message: string, level = 'info', error?: string): Promise<void> {
    try {
      await this.vmService.call('ext.twk.log', { isolateId: isolate, message, level, ...(error ? { error } : {}) });
    } catch {
      // the app went away
    }
  }

  private status(s: HotStatus): HotStatus {
    this.last = s;
    this.onStatus(s);
    return s;
  }

  get bound(): boolean {
    return this.isolate !== undefined;
  }

  /** Resumes [isolateId] where it is paused: the pause's kind, `PauseBreakpoint` as `breakpoint`; undefined where it ran. */
  private async resumePaused(isolateId: string): Promise<string | undefined> {
    const isolate = await this.vmService.call('getIsolate', { isolateId });
    const [pause] = records([isolate.pauseEvent]);
    const kind = pause?.kind;
    if (!pausedToRun(kind)) {
      return undefined;
    }
    await this.vmService.call('resume', { isolateId });
    return kind.slice('Pause'.length).replace(/^./, (c) => c.toLowerCase());
  }

  private found(isolate: string): void {
    if (this.abandoned) {
      return;
    }
    this.isolate = isolate;
    this.knownIsolates.add(isolate);
    this.root ??= isolate;
    this.binding.splice(0).forEach((f) => f());
    this.events.fire({ kind: 'bound' });
    const held = this.held.splice(0);
    if (held.length) {
      void this.reload().then((s) => held.forEach((f) => f(s)));
    }
  }

  private onIsolateEvent(e: VmEvent): void {
    if (e.kind === 'ServiceExtensionAdded' && e.extensionRPC === 'ext.twk.reassemble' && e.isolate) {
      this.found(e.isolate.id);
    } else if (e.kind === 'ServiceExtensionAdded' && e.extensionRPC === teardown) {
      this.tearsDown = true;
    } else if (e.kind === 'IsolateStart' && e.isolate) {
      this.knownIsolates.add(e.isolate.id);
      if (e.isolate.name?.startsWith(restartedName)) {
        this.restartedMain = e.isolate.id;
        this.resumedWatch?.();
      }
    } else if (e.kind === 'IsolateExit') {
      if (e.isolate) {
        this.knownIsolates.delete(e.isolate.id);
      }
      if (e.isolate?.id === this.isolate) {
        this.isolate = undefined;
      }
      if (e.isolate && this.pausedNow.delete(e.isolate.id)) {
        this.resumedWatch?.();
      }
    }
  }

  private onDebugEvent(e: VmEvent): void {
    const id = e.isolate?.id;
    if (id === undefined) {
      return;
    }
    if (e.kind === 'Resume' || e.kind === 'PauseExit' || e.kind === 'IsolateExit') {
      if (this.pausedNow.delete(id)) {
        this.resumedWatch?.();
      }
    } else if (e.kind.startsWith('Pause')) {
      // the patience stops with the first pause, on its own: no timer to
      // dispose here, the next arm finds the set not empty
      this.pausedNow.add(id);
      if (this.resumedWatch === undefined) {
        // not under a restart's wait, where an unknown one may be its new main
        this.knownIsolates.add(id);
      }
      this.resumedWatch?.();
    }
  }

  private onExtensionEvent(e: VmEvent): void {
    if (e.kind !== 'Extension') {
      return;
    }
    if (e.extensionKind !== undefined) {
      this.events.fire({ kind: 'extension', name: e.extensionKind, data: e.extensionData });
    }
    if (e.extensionKind === 'twk.reload') {
      void this.reload();
    } else if (e.extensionKind === 'twk.restart') {
      this.onRestart();
    } else if (e.extensionKind === 'twk.restartFailed') {
      this.binding.splice(0).forEach((f) => f());
    }
  }
}

/** The binding's service extension that ends the app for a restart in the process. */
const teardown = 'ext.twk.teardown';

/** [args] as a Dart list literal of strings. */
export function dartStrings(args: readonly string[]): string {
  const quoted = args.map((a) => `'${a.replace(/[\\'$]/g, (c) => `\\${c}`).replace(/\n/g, '\\n').replace(/\r/g, '\\r')}'`);
  return `const <String>[${quoted.join(', ')}]`;
}

/** The pauses a restart resumes from: all but an isolate's end, which no resume undoes. */
function pausedToRun(kind: unknown): kind is string {
  return typeof kind === 'string' && kind.startsWith('Pause') && kind !== 'PauseExit';
}

/** The objects of [v], a JSON array; nothing else. */
function records(v: unknown): Record<string, unknown>[] {
  return Array.isArray(v) ? v.filter((e): e is Record<string, unknown> => typeof e === 'object' && e !== null) : [];
}

/** A line for [s], as the status bar shows it. */
export function describe(s: HotStatus): string {
  switch (s.state) {
    case 'running':
      return s.restartMs === undefined ? 'twk: hot reload ready' : `twk: restarted (${s.restartMs} ms)`;
    case 'reloading':
      return 'twk: reloading';
    case 'reloaded':
      return `twk: reloaded (${s.libraries === 1 ? '1 library' : `${s.libraries} libraries`}, ${s.ms} ms)`;
    case 'failed':
      return 'twk: reload failed';
    case 'restarting':
      return 'twk: restarting';
    case 'ended':
      return 'twk: the app ended';
  }
}
