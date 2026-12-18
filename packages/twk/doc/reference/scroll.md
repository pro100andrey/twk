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
`LogController.file(path)` for a file read by windows, [below](#logcontrollerfile))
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

## `LogController.file`

A `LogView` over a file of any size, with no `maxLines` bound and no
pseudo-terminal running `less`. [example/pager.dart](../../example/pager.dart)
is a pager built on it (open, follow, filter, search, level), its test
`test/example/pager_test.dart`.

```dart
final log = LogController.file('server.log');
final view = LogView(controller: log, showTime: false, wrap: false);
```

**Opening.** `LogController.file(path, {level: LogLevel.info, tabWidth: 8,
levelOf, poll: 1 s})` opens the file now (a `FileSystemException` where it
cannot; not on the web, an `UnsupportedError`). `LogController.fromSource(
source, ...)` takes any `LogFileSource`, the port a source of one's own
implements (`length`, `peekInto`, `fetchInto`, `changes`, `close`; a browser
`Blob` fits through `fetchInto`); `dispose` closes it. The view is usable at
once, at line 0: the file is read by windows, as the view asks for lines, and
its lines are counted in the background (`length` and the scrollbar grow,
`scanProgress` goes from 0 to 1, and the view shows `scanning 42 %` at its
bottom right until the first count reaches the end). The lines are the file's
own: `LogLine.number` is the index in the file from 0, for good; `time` is
null; the text is UTF-8 (malformed bytes U+FFFD), tabs to `tabWidth`, the
colors the file's SGR and OSC 8 sequences give wherever the window is (a color
set and not reset runs on to the lines after it); every line is at `level`, or
at what `levelOf` says from its spans. A vertical tab and a form feed are
spaces. `add`, `addSpans`, `addAll`, `addOutput`, `followFile`, `clear` and
`maxLines` throw a `StateError`.

**What follows.** End and `follow()` go to the last line counted and follow the
count to the end of the file, as `G` waits for the count in `less`; the view
opens at the start, not following. A file that is written to is followed: a
look every `poll` and at each event of its directory's watch finds it grown
(the lines appended are counted, a last line with no line feed shows as it is
and is read again when whole) or shorter, or another file at the path (a
rotation), and then it is read again from its start, the lines shown dropped; a
view at the bottom stays there, one scrolled away stays on its line number
when it is still there. A name with no file is an empty log and the file made
again is read from its start. The look is a `Timer.periodic` of the zone the
file is opened in, so a fake clock moves it.

**Filter, level, search.** `filter`, `level`, `where`, `levelOf`,
`nextMatch` and `previousMatch` work over the whole file, as a scan in the
background that the view does not wait for: `shownLength` grows as it goes,
the lines found so far shown; a new filter ends the last scan; no filter shows
the lines as they are, with no list. A filter that is plain ASCII (with no
`where`, no `levelOf`) is read off the bytes, and matches the text as a log in
memory does, without the escape sequences between (`ab`, a color change and
`cd` contain `abcd`); a line whose text escapes change in other ways (a
carriage return that writes over, an erase, a control) is decoded for it. Any
other test decodes every line. `nextMatch` and `previousMatch` go from the
window over the lines shown, a few blocks at once, then in turns of the event
loop, the view moving when a line is found; a change of the filter, level or
`where` ends a search under way (its place was among other lines), and the
current match stays.

**Numbers** (s1, AOT, page cache warm; a 6 GiB file of 57.5 M lines, and 2 GiB
files with a color on each line):

| what | result |
| --- | --- |
| count the lines (no escapes / a color on every line) | 8.8 s, 698 MiB/s / 9.3 s, 220 MiB/s; cold disk 42.9 s |
| open: the first slice, in the constructor | 1.1 ms |
| a 60-line window at a random place | p50 0.67 ms, p99 2.5 ms |
| scroll by one line | p50 1 us, p99 3 us |
| longest stall of the UI isolate during a count or a byte filter | 0.9 to 2.7 ms (17 ms when every line matches) |
| filter on bytes (`needle`, `ERROR`), 6 GiB | 14.4 to 14.5 s, 424 MiB/s, VmHWM 21 to 29 MiB |
| the same on the colored 2 GiB file | 4.7 to 5.0 s, 410 MiB/s |
| filter matching every line (59.3 M) | 15.9 s, VmHWM 256 MiB |
| `where`, decoding every line, 6 GiB | 134 s, 46 MiB/s |
| `level` by `levelOf`, colored 2 GiB | 58.9 s, 35 MiB/s |
| search forward to a hit at 90 % / back from the end | 15.0 s / 1.7 s |

Memory is independent of the file but for 8 bytes per 256 lines (the index,
1.7 MiB at 57.5 M lines), 8 more per block for the color state, a cache of 64
decoded blocks (about 7 MiB), and 4 bytes per line shown (237 MB for a filter
that keeps all 59 M lines).

**Limits.**

- A search that ends with no match over more than its first 2 MiB has no
  signal: `nextMatch` has returned true while it goes on. The filter's
  `shownLength` and `scanProgress` say how far a scan is.
- A narrower filter rescans the file (its first results are as quick); a
  `where` or `levelOf` decodes every line, 9 to 12 times the bytes' time.
- The byte path does not fold U+212A (the Kelvin sign) to `k`, as a log in
  memory does.
- Not followed in the colors: an escape sequence cut by a line feed across a
  block start, and the 8-bit C1 forms. A block of 256 lines reads at most
  8 MiB, the lines past that blank.
- Lines are numbered from the start of the file, so End waits for the count (a
  reverse scan of the tail would need numbers from the end, which the list,
  the selection and the scrollbar do not take; the count is 8.8 s for 6 GiB).
- No `maxLines`, no times, no `add`: a log in memory is another controller.

**Design.** Ports and adapters, so that `LogView` still reads through
`LogController` only: the port `LogFileSource` (no `dart:io`; `openLogFile` in
`platform/io.dart` is its `RandomAccessFile` adapter, a stub on the web throws
`UnsupportedError`); the pure `LineIndex` (the offset of every 256th line start
and the style there); `FileLineStore` (the index, the block cache, the scans),
behind the same internal `LineStore` interface the log in memory has
(`MemoryLineStore`), which is why the view needed no second implementation. A
scan works in slices of at most 256 KiB a turn (a 4 MiB step stalled the
isolate 50 to 72 ms), and growth is decided by the `FollowMachine` that
`tailFile` uses, not `tailFile`, whose stream is unbounded and would buffer a
multi-GB file. Not read the window raw and decoded per frame: the decoding
`where` scan was 63 s warm for 6 GiB, the byte-level one 14.5 s.
