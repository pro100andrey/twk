// The numbers the frame gate takes out of what it measures: the summary of a
// list of times, the rAF intervals of a page, and the Chrome trace of a run.

/** The [q]th quantile (0 to 1) of [xs], by the nearest rank. */
export function quantile(xs: readonly number[], q: number): number {
  if (xs.length === 0) {
    return NaN;
  }
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.max(0, Math.ceil(q * s.length) - 1))];
}

export const median = (xs: readonly number[]): number => quantile(xs, 0.5);

/** What is told of a list of times: its count, median, 95th and 99th percentile, and maximum. */
export interface Spread {
  n: number;
  p50: number;
  p95: number;
  p99: number;
  max: number;
}

export function spread(xs: readonly number[]): Spread {
  return { n: xs.length, p50: quantile(xs, 0.5), p95: quantile(xs, 0.95), p99: quantile(xs, 0.99), max: xs.length === 0 ? NaN : Math.max(...xs) };
}

/** The intervals between the animation frames of a run, against the display's period [period]. */
export interface Intervals extends Spread {
  /** The frames the display showed without a new one of the page: the sum, over each interval longer than 1.5 periods, of the periods it covers less one. */
  dropped: number;
  /** The intervals of two periods or more. */
  over2: number;
  /** The frames ticked a second of the run. */
  fps: number;
}

export function intervals(ticks: readonly number[], period: number): Intervals {
  const dts: number[] = [];
  for (let i = 1; i < ticks.length; i++) {
    dts.push(ticks[i] - ticks[i - 1]);
  }
  let dropped = 0;
  let over2 = 0;
  for (const dt of dts) {
    if (dt > 1.5 * period) {
      dropped += Math.round(dt / period) - 1;
    }
    if (dt >= 2 * period) {
      over2++;
    }
  }
  const total = ticks.length < 2 ? 0 : ticks[ticks.length - 1] - ticks[0];
  return { ...spread(dts), dropped, over2, fps: total === 0 ? 0 : (dts.length / total) * 1000 };
}

/** One event of a Chrome trace. */
export interface TraceEvent {
  name: string;
  cat?: string;
  ph: string;
  ts: number;
  dur?: number;
  pid: number;
  tid: number;
  args?: Record<string, unknown>;
}

/** What a trace says of a run of [frames] frames. Milliseconds a frame unless named. */
export interface TraceStats {
  /** The main thread's tasks (RunTask), all of them. */
  mainBusy: number;
  /** Self time on the main thread: scripts (calls, timers, animation frame callbacks, microtasks, wasm), style and layout, paint and the commit, all else. */
  script: number;
  layout: number;
  paint: number;
  other: number;
  /** The compositor thread of the page's process, all its tasks. */
  compositor: number;
  /** V8's background marking and sweeping on the page's worker threads (not the main thread's: that is in `script`). */
  gcBackground: number;
  /** The GPU process: the tasks of its main thread and of the viz compositor's, and GPUTask of its main thread. */
  gpuProcess: number;
  gpuTask: number;
  /** Per name, the main thread's self time (ms a frame), the biggest first. */
  names: Record<string, number>;
  /** The widest task of the main thread, in ms. */
  longestTask: number;
  /** The events seen, for a person to judge a thin trace by. */
  events: number;
}

const SCRIPT = new Set(['FunctionCall', 'EvaluateScript', 'FireAnimationFrame', 'TimerFire', 'RunMicrotasks', 'EventDispatch', 'v8.callFunction', 'v8.run', 'V8.Execute', 'MajorGC', 'MinorGC', 'V8.GC_MC_BACKGROUND_MARKING', 'ProfileCall', 'HandlePostMessage', 'FireIdleCallback', 'XHRReadyStateChange', 'ResourceReceiveData']);
const LAYOUT = new Set(['UpdateLayoutTree', 'Layout', 'RecalculateStyles', 'HitTest', 'IntersectionObserverController::computeIntersections', 'ParseHTML', 'UpdateLayer']);
const PAINT = new Set(['PrePaint', 'Paint', 'Layerize', 'Commit', 'UpdateLayerTree', 'CompositeLayers', 'Decode Image', 'ImageDecodeTask', 'RasterTask', 'Animation']);

/** The statistics of [events] between [from] and [to] (trace microseconds) for the page's main thread [tid] of process [pid], over [frames] frames. */
export function traceStats(events: readonly TraceEvent[], pid: number, tid: number, from: number, to: number, frames: number): TraceStats {
  const inWindow = (e: TraceEvent): boolean => e.ph === 'X' && e.dur !== undefined && e.ts >= from && e.ts + e.dur <= to;
  const names = new Map<string, string>();
  for (const e of events) {
    if (e.ph === 'M' && e.name === 'thread_name') {
      names.set(`${e.pid}:${e.tid}`, String((e.args as { name?: string }).name));
    }
  }
  const gpuPid = events.find((e) => e.ph === 'M' && e.name === 'process_name' && (e.args as { name?: string }).name === 'GPU Process')?.pid;
  const main = events.filter((e) => e.pid === pid && e.tid === tid && inWindow(e)).sort((a, b) => a.ts - b.ts || (b.dur ?? 0) - (a.dur ?? 0));
  // self time: a stack of the open events, the time of a child taken off its parent
  const self = new Map<string, number>();
  const stack: { e: TraceEvent; child: number }[] = [];
  const close = (until: number): void => {
    while (stack.length > 0 && stack[stack.length - 1].e.ts + (stack[stack.length - 1].e.dur ?? 0) <= until) {
      const { e, child } = stack.pop()!;
      self.set(e.name, (self.get(e.name) ?? 0) + (e.dur ?? 0) - child);
      if (stack.length > 0) {
        stack[stack.length - 1].child += e.dur ?? 0;
      }
    }
  };
  for (const e of main) {
    close(e.ts);
    stack.push({ e, child: 0 });
  }
  close(Infinity);
  const per = (us: number): number => us / 1000 / Math.max(1, frames);
  const sum = (set: ReadonlySet<string>): number => [...self].filter(([n]) => set.has(n)).reduce((a, [, v]) => a + v, 0);
  const tasks = main.filter((e) => e.name === 'RunTask');
  const total = tasks.reduce((a, e) => a + (e.dur ?? 0), 0);
  const script = sum(SCRIPT);
  const layout = sum(LAYOUT);
  const paint = sum(PAINT);
  const compositor = events
    .filter((e) => e.pid === pid && inWindow(e) && /compositor/i.test(names.get(`${e.pid}:${e.tid}`) ?? '') && (e.name === 'RunTask' || e.name === 'ThreadControllerImpl::RunTask'))
    .reduce((a, e) => a + (e.dur ?? 0), 0);
  const gpuTop = events.filter((e) => e.pid === gpuPid && inWindow(e) && e.name === 'RunTask' && /^(CrGpuMain|VizCompositorThread)$/.test(names.get(`${e.pid}:${e.tid}`) ?? ''));
  const gcBackground = events
    .filter((e) => e.pid === pid && inWindow(e) && /^V8\.GC_.*BACKGROUND/.test(e.name) && /ThreadPool/.test(names.get(`${e.pid}:${e.tid}`) ?? ''))
    .reduce((a, e) => a + (e.dur ?? 0), 0);
  const gpuTask = events.filter((e) => e.pid === gpuPid && inWindow(e) && e.name === 'GPUTask').reduce((a, e) => a + (e.dur ?? 0), 0);
  return {
    mainBusy: per(total),
    script: per(script),
    layout: per(layout),
    paint: per(paint),
    other: per(total - script - layout - paint),
    compositor: per(compositor),
    gcBackground: per(gcBackground),
    gpuProcess: per(gpuTop.reduce((a, e) => a + (e.dur ?? 0), 0)),
    gpuTask: per(gpuTask),
    names: Object.fromEntries([...self].sort((a, b) => b[1] - a[1]).slice(0, 16).map(([n, v]) => [n, per(v)])),
    longestTask: tasks.length === 0 ? 0 : Math.max(...tasks.map((e) => e.dur ?? 0)) / 1000,
    events: events.length,
  };
}
