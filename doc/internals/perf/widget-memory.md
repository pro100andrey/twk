# What a screen costs in memory

Task `twk-memory-survey`. The core's frame buffers are small (16 bytes a
cell, 96 KB at 120 x 50: the surface's cells and styles and the
presenter's front copy of both). What an app keeps is its widget, element
and render-object trees, which this page measures: per widget kind, per
class, per page of the gallery and for the chat example, with where the
bytes are and a ranked list of cuts. Nothing in `packages/` was changed.

Conditions unless said otherwise: Dart 3.13.5, linux x64, s1 (an AMD Ryzen
7 8745HS), 120 x 50 cells, JIT under `dart run` for the heap by class (the
VM service is not in an AOT executable), AOT (`dart compile exe`) for the
process's resident set. An object's size is the VM's and the same in both:
a slot is 8 bytes (no pointer compression), an object has a 16-byte
header. Run on the tree at `HEAD` of this branch (the uncommitted work of
the other agents is not in it).

## How it is measured

`tool/alloc/bin/alloc_memory.dart` (rerunnable; `lib/memory.dart` is its
class arithmetic, tested in `tool/alloc/test/memory_test.dart`). The heap
by class is the VM's allocation profile after a full collection
(`getAllocationProfile` with `gc`), read from the profiler isolate
(`Profiler.liveAll`); a screen's cost is the heap after it is mounted and
pumped, less the heap just before: bytes and objects by class, the
program's classes apart from the VM's own (code, inline caches, type
objects: the JIT's, not the program's). The tree is counted by walking the
elements from the root (`copies:` and the gallery) and the render objects
from the pipeline's root.

```bash
dart run tool/alloc/bin/alloc_memory.dart                      # lists targets
dart run tool/alloc/bin/alloc_memory.dart copies:button        # a widget kind
dart run tool/alloc/bin/alloc_memory.dart --json=g.json 'gallery:*'
dart run tool/alloc/bin/alloc_memory.dart text:cjk chat scenario:table-100k
dart run tool/alloc/bin/alloc_memory.dart --trace=_Map gallery:layout/padding
dart compile exe tool/alloc/bin/alloc_memory.dart -o mem
./mem --rss-only --copies=10000 copies:text                    # AOT, RSS
dart run tool/alloc/bin/alloc.dart --size=120x50 --only=chat-typing,...
```

Three devices make the figures mean something:

- **A first screen is not any screen's.** The first Text of a process makes
  lazy tables and caches (in the JIT, also thousands of `_List` of the
  loader: 1.4 MB at 19 000 objects, none of them the program's, since the
  allocation trace of the same mount shows 2 800 lists allocated). So each
  run mounts and stops a screen of one Text first (`--cold` turns it off),
  and a Unicode table is measured by itself (`text:` targets).
- **Per widget kind: N rows against none.** `copies:KIND` mounts a scroll
  view with `--copies` rows (1000) of KIND in a column, all of them built
  and laid out, and the same with no rows; the difference over N is what
  one row costs, retained, with everything it owns, by class. The one
  Text in each row is in the figures, so a kind's own cost is its row less
  the `text` row.
- **Rows are retained, not garbage.** The heap is read after a full
  collection, so what is counted is live: the widget (kept by its
  element), the element, the render object, the parent data, the state and
  what each owns.

The per-frame side (what a frame or a key allocates and throws away) is
`tool/alloc/bin/alloc.dart`, with three new scenarios of twk_rich's chat
example (`tool/alloc/scenarios/chat.dart`): `chat-idle`, `chat-typing`,
`chat-stream`. The chat runs fullscreen there, where it runs inline: its
`Static` history is then in the tree, which in real use is in the
terminal's scrollback.

## What an app is, before any widget

At 120 x 50, JIT, after the first screen has been made: a screen of one
Text is **298 KB** of heap (+104 KB of the VM's code and caches). Of it:
`_Uint32List` 98 KB (the surface's cells and styles and the presenter's
copies: 4 x 24 KB), `_List` 77 KB, `_OneByteString` 52 KB, `_Int32List`
18 KB (row hashes and the rest), `_Record` 11 KB. The tree is 11 elements
(RootWidget, the view, the brightness, focus scope, mouse scope ...) and 2
render objects. Under AOT the process of a trivial Dart program is 8 MB
(`VmRSS`); a twk app that mounts one Text is 12.6 to 13.1 MB, of which the
mount is 1.3 MB; the chat example 13.4 MB (+1.5 MB). The 4 to 5 MB between
are the code of the framework paged in.

What the first characters of a script make, once per process (a `text:`
target against the same with ASCII only, heap):

| first text of | heap |
|---|---|
| ASCII | 0 |
| Cyrillic | +20 KB |
| combining marks | +50 KB |
| CJK | +163 KB (a 145 KB `_Uint8List`) |
| emoji, ZWJ sequences, flags | +230 KB (a 146 KB `_Uint8List`) |

## Per widget kind

One row of the kind, retained, JIT (`copies:KIND`, 1000 rows, the Text
included; ten thousand rows gave 2.9, 3.4 and 15.1 KB for text, padded and
button: the same within 15 %). The last column is the process's RSS growth
a row in an AOT executable with 10 000 rows (`--rss-only`): it carries
the collector's slack and the peak of the mount, so it is above the heap
and not exact (it is twice the heap for padded, row, box, chip: not
explained, the heap figure is the one to cut by).

| row | elements | render objects | retained | RSS, AOT |
|---|---|---|---|---|
| `Text` | 1 | 1 | 2 506 B | 3.0 KB |
| `Padding(Text)` | 2 | 2 | 3 527 B | 6.7 KB |
| `Row(Text, Text)` | 3 | 3 | 6 719 B | 7.4 KB |
| `Container(color, padding, Text)` | 4 | 3 | 4 254 B | 7.5 KB |
| `Chip` | 3 | 1 | 3 498 B | 6.8 KB |
| `ListTile` | 9 | 4 | 7 791 B | 10.7 KB |
| `Checkbox` | 15 | 4 | 12 669 B | 13.8 KB |
| `Button` | 19 | 7 | 15 628 B | 17.2 KB |
| `TextField` | 24 | 5 | 19 130 B | 21.4 KB |

What one wrapper adds to the Text it wraps (2 506 B):

| around the Text | adds | of it |
|---|---|---|
| `Semantics` | 614 B | StatelessElement 144, widget 96, dependency record |
| `InheritedWidget` | 615 B | InheritedElement 144, its map of inherited (a copy of the parent's), its set of dependents |
| `Builder` that reads `Theme.of` | 840 B | StatelessElement 144, `_Dependencies` 32 + list |
| `StatefulWidget` | 608 B | StatefulElement 176, State 48, widget |
| `Padding` | 1 021 B | RenderPadding 304, element 128, constraints, its list |
| `MouseRegion` | 1 025 B | RenderMouseRegion 368, element 128 |
| `Listener` | 1 029 B | RenderListener 400, element 128 |
| `Focus` | 1 799 B | 3 elements, FocusNode 160, `_FocusState` 64, StatefulElement 176, an InheritedElement, `_FocusMarker`, 6 lists |
| `GestureDetector` | 2 605 B | RenderListener 400 and RenderMouseRegion 368, 3 more elements, a state, closures |

A `Button` is: 2 `Focus` + 3 `Listener` + 2 `MouseRegion` + `Pressable` +
`GestureDetector` + `HandOver` + `KeyBindings` + `Semantics` + the face
(`Box`, a decorated box, `Text`): 19 elements, 7 render objects, of which
the Text 2.5 KB and the control around it 13 KB. A `Checkbox` is the
same wrappers with 15 elements; a `TextField`, 24 elements with
`Actions`, `Shortcuts`, `HintedKeys`, `FieldMouse`, `InputListener`.

Shallow sizes of the classes (bytes, one instance; the render objects
carry the base `RenderObject` of about 280):

| class | B | class | B |
|---|---|---|---|
| `TextPainter` | 1 264 | `StatefulElement` | 176 |
| `RenderParagraph` | 480 | `ChildListElement`, `StatelessElement`, `InheritedElement` | 144 |
| `_RenderTextField` | 464 | `LeafRenderObjectElement`, `OneChildElement` | 128 |
| `RenderDecoratedBox` | 448 | `FocusNode` | 160 |
| `RenderListener` | 400 | `_KeyBindingsState`, `_ShortcutsState` | 208 |
| `RenderFlex` | 384 | `Text`, `Row`, `Column`, `MouseRegion`, `Listener` | 80 |
| `RenderMouseRegion` | 368 | `Focus`, `Container`, `Semantics`, `ListTile` | 96 |
| `RenderPadding` | 304 | `FlexParentData` | 64 |
| `_RenderColoredBox` | 320 | `_Dependencies`, `_GrowableList`, `Padding` | 32 |

A `Text` row (2 506 B): `TextPainter` 1 264 (50 %), `RenderParagraph` 480,
four `_Int32List` 251 (what its layout kept), four `_GrowableList` 128,
`LeafRenderObjectElement` 128, a `_Uint32List` of glyphs 87, `Text` 80,
`_Uint16List` 64, `FlexParentData` 64, constraints 48. The painter is a
class of about 130 fields, 1 264 B: 158 slots, before any array.

What a long list or log keeps: a `LogView` with 5 000 lines costs **99 B a
line** (the string 49, its `LogLine` 48): data is not what costs.
`ListView.builder` of 100 000 and `Table.source` of 100 000 keep what the
viewport builds (88 and 455 render objects at 120 x 50), not a row for
each item. Where a screen builds all its rows (a `Column` of `Text`), a row is
the table above: 10 000 rows are some 25 to 30 MB.

## The pages of the gallery and the chat

`gallery:*`, each page opened in the shell at 120 x 50 and measured against
the heap before it (155 pages, in one process). The gallery is a
development tool with a code pane and its own page state, so its totals
are larger than a screen of an app of the same widgets, and its split by
class shows that: the framework's own classes (elements, widgets, render
objects, states, parent data) are 8.4 % of what a page keeps, 73 % is
`_Uint32List` (hash indexes of maps and sets), `_List`, `_Record` and
strings.

| | pages | elements | render objects | heap |
|---|---|---|---|---|
| median | | 118 | 48 | 606 KB |
| mean | | | | 684 KB |
| smallest (`layout/padding`) | | 90 | 37 | 447 KB |
| the first (the shell and `text/text`) | | 108 | 44 | 2 904 KB |
| `rich/richviewport` | | 105 | 32 | 3 633 KB |
| `rich/markdownview` | | 135 | 47 | 2 143 KB |
| `images/image` | | 110 | 44 | 1 493 KB |
| `rich/diffview` | | 159 | 54 | 1 439 KB |
| `app/cli` | | 133 | 79 | 1 408 KB |
| `data/directorytree` | | 325 | 131 | 1 154 KB |
| `layout/dockarea` | | 303 | 126 | 1 056 KB |
| `scrolling/logview` | | 190 | 97 | 1 025 KB |

By class over the 154 pages after the first: `_Uint32List` 37 % (2 KB each,
19 494 of them), `_List` 21 %, `_Record` 8 %, `_OneByteString` 7 %,
`_Int32List` 3.7 %, `_Uint8List` 3 %, `TextPainter` 1.3 %,
`StatefulElement` 0.8 %. The `_Uint32List` are the index arrays of the
`LinkedHashMap`s and `LinkedHashSet`s: the allocation trace of a page
(`--trace=_Uint32List`, `_Map`, `_Set`) puts them in the gallery's own
models (`PageStore`, `Options`, the key layers), the style table's caches,
`BuildOwner`, and in `InheritedElement._updateInheritance`, one map copy
for each inherited element, and an eager `_Set` of dependents in each
`InheritedElement`'s constructor. 23 inherited elements are in a page.

The chat example (`chat`, fullscreen here): 62 elements of 44 widget
types, 18 render objects, **511 KB** of heap (`scenario:chat-idle`, run
after the code of twk_rich was loaded: the same screen run first in a
JIT process measured 2.3 MB, 1.6 MB of it the loader's lists for the code
it runs first, as in the first device above), 1.5 MB of RSS under AOT. Less
the 298 KB of an app, that is 3.4 KB an element all in, with its render
object, state, styles and caches (shallow: element 152, widget 52).

## What a frame allocates (garbage, not retained)

`alloc.dart --size=120x50`, JIT, B and objects a frame:

| scenario | B | objects | largest |
|---|---|---|---|
| `app-idle` (50 texts, nothing changes) | 55 | 1.2 | a `ListIterator` of the tool |
| `chat-idle` | 10 | 0.1 | |
| `hidden-tab` | 5 | 0.1 | asserted quiet |
| `keys` (a key or a mouse event) | 57 | 0.9 | `KeyEvent` 19, `_List` 17 |
| `typing` (the core) | 174 | 3 | strings |
| `chat-typing` (a letter in the prompt) | 7 480 | 102 | `_List` 3 492 (25) |
| `field-in-dialog` (a keystroke) | 6 828 | 102 | `_List` 2 822 (25) |
| `chat-stream` (an answer streaming) | 26 950 | 435 | `_List` 5 711 (61), `_Uint32List` 1 651 |
| `listview-scroll` (100 000 items, a row a frame) | 7 316 | 94 | `TextPainter` 1 245, `RenderParagraph` 473 |
| `selection-list` (1 000 items, a move) | 15 495 | 222 | `_List` 2 098 (30) |
| `log-append` (2 000 lines, one added) | 15 846 | 201 | `TextPainter` 2 528 (2), `RenderParagraph` 960 |
| `table-100k` (a move) | 18 295 | 265 | `_List` 2 746 (46), `TextPainter` 2 187 |
| `textarea-10k` (a key) | 14 202 | 125 | `_TwoByteString` 4 529, `_List` 3 209 |
| `markdown-stream` (a piece) | 67 723 | 1 377 | `_List` 14 223 (250), `_Record` 8 945 |

An idle app allocates nothing. The scrolling rows of lists allocate the
row, by class the same table as above: a scrolled row of Text is the
`TextPainter` and the `RenderParagraph` (1.7 KB of its 7.3 KB), so cutting
the row cuts the garbage in the same proportion. A keystroke in a field
is 6.8 KB, 100 objects; the allocation trace puts the closures, contexts
and `_SuspendState`s in `HeadlessTerminal.flush` and the future machinery
of the tool (a terminal of a real run has its own), but two `_SuspendState`
a key in `AppBinding._sendToFocus` and `FocusManager.keyPath`, which are
`sync*` generators. `chat-stream` reports no frame written (its `fr/unit`
column is 0.00 although the heap grows as it streams, and the
`alloc_memory` run of the same scenario counts 62): the unit is a frame
all the same; the discrepancy is not investigated.

## Candidate cuts, ranked

Each saving is of the rows above, so of a screen in proportion to its
widgets; "per Text" is of the 2 506 B. The costs are the work and its
risk; none is done. Check each with `alloc_memory` before and after, with
`bench` where the frame path moves.

1. **Controls built of fewer wrappers** (`Pressable`, `Focus`, `Listener`,
   `MouseRegion`, `GestureDetector`, `HandOver`, `KeyBindings`).
   `Button` is 19 elements and 7 render objects, `Checkbox` 15 and 4,
   `TextField` 24 and 5, `ListTile` 9 and 4; the wrappers are 13 of the
   Button's 15.6 KB. Two parts: one render object for what `Listener` +
   `MouseRegion` + `GestureDetector` do, 3 render objects and 4 elements
   fewer, about 2 KB a control; one `Focus` where a control has two (a
   `Focus` is 1.8 KB), about 1.8 KB. Estimate: Button and Checkbox 15.6 and
   12.7 KB to 8 to 9 KB (about 45 %), TextField 19 to 12 KB; a form of 50
   controls saves 0.3 to 0.4 MB of ~0.8. Cost: large. Public widgets stay;
   internals (`Pressable`, `HandOver`, the hit-test and hover paths, the
   semantics) are rewritten, with the widget tests as the net.
   Done in two parts (`alloc_memory copies:KIND`, s1, retained per row, the
   floor of a row of nothing taken off); the first part's own figures
   (14 061 to 11 174 B for a `Button`) are of another subtraction, so the
   table starts from the second part's:

   | | after part 1 | the layers of keys | part 2 | part 3 |
   |---|---|---|---|---|
   | `Button` | 10 123 B, 12 elements, 4 render objects | 8 745 | 7 165 B, 7 elements, 3 | 6 899 B, 6, 3 |
   | `Checkbox` | 8 186 B, 9 elements | 6 758 | 6 880 B, 8 | 5 894 B, 5, 2 |
   | `Switch` | | | 8 491 B, 9 | 7 550 B, 6, 2 |
   | tappable `ListTile` | | | 10 271 B, 15, 6 | 9 131 B, 12, 5 |
   | `TextField` | 13 450 B, 17 elements | 9 301 | 9 083 B, 12 | |

   Part 1: one render object (`RenderPointer`) for a press, a hover and a
   hand, and a control as its own focus node and layer node. Part 2: the
   largest single step was not a wrapper but the layer of keys, which kept nine lists, maps and
   sets of its own and parsed `enter` and `space` anew in each of 1 000
   buttons: the parsed keys of a name are shared (a bounded cache by name
   and leader), what a layer keeps is a list of its size or the one empty
   list, and up to six bindings are searched in their list, not a map; that
   and `HintedKeys` as one layer (it was `Actions` + `Shortcuts` + intents
   and an action, three elements, in each scroll view and twice in each
   field) took the `TextField` from 13.4 to 9.3 KB before a `Button` was
   touched. Then a `Button` is its own `Pressable`, chip and semantics node
   (`PressableState`, `ChipPress`, `SemanticsSource`), its control's focus
   marker is left out (the layer below takes its node explicitly), and a
   `TextField`'s text is rebuilt by its mouse's element, not a
   `ListenableBuilder`'s. Left: `Checkbox` and the other `Pressable`
   controls still build a `Semantics` and a `Pressable` of their own, a
   `TextField`'s `Focus` and `FieldMouse` and its `Semantics` (the label of
   a decoration is outside the node, so the state cannot be it) stay, and
   so do `InputListener` (in `app_binding.dart`) and a `Box` over its
   `_DecoratedBox` (two elements for one render object).
   Part 3 (part 2's baseline remeasured at 3d06977b: `Button` 7 124 B,
   `Checkbox` 6 869, `Switch` 8 491, tappable `ListTile` 10 271, `ListTile`
   6 021): `Checkbox` and `Switch` are stateful widgets whose state is a
   `PressableState` and a `SemanticsSource`, with no `_Toggle`, `Semantics`
   or `Pressable` between them and their text (9 to 6 elements for a
   `Switch`, whose `TweenAnimationBuilder` stays); a tappable `ListTile` is
   a stateless widget that builds a `_TappableTile` of the same kind, which
   hears the mouse (hover) while disabled too through
   `PressableState.faceHearsDisabled`, with no `MouseRegion`; a `ListTile`
   without `onTap` is no longer stateful (6 021 to 5 800 B). The widgets of
   the package that know their box build `paintedBox`, the `_DecoratedBox`
   itself, not a `Box` over it (an element and a widget less in each
   of a `Button`'s chip, a tile's row, a status bar); `Box` keeps its own
   two elements, as the bar of its `scrollbar` is a widget around its
   decorated box. `TickerProviderStateMixin` makes its `MuteGroup` at the
   first ticker: a `Button` that is never pressed keeps none. Not done:
   `RadioGroup`, `Slider`, `SegmentedButton`, `ValueStepper`, `ChipGroup`
   and the others are each one `Semantics` and one `Pressable` for a group,
   not for each item.
2. **`TextPainter` without its cold fields.** 1 264 B shallow, 128 fields:
   the bidi, edit, selection, ellipsis, overlay, interning, damage and
   look-up state (about 50 fields, 400 B) is used by few texts; a side
   object made on first use, and the two empty growable lists
   (`_orderedBuffer`, `_overlayDirty`, 64 B) made lazily. Estimate: 450 to
   500 B a Text (18 to 20 % of a Text row; also of every control, each has
   its text; and 0.5 KB of the 7.3 KB a scrolled row garbage). Cost:
   medium, mechanical but over a class of 6 000 lines; bench for the
   cold-field paths that turn out not to be cold.
3. **A single-line, single-span fast path in the painter's layout.**
   After layout a Text keeps four `_Int32List` (251 B), a `_Uint16List`
   (64) and a glyph list (87) for what for one line is a start, an end and
   a width; with fields for that case instead, 250 to 350 B a Text, and
   fewer allocations on every scrolled row (the garbage above). Cost:
   medium to large, a second code path in the painter; its tests must run
   both. Not independent of 2.
   Measured (commit 521f071e), and not as estimated: fields for one line
   would shrink nothing, since an `Int32List` element is 4 B and a field 8 B.
   What it did was size the arrays exactly for the one line most texts are:
   `Int32List` 251 to 187 B, 64 B a Text, not 250 to 350.
4. **`InheritedElement`: no map copy for each, no eager dependents set.**
   Done. Each inherited element copied its parent's map of inherited
   elements (`_updateInheritance`) and made a `_Set` of dependents: 615 B at
   the depth of the rows above (7 inherited ancestors), more as the tree
   deepens (the gallery has 23 in a page; `Focus` makes one for each). Now
   an `Element` keeps the nearest inherited element at or above it
   (`_inherited`), which an element without an inherited widget of its own
   shares with its parent; an `InheritedElement` links to the next one out
   (`_outer`) and keeps its widget's type (`_type`, 16 B more than before),
   and a lookup walks that chain comparing types by identity; the
   dependents set is made at the first dependent. Measured (`alloc_memory`,
   s1, retained per row): Checkbox 11 784 to 11 098 B, Button 14 058 to
   13 364 B (an `InheritedElement` 144 to 160 B shallow): about 343 B for each of a control's two inherited
   elements, 0.69 KB a control (the estimate was 300 to 500 B, 0.6 to
   1 KB). Gallery
   pages (all 155, one run each, same machine): 9.8 KB less a page, 1.4 %
   of ~690 KB. The lookup is not slower where it matters, and faster
   where it was a hash of the type: probes of a context under 3, 10 and 23
   inherited ancestors (`getInheritedWidgetOfExactType` and
   `dependOnInheritedWidgetOfExactType` of the nearest, the outermost and a
   missing type, instructions per call with a closure around it): nearest
   261 to 122, outermost 262 to 138-208, `dependOn` 308-505 to 182-213; the
   one slower is a type not found at all under 23 (162 to 293), which
   walks the whole chain. The frame benchmark: no more bytes, no more
   instructions:u, none slower (instructions:u within 0.1 % in every scenario). Tests: the
   dependents told exactly as before (`inherited_test`, `dependency_keep_test`),
   and a subtree that is an inherited widget moved by a `GlobalKey`
   (`reparent_test`: those below it find the inherited widgets of the new
   place beyond it, and are told of their changes only; a stale `_outer`
   fails it).
5. **`RenderObject`'s base from 280 to about 150 bytes.** It has 33
   fields: ten flags as separate `bool` (8 B each), the sizes, `_error`
   and `_errorShown`, `_keepers` with its cap and `_listedIn`, four
   `_u*` fields of the paint cache. The flags as one int and the rarely
   used ones in a side object made when needed: about 120 to 130 B a
   render object, 4 to 5 % of the rows above (Button: 7 render objects,
   0.9 KB). Cost: medium; the flags are read in hot paths (layout, paint),
   so `bench` decides.
6. **Release a text's layout when it is not painted** (a built row that
   is scrolled off, in a non-virtual `Column`): the arrays of 3 give about
   0.35 KB of the 2.5 KB and are made again on the next paint. Cost: large
   and risky (when is it "not painted": the keep-paint machinery of the
   render tree), small gain for the virtual lists, which do not keep the
   rows. Only if non-virtual long screens matter.
7. **`sync*` in input dispatch** (`AppBinding._sendToFocus`,
   `FocusManager.keyPath`): two `_SuspendState` (about 430 B) per key, for
   loops instead. Saves 0.4 KB of 6.8 KB a keystroke. Cost: small.
   Done: a reused `KeyWalk` cursor (`FocusManager.beginKeyWalk`); field-in-dialog
   6 860 to 6 410 B a key, textarea-10k 14 077 to 13 653 B, `_SuspendState`
   4.0 to 2.0 objects (the rest is the tool's own).
8. **Unicode tables as ranges.** A 145 KB table is made for CJK and another
   for emoji, once per process (163 and 230 KB): a table of the ranges
   with another value than the default would be some 10 KB and make
   faster. Saves 150 to 200 KB of a process that shows wide characters,
   none for ASCII. Cost: small to medium; the tables are the correctness
   of the width.
   Done, differently: not sorted ranges (a binary search on every
   character) but a table of two stages made from the ranges on first use:
   a direct byte for each code point below U+4000 (Latin to the Indic
   scripts, punctuation, arrows, box drawing, blocks, Braille: what a UI
   draws), then a block number for each 128 code points to U+20000 and the
   distinct blocks (some 20 KB), the ranges above U+20000 as before. The
   width, segmentation and bidi class tables each: 128 KB to some 35 KB.
   `alloc_memory --cold text:ascii` `_Uint8List` 275.8 to 50.1 KB (the
   first stage alone: the block lists are made only where a code point of
   U+4000 or above is read), `text:cjk` and `text:emoji` 403.8 to 115.2 KB.
   `widthTableDirect` and
   `segmentationTableDirect`, which the emulator indexes, are still
   128 KB each, made when asked for (the emulator's cost, not the
   core's).
   First cut of it cost instructions:u of the frame benchmark +0.4 to
   +1.7 % in the scenarios that draw non-ASCII below U+3000 (dash-one,
   typing) and +2.4 % in mixed-visual (2589fb6b). Cause, from `perf
   annotate` of `TextPainter._scan` before and after: for a code unit the
   flat table's `cp < directLimit` test was folded away by range analysis,
   so a lookup was the bounds check alone, with the table and its length
   kept in registers across the cluster's two reads; the two-stage lookup
   added a compare that nothing folds and, with the `_lookupHigh` call it
   could reach, spills and reloads; the bounds check stayed beside it
   (the compiler cannot see that `cp < low.length` bounds a `cp` it does
   not know is not negative). Fixed by making the first stage a list of
   its own (the block lists are made on first use, apart), read after one
   mask test (`cp & ~0x3FFF == 0`: from 0 to U+3FFF, a negative `cp`
   too) through an unchecked read (`_byte`, `vm:unsafe:no-bounds-checks`,
   its guarantee written on it, a negative code point a `RangeError` held
   by a test), the second stage likewise after `cp & ~0x1FFFF == 0`; the
   range at U+4000 (not U+3000) because a mask tests a power of two.
   Tried first, no gain: the test for the direct part before the one for
   U+20000 (+1.3 to 2.1 %), `cp >= 0 && cp < low.length` (worse), the
   second stage in a function of its own. Frame benchmark against
   b2c29665 (before the tables), every scenario: instructions:u
   x0.964 to x1.005 (mixed-visual x1.005, log-line x0.979, dash-one
   x0.991, typing x0.964), bytes the same; against 2589fb6b x0.958 to
   x1.000 (mixed-visual x0.981).
9. **`Element`'s flags** (`_dirty`, `_inDirtyList`, `_lifecycle`,
   `_hadDependencies` and `_depth`) in one int: estimated about 24 B an
   element, under 1 %. Done, in `_bits` behind the same private accessors:
   an element is 32 B smaller (150 to 120 B shallow on average over a
   row), Button 13 364 to 12 757 B, Checkbox 11 098 to 10 539 B (4.5 and
   5 %, more than estimated: a bool is a word, five fields were 40 B).
   Instructions a pump of 1 001 elements: mounting 843 663 to 821 209
   (-2.7 %), rebuilding all 702 352 to 707 785 (+0.8 %); the frame
   benchmark's instructions:u unchanged in every scenario.
Not a cut: the surface and the presenter's copy (16 B a cell, 96 KB at 120
x 50, 192 KB at 200 x 60: one screen per app, against 2.5 MB for a
thousand texts); packing a cell in one word does not change the bytes.
`LogView`, `ListView.builder` and `Table.source` keep the viewport, and a
log line is 99 B.

Order by what a typical control-dense screen gains: 1, then 2 and 4, then
3 and 5; 7 and 8 for the small wins that cost little.

## Checks

`tool/alloc` analyzes clean (`dart analyze tool/alloc`); `dart test
tool/alloc/test` passes, 4 new tests in `memory_test.dart` for the class
arithmetic (`growth`, `bytesOf`, `groupBytes`, `bare`; the first run of the
growth test failed on a wrong expected order, the test's fault, not a
probe of a code change). The figures above are from
`~/twk-dn/twk-memory-survey` on s1, `taskset -c 15`.
