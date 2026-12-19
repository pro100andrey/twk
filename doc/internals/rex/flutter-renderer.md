# A GPU terminal renderer in Flutter

Research for the Rex-like app (task `rex-r-render`, 2026-12-19). The UI is a
Flutter app that draws the terminal grid on the GPU, on macOS, Windows, Linux,
iOS and Android, with the best text quality and frame time Flutter allows.
This note says how the fastest terminals draw, what Flutter lets us do, and
what to build. Every claim names its source. A number marked *derived* is
arithmetic on published figures, *measured here* is from the experiment in
section 3.6, and *not verified* is something I could not confirm from a primary
source. Nothing in the repository was changed except this file.

Contents: 1 how fast renderers work; 2 what is published about their speed;
3 Flutter's options; 4 tiles or not; 5 text quality; 6 IME and accessibility;
7 the recommended architecture; 8 what carries over from `twk_web`;
9 open questions.

## 1. How the fastest renderers are built

All of them do the same thing in different APIs: the terminal grid becomes a
few arrays of per-cell data, a glyph atlas holds the rasterised glyphs, and one
or two instanced draws put the whole screen on the GPU. What differs is the
glyph cache, damage, shaping and blending.

| Renderer | API | Glyph cache | Draw strategy | Damage | Shaping, ligatures |
|---|---|---|---|---|---|
| Ghostty | Metal, OpenGL (`src/renderer/`) | two atlases, grayscale mask and RGBA colour, `font_grid.atlas_grayscale.modified` compared per frame to resync the texture | passes: background colour, background image, `cell_bg` (a fragment shader reads a per-cell colour buffer), `cell_text` (instanced triangle strips, one per glyph), images, custom post shaders | terminal marks `.full`, `.partial` or `.false`; cell buffers are rebuilt and re-uploaded when dirty, and a frame is skipped when nothing changed | CoreText or HarfBuzz per *run*; a run breaks on style, font, selection, cursor |
| Alacritty | OpenGL ES 3 (`renderer/text/glsl3.rs`) | one atlas, extra atlases when full | one instance struct per glyph (col, row, glyph box, UV, fg, bg, flags), `BATCH_MAX = 0x10000` instances, two instanced draws per batch (background pass, then text pass with dual-source blending for subpixel) | rebuilds the visible instances each frame | none; no ligatures |
| WezTerm | OpenGL (glium) and WebGPU (wgpu) (`wezterm-gui/src/renderstate.rs`) | one texture atlas, rebuilt larger when out of space | quads (two triangles each) in layers by z-index, a triple-buffered vertex buffer per layer | rebuilds all quads each frame | HarfBuzz, ligatures |
| kitty | OpenGL | "each rendered glyph is cached in video RAM" (the sprite map) | per-cell data to the GPU, "just a few bytes" per update | not documented | HarfBuzz, ligatures |
| Windows Terminal AtlasEngine | Direct3D (`BackendD3D`) with a Direct2D fallback (`BackendD2D`, for remote desktop and weak GPUs) | hashmap keyed by font and glyph; the atlas is cleared and grown when full | glyphs staged as quads and flushed in batches from instance buffers; passes in order: background, cursor behind, text, inverted cursor, selection, custom shader | not documented in the README | DirectWrite; a wide ligature is split into chunks so colours may change inside it |
| foot | CPU, pixman, Wayland shared memory | glyph cache | per-window rendering threads | damage tracking (commit log: "pre-apply previous frame's damage") | via fcft, ligatures not by default (not verified) |
| Zed (GPUI) | Metal, and Vulkan and DirectX through its own backends | GPU atlas, glyph rasterised by the OS, alpha only, up to 16 subpixel variants per glyph, packed with `etagere` | layers; per layer shadows, rectangles, glyphs, icons, images, each one instanced draw | whole scene redrawn; frame budget 8.33 ms at 120 Hz | OS shaping (CoreText on macOS) |
| Warp | Metal | texture atlas | three primitives only, rectangles, glyphs, images, about 200 lines of shader | average redraw **1.9 ms** over a week, "more than 144 FPS on a 4K monitor" (Warp's figures) | not in the article |
| xterm.js WebGL addon | WebGL2 | `CharAtlasCache`, several atlas pages merged | `rectangleRenderer.renderBackgrounds()`, then `glyphRenderer.render()`, then cursor | `renderRows(start, end)` updates the model only for the rows asked; the model compares each cell with a cached copy | ligatures through a joiner, cells after the first nulled |
| twk_web (today) | WebGL2 | alpha-mask atlas in cell-sized slots, keyed by text and style bits, not by id | one instanced draw of cols × rows quads, five 32-bit words per cell | `ScreenView` compares rows, 2 to 12 µs for 120×50; changed rows go up with `bufferSubData` | none yet |

Sources, in table order: Ghostty
[`shaders.metal`](https://raw.githubusercontent.com/ghostty-org/ghostty/main/src/renderer/shaders/shaders.metal)
and [`generic.zig`](https://raw.githubusercontent.com/ghostty-org/ghostty/main/src/renderer/generic.zig),
[`shaper/run.zig`](https://raw.githubusercontent.com/ghostty-org/ghostty/main/src/font/shaper/run.zig);
Alacritty [`glsl3.rs`](https://raw.githubusercontent.com/alacritty/alacritty/master/alacritty/src/renderer/text/glsl3.rs);
WezTerm [`renderstate.rs`](https://raw.githubusercontent.com/wezterm/wezterm/main/wezterm-gui/src/renderstate.rs);
kitty [performance](https://sw.kovidgoyal.net/kitty/performance/);
Windows Terminal [`atlas/README.md`](https://raw.githubusercontent.com/microsoft/terminal/main/src/renderer/atlas/README.md);
foot [README](https://codeberg.org/dnkl/foot);
Zed [the GPUI blog post](https://zed.dev/blog/videogame);
Warp [How Warp works](https://www.warp.dev/blog/how-warp-works);
xterm.js [`WebglRenderer.ts`](https://raw.githubusercontent.com/xtermjs/xterm.js/master/addons/addon-webgl/src/WebglRenderer.ts);
twk_web `editors/vscode/DESIGN.md` part 2i.3. Cells I left unfilled or marked
*not verified* are things the fetched pages do not say; I did not fill them
from memory.

What the table shows, in the points that decide our design:

1. **The grid is data, not draw calls.** Every fast renderer submits a fixed
   handful of GPU calls per frame whatever the number of cells. The slow
   renderers (xterm.js DOM, per-cell canvas) make thousands of calls
   (`DESIGN.md` 2i.3: a per-cell 2D renderer makes thousands of canvas calls a
   frame, WebGL2 a fixed handful).
2. **Glyphs are rasterised once, tinted by the shader.** Ghostty and Zed keep
   an alpha mask and multiply by the colour in the shader; Ghostty has a second
   RGBA atlas for colour glyphs (`ATLAS_COLOR`). An atlas keyed by colour too
   overflows on 24-bit colour (twk_web measured this on Canvas 2D: 71 ms a frame
   on `color`, `DESIGN.md` 2i.3).
3. **Backgrounds are separate from glyphs.** Ghostty draws `cell_bg` from a
   colour buffer, Alacritty a background pass, Windows Terminal `_drawBackground`
   first. A glyph quad is never the background.
4. **Damage is cheap to find, expensive to track.** Ghostty marks `.full` or
   `.partial` and rebuilds buffers; xterm.js compares cells; twk compares rows.
   None of them keeps a persistent framebuffer that it patches on the GPU, with
   the exception of foot, which has a CPU buffer and Wayland damage rectangles.
5. **Shaping is by run, and the cursor breaks runs.** Ghostty's `RunIterator`
   breaks a run on a style change (all but the background colour), bold or
   italic, selection edges, font change, and "any row with a cursor has at least
   three breaks"; it also refuses to join `fl`, `fi` and `st` pairs and falls
   back per grapheme to one font that covers the whole cluster. Its shaping cache
   key is a hash of the run's code points with *relative* cluster indices, so the
   same text at another column hits the cache. Windows Terminal splits a wide
   ligature into chunks so colours can change inside it.
6. **Blending is a quality decision.** Ghostty has `use_linear_blending` and
   `use_linear_correction` (it adjusts the alpha of a grayscale glyph so the
   result matches gamma-incorrect blending), and a `min_contrast` pass that
   switches text to black or white when the WCAG-style ratio against the
   background is too low. Alacritty uses dual-source blending for subpixel
   (LCD) text.

## 2. What is published about speed

Published frame times are rare, and most terminals publish none.

| Source | Figure | Note |
|---|---|---|
| Warp | average screen redraw 1.9 ms over one week; above 144 FPS on a 4K monitor | the company's own figure, not a benchmark ([blog](https://www.warp.dev/blog/how-warp-works)) |
| kitty | parse throughput on its `kitten __benchmark__`: ASCII 121.8 MB/s, Unicode 105.0, CSI 59.8, images 251.6, average 134.55; 6 to 8 % CPU scrolling `less` | rendering is suppressed in that benchmark, so it measures the parser ([kitty](https://sw.kovidgoyal.net/kitty/performance/)) |
| foot | vtebench, i9-9900, ms, lower is better: dense cells foot 29.58 against Alacritty 97.45; scrolling 135.31 against 121.69; cursor motion 10.40 against 24.97 | 2022-05-12, foot 1.12.1 with PGO and Alacritty 0.10.1 ([foot benchmark.md](https://codeberg.org/dnkl/foot/raw/branch/master/doc/benchmark.md)) |
| twk_web WebGL2 | CPU side of a frame 0.3 to 1.0 ms at DPR 1; GPU time **not measured** | Chrome headless with no GPU, `DESIGN.md` 2i.3 |
| Ghostty, Alacritty, WezTerm, Windows Terminal, xterm.js WebGL | no frame time published in the sources read | |

The input-to-pixel latency is a different measure that none of these pages
publishes with a method I could cite, except kitty's remark that its latency
leads on Typometer and on hardware measurements on macOS and Linux.

The Flutter figures that exist are in 3.5.

## 3. Flutter's options

### 3.1 What Flutter is today

The engine is Impeller on every platform. Impeller is the default on macOS,
Windows and Linux since Flutter 3.47, iOS has no other renderer, and Android
uses it from API 29, falling back to OpenGL ES where Vulkan is missing
([docs.flutter.dev/perf/impeller](https://docs.flutter.dev/perf/impeller)). The
3.47 release notes list the backends the desktop got:

| Platform | Backend | Text path | Source |
|---|---|---|---|
| macOS | Metal | SDF always on, wide gamut | [3.47.0 notes](https://docs.flutter.dev/release/release-notes/release-notes-3.47.0) (#186546, #186265, #186277) |
| iOS | Metal | Impeller only | [Impeller page](https://docs.flutter.dev/perf/impeller) |
| Windows | OpenGL ES, SDF text, glyph gamma correction | | 3.47.0 notes (#187877, #187871); a blog post says Vulkan on Windows and Linux, the release notes and a third-party migration guide say OpenGL ES: **conflicting, the notes are the primary source** |
| Linux | OpenGL ES (the logs of the ghostty_dart_flutter benchmark say "Impeller (OpenGL ES)") | SDF, glyph gamma correction | 3.47.0 notes (#187573, #186909, #187122) |
| Android | Vulkan from API 29, OpenGL ES fallback | | [Impeller page](https://docs.flutter.dev/perf/impeller) |

So on Windows and Linux our glyph quads go through an OpenGL ES path, not
D3D12 or Vulkan; the GPU is used all the same, through the driver's GL.

### 3.2 The six ways to put a grid on the screen

| Path | What it is | Stability | Cost shape | Verdict |
|---|---|---|---|---|
| **A. Canvas text** (`drawParagraph`, `TextPainter`) | what xterm.dart does: a cached `Paragraph` per cell | stable | CPU records thousands of calls | the baseline, 22 ms to record 12 000 cells (3.6) |
| **B. `Canvas.drawRawAtlas`** | one call draws thousands of sprites from one atlas image; per-sprite transform, source rect and colour (`rstTransforms` four floats, `rects` four floats, `colors` as 32-bit ints) | stable, all platforms, Skia and Impeller | one call per atlas page; Impeller writes 6 vertices per sprite and issues a single draw (`atlas_contents.cc`) | **the practical choice** |
| **C. `Canvas.drawVertices` with `Vertices.raw`** | triangles with texture coordinates and colours, shader = `ImageShader` over the atlas | stable | 6 vertices per cell written by us (CPU 0.52 ms, 3.6) | no better than B, more data to build |
| **D. Fragment shader over a data texture** (`FragmentProgram`) | one full-grid quad; the fragment shader decodes each cell from a texture | stable API, hard limits | one draw, but the per-cell data must be an `ui.Image` | rejected, see below |
| **E. `flutter_gpu`** (Impeller's own API in Dart) | vertex and fragment shaders in GLSL, device buffers, textures, render passes; the result becomes an `ui.Image` through `Texture.asImage()` | **experimental** ("early preview", "all aspects subject to breakage", [Flutter-GPU.md](https://flutter.googlesource.com/mirrors/flutter/+show/HEAD/docs/engine/impeller/Flutter-GPU.md)) | exactly the twk_web renderer: one instanced draw, instance buffer of cells | the better renderer, behind the same port; not the first one |
| **F. `Texture` widget with a native renderer** | a native plugin renders (Metal, D3D11, GL) and registers a texture id; the widget composites it | stable API, platform plugin per OS | the native renderer's own cost; "repainting generally doesn't run Dart code" ([Texture](https://api.flutter.dev/flutter/widgets/Texture-class.html)) | needs native code and FFI per platform, five renderers; an escape hatch only |

**B in detail.** `drawRawAtlas(atlas, rstTransforms, rects, colors, blendMode,
cullRect, paint)` takes typed lists "already packed in a format that can be
directly used by the rendering code" (`sky_engine/lib/ui/painting.dart`,
Flutter 3.50.3 in this checkout). The colour is blended with each sprite; with
a white alpha-mask atlas and `BlendMode.modulate` or `srcIn` each sprite is the
glyph tinted by its cell colour, which is the shader of every renderer in
section 1 expressed as a blend mode. Impeller's
[`atlas_contents.cc`](https://raw.githubusercontent.com/flutter/flutter/main/engine/src/flutter/impeller/entity/contents/atlas_contents.cc)
takes the blend path through `PorterDuffBlendPipeline` for the simple modes (up
to `modulate`) and `VerticesUber1Shader` for the advanced ones, so a
terminal uses only the simple modes. Premultiplied alpha applies: the mask's
colour channels are alpha-multiplied, the cell colour opaque.

What B cannot do: a per-cell effect beyond a tint (the cursor inversion of a
glyph is a recoloured sprite, which works; Ghostty's `min_contrast` is a
colour computed on the CPU, which works; a gamma-corrected alpha curve is not
available per pixel, see 5.2); a blink is the omission of sprites in a frame. A
fully opaque background per cell is a second call over a 1×1 white sprite
scaled by the transform. Only cells whose background differs from the default
need a sprite, and equal neighbours merge into one wide sprite (derived: a
typical screen has a handful of background spans, not 12 000).

**Why not D (fragment shader).** The Flutter docs
([fragment shaders](https://docs.flutter.dev/ui/design/graphics/fragment-shaders))
list the limits: only float uniforms and `sampler2D`; no unsigned integers, no
booleans, no UBO or SSBO, no vertex shaders, tile mode clamp only. The cell
data (twk's five 32-bit words per cell) has to be an image, and the page
documents only images that come from decoding or from `Picture.toImageSync`,
"not uploading raw pixel or data arrays". `decodeImageFromPixels` takes raw
pixels but delivers the image through a callback, so the frame that wanted it is
late. A shader that decodes ids from float channels runs into highp precision
and the lack of integers. The approach is possible and fits one draw per
frame, but it has no stable way in to upload per-frame data; `flutter_gpu` (E)
has one.

**E in detail.** The SDK has `flutter_gpu` (`bin/cache/pkg/flutter_gpu` in this
checkout): `GpuContext`, `DeviceBuffer`, `HostBuffer`, `Texture` with
`overwrite` and `asImage()`, `RenderPass.draw(vertexCount, instanceCount: n)`
with instance-rate vertex buffers. Per the
[3.47.0 notes](https://docs.flutter.dev/release/release-notes/release-notes-3.47.0)
the release added instanced draws on all Impeller backends (#186653, #187359),
customisable vertex layouts (#186310), `Texture.fromImage` (#188605), blits
(#187289), a surface API for presentation (#187358) and hot reload of shader
bundles (#187654). It still "requires Impeller", the doc recommends the master
channel, shader building depends on the experimental native assets, and the
`InternalFlutterGpu` symbols are "unstable and unsupported". The notes mention
the `--enable-flutter-gpu` flag for Android only. With E the twk_web instance
data (five 32-bit words per cell, 20 bytes) is the instance buffer as it is,
and the glyph quads, the cursor and the decoration slot are the existing
vertex and fragment shaders translated from GLSL ES 3.00 to the GLSL Impeller
compiles. It is also the only path where the atlas takes sub-region uploads
instead of rebuilding an image (3.4). I did **not** verify that E works on all
five platforms at stable quality on 3.50; the recommendation treats it as a
second adapter to be proven, not a dependency.

### 3.3 The atlas is an immutable image

`ui.Image` is immutable. Flutter has no "write these pixels into this
texture" for the canvas path (B). To add glyphs to the atlas one renders the
glyph with a `Paragraph` into a `PictureRecorder` and makes a new image with
`Picture.toImageSync`, then draws the old atlas into it first. Rebuilding a
2048×2048 RGBA8 atlas copies 16 MiB (derived: 2048 × 2048 × 4 bytes) for each
glyph added. Two consequences for the design:

- Atlas **pages** of 512×512 (1 MiB, derived) rebuilt only when a glyph is added
  to that page, and at most once per frame, with all glyphs new in that frame
  added in the same rebuild. ASCII in four styles fills a few pages and then
  stops changing; one `drawRawAtlas` call per page.
- With E, `Texture.overwrite` and the command buffer's host-to-texture copies
  put a glyph into its slot without a rebuild.

I did not measure `toImageSync` for atlas pages (the test environment has no GPU),
so the page size is a starting point to be tuned.

### 3.4 Where the work lands: UI isolate, raster thread, GPU

A Flutter frame has the UI isolate (build, layout, paint, which records a
display list) and the raster thread (replays the list on the GPU through
Impeller). The recording of our whole grid in B is under a millisecond
(3.6). What the raster thread does with it is the open cost: Impeller writes
6 vertices per sprite into a transient host buffer for each `drawRawAtlas`
(`atlas_contents.cc`), so a 200×60 grid is 12 000 sprites, 72 000 vertices per
call (derived), once for glyphs and once for the backgrounds that differ. That
is some megabytes of vertex data written per frame, against twk_web's 20 bytes
per cell in one instance buffer (240 KB for 12 000 cells, derived). This is the
reason E can beat B and the reason to measure B on a real GPU before building E.

Published raster-side numbers are few and are another package's: the
`ghostty_dart_flutter` README reports, on a GitHub macOS runner (Apple M1,
Metal, DPR 1, 7 px font, "indicative only"), a freshly drawn full screen
rasterised in **1.9 ms with the atlas against 5.6 ms with paragraphs and
24 to 26 ms for the two xterm.dart widgets**; on a software rasteriser (Mesa,
no GPU) raster was 122 to 126 ms with the atlas, 98 to 102 ms with paragraphs
and 134 to 155 ms for xterm.dart. So a software rasteriser makes the
atlas path look *worse* than paragraphs, a warning against measuring on a VM
without a GPU ([package page](https://pub.dev/packages/ghostty_dart_flutter)).

### 3.5 Existing Flutter terminals, with numbers

| Package | How it draws | Numbers |
|---|---|---|
| xterm.dart (TerminalStudio) | per cell: `drawRect` with a fresh `Paint` for backgrounds, `drawParagraph` for each glyph from a `ParagraphCache` of 10 240 entries; no atlas, no runs; the cell size is measured from ten `m` ([`painter.dart`](https://raw.githubusercontent.com/TerminalStudio/xterm.dart/master/lib/src/ui/painter.dart)) | see the next row |
| `ghostty_dart_flutter` 0.1.3 | libghostty-vt through FFI; dirty rows only; one `drawRawAtlas` per row; unchanged rows kept as cached pictures; 16 MiB cache budget | UI time per frame on a 200×60 grid, software rendering, DPR 2, profile mode, Flutter 3.47.9: 3 rows rewritten **0.88 ms** against xterm.dart 4.0.0 **19.94 ms** and xterm2 26.40; scrolling 1.24 against 6.42; full new screen 6.39 against 22.52; htop-like 6.15 against 21.15; cached replay 3.14 against 21.84. One cloud VM (Ryzen 5 3600), author's own figures |
| `flterm`, `ghostty_vte_flutter` | libghostty-vt in a widget; the second paints with `CustomPaint` | none published |

My own recording measurement (3.6) agrees with the xterm.dart row: the
per-cell paragraph path costs about 20 ms of UI time for a full 12 000-cell
grid.

None of these handles ligatures, colour emoji or the emulator off the UI
isolate, as far as their pages say; `ghostty_dart_flutter` says IME composition
is built in, Android and iOS "have not been tried on a device", and the web is
unsupported.

### 3.6 What I measured here

A throwaway project in the scratchpad (not in the repository), `flutter test`
with Flutter 3.50.3 on this machine, pinned off the benchmark's CPUs. The test
runs on the VM, in JIT, with no GPU, so it measures **only the cost of recording
a frame into a `Picture`** on the UI isolate (`PictureRecorder` through
`endRecording`), not the raster thread. 200×60 = 12 000 cells, 9×18 pixel
sprites from a 576×1152 atlas image, median of 200 recordings (30 for A):

| Variant | Median | p95 |
|---|---:|---:|
| A: per cell `drawRect` + `drawParagraph` from a cache (xterm.dart's way) | 22.46 ms | 24.52 ms |
| B: one `drawRawAtlas` per row, 60 calls | 0.41 ms | 0.50 ms |
| C: one `drawRawAtlas` for the grid, colours, `modulate` | 0.21 ms | 0.32 ms |
| C2: two whole-grid calls, `modulate` and `srcIn` (glyphs and backgrounds) | 1.07 ms | 1.56 ms |
| D: one `drawVertices` call, 72 000 vertices, `Vertices.raw`, `ImageShader` | 0.52 ms | 0.55 ms |
| E: 57 cached row `Picture`s drawn, 3 rows re-recorded | 0.085 ms | 0.13 ms |

What it says. A costs a hundred times more than C to record. Recording one call
with prebuilt arrays is 0.2 ms; building the arrays is the other half: twk_web's
instance data for 6 000 changed cells takes 58 µs in dart2wasm (`DESIGN.md`
2i.3), so about 0.12 ms for 12 000 (derived), and the same build in AOT will be
faster. The advanced blend `srcIn` is five times the cost of `modulate` in C2 in
this software environment; I cannot say why from here, so use `modulate` for glyphs
and a plain opaque sprite for backgrounds, and measure again on a GPU. Caching row
pictures (E) saves 0.1 ms of recording and nothing on the raster thread. What I
did not measure: raster time, atlas rebuilds, text quality, anything on a GPU.

## 4. Tiles, or a single instanced grid, or row layers

**Direct answer: no tiles.** Draw the whole grid as one batch (B now, E later)
and keep the damage unit at the *row*, which is what `ScreenView` already
finds.

- Tiles (fixed rectangles of the screen cached as textures) answer the problem
  of a renderer that keeps a framebuffer and patches it: a software
  compositor, foot's Wayland damage, a browser. Flutter does not give us a
  persistent framebuffer to patch; it replays the scene on the raster thread
  each time a frame is produced. So tiles would save CPU recording only, which is
  0.2 ms for the grid in C (3.6), and they would cost image memory
  (a 4K screen is 33 MB per full-screen RGBA texture, derived), `toImageSync`
  per tile on change, and more draw calls.
- No fast renderer in section 1 tiles its terminal grid. Ghostty, Alacritty,
  WezTerm and Windows Terminal rebuild or update the cell buffers and redraw the
  entire grid on the GPU each frame it changes; Ghostty skips the frame when
  nothing is dirty (`drawFrameLocked` returns early). The atlas in
  "AtlasEngine" is a *glyph* atlas, not screen tiles.
- Row layers (one `RepaintBoundary`, or one cached `Picture`, per row) are what
  `ghostty_dart_flutter` does with paragraphs and with the atlas. They are the
  right tool when the per-row work is expensive (laid-out paragraphs, 0.88 ms
  against 6.39 ms in its table) and useless when one batched call records the
  grid in 0.2 ms. With B or E per-row pictures are an optional cache for
  *scrolling back through history* (a picture per history row replayed with a
  translate), not a core mechanism.
- What to use instead: **one picture for the grid** (a `RepaintBoundary`
  around a `CustomPainter` that is re-recorded when `ScreenView` reports changed
  rows or the viewport moves), and a **second layer for the cursor, selection,
  search highlights and link underline**, so that a blinking cursor never
  re-records the grid. Those overlays are a few rectangles.
- Damage still pays on the other side of the isolate boundary and the wire:
  send only the changed rows (7.3), and skip the frame when none changed.

Pixel-smooth scrolling of scrollback is the one place a tile-like idea fits: the
viewport is the grid plus one extra row, translated by a sub-cell offset. That
costs one more row of sprites, not tiles. It is a product decision (open
question 8).

## 5. Text quality

### 5.1 Glyph rasterisation

Flutter has no API to rasterise one glyph to a mask. The route is a
`Paragraph` (shaped by SkParagraph, per the
[Impeller FAQ](https://raw.githubusercontent.com/flutter/flutter/main/docs/engine/impeller/docs/faq.md))
drawn white on a transparent picture and turned into an image
(`Picture.toImageSync`), which gives the platform's font fallback and Flutter's
own glyph path: no extra dependency, no FFI. What we get is whatever Flutter's
text path gives, and `dart:ui` has no hinting, LCD or gamma setting (the text
APIs expose `FontFeature` and `FontVariation`, and `Paragraph.getGlyphInfoAt`
returns bounds and ranges, not glyph ids; `sky_engine/lib/ui/text.dart`).

| Concern | What I found | Consequence |
|---|---|---|
| Anti-aliasing | Flutter's [anti-aliasing page](https://docs.flutter.dev/perf/antialiasing) covers MSAA 4× and SDFs for shapes and is silent on text. I found **no** statement that Flutter supports LCD (subpixel) text on any platform, and no source saying it does not (*not verified*) | plan for grayscale AA, as macOS has had since 10.14 and as Ghostty's grayscale atlas is; Alacritty and Windows Terminal's ClearType are the ones that would look better |
| Gamma | 3.47 added "gamma correction for Windows text" (#187871) and "glyph gamma correction" on Linux (#187122) in the engine's own text; our atlas is blended by `drawRawAtlas` in the framework's blend space, which has no per-glyph correction | text of one colour on another may be thinner or bolder than the native look. Ghostty's fix is a shader term; here the choices are a baked contrast curve in the atlas per foreground-luminance bucket, or E |
| Hinting | no control in `dart:ui` (*not verified* on every platform) | glyph origins on whole device pixels; accept the engine's hinting |
| Subpixel positioning | Impeller has it in its text path; our glyphs are positioned on cell origins in whole device pixels, as in twk_web (`Metrics` rounds the cell) | none; the monospace grid does not need subpixel positions (Zed keeps up to 16 variants for proportional text) |
| Colour emoji | `ui.TextStyle` draws the platform's emoji font; the 3.47 notes say the colour glyph atlas bitmap is always RGBA8888 (#185857) | twk_web already has `kColorBit` for a colour slot (`emoji.dart`, `frame_builder.dart`). **Not verified** on Windows' Impeller GLES path and Android |
| Font fallback | provided by the platform text stack through `fontFamilyFallback`; we cannot see which font a glyph came from | cannot prefer a font per grapheme as Ghostty's `indexForCell` does; keep the Nerd Font symbol ranges (Powerline) procedural |
| Box drawing, blocks, braille, Powerline | `shapes.dart` already draws these as whole-pixel rectangles and polygons "so adjacent cells join at any font and any device pixel ratio" | carries over unchanged; this is the part where we beat a font-based renderer |
| Ligatures | Flutter shapes with HarfBuzz through SkParagraph and honours `FontFeature` (`liga`, `calt`) | possible only as a run shaped by a `Paragraph`; see 5.3 |

### 5.2 Blending and contrast

The tint is `modulate` over a white mask in B, in the framework's colour space.
What the fast renderers add on top, in decreasing value: a minimum-contrast rule
(a CPU decision per cell, free in B: recolour the sprite; Ghostty does it in
the vertex shader with `contrasted_color`); linear-blending correction for
light-on-dark and dark-on-light (needs E, or an atlas variant per luminance
bucket, derived: four buckets multiply the glyph slots by four); cursor colour
override (a recoloured sprite). I would take the contrast rule now and treat
gamma as a quality item to be judged by eye against Ghostty on the same machine.

### 5.3 Ligatures

Ghostty's rules are the reference (section 1, point 5): shape per run, break
runs on style, font, selection and the cursor row, do not join `fl`, `fi`, `st`,
cache by relative cluster. In Flutter that is: a run of cells shaped with one
`Paragraph` (`fontFeatures` `liga`, `calt`) and rasterised into a **multi-cell
slot** of the atlas keyed by the run's text and style bits, drawn as one sprite
spanning the cells. `AtlasLayout` hands out one-cell and two-cell slots today
and would take N-cell slots (7 below). Ligatures cannot be wide-glyph
mask-tinted per cell, so a colour change inside a ligature splits the run, as
Windows Terminal does. Ligatures are off by default in twk_web (none yet);
decide the default (open question 7).

## 6. IME and accessibility in Flutter

**IME.** A Flutter custom surface gets IME through
`TextInput.attach` with a `DeltaTextInputClient`, a hidden text model the
terminal keeps in step, and `TextInputConnection.setComposingRect`,
`setCaretRect` and `setEditableSizeAndTransform`, which tell the platform where
the composition and caret are
([TextInputConnection](https://api.flutter.dev/flutter/services/TextInputConnection-class.html);
the page states a purpose only for `setCaretRect`, on macOS the accent menu;
that these position the candidate window on the other platforms is my inference,
*not verified*). The terminal-specific risks, all *not verified* and to
be tested early, in this order: (a) a terminal wants **raw key events**
(kitty keyboard protocol, release events, physical keys), which Flutter has in
`KeyEvent` with `physicalKey` and `logicalKey`, and an active IME consumes keys
before them, so the focus handler must route a key either to the IME or to the
emulator and never both; (b) the preedit string is drawn by us (underlined
cells at the cursor), as xterm.js does with its composition view and twk_web
does in `terminal_widget.dart`; (c) the candidate window position needs the
caret in device coordinates after scroll and zoom; (d) Linux (GTK input
methods: IBus, fcitx), Windows (TSF) and macOS (`NSTextInputClient`) each have
their own quirks in Flutter's embedders. `ghostty_dart_flutter` states IME
composition is built in but not how it is tested.

**Accessibility.** The grid is a painted picture, invisible to a screen
reader. Flutter's semantics tree is built from `RenderObject`
`describeSemanticsConfiguration`, so the render object that paints the grid can
also describe it: one semantics node per visible row with the row's text as its
label (the text is already extracted for selection and search by
`selection.dart` and `find.dart`), a node for the cursor line, and
`SemanticsProperties.liveRegion` (present in the 3.50 SDK) on the node for the
newest output so new lines are announced. xterm.js does the same with its
accessibility addon, a hidden live region of rows. Cost: semantics is built only
while an assistive technology is on, so it does not touch the frame path; the
expensive case is a screen reader on a flooding terminal, which needs a
throttle (announce at most every N ms), as in `a11y.dart` of twk_web (247 lines).
Not verified: how VoiceOver, Narrator, Orca and TalkBack treat 60 row nodes
re-labelled many times a second.

## 7. Recommended renderer architecture

### 7.1 Layers

```
 server/PTY (or local pty)  ──bytes──►  pane worker isolate
                                            │ TerminalEmulator.feed (WriteQueue budgeted)
                                            │ ScreenView.update  → changed rows
                                            │ FrameBuilder       → per-row cell words, atlas misses
                                            ▼
                        RowDelta (TransferableTypedData) ───►  UI isolate
                                                                │ PaneController: keeps row arrays
                                                                │ AtlasPages (ui.Image per page)
                                                                ▼
                                                      CellRenderer port
                                              ┌──────────┴──────────┐
                                    AtlasCanvasRenderer          GpuRenderer
                                    (drawRawAtlas, first)    (flutter_gpu, later)
```

The `CellRenderer` port is the one `DESIGN.md` 2i.3 already has between the
view model and the web adapters (WebGL2, Canvas 2D); here the adapters are
`drawRawAtlas` and `flutter_gpu`, and they read the same instance data, so the
frame, atlas layout and shape tests are written once.

### 7.2 Threads and isolates

The UI isolate runs the framework and the paint; anything it spends beyond a
couple of milliseconds is a dropped frame at 120 Hz (8.33 ms budget, as Zed's
blog puts it). The emulator is fast (the AOT core is ahead of xterm.js on all
22 loads and ahead of Alacritty on 21, `doc/internals/perf/terminal-cores.md`
via the survey), but a flood is a flood: `WriteQueue` already feeds in 64 KiB
slices under a time budget, 12 ms by default, which is longer than a 120 Hz
frame. Recommendation: **the emulator, `ScreenView` and `FrameBuilder` of each
visible pane run in a worker isolate**; the UI isolate holds only arrays and
paints. Reasons: a flood never costs a frame; the UI isolate does at most
copy-in and record (0.2 to 0.4 ms, 3.6); several visible panes parallelise
(each pane an isolate, a Rex window has several). Costs: a message hop per
frame (not measured), memory per isolate (not measured), and the emulator's
state (selection, search, links) now lives in the worker so a click has to ask it
(selection logic is pure Dart and can run in either place; keep it with the
emulator).

If the server-side design makes the **server** hold the emulators and send the
client screen state (as Rex's description suggests), the client has no emulator
and the worker isolate is not needed: the wire is the `RowDelta` below and the
UI isolate decodes it. That choice belongs to the multiplexer research; the
renderer works with either, so keep `RowDelta` as the boundary.

### 7.3 Data handoff

- A `RowDelta` carries: the pane's viewport generation, the changed row indices,
  per changed row the cell words (five `Uint32`, 20 bytes a cell, as
  `frame_builder.dart`'s `kInstanceWords`), the cursor state, and the atlas misses
  (new slot, key text, style bits). Rows are not re-sent when `ScreenView`'s
  compare says they are equal (2 to 12 µs a frame).
- Between isolates: `TransferableTypedData` (constant-time send, one-time use,
  "creation takes time proportional to the bytes",
  [api.dart.dev](https://api.dart.dev/stable/dart-isolate/TransferableTypedData-class.html)).
  A full 200×60 frame is 240 KB (derived); a typical change is a few rows.
- In the UI isolate the renderer turns the cell words into the three typed lists
  `drawRawAtlas` wants: `rstTransforms` (`scos = 1, ssin = 0, tx, ty`, 16 bytes),
  `rects` (16 bytes) and `colors` (4 bytes), so 36 bytes a cell and 432 KB for a
  full 12 000-cell frame (derived), kept per row so a changed row replaces its
  slice. Writing these in the worker instead, and sending them, is possible and
  moves 36 bytes a cell instead of 20; I would keep the 20-byte form so the
  `flutter_gpu` adapter takes the same bytes as its instance buffer.
- Backgrounds: spans of equal non-default colour per row, built by the same
  pass, one sprite per span.

### 7.4 Damage to upload

1. `ScreenView.update` gives changed rows. Nothing changed means no message and
   no frame.
2. Atlas misses are rasterised in the UI isolate (`Paragraph`,
   `Picture.toImageSync` need it), batched, and rebuild each affected atlas page
   once at most in a frame (3.3). A page rebuild happens before the frame that
   uses it, never after (otherwise a frame shows blank cells).
3. B re-records the grid (0.2 ms); E overwrites the changed rows of the instance
   buffer and draws.
4. `markNeedsPaint` on the grid's render object only; the overlay layer
   repaints for cursor, selection and blink.
5. Resize, theme or font change, `glyphs.sweeps` or `styles.sweeps` change:
   drop the per-id caches and rebuild all rows (`DESIGN.md` 2i.3 states the
   trap: an atlas keyed by glyph id sees ids reused after a sweep, so key by
   text and style bits).

### 7.5 Frame pacing

Drive the frame from Flutter's own vsync (`SchedulerBinding`), not a timer. The
worker posts a delta when it has one, at most once per display refresh (coalesce
what arrives between frames); the UI isolate schedules one frame and applies the
latest delta. The worker's `WriteQueue` budget is then **a frame less the UI
and raster shares**: about 4 ms at 120 Hz and 10 ms at 60 Hz (derived from the
8.33 and 16.67 ms periods). A flood shows as a screen that moves on a frame at a
time, as `WriteQueue` already does. 120 Hz needs the platform to ask for it (iOS
ProMotion needs an `Info.plist` key; *not verified* in this session) and
`FrameTiming` (`dart:ui`) gives build and raster durations for the measurement.
Key-to-pixel latency under this design: key event on the UI isolate, one hop to
the pane (or the wire to the server), echo back, one hop, a frame at the next
vsync, raster. That is two to three frames at worst; kitty's `input_delay` and
`repaint_delay` settings show the trade the other way (more delay, less CPU), so
a latency setting is cheap to offer.

### 7.6 Platform notes

| Platform | Path | Watch for |
|---|---|---|
| macOS | B, then E on Metal | wide-gamut default (#186277): colours of the theme must not shift; grayscale text only |
| iOS | B; E on Metal | memory budget for atlas pages and background; no PTY on the device, so the client is attach-only |
| Windows | B on Impeller GLES | the backend is OpenGL ES with SDF text, so driver quality matters; test on a real GPU; **a VirtualBox or Hyper-V guest has no usable GPU**, so it can check behaviour but its frame times mean nothing (the software-raster numbers in 3.4 show the atlas path is slower than paragraphs there); a cloud Windows instance with a GPU or a physical machine is the way to measure |
| Linux | B on Impeller GLES | Wayland and X11 differences; GTK IME |
| Android | B on Vulkan (API 29+), GLES below | touch input, soft keyboard as IME; thermal throttling at 120 Hz |

## 8. What carries over from `twk_web`

`packages/twk_web/lib/src/terminal/` is 3 551 lines of browser adapters
(`web/`) and about 4 590 lines of pure Dart (`model/` 826, `render/` 1 486,
`input/` 2 278), none of which imports `dart:js_interop` or `package:web`
(checked by grep). The pure part compiles for the VM, so a Flutter app takes it
as it is. One wrinkle: `twk_web`'s library exports only the web link and
`runWebApp`; the Flutter app cannot import `src/` of another package without
tripping the implementation-imports lint, and no new package may be added
(`AGENTS.md`). The pure files have to move to a package both can depend on
(open question 1; `twk_term` is the candidate, as it already owns the emulator
and the view model reads it).

| File (lines) | Fate | Change |
|---|---|---|
| `model/screen_view.dart` (427) | carries as is | the compare, `changedRows`, `generation` are the damage source |
| `model/style_colors.dart` (128), `theme.dart` (81), `image_settings.dart` (23) | as is | `ImageDecoder` port gets a Flutter adapter (below) |
| `model/metrics.dart` (118), `resolved_font.dart` (49) | as is, with a changed measuring adapter | `TerminalFont` is documented in CSS pixels, CSS family lists and weights; rename or map to `fontFamily`, `fontFamilyFallback`, `FontWeight`. `ResolvedFont` is measured by a browser canvas (`font_probe.dart`, 48): a Flutter `font_probe` measures an `m` through `ParagraphBuilder` and `Paragraph.getBoxesForRange` (xterm.dart's `_measureCharSize` does ten `m`) |
| `render/frame_builder.dart` (290) | carries; add an output | five words a cell stay the instance data. Add `toAtlasArrays` (about 100 new lines) that writes `rstTransforms`, `rects` and `colors` for a row, and a span merger for backgrounds (about 60) |
| `render/atlas_layout.dart` (148) | carries; extend | add a page index to the slot (about 40 lines) and N-cell slots for ligature runs (about 30), keep the keying by text and style bits |
| `render/shapes.dart` (546) | carries as is | geometry of box, block, braille, Powerline and decoration lines is independent of the renderer |
| `render/emoji.dart` (29) | as is | |
| `render/write_queue.dart` (91) | as is | runs in the pane worker; the budget changes with the refresh rate (7.5) |
| `render/image_cache.dart` (265), `image_layout.dart` (117) | layout as is, cache needs an adapter | decoding goes through `ui.instantiateImageCodec` or `decodeImageFromPixels`; about 80 lines |
| `web/glyph_painter.dart` (134) | replace | `FlutterGlyphPainter implements GlyphPainter`: `text` through `Paragraph`, `shape` through `drawRect` and `drawPath`, both into a `PictureRecorder`, then page upload; about 150 lines |
| `web/gl_renderer.dart` (947), `canvas2d_renderer.dart` (655) | do not carry as code | `AtlasCanvasRenderer` (about 350 lines: the pages, the `CustomPainter`, cursor, blink by omission, selection overlay) and later `GpuRenderer` whose shaders are the GLSL of `gl_renderer.dart` lines 25 to 185 translated, with the uniform block replaced by what Impeller's reflection accepts |
| `input/selection.dart` (505), `find.dart` (300), `links.dart` (447), `pointer_input.dart` (454), `clipboard_keys.dart` (54) | as is | import only `twk_core` and `twk_term` |
| `input/input_controller.dart` (198), `dom_key.dart` (110), `key_table.dart` (210) | `key_table` and the controller carry; `dom_key` is replaced | a `flutter_key.dart` maps `LogicalKeyboardKey` and `PhysicalKeyboardKey` to the table (about 150 lines) |
| `web/pointer.dart` (514), `terminal_widget.dart` (533), `overlay.dart` (209), `scrollbar.dart` (161) | rewritten | Flutter `Listener`, `MouseRegion`, `Focus`, `Scrollable` or a custom scrollbar; about 600 lines |
| `web/a11y.dart` (247) | rewritten | semantics nodes (section 6) |
| `web/image_decoder.dart` (103), `font_probe.dart` (48) | rewritten | as above |

Net: about 4 590 lines carry; about 1 700 lines are new (renderer adapter 350,
glyph painter 150, atlas arrays and spans 160, keys 150, image decode 80, atlas
extensions 70, widget and pointer 600, a11y 150), against 3 551 lines of browser
adapters not used. These new-line figures are estimates, not measurements.
Tests carry the same way: the frame builder, atlas layout, shapes, selection,
find and link tests are pure Dart, so they run in the Flutter app's package
unchanged.

## 9. Recommendation, in short

1. Build **B**, `drawRawAtlas` with white-mask atlas pages and `modulate`
   tint, as the first `CellRenderer` adapter; one instance of grid, damage by
   row, no tiles.
2. Keep the emulator and `FrameBuilder` in a **worker isolate per visible pane**
   (or on the server), with a `RowDelta` message as the boundary.
3. Move the pure-Dart view model, render and input code out of `twk_web` into a
   package both can use, then port the thin adapters.
4. Build **E**, a `flutter_gpu` adapter on the same instance data, as the second
   adapter, once a GPU measurement says B's raster cost or text quality
   needs it; it is the same design as the twk_web WebGL2 renderer and as Ghostty's.
5. Draw box drawing, blocks, braille and Powerline procedurally (as `shapes.dart`
   does); take grayscale AA and the engine's hinting as given; add Ghostty's
   minimum-contrast rule early and judge gamma by eye.
6. Measure before trusting: the acceptance test of `DESIGN.md` 2i.3 (a frame of
   `shift` and `color` under 4 ms CPU at 120×50, DPR 2) becomes, for Flutter,
   UI time and **raster time** from `FrameTiming` on a real GPU on macOS, Windows
   and Linux, against xterm.dart, `ghostty_dart_flutter` where it builds, and
   twk_web in a browser on the same machine.

## 10. Open questions for the user

1. **Where do the shared files live?** The 4 590 pure lines of `model/`,
   `render/` and `input/` must leave `twk_web`. May they go into `twk_term`
   (which owns the emulator they read), or do you want a package of their own
   (a new package needs your decision, `AGENTS.md`)?
2. **Is `flutter_gpu` allowed as an adapter?** It is experimental and depends on
   Impeller and native assets. The plan keeps B as the default and E behind the
   same port; say if E is out of scope.
3. **Where does the emulator run in the client?** A worker isolate per pane (7.2),
   or only on the server with cell deltas on the wire? This decides whether the
   client ships `twk_term` at all.
4. **Native code on the client.** The `Texture` path (F), native PTY and
   ConPTY, and a Windows client PTY all need FFI or a plugin. Allowed, or Dart
   only?
5. **Text quality bar.** Is grayscale anti-aliasing with the engine's hinting
   acceptable, or is ClearType-like quality on Windows and Linux a requirement
   (which would push to a native text rasteriser, F, and drop the idea of a
   pure-Dart client)?
6. **Which machines measure?** A real-GPU Windows machine is needed; a VM has
   no GPU and its frame times mislead (3.4). Is the RTX 4080 SUPER machine
   (Linux) the Linux target, and is there a Mac and a Windows box, or should
   the plan add a rented GPU Windows instance?
7. **Ligatures on by default?** Run shaping per Ghostty's rules costs a shaping
   cache and multi-cell atlas slots; the default is a product decision.
8. **Smooth scrolling and per-pixel scroll of history?** One extra row and a
   sub-cell translate (section 4) or whole-row jumps like most terminals.
9. **Minimum Flutter channel.** `flutter_gpu` wants the master channel by its
   own docs; B runs on stable 3.50. Pin the app to stable?

## Sources

Flutter: [Impeller](https://docs.flutter.dev/perf/impeller),
[anti-aliasing](https://docs.flutter.dev/perf/antialiasing),
[fragment shaders](https://docs.flutter.dev/ui/design/graphics/fragment-shaders),
[3.47.0 release notes](https://docs.flutter.dev/release/release-notes/release-notes-3.47.0),
[Flutter GPU](https://flutter.googlesource.com/mirrors/flutter/+show/HEAD/docs/engine/impeller/Flutter-GPU.md),
[Impeller FAQ](https://raw.githubusercontent.com/flutter/flutter/main/docs/engine/impeller/docs/faq.md),
[`atlas_contents.cc`](https://raw.githubusercontent.com/flutter/flutter/main/engine/src/flutter/impeller/entity/contents/atlas_contents.cc),
[Texture](https://api.flutter.dev/flutter/widgets/Texture-class.html),
[TextInputConnection](https://api.flutter.dev/flutter/services/TextInputConnection-class.html),
[TransferableTypedData](https://api.dart.dev/stable/dart-isolate/TransferableTypedData-class.html);
the SDK in this checkout (Flutter 3.50.3), `bin/cache/pkg/sky_engine/lib/ui/`
and `bin/cache/pkg/flutter_gpu/lib/src/`.
Terminals: the pages listed under the table in section 1, kitty and foot in
section 2, [xterm.dart `painter.dart`](https://raw.githubusercontent.com/TerminalStudio/xterm.dart/master/lib/src/ui/painter.dart),
[`ghostty_dart_flutter`](https://pub.dev/packages/ghostty_dart_flutter).
Repository: `editors/vscode/DESIGN.md` 2i.3, `packages/twk_web/lib/src/terminal/`.
Not read: Ghostty's `Metal.zig`, `OpenGL.zig` and its font atlas code beyond the
two files above; WezTerm's shaders; kitty's `shaders` and sprite map source; Zed's
`terminal_view`; the Windows Terminal blog posts on AtlasEngine (the search
found no post with the design; only the README was read); foot's wiki.
