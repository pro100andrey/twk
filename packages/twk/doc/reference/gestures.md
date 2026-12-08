# twk reference: `gestures`

[The reference](README.md) · `lib/src/gestures/`, `test/gestures/`

The mouse by a hit test of the last frame.

## `Listener`

`Listener(onPointerDown:, onPointerUp:, onPointerHover:, onPointerMove:,
onScroll:, behavior:, child:)`
(`RenderListener`) gets a press, a release, motion with no button held and
with one, and the wheel, each a `PointerEvent`: its `kind`, the cell (`x`,
`y`) in the coordinates of the widget and on the screen (`screenX`,
`screenY`), the `button` (0 left, 1 middle, 2 right, 8 to 11 the side
buttons), the `modifiers` (`shift`, `alt`, `ctrl`) and what the wheel
scrolls (`scrollY`, `scrollX`). It is hit where its child is
(`HitTestBehavior.deferToChild`; anywhere in it when `opaque`). A press,
release, move or drag goes to every `Listener` hit there with a callback for
it, the deepest first; once a button is pressed, drags and releases go to
the `Listener`s the press was hit in, wherever the mouse goes, until the
last button is released; the wheel goes only to the deepest `Listener` hit
there with an `onScroll`, so of two scrolling views one inside the other
only the inner one scrolls; what no `Listener` takes goes to the
`InputListener`s.

## `MouseRegion`

`MouseRegion(onEnter:, onExit:, onHover:, cursor:, cursorAt:, cursorAsksMotion: true, behavior:, child:)`
(`RenderMouseRegion`) is told when the mouse comes in, moves inside with no
button held, and goes out, and while the mouse is in it the pointer has the
shape of its `cursor` (a `PointerShape`, the core's OSC 22,
[§1.7](../../../twk_core/doc/design/terminal.md)), or of
the nearest region around it with one (`cursorAt(x, y)` gives the shape at a cell of it, for a part only, and `cursorAsksMotion: false` has a `cursor` not ask for the terminal's motion), the terminal's own outside them all:
written as it changes, with the mouse or with a frame that moved a region,
only where the terminal is known to show it (the core's `pointerNamesFor`:
by CSS's names kitty 0.31 on, foot 1.12 on, Ghostty, Rio and Konsole 26.04
on; by the X cursor font's xterm patch 367 on and iTerm2 3.7 on; never VTE,
WezTerm, Windows Terminal, Alacritty or Terminal.app, nor inside tmux or GNU
screen; a plain `TERM=xterm-256color` with no other sign of the terminal
gets none, and the mouse's motion is then not asked for), and the terminal's own put back
when the app ends or hands the terminal over; it is hit anywhere in it
(`opaque`, hiding what it covers; `translucent` lets that be hit too), and a
region inside another is in both. The regions the mouse is in are kept
between events: those it left are told first, the deepest first, then those
it came into, the outermost first, then the hover; a frame that moves a
region under the mouse or away from it tells it so, and a region that leaves
the tree is not told. The terminal reports the mouse only while a `Listener`
or a `MouseRegion` with a callback, or with a `cursor` the terminal shows,
is mounted, from the frame that mounts the first to the one that unmounts
the last, as little as their callbacks need (the core's `MouseTracking`):
presses, releases and the wheel (mode 1000) for `onPointerDown`, `onPointerUp` and
`onScroll`, motion with a button held (1002) for `onPointerMove`, all motion (1003)
for `onPointerHover` and a `MouseRegion`; the mode is the terminal's, for the whole
app, not for an area: one `MouseRegion` with a callback or a shown `cursor`,
or a `Button`, has all motion reported everywhere, and
`ThemeData.pointerMode` is what keeps controls from asking
for it: `PointerMode.auto`, the default, asks for nothing, and only `PointerMode.on` makes controls ask; meanwhile the terminal's selection and wheel work in an app that
uses no mouse. In the inline mode the mouse stays the terminal's.

## `IgnorePointer`

`IgnorePointer(ignoring: true, child:)` lets the mouse through its subtree
to what is under it: nothing in it is hit, its `MouseRegion`s are left and
those under it entered at the end of the frame that turns it on, and a press
made before keeps the `Listener`s it was hit in until its release.

## `AbsorbPointer`

`AbsorbPointer(absorbing: true, child:)` stops the mouse there: it is hit
itself and nothing in it, so neither the subtree, nor what it covers, nor
the app's `InputListener`s get the presses, motion and wheel over it, nor
the drags and the release of a press it took; the `Listener`s around it are
hit as they would be (a scroll view around it still gets the wheel).

## `GestureDetector`

`GestureDetector(onTap:, onTapDown:, onTapUp:, onDoubleTap:, onLongPress:,
onLongPressEnd:, onPanStart:, onPanUpdate:, onPanEnd:, buttons: {0},
doubleTapInterval: 300 ms, longPressDuration: 500 ms, behavior:, child:)`, a
`Listener` underneath, tells the gestures of the presses of the `buttons` it
takes. A press is a drag once the mouse moves to another cell with the button
held (`DragStartDetails`, `DragUpdateDetails` and `DragEndDetails`, as
Flutter's, each with the `event`, the `localPosition` and `globalPosition` in
cells, a `CellOffset` (`dx`, `dy`) and, for an update, the `delta` since the
drag was told last: the start at the press, then each cell it moves to, the
end at the release); a long press once it is held for `longPressDuration`
with the mouse over the detector (`onLongPress`, a `VoidCallback`); else a tap
when it is released over it. A tap is told as it goes down by `onTapDown`
(`TapDownDetails`, the cell and `event`), and as it ends by `onTapUp`
(`TapUpDetails`: the cell, and `event.button`, which of the `buttons` tapped)
and then `onTap`, a `VoidCallback`. With an `onDoubleTap` (a `VoidCallback`) a
tap waits `doubleTapInterval` for the next press: a tap of the same button
then is a double tap, else `onTapUp` and `onTap` are told of the first before
any gesture that follows. Detectors one inside another compete for a press:
each gesture goes to the deepest that recognises it (a callback for it and,
for a tap or a long press, the mouse over it), and a press is one gesture; a
`Listener` around them is not in the competition and gets every press hit in
it. A `Box` without a background is hit on its border and its child only, so
the cells of its padding reach a detector around it with
`behavior: HitTestBehavior.opaque` alone. The intervals are timers of the
app's zone, which a test moves with `t.pump(duration)`; while it has a
callback the terminal reports presses and releases, and motion with a button
held for a long press or a drag.

## `SelectionArea`

`SelectionArea(child:, style:, copyOnRelease: true, copyKey:, clearKey:
'escape', trimTrailingBlanks: true, onCopy:, copyTransform:, controller:,
multiClickInterval: 300 ms)` lets the `Text`s below it be selected with the
left button, as in a terminal: a drag from one cell to another selects the
characters between them, those of both cells too, across the Texts in the
order of the tree (each one's text in order, whatever rows it wraps to); a
double click selects the word under the mouse (or the run of blanks), a
triple click the line between its Text's line breaks, and a drag after
either goes on by words or by lines; a click is the next of a double or
triple one in the same cell within `multiClickInterval` of the release
before it, and the first press of one clears the selection, as `clearKey`
does (with nothing selected the key passes on; null for none). A press or a
drag over no Text goes to the Text nearest it, by rows first; a press in a
`TextField` or a `TextArea` is the field's, clearing the selection here. A
render object of an app's own that mixes in `SelectableSurface` (a painted log, a
code view) is selected in as a Text is, in its place in the order of the
tree, the area walking the render tree to find it: whether it has anything to
select (`hasSelectableContent`, answered without building its text), where a
cell is (`hitTestSelection(x, y, into)`, written to a `SurfaceHitBuffer` the caller owns, by cluster, word or line, `anchorOf(hit, offset)` making the place a selection keeps of it; cells that are
not text, such as line numbers, are the empty range at the start of their
row, so they are left out), the selection the area tells it to paint
(`applySelection`, only its paint changes) and the text of a selection
written to a sink (`writeSelectedText`), never one string of all of it. Its
places are `SelectionAnchor`s of its own (`TextAnchor` for a surface of one
text), and `anchorAtOffset` and `offsetOfAnchor` map them to offsets into the
text it writes, which `SelectionAreaController` selects and reports by. A drag past the top or bottom of the nearest
vertical `Scrollable` around the Text or surface nearest the mouse,
inside the area or around it, scrolls it on every 50 ms while the mouse
stays there, by the rows it is past (3 at most), the selection going on to
what comes under the mouse, and past the left or right edge the nearest
horizontal one sideways by the columns, past a corner both; a surface
that scrolls itself does first (`scrollSelectionBy(rows, columns)`); where the view starts at the screen's first row or
column or ends at its last, that one counts as past it, as a terminal
window's edge does. What scrolls under the mouse while it stays (the wheel
turned with the button held) is selected on to as well. What is selected is
drawn in `style` merged onto the text's own (the theme's `selection` by
default), only the Texts whose part changed built again; it is copied on the
release that selected it (`copyOnRelease`) and by `copyKey` (bound as
`KeyBindings` binds a key: with nothing selected it passes on), as OSC 52
(`clipboardSequence`) to the binding's terminal, wrapped for tmux or GNU
screen when the app runs inside one (the core's design,
[§1.11](../../../twk_core/doc/design/components.md)), and `onCopy`
is told the text: the Texts joined by line breaks, with `trimTrailingBlanks`
the blanks before each line break left out, and at the end of the selection
those only blanks follow to the end of its line, as xterm, VTE, kitty,
Alacritty, WezTerm and tmux copy, and `copyTransform` making of that what is
copied (what it makes empty is not copied). While something is selected,
`copyKey` and `clearKey` are among a `KeyHintsBar`'s (`copy`, `clear`). A
`SelectionAreaController` given as `controller:` lets what is outside the
area (a view showing other text, a key bound wherever the focus is) read and
clear the selection: `hasSelection` (true while something selected is still
in the tree), its listeners told when that changes, `text`, what is selected
as it is copied, `clear()`, `selectAll()`, and `start` and `end`, where the
selection starts and ends, each a `SelectionPoint` (a record of the `object`,
the paragraph of a `Text` or the `SelectableSurface`, and the `offset` in the
text it copies in UTF-16 code units; null while nothing is selected), the first and the last of
what is selected in the order of the tree. `select(start, end)` selects from
one point to the other, the objects between them whole as a drag does,
whichever comes first in the order of the tree being the start, offsets past a
text its end, replacing what was selected and copying nothing; it returns
whether anything is selected, false where an object is none of the area's, is
not laid out yet (the frame that shows it comes first) or the two points are
one place. An app whose content changes carries the selection across it by
reading `start` and `end` before and calling `select` between the same places
of the objects it has after, once they are drawn. It gets every press
over it, as a `Listener` does, and the drags no `GestureDetector` inside it
takes; mounted, it has the terminal report presses and drags, so the
terminal's own selection does not work over the app; in the inline mode
nothing is selected.

```dart
final selection = SelectionAreaController();
// Before the content changes:
final (start, end) = (selection.start, selection.end);
// ... change it, and after the frame that draws it:
if (start != null && end != null) {
  selection.select(start, end);
}
```

`ExcludeSelection(child:)` leaves its child out of what the area above
selects and copies, its `Text`s and `SelectableSurface`s as if they were not there:
the line numbers of a listing, a gutter, a heading over a section. The mouse
still goes through it, a drag that starts or passes over it selecting the
Texts nearest the mouse outside it, by rows first. A `SelectionArea` inside it
selects in its own text, apart: a drag in it is its own, as in a
`GestureDetector`, and the area above has nothing selected by the press.

```dart
SelectionArea(
  child: Row(
    children: const [
      ExcludeSelection(child: Text('1\n2')),
      Text(' first\n second'),
    ],
  ),
)
```

## `Draggable<T>`

`Draggable<T>(data:, feedback:, child:, childWhenDragging:, onDragStarted:,
onDragCompleted:, onDragCanceled:, behavior:)` drags
its `data` with the left button once the mouse moves to another cell:
`feedback` follows the mouse in the `Overlay` above (without one its build
fails), placed where the child was at the press and moved as the mouse moved
since, as big as it likes, cut off at the overlay's edges and never hit, and
`childWhenDragging` shows in the child's place meanwhile. Released over a
target that accepts the data, `onDragCompleted` is told after the target got
it, elsewhere `onDragCanceled`. A drag is a gesture of the press as a
`GestureDetector`'s are: it takes the press from the detectors around it (no
tap at the release), and does not start where one inside it took the press
first as a drag or a long press. A drag whose release the terminal did not
report is canceled at the next press, or at motion with no button held; a
`Draggable` that leaves the tree while dragged ends the drag. Mounted, it
has the terminal report presses and releases, and motion with a button held
only while it is pressed. By `ThemeData.pointerMode`, where the terminal shows
the pointer's shape, the pointer is `grab` over the child, `grabbing` while it
is dragged and `noDrop` while the drag is over targets none of which accepts
it, as a `MouseRegion`'s `cursor` sets it, and the terminal reports all
motion.

## `DragTarget<T>`

`DragTarget<T>(builder:, onWillAcceptWithDetails:, onAcceptWithDetails:, onLeave:, onMove:,
behavior: translucent)` takes the data dropped on it: at each cell the drag
goes to, the targets there are asked, the deepest first, as the drag comes
over them, until one accepts it (its data is a `T` and `onWillAcceptWithDetails`, if
any, says yes); that one gets the drop (`onAcceptWithDetails` with `DragTargetDetails`,
the data and the event, at the release), those asked before it reject it,
those around it are not asked. A target asked is not asked again until the
drag leaves it (`onLeave`) and is told each cell the drag goes to over it
(`onMove`); `builder(context, candidate, rejected)` builds it again as a
drag comes over it and leaves, for a highlight. What its callbacks throw
ends the app, in the target. `test/gestures/drag_drop_test.dart` reorders
the rows of a `Column` by dragging them onto each other
