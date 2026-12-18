// Turns the result file of frames.ts into the tables of doc/internals/perf/vscode-frames.md:
// the median of the runs of each load on each adapter, the spread beside it, and the gate's verdict.
//
//   node out/test/perf/report.js <result.json>...   (the files' runs are put together)
import * as fs from 'node:fs';

import { median } from './stats';

interface Run {
  profile: 'twk' | 'xterm.js';
  load: string;
  instrument: 'plain' | 'trace' | 'gpu';
  rep: number;
  chunks: number;
  bytes: number;
  wallMs: number;
  lagMs: number;
  ack: { p50: number; p95: number };
  raf: { p50: number; p95: number; p99: number; max: number; dropped: number; over2: number; fps: number };
  period: number;
  cpu: Record<string, number>;
  heapMb: number;
  rssMb: number;
  rssGrowthMb: number;
  rssPeakMb: number;
  gpuRssMb: number;
  trace?: { mainBusy: number; script: number; layout: number; paint: number; other: number; compositor: number; gcBackground: number; gpuProcess: number; gpuTask: number; longestTask: number };
  gpuTimer?: { frames: number; msPerFrame: { p50: number; p95: number }; totalMs: number };
}

const runs = process.argv.slice(2).flatMap((f) => (JSON.parse(fs.readFileSync(f, 'utf8')) as { runs: Run[] }).runs);

const pick = (profile: string, load: string, instrument: string): Run[] => runs.filter((r) => r.profile === profile && r.load === load && r.instrument === instrument && r.rep >= 0);

/** "median (min-max)" of [f] over the runs, [digits] decimals. */
function cell(rs: Run[], f: (r: Run) => number | undefined, digits = 2): string {
  const xs = rs.map(f).filter((x): x is number => x !== undefined && Number.isFinite(x));
  if (xs.length === 0) {
    return 'n/a';
  }
  const m = median(xs);
  return `${m.toFixed(digits)} (${Math.min(...xs).toFixed(digits)}-${Math.max(...xs).toFixed(digits)})`;
}

const med = (rs: Run[], f: (r: Run) => number | undefined): number => median(rs.map(f).filter((x): x is number => x !== undefined && Number.isFinite(x)));

const loads = [...new Set(runs.map((r) => r.load))];
const framesLoads = loads.filter((l) => l.startsWith('frames-'));
const streamLoads = loads.filter((l) => !l.startsWith('frames-'));
const out: string[] = [];

out.push('### Main thread, per frame (Chrome trace of the page process; ms a frame, median and (min-max) of the runs)', '');
out.push('| load | twk busy | xterm.js busy | twk script / layout / paint | xterm.js script / layout / paint | twk compositor + GPU process | xterm.js compositor + GPU process | twk GPU (timer query) |', '|---|---:|---:|---|---|---:|---:|---:|');
for (const l of framesLoads) {
  const t = pick('twk', l, 'trace');
  const x = pick('xterm.js', l, 'trace');
  const parts = (rs: Run[]): string => `${med(rs, (r) => r.trace?.script).toFixed(2)} / ${med(rs, (r) => r.trace?.layout).toFixed(2)} / ${med(rs, (r) => r.trace?.paint).toFixed(2)}`;
  out.push(
    `| ${l} | ${cell(t, (r) => r.trace?.mainBusy)} | ${cell(x, (r) => r.trace?.mainBusy)} | ${parts(t)} | ${parts(x)} | ${cell(t, (r) => (r.trace?.compositor ?? 0) + (r.trace?.gpuProcess ?? 0))} | ${cell(x, (r) => (r.trace?.compositor ?? 0) + (r.trace?.gpuProcess ?? 0))} | ${cell(pick('twk', l, 'gpu'), (r) => r.gpuTimer?.msPerFrame.p50, 3)} |`,
  );
}
out.push('', '### Animation frames of the page (rAF probe, plain runs), against the display period', '');
out.push('| load | twk p50 / p95 / max ms | xterm.js p50 / p95 / max ms | twk dropped (median, max of runs) | xterm.js dropped (median, max of runs) | twk intervals of 2+ periods | xterm.js |', '|---|---|---|---|---|---:|---:|');
for (const l of loads) {
  const t = pick('twk', l, 'plain');
  const x = pick('xterm.js', l, 'plain');
  const q = (rs: Run[]): string => `${med(rs, (r) => r.raf.p50).toFixed(1)} / ${med(rs, (r) => r.raf.p95).toFixed(1)} / ${med(rs, (r) => r.raf.max).toFixed(1)}`;
  const d = (rs: Run[]): string => `${med(rs, (r) => r.raf.dropped)}, ${Math.max(...rs.map((r) => r.raf.dropped))}`;
  out.push(`| ${l} | ${q(t)} | ${q(x)} | ${d(t)} | ${d(x)} | ${med(t, (r) => r.raf.over2)} | ${med(x, (r) => r.raf.over2)} |`);
}
out.push('', '### CPU time a frame (getProcessInfo, plain runs; ms a chunk) and the time to take the stream', '');
out.push('| load | chunks | bytes | twk page process | xterm.js page process | twk GPU process | xterm.js GPU process | twk wall ms | xterm.js wall ms | twk MB/s | xterm.js MB/s |', '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|');
for (const l of loads) {
  const t = pick('twk', l, 'plain');
  const x = pick('xterm.js', l, 'plain');
  const stream = streamLoads.includes(l);
  const mbs = (rs: Run[]): string => (rs.length === 0 ? 'n/a' : (rs[0].bytes / 1048576 / (med(rs, (r) => r.wallMs) / 1000)).toFixed(1));
  out.push(
    `| ${l} | ${t[0]?.chunks ?? ''} | ${t[0]?.bytes ?? ''} | ${cell(t, (r) => r.cpu.page)} | ${cell(x, (r) => r.cpu.page)} | ${cell(t, (r) => r.cpu.GPU)} | ${cell(x, (r) => r.cpu.GPU)} | ${cell(t, (r) => r.wallMs, 0)} | ${cell(x, (r) => r.wallMs, 0)} | ${stream ? mbs(t) : ''} | ${stream ? mbs(x) : ''} |`,
  );
}
out.push('', '### JS heap after the run (plain runs, MB; the widget keeps its screen in wasm memory, which this does not count)', '');
out.push('| load | twk JS heap | xterm.js JS heap |', '|---|---:|---:|');
for (const l of loads) {
  out.push(`| ${l} | ${cell(pick('twk', l, 'plain'), (r) => r.heapMb, 1)} | ${cell(pick('xterm.js', l, 'plain'), (r) => r.heapMb, 1)} |`);
}
out.push('', '### The gate: twk against xterm.js (median over the runs)', '');
out.push('| load | main-thread ms a frame: twk vs xterm.js | dropped rAF frames: twk vs xterm.js | stream wall ms: twk vs xterm.js | holds |', '|---|---|---|---|---|');
for (const l of loads) {
  const tt = med(pick('twk', l, 'trace'), (r) => r.trace?.mainBusy);
  const xt = med(pick('xterm.js', l, 'trace'), (r) => r.trace?.mainBusy);
  const td = med(pick('twk', l, 'plain'), (r) => r.raf.dropped);
  const xd = med(pick('xterm.js', l, 'plain'), (r) => r.raf.dropped);
  const tw = med(pick('twk', l, 'plain'), (r) => r.wallMs);
  const xw = med(pick('xterm.js', l, 'plain'), (r) => r.wallMs);
  const stream = streamLoads.includes(l);
  const ok = tt <= xt && td <= xd && (!stream || tw <= xw);
  out.push(`| ${l} | ${tt.toFixed(2)} vs ${xt.toFixed(2)} | ${td} vs ${xd} | ${stream ? `${tw.toFixed(0)} vs ${xw.toFixed(0)}` : '(paced)'} | ${ok ? 'yes' : '**no**'} |`);
}
console.log(out.join('\n'));
