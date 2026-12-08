# Changelog

## Unreleased

Breaking:
- `RawEmbedExit.findExit` takes the `TokenScanner`, an offset and a limit
  instead of the line string: a custom embed exit reads the scanner
  (`unitAt`, `startsWithAt`, `indexFrom`, `matchRegExp`) where it read the
  line.

Added:

- Animated images: `decodeGif`, `decodeApng` and `decodeAnimation` for any
  file give an `AnimatedImage` of `ImageFrame`s (GIF: interlace, local
  palettes, transparency, disposal, delays and the NETSCAPE2.0 plays; APNG:
  frames composed by the dispose and blend operations; `decodePng` still
  reads the default image). `decodeImage`, `imageSize` and `ImageFormat` read
  GIF. `Image` plays an animated GIF or APNG on the app's clock (a fake clock
  moves it in tests), in blocks and with every protocol, and shows the first
  frame outside an app; under a `TickerMode` that is off it stands on the
  frame it shows. `kittyImage` and `iterm2Image` take a GIF too.
- Where the terminal plays kitty's animations (`TerminalCaps.kittyAnimation`,
  kitty itself) the frames are sent once and the terminal plays them; an
  animation that would take more than 64 MB in the terminal is drawn frame by
  frame as on other terminals. On kitty's protocol without its animation
  (Konsole, Ghostty, WezTerm) the frames are kept on the terminal
  (`ImageKeep`), each sent once and placed again on the next plays.
- An animation's memory is bounded: `AnimatedImage` composes frames as
  `bitmapAt(i)` reaches them and keeps a window of the last (`windowBytes`,
  32 MB, a parameter of `decodeGif`, `decodeApng` and `decodeAnimation`), with
  `frameCount`, `delays` and `frameAt` beside it; a later frame of invalid
  data throws from `bitmapAt`, not from the decoder. An animation's screen is
  at most 8 Mi pixels (`decodeGif` and `decodeApng` refuse more), an unknown
  block after frames ends a GIF as in browsers, frames past the screen (and
  disposal of off-screen regions) are clipped cleanly, a GIF whose logical
  screen is 0 × 0 takes the size of its first image, and an LZW minimum code
  size above 8 is refused. `Image` keeps what it drew of each frame drawn one
  by one (16 MB, the least recently shown dropped), and files whose headers
  report a zero width or height fail layout with a `FormatException`.
- `BlockMode.sextant`, `.octant`, `.braille` and `.ascii` beside `.half` and
  `.quadrant`, for `Image` and `BlockImage` where the terminal shows no
  images: 6, 8, 8 and 1 pixels a cell (`BlockMode.across` and `.down`).
  Sextants and octants pick the cell's best two colours as quadrants do,
  braille shows as dots in one colour the pixels brighter than the luma that
  parts the image's best in two, ascii a ramp of characters.
- `Image` draws in sextants by default where the terminal is known to draw
  them itself (`TerminalInfo.sextants`: kitty, foot, Ghostty, WezTerm, Konsole
  22.04, VTE 0.78, Contour, Rio) and in half blocks where it is not;
  `Image.blockMode` is null by default for that (`BlockImage`'s own default
  stays `.half`). `TWK_IMAGE_BLOCKS` (`half`, `quadrant`, `sextant`, `octant`,
  `braille`, `ascii`) names the mode for every image of the process, under an
  `Image`'s own `blockMode`.
- `BlockImage` keeps its cells in three packed arrays (`glyphs`, `fgRgba`,
  `bgRgba`: 12 bytes a cell, `hasTranslucent`), and `BlockCell` has
  `fgAlpha` and `bgAlpha`: a pixel keeps its alpha, and a cell split by
  transparency keeps both colours (the split is over premultiplied colours).
  `colorMode:` and `palette:` make `ansi256` and `ansi16` dither into the
  palette before the split, and `ColorMode.none` draw in braille or ascii.
  Breaking: `BlockImage.cells` is a copy made on call, and the arrays are
  `Uint32List`s.
- `DiffView` is selected with the mouse below a `SelectionArea`: a drag
  across the rows, scrolling it past the edge, copies the lines' code, the
  numbers and signs left out, side by side a drag that starts in one side
  stays in it. It is a `RichViewport` (below).
- Images: two-tier cache — `ImageDecodeCache` (owned, `dispose()`, optional
  `ImageWorkerPool`) via `ImageCacheScope(disposeCache:)` and the presenter's
  `GraphicsCache`; decode/scale/encode of stills in worker isolates with a
  half-block draft while resizing (`RenderImage.settle`, `drafting`);
  `decodeJpeg(smooth: true)`. `ImageCacheScope` is no longer an
  InheritedWidget nor const.
- `BlockImage` keeps alpha (per-part `fgAlpha`/`bgAlpha`), stores packed
  `Uint32List`s (12 B/cell), dithers for `ColorMode.ansi256/ansi16`, braille
  for `ColorMode.none`; `BlockImage.cells` is a copy.
- Highlighting: toml, ini, dotenv, makefile (recipes as bash), dockerfile
  (RUN as bash or json, RUN heredocs), cmake, go.mod, linker script and sql
  (also picked up by bash `<<'SQL'` heredocs); `WordSet(caseless: true)`.
- Highlighting for C, C++, C#, Java, Kotlin, Groovy, Swift, Ruby, PHP, Lua and
  assembly; JSX in JavaScript and TypeScript; YAML front matter in Markdown;
  `TokenScanner.reset(line, {first})` and `isFirstLine`. A `RawEmbedExit` no
  longer drops the guest: `TokenScanner.suspended` gives the host the guest's
  state at the cut, and PHP uses it, so HTML resumes inside an attribute, a
  tag or a `<script>` after a `<?php ... ?>` block.
- `MarkdownStream` is a `Listenable` publishing `MdDelta`;
  `SettlePolicy.eagerLines` gives finished code lines as continued
  `MdCodeBlock` segments; `MarkdownView.stream` shows a stream with the work
  per piece bounded.
- `JsonView` reads JSON text into a structural tape (16 bytes a node, no
  `jsonDecode`, no object a node) and finds rows from an index of the
  expanded containers: a 50 MB file opens in 0.3 s with about 100 MB, and
  expand all takes 40 ms (was 2.3 s and 865 MB); a parse error is found in
  the bytes and shown from a window round it, numbers show as written.
  `JsonController.expandedNodes` builds its paths on each call.
- `JsonView`: search and filter go through the document a slice a frame on
  the raw bytes; a query starting with `$` is an RFC 9535 JSONPath
  (`length()`, `count()`, `value()`, `match()`, `search()`, `=~ /regex/` in
  the killable worker). `JsonController.isQuerying`, `queryProblem` and
  `pathError` say what a query is doing and why it found nothing.
- `MarkdownSyntax` (built-in extensions, `MdBlockExtension` and
  `MdInlineExtension` through 128-byte trigger tables, no cost without them);
  GitHub alerts as `MdAlert` (`MarkdownSyntax.github`,
  `MarkdownView(syntax:)`, `markdownLines(syntax:)`, `MarkdownTheme.alert*`);
  AST nodes for footnotes, math, definition lists and custom blocks;
  `MarkdownStream` and `parseMarkdown` take a syntax.
- Markdown: footnotes (`[^label]`, `[^label]: body`, numbered by first
  reference, `MarkdownStream.footnotes` and `footnotesRevision`, a final
  `MdFootnoteSection` on `close()`) and definition lists (`Term` /
  `: definition`, tight trigger only; terms separated by blank lines are one
  `MdDefinitionList`) behind `MarkdownSyntax.extended`. The references show
  their numbers once the stream is closed (`[1]`, and the section's markers),
  a reference to an undefined footnote stays `[^label]`, and
  `optimisticFootnotes` (`MarkdownRenderOptions`, `MarkdownView`) shows a
  reference whose number is not there yet as a link-styled badge instead of
  text. An open footnote, a long glossary and a paragraph after an unmatched
  `$` cost what a piece adds, not what the document already has.
- Mathematics: `$inline$` by the Pandoc and GitHub rules and `$$` blocks
  (`MdExtension.math`, in `MarkdownSyntax.extended`), shown as source unless
  `MarkdownHooks` says otherwise. `MarkdownHooks`, on `MarkdownRenderOptions`
  and `MarkdownView`, makes text on the fast path (`mathInlineBuilder`,
  `inlineBuilder`, `linesBlockBuilder`, `blockChromeBuilder`) or mounts closed
  blocks as widgets (`codeBlockBuilders`, `mathBlockBuilder`, `blockBuilder`);
  an open fence of a stream stays plain code until it closes.
- `SourceDocument`: source text as a line index over a `String` or UTF-8
  bytes (4 bytes a line, lines decoded on demand); `CodeView.source` and
  `Highlighter.over` read lines from it. Breaking: `CodeView.code` is
  nullable.
- `EditableSourceDocument`: text edited in place on a piece table and a B-tree of line chunks that holds the highlighter's checkpoints on its leaves, so an edit at the top of a 100K-line file touches about a dozen nodes and shifts no checkpoint. `Highlighter` keeps its checkpoints in a `CheckpointStore` (`FlatCheckpoints`, or the document's leaves) and has `dispose()`; `CodeView.source` takes any `LineSource` and stays live while the document is edited (`CodeDocument.onEdited`).
- `DiffDocument` (`parse`, `parseUtf8`, `between`): a unified diff or two
  `SourceDocument`s indexed into typed lists, rows found by binary search in
  both layouts, with no string made for an ASCII line, and `expandGap` for a
  diff found between two texts. `DiffView` shows it (`DiffView.document`,
  `Diff.document`) and `DiffController.expandGap` expands a gap row.
- `DiffView` and `DiffDocument`: side by side pairs a change's removed and
  added lines by similarity (Needleman-Wunsch, anchors, a band) instead of by
  position, lazily for the rows in view, with exact heights spliced in keeping
  the top row (`DiffDocument.align`, `needsAlignment`, `addAlignListener`;
  `DiffRow.partner` is the aligned line). `changedWords` trims the common
  start and end, tokenizes by grapheme clusters (ZWJ emoji and combining marks
  whole) and bounds the work (4096 units, 512 words, cost 64, a 128-pair
  cache).
- `decodeWebp`, and so `Image` and `imageSize`, decode lossy WebP (VP8, with
  ALPH and animated lossy frames) in pure Dart, byte-exact to libwebp's
  `dwebp`. `apngHasFrames`; an APNG's `isAnimated` reads its headers instead
  of decoding on the app isolate.
- Vector pictures: `VectorPicture` and `PixelCanvas`, drawn by an analytic
  rasteriser with exact pixel coverage; `ImageSource.vector` draws a picture
  again, crisp, at each box and cell density (on the worker pool where it can
  be sent); `parseSvg`, a TinySVG reader (shapes, paths, gradients,
  transforms, `viewBox`, with limits and parse errors), in
  `package:twk_rich/svg.dart`.

Changed:

- The viewport's selection paints through `TextPainter.setSelection`;
  `PainterPool` keeps recency by a take count (no remove and reinsert per
  take). A selection drag over 100K lines allocates about 670 B a step beyond
  drawing the frame, down from ~1.2 KB.

- Breaking: `JsonView` is a `RichViewport` and `JsonController` replaces
  `JsonViewController`: rows are items with the tree guides as chrome; a drag
  selects and copies through `ClipboardPolicy`; `/` searches keys and values
  (`JsonSearchScope`) and `n`/`N` expand folded objects; a click folds,
  selects or opens a URL (`onUrlTap`); long values scroll sideways. The key
  filter moved from `/` to `f`: rebind or tell users.
- Breaking: `CodeView` is a `RichViewport`. `mode` is new
  (`RichScrollMode.inline` for a view as tall as its lines; it is no longer
  implied by the absence of a controller, `focusNode` and `autofocus`: pass
  it), as is `pool`. `CodeViewController` and `CodeMatch` give way to
  `CodeController`, a `RichDocumentController` (`scrollToLine`, `linesInView`,
  `highlights`, `lineNumbers`, `tabWidth`, `wrap`; search is `searchQuery`,
  `matchAt` and `nextMatch`). `matchStyle`, `currentMatchStyle` and
  `CodeView.sideStep` are removed.
- Image: GIF and WebP stills and frames are made by the cache pool's
  workers (`ImageDecodeCache.decodes` counts what is still decoded on the app
  isolate); pool JPEGs get smooth chroma; a picture not drawn before shows a
  half-block draft; `DecodedImage.poolSource`/`poolAffinity` removed.
- `DocPane.selectable` (default true): a press on a pane that is not, the
  line between the sides of a `DiffView`, or on the blank half of a row with
  one side, starts the selection in the nearest selectable pane by column.
- `MarkdownView` is a `RichDocument` in a `RichViewport`: no outer
  `SingleChildScrollView` (use `mode: RichScrollMode.inline` for an outer
  scrollable or a `Static`), a code block is a row per line, a table a row per
  row, `MarkdownController` extends `RichDocumentController` with O(1)
  `scrollToHeading`, new `imageBuilder`, `pool`, `autofocus` and `focusNode`.
- Breaking: `DiffView` is a `RichDocument` in a `RichViewport`: a row is an
  item drawn straight from a pool of painters, and only those in view are
  built. A line wider than its column scrolls along (the keys, the wheel and
  the scrollbars of the viewport, the gutters kept in place, both sides of a
  side by side diff together) or breaks with the new `wrap`; tabs are native,
  so a copy has the tab, not the blanks it was drawn as. `controller` is a
  `DiffController` (a `RichDocumentController`: scroll, search, selection)
  in place of a `ScrollController`, with `layout` (switching it keeps the row
  at the top), `nextHunk`, `previousHunk`, `nextFile`, `previousFile`
  (bound to `]`, `[`, `}` and `{`, with hints), `canExpandGap` (true for a
  diff found by `Diff.between`, false for a parsed one) and `expandGap`. `selectable` is gone
  (an `ExcludeSelection` around the view does it), and `mode`, `pool` are new.
  `DiffView.diff` is nullable (it is null for a `DiffView.document`): a
  caller that reads `view.diff` checks for null.
- `MarkdownView` draws a table's rows itself, each made once and kept by its
  row: a table streaming in a row at a time lays out only the row added, and
  it no longer asks the terminal for the mouse's drags.
- `MarkdownView` with a `MarkdownController` finds its headings again only
  where they may have changed, and a paragraph of many lines is made into
  spans in linear time: long streamed documents cost much less per append.
- `DiffView` asserts, in a debug run, that each hunk's `oldCount` and
  `newCount` are the lines it has, naming the hunk. A hunk `Diff.parse` reads
  from a patch cut short (or a header that counts too many) has the counts of
  the lines it got.
- Markdown: a stream of failing `www.` / `http://` autolink candidates costs
  per piece what it adds; a domain over 253 units is not autolinked, and an
  email address links at most its last 64 units before the `@` (stricter than
  GFM). A text that relied on a longer domain or local part is no longer
  linked: write it as `[text](url)`.
- `CodeView`, `MarkdownView` and `DiffView` take a `clipboardPolicy` that
  their Ctrl+C copy honours, forwarded to `RichViewport.clipboardPolicy`
  (before, a selection over the default 74 KB OSC 52 bound was refused
  whatever the app allowed); `JsonView` already did. An app that copies more
  than the default passes its policy.
- Opening a long array in `JsonView` no longer allocates a height entry per
  row (about 400 KB for 100K rows): `RichDocument.estimateRun` lets the
  viewport hold a run of rows that all estimate alike as one height per
  chunk; custom `RichDocument`s may override it.
- `PainterPool` keeps up to 16 emptied painter slots and hands them to items
  entering view, so scrolling past long lines no longer makes a `TextPainter`
  (and its glyph buffers) per item (diff-word-20k 283 to 162 KB a frame).
- Images: drawn blocks are kept by source, frame and box, so a source or box
  width shown before is not converted again (`image-resize-drag-60fps` 1.1 to
  0.83 MB a frame); `ByteCache` keys are `Object`, `RenderImage.blocksMade`
  counts conversions.
- Block images: `Canvas.blitBlocks`' colours and the block cell's tint make
  no closure per cell; a 130x66 image in half blocks allocates about 650 KB
  and 270 objects a frame, not 4 MB and 68K.
- Images: `Image` sends kitty and iTerm2 a still picture larger than its box
  scaled to the box's pixels (its cells at the terminal's cell size), kept per
  box in the presenter's cache, instead of the whole file: a 4K picture in an
  80×24 box goes from 14.5 MB to 0.5 MB; a larger box (a zoomed preview,
  fullscreen) re-sends from the source at its size; a picture no larger than
  its box still goes as is. `RenderImage.encodesMade` counts encodes.
- Highlighting: `Highlighter.retainedBytes` gauges what a highlighter keeps
  (`TokenScanner.bufferBytes`, `trim()`); its token arena is made on first
  use at half the size, and a scanner lets its buffer go after a long line: a
  1 MB line keeps about 84 KB, a window of HTML or JSX about 73 KB.
- Highlighting reads a string-backed document's own text: every lexer lexes
  a range of it (`TokenScanner.resetRange`, `indexFrom`, `isWord`,
  `hasLowerAt`, `matchRegExp`) instead of a line string, and `CodeView`
  measures plain lines in place (`SourceDocument.plainColumns`): opening a
  100K-line file makes 64 line strings, not 26240 (`Highlighter.linesSliced`
  counts the rest). A case-blind keyword match is ASCII only.
- Streamed Markdown: an open list keeps the rows of its closed items, and an
  open one-line paragraph is kept in a parser a piece extends, its text in a
  few nodes read as one: a piece costs what it adds (a list 2.6x to 1.09x
  bytes a piece from 500 to 2000 items; a 100K-character paragraph 321 KB to
  48 KB a piece). `DocPane.rawText` is made when read. A row that takes the
  place of one the last pass made keeps its item key, so the open
  paragraph keeps its painter and lays a piece out incrementally: its cost
  no longer grows with the paragraph (110 KB to 15 KB a piece at 4x).
- `JsonView`: a 50 MB document takes about 101 MB over its text instead of
  about 208 MB: the tape is 8 bytes a node and the source string is scanned
  in place with no UTF-8 copy; a parse error's offset is in code units.
- The viewport's height index updates a splice that keeps its chunks in place
  (O(log C), no arrays rebuilt).

Fixed:

- Highlighting: after an edit the cascade no longer trusts a stale or unknown checkpoint state (a `RangeError` or wrong tokens).
- `RichViewport`: a capped copy no longer runs over `maxBytes` by a separator;
  a search match is revealed whole where it fits
  (`ensurePositionVisible(pos, {length})`); the search row sits below the
  viewport instead of over its last row, so a click on it no longer reaches
  the row under it.
- A VP8L chunk after an ALPH chunk in an ANMF frame is refused like libwebp.
- A second selection drag in one app, in a document with panes (`DiffView`
  side by side), was found with the pane lock of the drag before it and
  copied the wrong side; a press now starts with no lock. A drag that starts
  on the separator or in the blank half of a one-sided row no longer locks to
  that pane and copies nothing.
- `JsonView` no longer fails to build when the row closing an object or
  array is selected and the value changes to an empty container or a
  primitive there: the container itself is selected.
- Highlighting a long line is linear: Bash case patterns (`a|a|a|…` took
  seconds at 10 000 characters), JavaScript regular expressions that never
  close (`/[/[…`) and Python lines of many blanks and `@` or soft keywords
  no longer rescan the line at each token. `LexFrame` equality and hash
  walk the stack in a loop, so a source nested tens of thousands deep no
  longer overflows the stack when a `Highlighter` is updated.
- Images from untrusted files: a PNG whose width times height wrapped a
  64-bit integer (IHDR of 0xFFFFFFFF × 0x80000001) passed the size limit and
  asked for gigabytes, now each side is bounded first. A JPEG with an
  oversubscribed Huffman table, a DC size above 16 or a progressive band
  past coefficient 63 threw an `IndexError` or `ArgumentError` and now a
  `FormatException`; a JPEG with more than 100 scans (each walks the whole
  image) is refused. `imageSize`, `kittyImage` and `iterm2Image` throw a
  `FormatException` for a width or height of 0.
- Markdown: full CommonMark 0.31.2 / HTML5 named character references (all
  2,125 entities including two-code-unit expansions), `MarkdownTheme.syntax`
  with ancestor `SyntaxThemeScope` precedence, inline header spans and
  inherited `DefaultTextStyle`/links in tables, wrapped overflowing table
  cells with accurate inline height estimation, and linear-time emphasis and
  indented-code passes (`32` nested parentheses max in links).
- `MarkdownView` given a `theme` draws its list markers in the glyphs of the
  app as they change, not in those it was first built in.
- `markdownLines`: a list's markers, a quote's bar and a table's columns give
  way where they would leave too few columns for a wide character, so no line
  is wider than `width` (`- 你好` at 3 columns was 4 wide).
- Syntax highlighting and `CodeView`: surrogate-pair escapes in Bash and
  Python raw strings, multiple Bash heredocs per line and quoted/escaped
  `${...}` parameter expansions, bounded `\u`/`\u{...}` escapes in Dart,
  JavaScript, Rust and JSON, 4/5-quote triple strings, JavaScript division
  after `this`/`super`, generic calls, YAML explicit indentation indicators
  and top-level block scalars, and `segmenterOf(context)` width measurement
  and match caching in `CodeView`.
- Diff: Git C-escaped octal UTF-8 paths and mixed quoted/unquoted `diff --git`
  headers, per-character CJK/kana and surrogate-pair tokenization in
  `changedWords`, lexer state reset across disjoint hunks of parsed diffs,
  `segmenterOf(context)` tab stops, `changedWords` 20,000-word cap, and
  bold/underline changed-word styling on 16-color and monochrome terminals.
- `JsonView`: tracking source vs value across rebuilds for equal strings,
  O(depth) node path lookup, expanding ancestor containers when both
  container and nested keys match `/`, highlighting matches inside escaped
  JSON keys, and windowed parse-error snippets around the caret.
- Images & `BigText`: EXIF orientation (1 to 8) applied in `decodeJpeg` and
  `imageSize`, live terminal `cellPixels` updates in `Image` and `RenderImage`,
  and NFD combining marks rendered cleanly as base-letter glyphs in `BigText`.
- A `CodeView` narrower than its gutter paints (its code clip was of a
  negative width, which failed an assert in debug).

## 0.3.0

Breaking:

- `BoxConstraints`, `Flex`, `Row`, `Column` and `Wrap`:
  [twk_core's changelog](../twk_core/CHANGELOG.md).

Changed:

- Inlines of Markdown nest 64 deep at most; past that their delimiters stay text.
- A `MarkdownView` and its links follow `ThemeData.pointerMode`: `PointerMode.auto`
  asks for the mouse's motion in a local session and for none in a remote one,
  `PointerMode.off` shows no hand.

Fixed:

- A highlighted escape takes the whole character after its backslash.
- A `JsonView` filter marks the whole grapheme cluster it matched.

## 0.2.0

- Takes twk and twk_core at 0.2.0, which have breaking
  changes; nothing of this package changed.

## 0.1.0

The first release.

- Markdown: `parseMarkdown`, CommonMark 0.31.2 and GFM's tables, task
  list items, strikethrough and autolinks, held to their specs'
  examples; `MarkdownStream`, a document that arrives in pieces, its
  settled blocks kept as they were and only what follows them parsed
  again; `MarkdownView`, a document as widgets, its links hyperlinks and
  its code blocks highlighted; `markdownLines(segmenter, text, width, theme: theme)`, the
  same document as lines of styled spans (`List<List<Span>>`) wrapped to
  a width, for an app that draws it in a panel of its own.
- Syntax highlighting: lexers of the package's own, a line at a time,
  for Dart, JSON, YAML, shell, JavaScript and TypeScript, Python, Rust,
  Go and diffs (`languageNamed`, `highlight`, `SyntaxTheme`); `CodeView`
  and its controller, source shown with line numbers, signs and matches.
- Diffs: `diffLists` (Myers' algorithm in linear space), `Diff.parse` of
  a unified diff, `Diff.between` two texts, `changedWords`, and
  `DiffView`, unified or side by side, the words a line changed marked.
- `JsonView`: JSON or a Dart value as a tree that folds, filtered by its
  keys, its paths and values copied; `jsonLines` for a program's output.
- `BigText`: letters several cells tall in fonts of the package's own.
- QR codes: `QrSymbol.encode` and `QrSymbol.bytes` from the standard,
  drawn in half blocks by `QrCode`.
- `package:twk_rich/image.dart`, a library of its own: PNG and JPEG
  decoded, scaled to cells and encoded for kitty, iTerm2 and sixel, or
  drawn in block characters, and the `Image` widget.
