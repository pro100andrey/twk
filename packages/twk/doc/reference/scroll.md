# twk reference: `scroll`

[The reference](README.md) · `lib/src/scroll/`, `test/scroll/`

## `Scrollable`

`Scrollable(viewportBuilder:, scrollDirection:, controller:, focusNode:,
autofocus:, canRequestFocus:, keyHints: true, reverse: false)`, which
scrolls the viewport its builder builds (`viewportBuilder(context,
position)`): a stop of Tab unless `canRequestFocus` is false, it scrolls
while it or a widget inside it has the focus (which takes first the keys it
uses) Up and Down (Left and Right along a horizontal axis) a cell, Page Up
and Page Down a window, Home and End to the ends, each without modifiers, a
key that would not move it, at an end, going on to the nodes above; while
the focus is in it the keys that would move it now are among those a
`KeyHintsBar` shows, unless `keyHints` is false: `scroll` for the arrows, `a
window` for Page Up and Page Down, `the ends` for Home and End, those back
left out at the start, those on at the end, and all of them with nothing to
scroll; the wheel over it scrolls as the `ScrollBehavior` of the
`ScrollConfiguration` above it says (below), the events of a frame moving it
once at the start of the frame (along a horizontal axis the horizontal wheel's, or the vertical one's
for a mouse without one), the innermost scrollable under the mouse alone,
and while one is mounted the terminal reports presses and the wheel
(`gestures`). With `physics:` a `NeverScrollableScrollPhysics()` (any
`ScrollPhysics` whose `shouldAcceptUserOffset` is false) it takes neither the
wheel, which goes to the scrollable around it, nor the keys: it is then no stop
of Tab and has no key hints; a controller, `jumpTo` and a scrollbar still move
it. `Scrollable`, `SingleChildScrollView`, `ListView` and `TreeView` take
`physics`; `SelectionList`, `Table`, `LogView` and `FilePicker` take none.
Its `ScrollPosition`, a `ChangeNotifier` whose listeners are
told when the offset or the extents change: `pixels` in cells, kept from 0
to `maxScrollExtent` once the viewport told it the extents (`applyExtents`; an
offset set before is kept until then; a viewport that settles its offset
itself as it lays out, as a `ListView`'s does, gives the `pixels` it settled
at, taken without a `ScrollUpdateNotification`), `viewportDimension`, `metrics`
(`ScrollMetrics`: also `extentAfter`, `atStart`, `atEnd`), `jumpTo`, and
`ensureVisible(renderObject)`, which scrolls the least that shows a render
object inside the viewport, its start when it is longer than the window (an
`ArgumentError` when it is not inside);

## `Scrollable.of`

`Scrollable.of` (`maybeOf`) finds it from below. A
`ScrollController(initialScrollOffset:)` given to a scrollable reads and moves its
position (`offset`, `position`, `hasClients`, `jumpTo`,
`ensureVisible(context)`), its listeners told when the position's are; given
to two at once it moves both, and `position` and `offset` fail. With
`ScrollController(stickToEnd: true)` any scrollable it is given to (a
`SingleChildScrollView` too) starts at the end, unless `initialScrollOffset` says
otherwise, and keeps showing the end as its content grows while the window
shows the end, as a log or a chat does; a key, the wheel or `jumpTo` away
from the end lets go, and back at the end it sticks again. The end is the
one End scrolls to. A `reverse` scrollable shows the start of its content at
the end of its axis, at the bottom (the right), the offset growing as the
window goes up (left), the keys, the wheel and a `Scrollbar` going the way
they go on the screen.

## `Scrollable.ensureVisible`

`Scrollable.ensureVisible(context)` scrolls each scrollable above the
context, the nearest first. A move by `jumpTo`, a key or the wheel sends a
`ScrollUpdateNotification` (`scrollDelta`) up from the scrollable, and a key
or the wheel that would go past an end an `OverscrollNotification`
(`overscroll`), each a `ScrollNotification` with its `metrics` and its
`depth`, the scrollables it went past on its way to the listener.

## `SingleChildScrollView`

`SingleChildScrollView(child:, scrollDirection:, controller:, style:,
focusNode:, autofocus:, canRequestFocus:, physics:, keyHints: true)`, a
`Scrollable`,
shows one child laid out as long as it likes along the axis and within the
constraints across it (a `Column` in it as tall as its children) in a window
as big as the child within the constraints, filled with its `style` over the
theme's background and text (in a `Box` with a background of its own, given
that as its `style`); the window follows the position with no build (the
core's `RenderViewport`), and scrolled along a vertical axis while all of it
is on the screen, it has the terminal move the rows that stay in view and
paints only those the scroll brought in.

## `ListView`

`ListView(children:)` and `ListView.builder(itemCount:, itemBuilder:)` (an
`IndexedWidgetBuilder`), each with `itemExtent:`, `cacheExtent: 3`,
`maxKept: 64`, `stickToBottom: false`, `controller:`, `style:`,
`focusNode:`, `autofocus:`, `canRequestFocus:`, `keyHints: true` and
`reverse: false` (and `ListView.builder` `findChildIndexCallback:`), a
`Scrollable` of items one below another, each as wide as the list and as
tall as it likes, or `itemExtent` rows: only the items in the window and
`cacheExtent` rows past its edges are built, as they come into view, and
removed as they leave it, near either end those up to a window past the
edge, so a list of a hundred thousand items builds a window's worth (the
core's `RenderList`). Its items are built again when it is and when an
inherited widget the builder depended on changes; a builder that throws
shows the error in the item's place. The items never built are taken to be
as tall as those built are on average, so the offset and the extent of the
content its position has are estimates where the list has not been, which
change as it builds items while what it shows stays where it is; a move of a
window or less is exact, a longer one goes where the estimate puts it, Home
and End go to the ends. An item whose widget has a key keeps its element,
and its `State`, when it is scrolled out of view, the `maxKept` that left
the view last, and has it back at whatever index the builder builds a widget
with that key; an item a `GlobalKey` takes elsewhere leaves the list; one
without a key is built anew. With `stickToBottom`, or a controller that
sticks to the end (`stickToEnd`), it starts at the end and, while the window
shows the end, keeps showing it as items are added or grow, as a log or a
chat does. Scrolled away from its start and not stuck to its end, it keeps
what it shows in place as items are inserted or removed before it, by the
keys of its items: the first item in the window whose widget has a key
(`ValueKey(id)`) stays on its row, found among the items built, or as many
items on as the count changed by, or else by `findChildIndexCallback`
(`findItemIndexCallback` for `ListView.separated`), for items that move
further; a list whose items have no keys keeps its offset, and what it shows
moves.

## `ListView(itemText:)`

`ListView.builder` and `ListView.separated` take `itemText:`, a
`String Function(int index)` that gives the text of an item for a
`SelectionArea` above the list: the items, those out of view and not built
too, are one text for it, one line each in the order of the screen (`reverse`
and the separators taken care of), selected with the mouse and copied as the
lines read. `ListView.new` has none. The text is what the item draws, from its
left edge (inside the list's padding), unwrapped and in the order the screen's
text order gives, a tab as the blanks it is drawn as; a line break in it is a
row of the item, so that an item more than one row tall selects the text of
the row under the mouse; what the item shows that is not in the text (a line
number, a sign, a border) selects nothing and is not copied. The list draws
the selection itself, in the area's style over the cells its items painted:
the items are not built again when it changes, and the builder is asked again
when the widgets change.

```dart
ListView.builder(
  itemCount: names.length,
  itemText: (index) => names[index],
  itemBuilder: (context, index) => Text(names[index], wrap: TextWrap.none),
)
```

## `ListView.separated`

`ListView.separated(itemCount:, itemBuilder:, separatorBuilder:,
findItemIndexCallback:, …)` builds a separator between each two items,
separator `i` between item `i` and item `i + 1`, as it builds the items, as
they come into view, a screen reader leaving the separators out, and a
`ListController` naming items, never separators.

## `ListView(reverse: true)`

`ListView(reverse: true)` shows item 0 at the bottom and the others above
it, as a chat shows its messages, the newest first: offset 0 is the bottom,
Up, Page Up and the wheel up scroll on to the items after it, Home goes to
the last item and End to item 0, a `Scrollbar`'s thumb is at the bottom of
its track at offset 0, and items that do not fill the window sit at its
bottom; while the window shows the bottom it keeps showing it as items come
at index 0 (stuck to its end or not: the end of a reverse list is offset 0,
where End goes), and scrolled up it stays on the items it shows, also, by
their keys as above, as older ones load above them. It takes all the room it
is given, which must be bounded, filled with `style` over the theme's
background and text under the items; scrolled while all of it is on the
screen, it has the terminal move the rows that stay in view and paints those
the scroll brought in and those of the items that changed. A
`ListController`, a `ScrollController`, moves its lists to an item, built or
not, as they are next laid out: `jumpToIndex` to the top, `rows:` of it
above the window to keep a tall item part way into it (in a reverse list
the bottom, the edge it reads from, an item taller than the window showing
its bottom), `ensureIndexVisible` the least that shows it; of a move to an
item and a move of the position (a key, the wheel, `jumpTo`) before the list
is next laid out, the later wins. Given to no list, it keeps the last move
to an item asked for until a list takes it, which makes that move as it is
first laid out, in place of `initialScrollOffset`; a `jumpTo` meanwhile drops it.

## `Scrollbar`

`Scrollbar(child:, axis:, visibility:
ScrollbarVisibility.always, timeToFade: 1 s, style:, slim: false,
trackStyle:)` (`slim`: the track a thin line in `trackStyle`, the theme's
`faint` by default, the thumb a heavy one at rest and the whole cell over
the line while the mouse is over the bar or drags its thumb) shows the
outermost `Scrollable` inside `child`, of either axis where `axis` is left
out, as Flutter's `Scrollbar` reads it from the scrollable, or the outermost
along `axis` (content that scrolls both ways has a bar to each, with each
axis given; an inner scrollable of the other axis never takes the bar of an
outer one): a column at the right edge of the child for a vertical
scrollable, or a row at its bottom for a horizontal one, the child having the
rest of the room. The thumb is as long as the window is of the content, a
cell at least, and as far along the track as the window along the content,
exactly at its start and end at the ends, in eighths of a cell (block
elements; whole cells where the canvas draws those two columns wide, or
the theme's `glyphs.partialBlocks` is false, as in `Glyphs.ascii`, whose thumb is
`#` on a `|` or `-` track: the theme's `trackVertical`, `trackHorizontal`,
`thumbVertical` and `thumbHorizontal`),
estimates where the content's extent is one, as a `ListView`'s is where it
has not been. Dragging the thumb with the left button scrolls the content as
far as the thumb moves, wherever the mouse goes until the release; pressing
the track before or after the thumb scrolls a window that way; a press of
the bar is its own, a `GestureDetector` around it getting nothing of it, and
the wheel over the bar scrolls the scrollable.

## `ScrollbarVisibility.always`

`ScrollbarVisibility.always` shows the thumb while there is something to
scroll, `onScroll` from a move of the scrollable until `timeToFade` after the
last, on the app's clock, and while the thumb is dragged, and `never` shows
no bar, the child having all of the room. The thumb is in `style`'s
foreground and the track in its background, over the theme's `muted` and
`background`; the bar is a repaint boundary, a move that leaves the thumb
where it is painting nothing of it.

## `ScrollBehavior`

`ScrollBehavior` is how the wheel scrolls, for every scrollable below a
`ScrollConfiguration(behavior:, child:)` (`ScrollConfiguration.of(context)`
reads it; Flutter's names); `App(scrollBehavior:)` places one over the whole
app, and without any the default `ScrollBehavior()` is taken. `ScrollPhysics`
is the bounds, the behaviour the input. A terminal reports a wheel and a
trackpad as events one a unit counted (a notch is 1 event in one terminal, 9
in another; a trackpad a burst a refresh), so the behaviour measures the
input itself, never the terminal's name: input is **dense** when two pairs of
events of one stream (one axis, one way) come less than `denseGap` (2 ms)
apart, for the session; dense events move `denseStep` (1) cells, the n-th of
a stream `1 + n / accelEvents` (30) times that up to `accelMax` (3); **sparse**
input, a wheel one event a notch, moves `step` (3) cells an event. A stream
ends after `streamGap` (80 ms) without an event or at a turn, which moves at
once; the fraction under a cell carries into the next stream the same way
only; with `axisLock` a gesture along one axis drops the sideways events its
trackpad adds. `ScrollBehavior.fixed(n)` moves `n` an event, dense or not, for a terminal whose
timing it reads wrongly: a mouse wheel is dense too where a notch comes as a burst.

Each `Scrollable` owns a `ScrollInput`, a pure state machine (no clock, no
I/O): `event(now, axis, way)` takes each wheel event with its time,
`take()` gives the whole cells (`ScrollDelta(rows, columns)`) once a frame,
which the scrollable applies at the start of the frame, so any number of
events in a frame are one move. `cancel()` drops what waited: a key that moves
the view does. Raw events and `Listener.onScroll` are as they were.

## `LogView`

`LogView(controller:, wrap: true, showTime: true, showLevel: true,
selectable: true, scrollbar: ScrollbarVisibility.always, style:,
matchStyle:, currentMatchStyle:, focusNode:, autofocus:)` is `tail -f` for
an app, over a `LogController(maxLines: 10000, level: LogLevel.debug,
filter: '', query: '')`: lines added with `add(text, level:, time:)`
(`addAll`; `addSpans(spans)` for a line in colors of its own, over its
level's; `addOutput(stream)` for a program's output as it comes, read as an
`AnsiStream` reads it, a line once it ends, in its escape sequences'
colors, a carriage return writing it over, the unended line when the
stream is done, each line through `map:` where it is given, which returns the
spans to add or null to leave the line out; `followFile(path, backlog: 0,
poll: 1 s, tabWidth: 8, map:)` for a file being written, the same way, the
whole lines among its last `backlog` bytes first (null for the whole file),
its writes told by a watch of its directory and
found by a look at its size each `poll` as well, a file cut short read again
from its start, one not there yet waited for, not on the web; `clear()`;
`LogController.file(path)` for a file read by windows, below)
follow the end while the view shows it; scrolled up it
stays on its lines and counts the new ones (`newLines`, ` ↓ 3 new lines ` at
its bottom right) until End, a click on the count or `follow()` takes it
back (`following`). It keeps `maxLines` lines, the oldest dropped (`length`,
`[i]`, each a `LogLine`: `number`, `text`, `level`, `time`, `spans`), and shows those
at `level` and above whose text has `filter` in it, ignoring the case while
it is all in lower case, and that `where` keeps, a test of each line, null
for every one (`shownLength`, `shownAt`), a filter typed on or a
higher level refining only the lines shown; `query` is found the same way,
its matches highlighted (`matchStyle`, the current one in
`currentMatchStyle`), `nextMatch()` and `previousMatch()`, and `n` and `N`
while there is a query (hinted), going round them. Each line is its time and
level tag (`DEBUG`, `INFO`, `WARN`, `ERROR` in the theme's `muted`, `info`,
`warning` and `error`, a debug line's text muted) and its text, wrapped with
`wrap` at words in a column right of the time and level (below them where
they would take more than half the width), else cut off and scrolled across
by Left and Right `LogView.sideStep` (4) columns at a time, as far as the
widest line; `w` (hinted, `w wrap`) turns the wrapping over in the view,
which stays on the line at its top, until the widget is built with another
`wrap`. The
scrollbar at its right shows the window of the lines shown, filtered or not
(`ScrollbarVisibility.never` for none). With `selectable`, below a
`SelectionArea` its lines are one `SelectableSurface`: a drag past its top or
bottom scrolls on and selects the lines it scrolls through (up to
`LogView.selectReach`, 5000, lines above the window it was pressed in),
which stay selected and are copied when out of view, each line as it reads,
its time and level too, and the selection stays on its lines as lines are
added, dropped and filtered. A `ListView` underneath: a million lines cost
what the window does, and a line added while following is a hardware scroll
and a row (where the terminal has DECSLRM, or with the scrollbar `never`;
elsewhere the presenter scrolls whole rows and writes again the cells of the
scrollbar's column that differ, the core's design,
[§1.11](../../../twk_core/doc/design/components.md))

## `LogView` over a file on disk (design; slices 1 to 4 built)

Goal: a `LogView` over a log of gigabytes with no `maxLines` bound, so an app
need not run `less` in a pseudo-terminal. Nothing of it is public yet; this is
the design the slices follow (task `llm-8-log-file-view`, accepted); what
`LogController.file` and `fromSource` do today is in
[Slice 2, as built](#slice-2-as-built) below.

**Today.** `LogController` keeps the lines (`List<LogLine>`), the numbers of
those shown, the next number and the widest text, trimmed past `maxLines`.
`followFile` streams through `tailFile` (64 KiB `FileBytes` events, no
backpressure, no random access), so a multi-GB file with `backlog: null`
is buffered whole. `LogView` reads the lines only through `shownLength`,
`shownAt`, the index of a number among those shown, whether a number is
kept, the line of a number and the widest text; a `ListView` estimates the
extents of the items it never built, so 57 M items are fine for the list.

**Layers (ports and adapters).**

1. Port `LogFileSource` (`scroll/log_file_source.dart`, no `dart:io`):
   `length()`; `peek(offset, len)` (the bytes now, or null) and
   `fetch(offset, len)` (async fill), so a source that can only read
   asynchronously (a browser `Blob.slice`) fits; a stream of grown/reset
   signals. The `dart:io` adapter's `peek` always answers (`readSync`).
2. Pure `LineIndex` (no I/O): the offset of every 256th line start in an
   `Int64` list; `feed(bytes, at)` counts newlines, `reset()`, `lineCount`,
   `offsetOfBlock(n)`. 57.5 M lines cost 1.7 MiB.
3. `FileLineStore`: the index, an LRU cache of decoded blocks (at most 64
   blocks of 256 lines: UTF-8 with malformed bytes as U+FFFD, `AnsiStream`
   spans, `levelOf`), a background scanner working in slices of at most
   256 KiB per turn (a 4 MiB step stalled the isolate 50 to 72 ms; a slice
   is about 3 ms), growth and reset (the pure `FollowMachine` that `tailFile`
   uses decides a truncation or a replaced file, not `tailFile` itself) and
   the set of lines shown.
4. Adapter `openLogFile(path)` in `platform/io.dart` (`RandomAccessFile`); a
   stub in `platform/web.dart` throwing `UnsupportedError`, as `tailFile`
   does. The port is what lets `twk_web` add a browser `File` adapter later
   without touching the store or the view.
5. `LineStore` (internal, `scroll/line_store.dart`; **built in slice 1**):
   the controller's line state behind one interface, `MemoryLineStore` being
   the code that was in `LogController`, moved. `length`, `at`, `next`,
   `widest`, `shownLength`, `kept`, `line`, `shownNumberAt`, `shownIndexOf`,
   and the mutations `add(line, shown:)`, `trim(max)`, `clear()`,
   `refilter(test, narrower:)` (what the test throws leaves the store as it
   was). The controller keeps the filter, level, query, match, follow state
   and the `_reshaped` counter; the store knows no test. `LogView` still reads
   through `LogController`: no second view.

**Public API (slice 2).** `LogController.file(path, {poll, tabWidth, levelOf,
level})` and `LogController.fromSource(source, ...)`. On a file-backed
controller `add`, `addOutput`, `followFile`, `clear`, `maxLines` and `map`
throw `StateError`; `LogLine.number` is the line's index in the file
(0-based, stable, never dropped), `time` null, `kept(n)` is `n < lineCount`.
Read-only: `indexed` (lines counted so far) and `scanProgress` (0..1) for a
"scanning 42 %" indicator.

**Index.** Built lazily from the start in the background; the view is usable
at once, the lines counted so far shown, the count and the scrollbar growing.
Opening at the end (the log's tail, what `G` in `less` is for) without the
full scan is the open question of slice 2: numbering from the start only
once the scan reaches the end, or a reverse scan of the tail first with
provisional numbers. SGR state: the lines are decoded with `AnsiStream`, and a
window read in the middle starts with no state while a colour may have been
set lines before; slice 2 (`llm-8b-file-index`) decided: the index carries the
state at each 256-line checkpoint (below), so a window shows the colours
reading from the start would. `LineStore`'s block reads (`line(n)`
over a cache of decoded blocks) are where that state enters; the interface
needs no change for it.

**Growth and reset (slice 3).** The poll or watch tells the length; the
scanner continues from the indexed end; only whole lines count, the trailing
partial line held back as `AnsiStream.takeSettled` does. A truncation or
replaced file drops the index, the cache and the lines shown, bumps
`_reshaped` and follows to the end.

**Search, filter, `levelOf` (slice 4).** A global answer needs the whole
file; it can be incremental. `nextMatch`/`previousMatch` scan blocks forward
or backward from the window to the first hit, bounded per turn, wrapping as
today. A filter, a level above debug, `where` or a `levelOf`-based level is a
background scan appending the matching numbers to a chunked `Uint32` list
(the lines shown); `shownLength` grows as it runs, a new filter cancels the
last scan, unfiltered the lines shown are the identity (no list). A plain
ASCII filter with no `where` or `levelOf` takes a byte-level path. A
narrower filter rescans only the lines shown when they are few.

**Memory bound.** Independent of the file but for 8 B per 256 lines and 4 B
per matching line: index 1.7 MiB at 57.5 M lines, block cache about 7 MiB,
the lines shown 27 MiB for 7.2 M matches; a filter matching every line costs
4 B per line (230 MB for 57 M lines; "first N matches" is a slice-4 option).

**Measured** (s1, a 6 GiB file of 57,510,336 lines, AOT, a loaded machine):
index 42.9 s cold (143 MiB/s) or 14.5 s warm, VmHWM 35 to 39 MiB; a
60-line window read warm p50 114 us, p99 341 us (cold disk p99 5.9 ms), so
`readSync` on the UI isolate is acceptable; a decoding filter scan 63 s
warm (rejected), a byte-level one recording matching numbers 22.2 s warm,
30.4 s cold.

**Slices.** 1 `LineStore` and `MemoryLineStore` (done, no behaviour change;
the existing log tests are the net; the contract test over both stores,
`test/scroll/line_store_test.dart`, came with slice 2, `LogLine`'s constructor
being `@internal` now); 2 (built) port, `LineIndex`, `openLogFile`, `FileLineStore` without growth
or filter, `LogController.file`, the indicator; 3 growth and reset; 4 filter,
level, `where`, `levelOf` and search over the file; 5 gallery example and the
pager demo.

### Slice 2, as built

`LogController.file(path, {level, tabWidth, levelOf})` and
`LogController.fromSource(source, ...)` over a `LogFileSource` (the port, in
`scroll/log_file_source.dart`, exported): `length`, `peekInto(into, offset)`
(bytes now, or null) and `fetchInto(into, offset)` (the async fill), and
`close()`; the controller closes the source with `dispose`. The port's `changes`
(grown/reset signals) is slice 3's, below.
`openLogFile(path)` in `platform/io.dart` is the `readSync` adapter, and a
stub on the web throws `UnsupportedError`. `LineIndex` (pure,
`scroll/log_file/line_index.dart`) and `FileLineStore`
(`scroll/log_file/file_line_store.dart`) are as designed above, with these
decisions:

- **Opening at the end** (the open question): the numbering is from the start
  and the count is the scan, so there is no provisional numbering. The view
  opens at line 0 (`following` false, no `newLines`), usable at once (the
  first 256 KiB slice is counted in the constructor: 1.1 ms for a 6 GiB file,
  AOT), and shows `scanning 42 %` at its bottom right until the scan ends.
  End or `follow()` goes to the last line counted and then follows the count
  to the end of the file, as `G` waits for the count in `less`. A reverse scan
  of the tail would need lines numbered from the end, which the list, the
  selection (by number) and the scrollbar do not take; the scan is 8.8 s for
  6 GiB warm, so it is not worth it. A file that is being written is slice 3's, below.
- **`indexed` is `length`**: the lines counted so far are the lines kept, so
  the design's `indexed` getter is not added; `scanProgress` is.
- **SGR state**: `LineIndex.feed` records, at each 256-line block start, the
  `Style` that the file's sequences have left on (SGR and OSC 8, read by an
  `EscapeReader` and a `Rendition`, the code `AnsiStream` has), and a block
  is decoded by `AnsiStream(style:)` from it, so a window in the middle has
  the colors reading from the start gives (`AnsiStream`'s new `style`
  parameter, and `Rendition.from`). Cost: a slice with no ESC byte is only
  counted (the bytes of a byte list, 698 MiB/s warm on s1); one with escapes
  is read through the escape reader at the ESCs only (220 MiB/s for a file
  with a color on every line); memory 8 bytes a block for the style's
  reference, to one shared object while the color does not change (1.8 MiB for
  57.5 M lines more than the offsets). Not followed: a sequence cut by a line
  feed across a block start, and the 8-bit C1 forms.
- **Lines**: a line ends at a line feed; a vertical tab and form feed are
  spaces (`AnsiStream` would end a line at them, and the index does not); a
  block reads at most 8 MiB, the lines past that blank. A last line with no
  line feed counts once the scan is done.
- **Never** (`StateError`, said in the API docs): `add*`, `followFile`,
  `clear`, `maxLines`. `filter`, `level`, `where` and `nextMatch`/
  `previousMatch` were slice 2's `UnsupportedError`s, slice 4 below.

**Measured** (s1, AOT, a 6 GiB file of 57,510,336 lines with no escapes, and
a 2 GiB one of 17.7 M lines with a color on every line; page cache warm; the
cache is not droppable there, so the cold numbers of the design stand): scan
8.8 s (698 MiB/s) and 9.3 s (220 MiB/s) with the largest gap between two
slices 2.2 and 2.7 ms; VmHWM 27 and 23 MiB at the end of the scan, 60 to 76
MiB after 6000 random window reads (the 64 block cache and the garbage of
decoding them); a 60-line window at a random place p50 0.67 ms, p99 2.5 ms
(two blocks of 256 lines decoded; the design's probe read 60 lines raw, 0.11
ms); scrolling by one line p50 1 us, p99 3 us; a window read while the scan
runs p50 0.75 ms.

### Slice 3, as built

A file that is written to. `LogFileSource.changes` is a stream of
`LogFileChange.grown` and `.reset`; the store listens to it for its life.
`LogController.file(path, {poll})` (1 s by default) passes `poll` to
`openLogFile(path, {poll})`.

- **The adapter** decides with the `FollowMachine` that `tailFile` uses, not
  `tailFile` (its `StreamController` is unbounded: a multi-GB file would be
  buffered whole). A look, made every `poll` by a `Timer.periodic` of the
  zone the file is opened in (so a fake or driven clock moves it) and at each
  event of the directory's watch, stats the path: bigger than the position
  is `grown`; shorter, or the file at the path another one (the identity
  differs, or a create or move onto the name), is `reset`, the handle opened
  again where the path holds another file. A name with no file is `length`
  0 and a `reset`; the file made again is read from its start. The adapter
  reads nothing: the store reads what it needs by `peekInto`, so a file of any
  growth rate costs the look and the store's scan.
- **Growth**: the store drops the decoded block of the line that had no line
  feed (it is read again when it is whole) and, when the scan had reached the
  end, runs it on from the indexed end, in slices as at the start; a scan
  already running reads the new length at its next slice. `scanProgress`
  stays 1 once the first scan reached the end, so "scanning" is not shown
  for the catching up. A last line with no line feed shows once the scan has
  caught up, and its text grows with the file.
- **Reset**: the index, the cache and the widest text are dropped, reads
  begun before it (a scan's fetch, a block's) are ignored (a generation
  counter; the scan's buffer is replaced, as a fetch of the old file may
  still fill the old one), and the scan starts over on the new file; the
  controller bumps its reshape counter, so a view that follows the end
  follows the new one and one scrolled away stays on its line number when it
  is still there, else at the end. A reset is not `followFile`'s: that keeps
  the lines it has, these are numbered by the file.
- **A view at the bottom stays there**: `following` sticks the list to the
  end as the count grows, as for a log in memory.

### Slice 4, as built

`filter`, `level`, `where`, `nextMatch` and `previousMatch` work over the
whole file; `levelOf` gives each line's level as it did. The lines shown
are kept in `LineList` (`scroll/log_file/line_list.dart`: 64 KiB chunks of
`Uint32`, never copied, 4 B per line shown, `lowerBound` for
`shownIndexOf`); no filter is no list, the identity as before.

- **The scan** (`FileLineStore.showWhere`, `showAll`, `showNone`): a turn of
  the event loop reads the next whole blocks of lines (a chunk of at least
  `scanSlice` bytes, or one block) at the offsets the index has, and appends
  the numbers of the lines found. The first chunk is looked through before
  the setter returns (so a `where` that throws leaves the lines shown as they
  were); `shownLength` grows as the scan goes and the controller tells it
  at each turn; a new filter ends the last one (its timer, its fetch); it
  runs only over lines the index has counted, goes idle where it catches up
  and the index's next slice wakes it. `scanProgress` is the smaller of the
  index's and the filter's until the first pass reaches the end. A level
  that shuts out every line (no `levelOf`, the lines' level below it) shows
  none with no scan. Not done: a narrower filter does not rescan only the
  lines shown, it starts over (its first results are as quick).
- **Two paths.** A filter that is plain ASCII (printable, no `where`, no
  `levelOf` to ask, which the controller checks) is read off the bytes:
  `ByteQuery` (`log_file/byte_query.dart`), a Knuth-Morris-Pratt matcher
  over the bytes of each line, folding ASCII case as `Smartcase` does. Every
  other test (a `where`, a level by `levelOf`, a non-ASCII or control
  filter) decodes the block as the view does and tests its `LogLine`s.
- **A plain query against bytes with escapes in between.** The matcher reads
  a line as its text is read: a byte that is text steps the matcher, and an
  SGR (`ESC [` parameters `m`) or an OSC (up to BEL or `ESC \`) is skipped
  without leaving its state, so `ab`, `ESC[31m`, `cd` contains `abcd`, as the
  text of a log in memory (no escapes) does. A vertical tab or form feed is a
  space and a carriage return at the line's end (CRLF) nothing. Anything else
  that changes the text (a carriage return or backspace that writes over,
  `ESC[K`, any other escape sequence, another control or C1 control, a tab
  where the query has a space, a sequence the line ends in) makes the line
  `unknown`, and it alone is decoded by `AnsiStream` and tested as text. A
  match found early is not taken until the rest of the line is read, as an
  erase after it undoes it (the differential test found this one). Known
  difference: a log in memory also folds the case of the non-ASCII letters
  that lower-case to ASCII (the Kelvin sign); the bytes of such a letter are
  not read as it. The test `log_file_filter_test.dart` holds the file to a
  log in memory over 12 000 lines of random escapes, controls and tabs.
- **Search.** `nextMatch`/`previousMatch` start at the window as a log in
  memory does (the current match, else the window's first or last line), and
  go over the lines shown by block: one read of a block, its lines tested
  (bytes or decoded), the first hit in the direction taken, round the end.
  They look through `FileLineStore.searchSlice` bytes (2 MiB) before they
  give control back, then go on a chunk a turn; over that the call returns
  true, the view moves when a line is found, and a new query, search, filter
  or reset ends it. A search that finds nothing over more than the 2 MiB
  ends without telling: there is no signal, and the call has said true.
- **Growth and reset.** The last line tested with no line feed is dropped
  from the list when the file grows (and tested again when whole); a reset
  clears the list and starts the scan over. A view whose line was only
  partly written is drawn again (slice 3's review).

**Measured** (s1, AOT, `taskset` on 14 cores, page cache warm; a 6 GiB file
of 59,281,768 lines of about 108 bytes, 1 line in 100 `ERROR`, 1 in 50,000
with `needle`, and a 2 GiB one of 18.2 M lines with an SGR around the level
of every line; files deleted after; `probe/measure_filter.dart`, not kept):

| what | result |
| --- | --- |
| filter `needle`, bytes, 6 GiB, 1186 lines shown | 14.5 s (424 MiB/s), first slice at once (0.8 ms), longest gap between two turns 0.9 ms, VmHWM 21 MiB |
| filter `ERROR`, bytes, 592,280 lines shown (2.4 MB of list) | 14.4 s, gap 1.8 ms, VmHWM 29 MiB |
| filter `service`, bytes, every line (59.3 M, 237 MB of list) | 15.9 s, gap 17 ms (a 64 KiB chunk and the GC), VmHWM 256 MiB |
| the same on the colored 2 GiB file (SGR skipped inside the bytes) | `needle` 5.0 s, `ERROR` 4.7 s (410 MiB/s), as the plain file |
| `where` (decoding, every line), 6 GiB | 134 s (46 MiB/s), gap 7.5 ms, VmHWM 29 MiB |
| `level` with a `levelOf` (decoding), colored 2 GiB, 182,495 shown | 58.9 s (35 MiB/s), gap 9.3 ms, VmHWM 29 MiB |
| search forward for a query that is at 90 % of 6 GiB | 15.0 s to the hit; 22 ms before it first gives control back (2 MiB, now 5 ms) |
| search back from the end for it | 1.7 s |
| search with a non-ASCII query (decoding), whole file | 134 s; first 8 MiB 173 ms (hence the 2 MiB first look) |
| search for nothing, bytes | 15.9 s |

The design's byte-level estimate (22 s warm for 6 GiB) is beaten (14.5 s),
and `levelOf`, not measured before, is a decode: 9 to 12 times the bytes' time.
