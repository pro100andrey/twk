# The frame gate in a real VS Code, on a GPU (vsx-own-s9-frame-gate)

The condition of `editors/vscode/DESIGN.md` 2i.7, "the frame gate of 2i.3 holds
on a machine with a GPU", which 2i.3 left unmeasured (headless Chrome had no
GPU). Measured here in the real, headed VS Code of this machine, over the
DevTools protocol, the same bytes written to a twk terminal on each of the two
adapters: the widget (`twk.terminal.profile` = `twk`, WebGL2) and the
extension's xterm.js (`xterm.js`).

**Verdict: the gate holds on this machine, on all nine workloads.** On none
does twk have a worse median main-thread time a frame, more dropped animation
frames, or a longer time to take a stream than xterm.js's DOM renderer; the
main-thread time a frame is 2.1 to 11.5 times smaller. The closest are
`frames-tree-all` (main thread 1.71 against 3.68 ms) and `frames-spinner`,
where the compositor and GPU process cost the widget about what they cost
xterm.js (1.59 against 1.98 ms, inside the runs' spread). What xterm.js loses
here is `frames-shift` (a whole screen shifted a frame: its DOM renderer needs
16.8 ms of main thread, over the display's 13.3 ms period, and drops 180 of
300 frames where twk drops none) and the 5 MB colour stream (9 dropped frames,
694 ms against 219).

What this does not say is in "What was not measured" below. Read the
twk-versus-xterm.js ratios, not the milliseconds: the machine was not quiet.

## The xterm.js that was measured

The extension's xterm.js is `@xterm/xterm` 6.0.0 with `@xterm/addon-fit` and
`@xterm/addon-image` (`editors/vscode/package.json`); **there is no
`@xterm/addon-webgl`, so it draws with xterm.js's DOM renderer**: a `<div>` of
`<span>`s a row, laid out and painted by the browser. That is the honest bar
for what the extension ships today, and it is not the bar of VS Code's own
integrated terminal (which loads the WebGL addon). A WebGL xterm.js was not
measured: that needs `@xterm/addon-webgl`, a dependency this task does not add.
The page's main-thread time under it would fall (the layout and paint columns
of the tables, 60 to 80 % of its time on the shift load, are the DOM's) and the
GPU's would rise; how far was not measured, so the gate here is against the DOM
renderer and says nothing of the WebGL one.

`@xterm/addon-image` is loaded in the xterm.js profile only when the preset
asks for images; `frames-img-sixel` writes the sixel bytes to both, and what
each does with them is part of its cost. Both profiles were given the same
bytes and the same settings: 120 x 50 cells fixed (`twk.terminal.columns` and
`lines`), the editor's font.

## The machine

- GPU: NVIDIA GeForce RTX 4080 SUPER, driver 620.85.02. **The GPU is used**:
  `SystemInfo.getInfo` lists one device, `ANGLE (NVIDIA Corporation, NVIDIA
  GeForce RTX 4080 SUPER/PCIe/SSE2, OpenGL ES 3.2 NVIDIA 620.85.02)`, with
  `gpu_compositing`, `rasterization`, `webgl` and `opengl` enabled; the
  widget's own WebGL2 context says (`WEBGL_debug_renderer_info`)
  `ANGLE (NVIDIA Corporation, NVIDIA GeForce RTX 4080 SUPER/PCIe/SSE2, OpenGL
  ES 3.2)`. Not SwiftShader.
- VS Code 1.151.0 (`/opt/visual-studio-code/code`), Linux, Wayland, a window of
  its own (user-data directory under the scratchpad; the user's own VS Code was
  not touched), maximised: 2560 x 1332 CSS pixels, DPR 1; the side bar, panel
  and secondary bar closed; the terminal an editor tab, its screen 960 x 950
  px.
- Display: 2560 x 1440 at 74.9 Hz; the page's animation frames tick every 13.3
  ms (the median of a second of idle ticks before each run, which is what
  "dropped" is judged against), not at 60 Hz.
- CPU: the machine's, `taskset -c 0-10,12-22` (CPU 11 and 23 left to the
  benchmark). **Not quiet**: the one-minute load average over the runs was 4 to
  26 (4 to 17 in the plain runs; the traced runs, which came last, met the
  load of other agents' builds, up to 26), by `nice`-19 jobs of other agents
  (compilers and test runs) taking about 60 % of the CPU at the time, plus the
  user's own session on the same GPU. No local LLM server was generating. The
  runs of the two adapters were interleaved (the order reversed every other
  repetition) so that drift is not one adapter's; the spread of the runs is in
  every cell.

## Method

`editors/vscode/src/test/perf/` (in no gate; `frames.ts` is the harness,
`runPerf.ts` starts a VS Code with it as the extension's tests, `stats.ts` the
statistics, `report.ts` the tables). It reuses the real suite's pieces:
`suite/cdp.ts` (the DevTools connection, with `on(event)` added for the trace),
`suite/support.ts`'s `until`, and `widget.test.ts`'s way of finding the
terminal's webview.

Per run: set the profile, `twk.openTerminal`, find the webview, reset the
terminal, install a rAF probe in the widget's window (the start time of each
animation frame), idle a second to read the display's period, write the load
with `terminal.write` (the extension's own path, to either adapter), and read
the numbers back. A first run of each adapter is discarded (module compiled,
fonts measured). Five repetitions of each (load, adapter, instrument) and the
median is taken, the minimum and maximum beside it.

The loads (`~/Projects/dart/my/twk-termbench/workloads`, the recorded bytes of
`tool/frame_scenarios` for a 120 x 50 screen and the termbench's `cat` and
`color`): `frames-dash`, `-shift`, `-tree-all`, `-log-bar`, `-list-scroll`,
`-spinner`, `-img-sixel`: 301 frames each, **written one a 60 Hz period**
(16.7 ms, an app's frame rate; absolute times, so a late write is not
compensated by a later one) and the run is 5 s; `cat10`: the termbench's 1.6 MB
`cat` repeated to 10 MB, 153 writes of 64 KiB; `color`: its 5 MB, 101 writes.
The two streams are written **as fast as the terminal takes them**, eight
writes unacknowledged at a time. The frame loads are the apps' own bytes (the
presenter's output), the streams a program's output.

Three instruments, in runs of their own (each changes what it measures):

1. **plain**: the rAF probe, and the CPU time by process
   (`SystemInfo.getProcessInfo` before and after: the page's own renderer, the
   GPU process, the browser), a chunk's share. From the probe: the intervals of
   the page's animation frames (median, 95th percentile, maximum) and the
   **dropped frames**, the sum over each interval longer than 1.5 periods of
   (the periods it covers less one). The JS heap after a forced collection
   (`Performance.getMetrics`). The time of the whole load, first write to last
   acknowledgement.
2. **trace**: a Chrome trace of the browser (`Tracing.start`, categories
   `devtools.timeline`, `disabled-by-default-devtools.timeline`, `gpu`, `viz`)
   around the write, from two `console.timeStamp` markers; the page's main
   thread found by a marker too (its pid and tid). Per frame (a chunk): the main
   thread's busy time (`RunTask`), its self time by kind (script: calls,
   timers, animation frame callbacks, GC; layout: style and layout; paint:
   PrePaint, Paint, Layerize, Commit), the page's compositor thread, and the GPU
   process's `CrGpuMain` and `VizCompositorThread` tasks. Tracing costs: the
   runs are the same footing for both adapters, and drops are read from the
   plain runs only.
3. **gpu** (twk only): every draw call of the widget's WebGL2 context wrapped in an
   `EXT_disjoint_timer_query_webgl2` `TIME_ELAPSED` query (the extension is
   exposed here), summed per animation frame; the GPU's time to run the widget's
   draw. It does not include the compositor's or the display's work. Three
   repetitions.

**Frame time**, for the gate, is the page's main-thread busy time a frame, with
the compositor's and the GPU process's beside it; **dropped frames** are the
plain runs'.

## Results

Median over the runs (minimum to maximum in brackets), `ms` a frame (a chunk).
Raw runs: `vscode-frames-runs/` (`plain.json`, `trace.json`, `gpu.json`: every
run with its intervals, CPU times and trace statistics). A "frame" of `cat10` is a 64 KiB write, of `color` a
50 KB one.

#### Main thread, per frame (Chrome trace of the page process; ms a frame, median and (min-max) of the runs)

| load | twk busy | xterm.js busy | twk script / layout / paint | xterm.js script / layout / paint | twk compositor + GPU process | xterm.js compositor + GPU process | twk GPU (timer query) |
|---|---:|---:|---|---|---:|---:|---:|
| frames-dash | 1.66 (1.01-1.80) | 6.21 (4.92-11.03) | 0.96 / 0.04 / 0.25 | 1.64 / 2.30 / 1.36 | 2.12 (1.15-2.49) | 2.68 (1.96-5.23) | 0.083 (0.079-0.085) |
| frames-shift | 1.47 (0.94-1.71) | 16.84 (15.29-16.99) | 0.95 / 0.00 / 0.19 | 4.38 / 6.06 / 4.91 | 1.77 (1.10-2.19) | 3.92 (3.58-4.43) | 0.079 (0.014-0.079) |
| frames-tree-all | 1.71 (0.93-2.46) | 3.68 (2.94-10.02) | 1.08 / 0.00 / 0.24 | 1.15 / 1.15 / 0.72 | 2.25 (1.10-3.13) | 2.34 (1.76-4.77) | 0.080 (0.023-0.082) |
| frames-log-bar | 3.46 (1.15-4.14) | 12.05 (8.12-12.81) | 1.96 / 0.00 / 0.66 | 3.60 / 4.08 / 2.88 | 4.13 (1.30-4.22) | 5.86 (3.68-5.95) | 0.077 (0.053-0.083) |
| frames-list-scroll | 2.37 (1.46-3.76) | 9.00 (7.06-12.66) | 1.18 / 0.25 / 0.43 | 2.66 / 3.29 / 1.91 | 2.59 (1.49-4.06) | 4.10 (3.08-6.34) | 0.079 (0.057-0.087) |
| frames-spinner | 1.02 (0.73-1.73) | 2.72 (1.83-6.38) | 0.49 / 0.04 / 0.19 | 0.66 / 0.51 / 1.12 | 1.59 (1.22-2.87) | 1.98 (1.26-4.21) | 0.085 (0.078-0.087) |
| frames-img-sixel | 1.59 (0.88-2.03) | 5.06 (3.40-7.25) | 0.85 / 0.04 / 0.26 | 1.78 / 1.46 / 0.97 | 2.02 (1.09-2.68) | 2.57 (1.55-4.00) | 0.083 (0.081-0.089) |

#### Animation frames of the page (rAF probe, plain runs), against the display period

| load | twk p50 / p95 / max ms | xterm.js p50 / p95 / max ms | twk dropped (median, max of runs) | xterm.js dropped (median, max of runs) | twk intervals of 2+ periods | xterm.js |
|---|---|---|---|---|---:|---:|
| frames-dash | 13.3 / 13.4 / 15.8 | 13.3 / 13.4 / 18.7 | 0, 0 | 0, 1 | 0 | 0 |
| frames-shift | 13.3 / 13.4 / 14.2 | 26.6 / 43.2 / 55.1 | 0, 79 | 180, 212 | 0 | 97 |
| frames-tree-all | 13.3 / 13.5 / 15.8 | 13.3 / 13.5 / 15.8 | 0, 0 | 0, 0 | 0 | 0 |
| frames-log-bar | 13.3 / 13.4 / 16.2 | 13.3 / 13.4 / 15.6 | 0, 1 | 0, 0 | 0 | 0 |
| frames-list-scroll | 13.3 / 13.4 / 15.4 | 13.3 / 13.4 / 14.4 | 0, 0 | 0, 0 | 0 | 0 |
| frames-spinner | 13.3 / 13.4 / 15.0 | 13.3 / 13.4 / 16.0 | 0, 0 | 0, 0 | 0 | 0 |
| frames-img-sixel | 13.3 / 13.4 / 14.9 | 13.3 / 15.2 / 17.2 | 0, 0 | 0, 0 | 0 | 0 |
| cat10 | 13.3 / 13.5 / 13.7 | 13.3 / 14.5 / 26.7 | 0, 0 | 1, 2 | 0 | 1 |
| color | 13.3 / 15.2 / 15.2 | 13.4 / 26.7 / 27.1 | 0, 0 | 9, 21 | 0 | 5 |

#### CPU time a frame (getProcessInfo, plain runs; ms a chunk) and the time to take the stream

| load | chunks | bytes | twk page process | xterm.js page process | twk GPU process | xterm.js GPU process | twk wall ms | xterm.js wall ms | twk MB/s | xterm.js MB/s |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| frames-dash | 302 | 116977 | 1.82 (1.59-1.85) | 9.11 (8.05-10.83) | 1.56 (1.03-1.79) | 2.25 (1.66-2.98) | 5021 (5019-5027) | 5018 (5017-5018) |  |  |
| frames-shift | 302 | 314872 | 1.95 (1.42-2.22) | 21.26 (19.93-22.42) | 1.49 (0.79-1.99) | 2.85 (2.65-3.34) | 5027 (5018-5028) | 5130 (5026-5163) |  |  |
| frames-tree-all | 302 | 740825 | 1.75 (1.59-2.02) | 5.43 (4.70-5.79) | 1.62 (0.86-1.75) | 1.52 (1.42-1.82) | 5024 (5018-5028) | 5018 (5017-5018) |  |  |
| frames-log-bar | 302 | 84064 | 1.99 (1.75-2.09) | 12.65 (12.05-13.74) | 1.49 (1.09-1.85) | 3.48 (3.28-4.01) | 5024 (5018-5031) | 5020 (5017-5023) |  |  |
| frames-list-scroll | 302 | 44294 | 2.32 (2.09-2.52) | 10.93 (9.44-11.59) | 1.72 (1.23-1.82) | 3.15 (2.62-3.25) | 5025 (5022-5031) | 5019 (5017-5024) |  |  |
| frames-spinner | 302 | 9334 | 1.36 (0.93-1.42) | 2.95 (2.22-3.18) | 1.56 (0.99-1.69) | 1.13 (0.79-1.26) | 5027 (5018-5028) | 5018 (5017-5019) |  |  |
| frames-img-sixel | 302 | 9764536 | 1.72 (1.39-1.99) | 5.36 (4.74-6.06) | 1.56 (0.96-1.85) | 1.69 (1.16-1.95) | 5027 (5019-5031) | 5017 (5017-5018) |  |  |
| cat10 | 153 | 10015416 | 1.50 (1.44-1.57) | 4.71 (4.12-5.69) | 0.33 (0.26-0.33) | 0.39 (0.33-0.46) | 283 (270-285) | 469 (433-607) | 33.7 | 20.3 |
| color | 101 | 5029654 | 2.48 (2.38-2.97) | 10.69 (8.91-13.27) | 0.30 (0.30-0.40) | 1.39 (0.99-1.58) | 219 (216-280) | 694 (612-819) | 21.9 | 6.9 |

#### JS heap after the run (plain runs, MB; the widget keeps its screen in wasm memory, which this does not count)

| load | twk JS heap | xterm.js JS heap |
|---|---:|---:|
| frames-dash | 2.5 (2.5-2.6) | 3.2 (3.2-3.3) |
| frames-shift | 2.5 (2.5-2.5) | 3.2 (3.2-3.2) |
| frames-tree-all | 2.5 (2.5-2.5) | 3.2 (3.2-3.2) |
| frames-log-bar | 2.6 (2.6-2.6) | 3.4 (3.4-3.4) |
| frames-list-scroll | 2.8 (2.8-2.8) | 3.3 (3.2-3.3) |
| frames-spinner | 2.6 (2.6-2.6) | 3.3 (3.2-3.3) |
| frames-img-sixel | 2.5 (2.5-2.5) | 3.2 (3.2-3.2) |
| cat10 | 3.6 (3.6-3.6) | 3.5 (3.5-3.9) |
| color | 3.6 (3.6-3.6) | 3.5 (3.5-3.5) |


## What the tables say

- **Main thread.** The widget costs 1.0 to 1.7 ms a frame on the six
  app-frame loads in the quiet runs (2.4 to 3.5 on `list-scroll` and
  `log-bar` under the load of the later traced runs), of which about 0.5 to 1.0
  is script (the wasm's parse and the view model's compare, 2i.3), and layout
  is zero: it is a canvas. xterm.js's DOM renderer costs 2.7 to 16.8 ms, 2.7 to
  12 times more, in layout and paint above all; on `frames-tree-all` (a screen
  of text written whole) the DOM renderer's script is the same as the
  widget's (1.15 against 1.08 ms) and the difference is its layout and paint
  (1.15 + 0.72 ms).
- **GPU.** The widget's own draw is 0.08 ms a frame by the timer query
  (0.014 to 0.15 over the runs; the query's quantum is coarse, a few
  microseconds, read as "under 0.1 ms"): one instanced draw of 6000 cells. The
  compositor and the GPU process cost the widget 1.6 to 2.6 ms a frame and
  xterm.js 1.98 to 5.9, so the DOM renderer is also the heavier for the GPU
  process (it rasterises and composites layers of text). The twk figure
  contains the process's present of the canvas and is the same for every load,
  as a canvas is.
- **Dropped frames.** None at the display's 75 Hz for either adapter on
  the app loads but `frames-shift`, where xterm.js's
  main thread (16.8 ms) is over the period and it drops 180 of 300 (median;
  97 intervals of two periods or more), 212 at worst, p50 interval 26.6 ms: it
  shows about 37 frames a second. The widget's p50 interval is 13.3 on all nine. The
  streams: xterm.js drops 9 (median) of `color`'s ~50 frames (21 at worst), 1 on
  `cat10`; the widget none.
- **Streams.** 10 MB `cat` in 283 ms (34 MB/s through the extension host's
  writes, acknowledged) against 469 ms (20 MB/s); 5 MB `color` in 219 ms (22
  MB/s) against 694 ms (7 MB/s). The CPU of the page's process a chunk is 1.5
  against 4.7 ms and 2.5 against 10.7 ms. This is a rate to a full screen, with
  the scrollback filling, not an emulator benchmark (those are in
  `termcore-*.md`).
- **Memory.** JS heap after the run is 2.5 to 3.6 MB for the widget, 3.2 to 3.5
  for xterm.js: it says nothing, since the widget's cells are in wasm memory,
  which the JS heap does not count, and xterm.js's are in its own typed
  arrays. The process's RSS was recorded, and not reported: the webview of a
  terminal runs in the workbench's own renderer process here (the same pid and
  the same 401 MB peak for both adapters), so its growth is not the terminal's.
  **Memory of the widget against xterm.js is not measured.**
- **What went wrong in a run, for both adapters.** A long gap in the page's animation
  frames happens in this setup, on a machine under load, for either: of 90
  counted runs of each adapter (plain and traced), xterm.js had seven with an
  interval over 100 ms (up to 307 ms), twk three (373 ms in a plain
  `frames-shift` run: 79 frames "dropped", and 172 and 107 ms in traced
  runs). In each of twk's the page's longest main-thread task, where it was
  traced, was 3.3 to 6.6 ms, so the stall was not the widget's main thread (a
  scheduling stall of the machine, the compositor or the GPU); the one plain run
  is why the "max of runs" cell for `frames-shift` reads 79. The median is what
  the gate uses.

## The gate

Per workload, twk against xterm.js, medians:

| load | main-thread ms a frame: twk vs xterm.js | dropped rAF frames: twk vs xterm.js | stream wall ms: twk vs xterm.js | holds |
|---|---|---|---|---|
| frames-dash | 1.66 vs 6.21 | 0 vs 0 | (paced) | yes |
| frames-shift | 1.47 vs 16.84 | 0 vs 180 | (paced) | yes |
| frames-tree-all | 1.71 vs 3.68 | 0 vs 0 | (paced) | yes |
| frames-log-bar | 3.46 vs 12.05 | 0 vs 0 | (paced) | yes |
| frames-list-scroll | 2.37 vs 9.00 | 0 vs 0 | (paced) | yes |
| frames-spinner | 1.02 vs 2.72 | 0 vs 0 | (paced) | yes |
| frames-img-sixel | 1.59 vs 5.06 | 0 vs 0 | (paced) | yes |
| cat10 | 1.39 vs 5.27 | 0 vs 1 | 283 vs 469 | yes |
| color | 1.86 vs 10.88 | 0 vs 9 | 219 vs 694 | yes |

All nine hold. Where twk loses: **nowhere in these medians**. Things the
runs show that a later slice (S10, the default switch) should know: (1) the
widget's cost per frame is the canvas's and is flat (0.1 ms GPU, 1 to 1.7 ms
main thread) whatever the load, which is the point of 2i.3; (2) the `layout`
column is the DOM renderer's and not twk's, so a WebGL xterm.js would close
part of the gap on the main thread and has not been measured; (3) the
widget's `frames-tree-all` and `frames-spinner` compositor + GPU numbers are
not better than xterm.js's (2.25 against 2.34, 1.59 against 1.98 ms, inside the
spread): the widget has a floor of about 2 ms of compositor and GPU-process work
a frame that a DOM page that changes few cells does not pay in full.

## What was not measured

- xterm.js with `@xterm/addon-webgl` (no dependency was added): VS Code's own
  terminal's renderer.
- Memory of either terminal (see above); the widget's wasm memory.
- The widget's Canvas 2D fallback (WebGL2 only, as the gate asks).
- Input latency, and a frame's time to the screen (photons): the rAF probe and
  the trace stop at the compositor.
- Another machine, another display rate (75 Hz here: at 60 Hz the periods are
  longer and the dropped counts fewer for both), DPR 2, a quiet machine: the
  load was 4 to 26 and the numbers moved with it (the trace runs' second half
  is visibly noisier for both adapters).
- `ack` times are in the JSON and not in the tables: the widget acknowledges a
  write when the frame that draws it has run, xterm.js when it has parsed it, so
  they are not the same quantity.

## Re-running

```sh
cd editors/vscode
npm run build:terminal && npm run compile
TWK_PERF_WORKLOADS=<dir of <load>.bin and .idx; the termbench's> \
TWK_PERF_OUT=<result.json> TWK_PERF_INSTRUMENTS=plain|trace|gpu (comma list) \
TWK_PERF_REPS=5 [TWK_PERF_ONLY=frames-dash,cat10] [TWK_PERF_TRACE_DIR=<dir>: the traces] \
VSCODE_EXECUTABLE=/opt/visual-studio-code/code TWK_VSCODE_TEST_DIR=<scratch> \
  taskset -c 0-10,12-22 node out/test/perf/runPerf.js
node out/test/perf/report.js <result.json>...      # the tables of this page
```

A headed VS Code opens on the display (maximised) for the length of the run
(about 25 minutes per instrument at five repetitions of the nine loads). Do not
change the machine's load while it runs. The run touches only the user-data
directory it is given.
