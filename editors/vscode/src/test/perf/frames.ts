// The frame gate of DESIGN.md 2i.3 / 2i.7, measured in a real VS Code on a
// real GPU: the same bytes written to a twk terminal on each of the two
// adapters (the widget, and the extension's xterm.js, DOM renderer), and what
// the page does about them read over the DevTools protocol: its animation
// frames (a rAF probe), the Chrome trace's main thread, compositor and GPU
// process, the processes' CPU time, and, for the widget, EXT_disjoint_timer_query's
// GPU time. Not a test and in no gate: runPerf.ts starts it, the result is a JSON file.
import * as fs from 'node:fs';
import * as path from 'node:path';

import * as vscode from 'vscode';

import { Cdp } from '../suite/cdp';
import { until } from '../suite/support';
import type { Api } from '../../vscode/extension';
import type { TwkTerminal } from '../../app/terminal';
import { type Intervals, type Spread, type TraceEvent, type TraceStats, intervals, median, spread, traceStats } from './stats';

const env = process.env;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const now = (): number => performance.now();

/** A load: the chunks written, one a frame of an app or one read of a stream. */
interface Load {
  name: string;
  chunks: Uint8Array[];
  bytes: number;
  /** Written one chunk a 60 Hz period (an app's frames), else as fast as the terminal takes them (a stream). */
  paced: boolean;
}

type Instrument = 'plain' | 'trace' | 'gpu';

/** What one run of one load on one adapter measured. */
interface Run {
  profile: string;
  load: string;
  instrument: Instrument;
  rep: number;
  chunks: number;
  bytes: number;
  /** The first write to the last acknowledgement, ms. */
  wallMs: number;
  /** What the same writes take at the pace (paced) or what a stream takes (the rate), ms; paced: the wall less the ideal. */
  lagMs: number;
  /** Write to acknowledgement of each chunk. */
  ack: Spread;
  /** The page's rAF intervals over the run, and the display's period they were judged by. */
  raf: Intervals;
  period: number;
  /** CPU ms by process kind over the run, per chunk. */
  cpu: Record<string, number>;
  /** JS heap after the run (MB), forced collection first; the page process's RSS and peak (MB); the GPU process's RSS (MB). */
  heapMb: number;
  rssMb: number;
  /** The growth of the page process's RSS over the run (MB). */
  rssGrowthMb: number;
  rssPeakMb: number;
  gpuRssMb: number;
  trace?: TraceStats;
  /** The widget's GPU time a frame (ms), from EXT_disjoint_timer_query_webgl2. */
  gpuTimer?: { frames: number; msPerFrame: Spread; totalMs: number; draws: number };
  /** The last rows of the screen, to see the load arrived. */
  tail: string;
}

/** What the machine and the browser say about themselves. */
interface Machine {
  load: string[];
  vscode: string;
  gpu: unknown;
  glRenderer: string | null;
  glVendor: string | null;
  twkRenderer: string;
  displayHz: number;
  window: string;
  cell: string;
}

const WORKLOADS = ['frames-dash', 'frames-shift', 'frames-tree-all', 'frames-log-bar', 'frames-list-scroll', 'frames-spinner', 'frames-img-sixel', 'cat10', 'color'];

function loadsOf(dir: string, names: string[]): Load[] {
  return names.map((name) => {
    if (name === 'cat10') {
      // the 1.6 MB cat of the termbench, repeated to ten megabytes, read 64 KiB at a time
      const one = fs.readFileSync(path.join(dir, 'cat.bin'));
      const whole = Buffer.concat(Array.from({ length: 6 }, () => one));
      const chunks: Uint8Array[] = [];
      for (let at = 0; at < whole.length; at += 65536) {
        chunks.push(whole.subarray(at, at + 65536));
      }
      return { name, chunks, bytes: whole.length, paced: false };
    }
    const bin = fs.readFileSync(path.join(dir, `${name}.bin`));
    const idx = fs.readFileSync(path.join(dir, `${name}.idx`));
    const at = new Uint32Array(idx.buffer, idx.byteOffset, idx.byteLength / 4);
    const chunks: Uint8Array[] = [];
    for (let i = 0; i < at.length; i++) {
      chunks.push(bin.subarray(at[i], i + 1 < at.length ? at[i + 1] : bin.length));
    }
    return { name, chunks, bytes: bin.length, paced: name.startsWith('frames-') };
  });
}

/** The webview of the one terminal open: its session and what it is called. */
async function webviewOf(cdp: Cdp): Promise<string> {
  const probe = `(() => {
    const f = document.getElementById('active-frame');
    const t = f?.contentDocument?.getElementById('terminal');
    return t && t.getBoundingClientRect().width > 0 ? true : null;
  })()`;
  return until("the terminal's webview", async () => {
    for (const t of (await cdp.targets()).filter((t) => t.url.startsWith('vscode-webview://'))) {
      const s = await cdp.attach(t.targetId);
      if (await cdp.evaluate<boolean | null>(s, probe).catch(() => null)) {
        return s;
      }
    }
    return undefined;
  }, 30000);
}

const inner = (body: string): string => `(async () => { const f = document.getElementById('active-frame'); const w = f.contentWindow; const d = f.contentDocument; ${body} })()`;

/** A rAF probe in the widget's window: the frame start times, and (the GPU run) the GL draws timed. */
const PROBE = inner(`
  if (w.__perf) { w.__perf.on = false; }
  const P = (w.__perf = { on: true, t: [], tick: 0 });
  const loop = (ts) => { if (!P.on) return; P.tick++; P.t.push(ts); w.requestAnimationFrame(loop); };
  w.requestAnimationFrame(loop);
  return true;`);

/** Every draw call of the widget's WebGL2 context wrapped in a TIME_ELAPSED query, read a frame or two later. */
const GPU_TIMER = inner(`
  const P = w.__perf;
  const canvas = [...d.querySelectorAll('canvas')].filter((c) => c.width > 0).find((c) => { try { return c.getContext('webgl2') !== null; } catch (e) { return false; } });
  if (!canvas) return { error: 'no webgl2 canvas' };
  const gl = canvas.getContext('webgl2');
  const ext = gl.getExtension('EXT_disjoint_timer_query_webgl2');
  if (!ext) return { error: 'EXT_disjoint_timer_query_webgl2 not exposed' };
  const pending = [];
  const perFrame = new Map();
  let draws = 0, disjoint = 0;
  for (const m of ['drawArraysInstanced', 'drawElementsInstanced', 'drawArrays', 'drawElements']) {
    const orig = gl[m].bind(gl);
    gl[m] = (...a) => {
      const q = gl.createQuery();
      gl.beginQuery(ext.TIME_ELAPSED_EXT, q);
      try { return orig(...a); } finally { gl.endQuery(ext.TIME_ELAPSED_EXT); pending.push({ q, tick: P.tick }); draws++; }
    };
  }
  const poll = () => {
    while (pending.length > 0 && gl.getQueryParameter(pending[0].q, gl.QUERY_RESULT_AVAILABLE)) {
      const { q, tick } = pending.shift();
      if (gl.getParameter(ext.GPU_DISJOINT_EXT)) { disjoint++; } else {
        perFrame.set(tick, (perFrame.get(tick) ?? 0) + gl.getQueryParameter(q, gl.QUERY_RESULT) / 1e6);
      }
      gl.deleteQuery(q);
    }
    if (P.on) w.requestAnimationFrame(poll);
  };
  w.requestAnimationFrame(poll);
  P.gpu = () => { poll(); return { frames: [...perFrame.values()], draws, disjoint, pending: pending.length }; };
  return { ok: true, renderer: (() => { const x = gl.getExtension('WEBGL_debug_renderer_info'); return x ? gl.getParameter(x.UNMASKED_RENDERER_WEBGL) : null; })() };`);

function rssOf(pid: number): { rss: number; peak: number } {
  try {
    const s = fs.readFileSync(`/proc/${pid}/status`, 'utf8');
    const kb = (k: string): number => Number(new RegExp(`${k}:\\s+(\\d+) kB`).exec(s)?.[1] ?? 0);
    return { rss: kb('VmRSS') / 1024, peak: kb('VmHWM') / 1024 };
  } catch {
    return { rss: NaN, peak: NaN };
  }
}

interface ProcessInfo {
  type: string;
  id: number;
  cpuTime: number;
}

class Harness {
  private constructor(
    readonly cdp: Cdp,
    readonly api: Api,
    readonly period60: number,
  ) {}

  static async start(): Promise<Harness> {
    const userData = env.TWK_VSCODE_USER_DATA;
    if (!userData) {
      throw new Error('runPerf.ts passes the user-data directory');
    }
    const api = await vscode.extensions.getExtension<Api>('twk.twk-vscode')!.activate();
    await Promise.all(api.hots().map((h) => h.stop()));
    await Promise.all(api.terminals().map((t) => t.dispose()));
    const cdp = await Cdp.connect(userData);
    const twk = vscode.workspace.getConfiguration('twk');
    await twk.update('terminal.columns', 120, vscode.ConfigurationTarget.Global);
    await twk.update('terminal.lines', 50, vscode.ConfigurationTarget.Global);
    return new Harness(cdp, api, 1000 / 60);
  }

  /** The window as large as the display, the side bar and panels closed, so that the 120 x 50 screen is all on show. */
  async layout(): Promise<string> {
    for (const c of ['workbench.action.closeSidebar', 'workbench.action.closePanel', 'workbench.action.closeAuxiliaryBar']) {
      await vscode.commands.executeCommand(c);
    }
    const t = (await this.cdp.targets()).find((t) => t.type === 'page' && t.url.includes('workbench'));
    await sleep(1000);
    const s = await this.cdp.attach(t!.targetId);
    const size = await this.cdp.evaluate<string>(s, '`${window.innerWidth}x${window.innerHeight} @ dpr ${window.devicePixelRatio}`');
    return size;
  }

  async processes(): Promise<ProcessInfo[]> {
    const r = (await this.cdp.send('SystemInfo.getProcessInfo')) as { processInfo: ProcessInfo[] };
    return r.processInfo;
  }

  // the events of the trace being recorded: one listener for the connection's life, not one a trace (each kept every later trace's events)
  private sink: TraceEvent[] | undefined;
  private traceDone: (() => void) | undefined;
  private listening = false;

  /** Records the trace of [during]: its events. */
  async traced<T>(categories: string, during: () => Promise<T>): Promise<{ value: T; events: TraceEvent[] }> {
    if (!this.listening) {
      this.listening = true;
      this.cdp.on('Tracing.dataCollected', (p) => {
        for (const e of (p as { value: TraceEvent[] }).value) {
          this.sink?.push(e);
        }
      });
      this.cdp.on('Tracing.tracingComplete', () => this.traceDone?.());
    }
    const events: TraceEvent[] = [];
    this.sink = events;
    const complete = new Promise<void>((r) => (this.traceDone = r));
    await this.cdp.send('Tracing.start', { traceConfig: { includedCategories: categories.split(',') }, transferMode: 'ReportEvents' });
    let value: T;
    try {
      value = await during();
    } finally {
      await this.cdp.send('Tracing.end');
      await complete;
      this.sink = undefined;
    }
    return { value, events };
  }

  /** The page's own renderer process and main thread: its pid and tid, from a marker written into a trace. */
  async mainThread(session: string): Promise<{ pid: number; tid: number }> {
    const { events } = await this.traced('devtools.timeline', async () => {
      await this.cdp.evaluate(session, `console.timeStamp('twkperf-where')`);
      await sleep(200);
    });
    const m = events.find((e) => e.name === 'TimeStamp' && JSON.stringify(e.args).includes('twkperf-where'));
    if (!m) {
      throw new Error('no marker in the trace');
    }
    return { pid: m.pid, tid: m.tid };
  }

  /** One run. */
  async run(profile: 'twk' | 'xterm.js', load: Load, instrument: Instrument, rep: number): Promise<Run> {
    await vscode.workspace.getConfiguration('twk').update('terminal.profile', profile, vscode.ConfigurationTarget.Global);
    const terminal = await vscode.commands.executeCommand<TwkTerminal>('twk.openTerminal');
    try {
      const session = await webviewOf(this.cdp);
      await terminal.write(Buffer.from('\x1bc'));
      await sleep(400);
      // the display's period, from the page's own animation frames while it is idle
      await this.cdp.evaluate(session, PROBE);
      await sleep(1200);
      const idleTicks = await this.cdp.evaluate<number[]>(session, inner(`return w.__perf.t.slice();`));
      const gaps = idleTicks.slice(1).map((t, i) => t - idleTicks[i]);
      const period = median(gaps);
      let gpuNote: string | undefined;
      if (instrument === 'gpu') {
        const g = await this.cdp.evaluate<{ error?: string; ok?: boolean; renderer?: string }>(session, GPU_TIMER);
        if (g.error) {
          gpuNote = g.error;
        }
      }
      const { pid, tid } = await this.mainThread(session);
      const procs0 = await this.processes();
      const rss0 = rssOf(pid).rss;
      const markFrom = await this.cdp.evaluate<number>(session, inner(`return w.__perf.t.length;`));
      const replay = (): Promise<{ wall: number; acks: number[]; lag: number }> => this.replay(terminal, load);
      let trace: TraceStats | undefined;
      let result: { wall: number; acks: number[]; lag: number };
      if (instrument === 'trace') {
        const { value, events } = await this.traced('devtools.timeline,disabled-by-default-devtools.timeline,gpu,viz', async () => {
          await this.cdp.evaluate(session, `console.timeStamp('twkperf-begin')`);
          const r = await replay();
          await this.cdp.evaluate(session, `console.timeStamp('twkperf-end')`);
          return r;
        });
        result = value;
        const stamp = (m: string): number => events.find((e) => e.name === 'TimeStamp' && JSON.stringify(e.args).includes(m))?.ts ?? NaN;
        const dump = env.TWK_PERF_TRACE_DIR;
        if (dump) {
          fs.mkdirSync(dump, { recursive: true });
          fs.writeFileSync(path.join(dump, `${profile}-${load.name}-${rep}.json`), JSON.stringify(events));
        }
        trace = traceStats(events, pid, tid, stamp('twkperf-begin'), stamp('twkperf-end'), load.chunks.length);
      } else {
        result = await replay();
      }
      const procs1 = await this.processes();
      const ticks = await this.cdp.evaluate<number[]>(session, inner(`return w.__perf.t.slice(${markFrom});`));
      let gpuTimer: Run['gpuTimer'];
      if (instrument === 'gpu' && !gpuNote) {
        const g = await this.cdp.evaluate<{ frames: number[]; draws: number; disjoint: number }>(session, inner(`return w.__perf.gpu();`));
        gpuTimer = { frames: g.frames.length, msPerFrame: spread(g.frames), totalMs: g.frames.reduce((a, b) => a + b, 0), draws: g.draws };
      }
      await this.cdp.evaluate(session, inner(`w.__perf.on = false; return true;`));
      await this.cdp.send('HeapProfiler.collectGarbage', {}, session).catch(() => undefined);
      await this.cdp.send('Performance.enable', {}, session);
      const metrics = (await this.cdp.send('Performance.getMetrics', {}, session)) as { metrics: { name: string; value: number }[] };
      const heap = metrics.metrics.find((m) => m.name === 'JSHeapUsedSize')?.value ?? NaN;
      const mem = rssOf(pid);
      const gpuPid = procs1.find((p) => p.type === 'GPU' || p.type.toLowerCase().includes('gpu'))?.id;
      const cpu: Record<string, number> = {};
      for (const p of procs1) {
        const before = procs0.find((q) => q.id === p.id);
        const key = p.id === pid ? 'page' : p.type;
        if (before) {
          cpu[key] = (cpu[key] ?? 0) + ((p.cpuTime - before.cpuTime) * 1000) / load.chunks.length;
        }
      }
      const snap = await terminal.snapshot().catch(() => undefined);
      const tail = (snap?.rows ?? []).filter((r) => r.trim() !== '').slice(-2).join(' | ').slice(0, 100);
      const run: Run = {
        profile,
        load: load.name,
        instrument,
        rep,
        chunks: load.chunks.length,
        bytes: load.bytes,
        wallMs: result.wall,
        lagMs: result.lag,
        ack: spread(result.acks),
        raf: intervals(ticks, period),
        period,
        cpu,
        heapMb: heap / 1048576,
        rssMb: mem.rss,
        rssGrowthMb: mem.rss - rss0,
        rssPeakMb: mem.peak,
        gpuRssMb: gpuPid === undefined ? NaN : rssOf(gpuPid).rss,
        trace,
        gpuTimer,
        tail: gpuNote ? `${gpuNote}; ${tail}` : tail,
      };
      return run;
    } finally {
      await terminal.dispose();
      await sleep(500);
    }
  }

  /** Writes the chunks of [load] to [terminal]: one a 60 Hz period for an app's frames, a window of eight unacknowledged for a stream. */
  private async replay(terminal: TwkTerminal, load: Load): Promise<{ wall: number; acks: number[]; lag: number }> {
    const acks: number[] = [];
    const pending: Promise<void>[] = [];
    const t0 = now();
    for (let i = 0; i < load.chunks.length; i++) {
      if (load.paced) {
        const wait = t0 + i * this.period60 - now();
        if (wait > 1) {
          await sleep(wait - 0.5);
        }
        while (t0 + i * this.period60 > now()) {
          // the last half millisecond a spin: setTimeout's grain is a millisecond
        }
      } else if (pending.length >= 8) {
        await pending.shift();
      }
      const sent = now();
      pending.push(terminal.write(load.chunks[i]).then(() => void acks.push(now() - sent)));
    }
    await Promise.all(pending);
    const wall = now() - t0;
    return { wall, acks, lag: load.paced ? wall - (load.chunks.length - 1) * this.period60 : wall };
  }
}

async function machine(h: Harness): Promise<Machine> {
  const gpu = (await h.cdp.send('SystemInfo.getInfo')) as { gpu: { devices: { vendorString: string; deviceString: string; driverVersion: string }[]; featureStatus: Record<string, string> } };
  await vscode.workspace.getConfiguration('twk').update('terminal.profile', 'twk', vscode.ConfigurationTarget.Global);
  const terminal = await vscode.commands.executeCommand<TwkTerminal>('twk.openTerminal');
  try {
    const session = await webviewOf(h.cdp);
    await terminal.write(Buffer.from('x'));
    const gl = await h.cdp.evaluate<{ renderer: string | null; vendor: string | null; widget: string }>(
      session,
      inner(`
        const cs = [...d.querySelectorAll('canvas')].filter((c) => c.width > 0);
        let gl = null;
        for (const c of cs) { try { gl = c.getContext('webgl2'); } catch (e) {} if (gl) break; }
        const probe = gl ?? document.createElement('canvas').getContext('webgl2');
        const x = probe?.getExtension('WEBGL_debug_renderer_info');
        return { renderer: x ? probe.getParameter(x.UNMASKED_RENDERER_WEBGL) : null, vendor: x ? probe.getParameter(x.UNMASKED_VENDOR_WEBGL) : null, widget: gl ? 'webgl2 canvas of the widget' : 'no webgl2 canvas in the widget (' + cs.length + ' canvases)' };`),
    );
    const size = await h.layout();
    const cell = await h.cdp.evaluate<string>(session, inner(`const c = [...d.querySelectorAll('canvas')].find((c) => c.getBoundingClientRect().width > 0); const r = c?.getBoundingClientRect(); return r ? Math.round(r.width) + 'x' + Math.round(r.height) + ' px screen' : 'no canvas';`));
    return {
      load: fs.readFileSync('/proc/loadavg', 'utf8').trim().split(' ').slice(0, 3),
      vscode: vscode.version,
      gpu: { devices: gpu.gpu.devices, featureStatus: gpu.gpu.featureStatus },
      glRenderer: gl.renderer,
      glVendor: gl.vendor,
      twkRenderer: gl.widget,
      displayHz: 0,
      window: size,
      cell,
    };
  } finally {
    await terminal.dispose();
  }
}

/** The whole measurement: what `TWK_PERF_*` ask for, written to `TWK_PERF_OUT`. */
export async function measure(): Promise<void> {
  const dir = env.TWK_PERF_WORKLOADS;
  const out = env.TWK_PERF_OUT;
  if (!dir || !out) {
    throw new Error('TWK_PERF_WORKLOADS (a directory of <load>.bin and .idx) and TWK_PERF_OUT (the result file) are needed');
  }
  const reps = Number(env.TWK_PERF_REPS ?? 5);
  const names = (env.TWK_PERF_ONLY ?? WORKLOADS.join(',')).split(',');
  const instruments = (env.TWK_PERF_INSTRUMENTS ?? 'plain,trace,gpu').split(',') as Instrument[];
  const loads = loadsOf(dir, names);
  const h = await Harness.start();
  const info = await machine(h);
  const runs: Run[] = [];
  const save = (): void => fs.writeFileSync(out, JSON.stringify({ info, runs }, null, 1));
  const load = (): string => fs.readFileSync('/proc/loadavg', 'utf8').trim().split(' ')[0];
  // a first run of each adapter that counts for nothing: the module compiled, the fonts measured
  for (const profile of ['twk', 'xterm.js'] as const) {
    const r = await h.run(profile, loads[0], 'plain', -1);
    info.displayHz = 1000 / r.period;
  }
  save();
  for (const instrument of instruments) {
    for (let rep = 0; rep < reps; rep++) {
      for (const l of loads) {
        // the adapters in turn first, so that a drift of the machine is not one adapter's
        for (const profile of (rep % 2 === 0 ? ['twk', 'xterm.js'] : ['xterm.js', 'twk']) as ('twk' | 'xterm.js')[]) {
          if (instrument === 'gpu' && profile !== 'twk') {
            continue;
          }
          const r = await h.run(profile, l, instrument, rep);
          console.log(`${instrument} ${rep} ${profile} ${l.name}: wall ${r.wallMs.toFixed(0)} ms, ack p50 ${r.ack.p50.toFixed(1)}, rAF p50 ${r.raf.p50.toFixed(1)} dropped ${r.raf.dropped}, load ${load()}`);
          runs.push({ ...r });
          save();
        }
      }
    }
  }
  h.cdp.close();
}
