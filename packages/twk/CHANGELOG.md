# Changelog

## Unreleased

Breaking:

- `Sparkline` and `BarChart` are `StatelessWidget`s, no longer
  `LeafRenderObjectWidget`s (the render tree is the same while `onHover` is
  null): code that built them as render object widgets takes them as plain
  widgets.
- `package:twk/twk.dart` no longer exports `Clock`, `ClockElapsed` and
  `SystemClock`, which clashed with an app's own `Clock` (an
  `ambiguous_import`, worked around with `hide Clock, SystemClock`). They are
  in `package:twk/clock.dart`, and still in `package:twk_core/twk_core.dart`:
  code that names them adds `import 'package:twk/clock.dart';`.

Added:

- `SelectableComposite`, a `SelectableSurface` mixin for a surface with
  widgets inside it that it selects for itself: a `SelectionArea` does not
  walk its children (the `Text`s in them are not selected, no
  `ExcludeSelection` needed), and `visitSelectionScrollPositions` names the
  `ScrollPosition`s it scrolls by, so a drag past its edge scrolls them and
  the wheel during a drag is followed, with no `scrollSelectionBy` of its own.
- `Sparkline` and `BarChart` take `onHover`: it tells the data index
  (`Sparkline`) or the group and bar (`BarChart`, `({int group, int bar})`)
  under the mouse, and null when the mouse leaves. `RenderSparkline.indexAt`
  and `RenderBarChart.barAt` answer from the same placement `paint` uses.
- `Table` rows are selectable and copyable under a `SelectionArea`, each row's
  text padded to the column widths.
- `Table`, `TreeView` and `TreeTable` take `activateHint`: a `KeyHintsBar`
  shows it for Enter while `onActivated` is set and a row is selected.
- `KeyBindings` and `Shortcuts` take `help` and `comboHelp` (`ActiveKey.help`),
  a longer text per key that `showKeyHelp` lists in place of the hint, keys
  that share one help text in one row across families. A `KeyHintsBar` still
  shows the hints.
- `LogController.addOutput` and `followFile` take `levelOf`, which gives each
  line its level from its spans (after `map`), for the level filter and the
  colors; a blank line gets an empty list.
- `LogController.file(path)` and `LogController.fromSource(source)`: a
  `LogView` over a file of any size, read by windows and counted in the
  background (`scanProgress`, a scanning indicator), in the file's colors
  wherever the window is; `LogFileSource` is the port for sources of one's
  own (`changes` tells `LogFileChange.grown` and `.reset`) and `AnsiStream`
  takes `style:` to start output in a style. The file is followed: lines
  appended are counted, a file cut or rotated is read again from its start,
  a view at the bottom stays there (`LogController.file` takes `poll`). `filter`,
  `level`, `where`, `levelOf`, `nextMatch` and `previousMatch` work over the
  whole file as a background scan: a plain ASCII filter is read off the
  bytes and matches the text without its escape sequences (6 GiB in 14.5 s on
  an AOT build), the lines found usable while it runs. Lines are numbered
  from the start and End follows the count, as `G` does in `less`; limits
  are in the reference (`doc/reference/scroll.md`).
  `example/pager.dart` is a pager built on it.

Fixed:

- `LogController.file` on Windows no longer holds the file open between
  reads: a rename or a delete of the followed file (a log's rotation) failed
  with "used by another process" for as long as the controller lived. The file
  is opened for each read there, and a read finds the file the name holds
  then.
- The `pager` example's status line gives way in the middle of the path where
  the path is long, instead of wrapping and splitting "N of M lines".
- `ConfirmPromptView`, `TextPromptView` and `ChoicePromptView` (the
  interactive prompts of `Cli`) wrap a question or hint wider than the
  terminal, with the answer or field on the next row, instead of overflowing
  the row or cutting the question off; yes/no labels wider than the terminal
  are cut with `…`, and a text field keeps its caret and focus when a resize
  moves it between the two layouts.
- A toast with a message longer than the screen wraps inside the toast
  instead of overflowing its row by one column.
- `showToast`: the toasts' time starts when their layer is built, so an app
  that quits before the first frame after `showToast` leaves no timer
  pending, and a toast whose entry was removed before it was built no longer
  keeps the next one from showing.
- `KeyHintsBar` no longer fails an assertion in debug mode when a `Shortcuts`
  layer, or the focused node under one, is removed in the frame the bar
  rebuilds in.

## 0.4.0

Breaking:

- Selection: `SelectableSurface.hitTestSelection(x, y, SurfaceHitBuffer into,
  ...)` writes the hit into a caller-owned `SurfaceHitBuffer` and returns
  whether there was one (`SurfaceHit` is gone); `anchorOf(hit, offset)` makes
  the place of what a selection keeps; `WordRange` is `void Function(String,
  SurfaceHitBuffer)` and `selectionLineAt(text, offset, into)` sets the
  buffer's range instead of returning a record. A custom surface moves to
  these. `TextPainter.setSelection`/`clearSelection` (`selectionStart`,
  `selectionEnd`, `selectionPriority`) give a painter a selection slot
  composed like an overlay of its priority.

- `Selectable` (`selectableText`, `selectableRangeAt`, `scrollSelectionAcross`)
  is gone: a render object of an app's own that a `SelectionArea` selects in
  mixes in `SelectableSurface`, which says its places (`hitTestSelection`),
  takes the selection to paint (`applySelection`) and writes the selected text
  into a sink (`writeSelectedText`), never as one string of all of it; a
  drag over a child of the surface selects in the child;
  `scrollSelectionBy(rows, columns)` scrolls both ways. A surface whose
  places are not offsets into one text says how an offset maps to its places
  (`anchorAtOffset`, `offsetOfAnchor`), so that
  `SelectionAreaController.select` and `start`/`end` work on a `ListView`
  or a `LogView` too. `ListSelectionHost`, `ItemText`, `ItemTextBuilder`,
  `ItemSelection` and `ListView.selectionOf` are gone: `ListView(itemText:)`
  is a `String Function(int index)` (a row of the item to each line of the
  text), and the list draws the selection itself, over what its items
  painted, without building them again. `penOver` and `CountingSink` are
  exported by twk_core.

- `AppBinding.notify` takes a `DesktopNotification` (title, body, id,
  urgency, `whenUnfocused`, app name, icon) and returns its id, null on a
  backend that shows none; `onActivated` runs when the notification is
  clicked, where the terminal reports that (OSC 99: kitty, Konsole 24.12
  on, foot 1.18 on, the desktop's service over D-Bus), kept only for a
  notification that was shown where clicks are told.
  `AppBinding.closeNotification(id)` takes one down.
  `DesktopNotification`, `NotificationUrgency` and `NotificationActivated`
  are exported.

- The default theme is the terminal's own colors: without a `Theme`,
  `Theme.of` gives `ThemeData.terminalOf(context)` (`ThemeData.terminalOn`
  where the terminal told its background, `ThemeData.terminal` of its
  brightness where it did not), not `ThemeData.dark` or `ThemeData.light`
  by brightness. An app looks as the user's terminal does and keeps their
  color scheme; one that wants one look everywhere says so with
  `Theme(data: ThemeData.dark, ...)`, and `Theme.adaptive` keeps its
  meaning.
- `clock:` of `runApp`, `AppBinding` and `ProgressTracker` takes a `Clock`
  (twk.dart exports it), not a `Stopwatch`; `ProgressTracker.clock` is one.
  `AppBinding.startTimer`, `startPeriodic` and the timer of a frame callback
  start their timers on it. `CliClock` and `CliTerminal.clock`'s `stopwatch`
  and `run` are gone: `CliTerminal.clock` is a `Clock`, and `CliTerminal.run`
  is where the inline session's code runs.
- `LogView` wraps by default (`wrap: true`), a wrapped line's text in a
  column of its own right of its time and level: `wrap: false` keeps a line
  a row, cut off and scrolled across by Left and Right.
- `LogController.followFile`: `fromEnd` is `backlog`, the bytes before the
  end read too: `0` (the default) for `fromEnd: true`, `null` for
  `fromEnd: false`, and a number of bytes for the whole lines among the last
  of them, the line they begin within left out.
- The controllers of the widgets (`TabController`, `TreeController`,
  `TableController`, `SelectionController`, `SplitController`,
  `DockController`, `ExpansionController`, `CalendarController`,
  `DirectoryTreeController`, `ScaffoldController`, `StepperController`,
  `WindowController`, `PopupController`, `MenuController`,
  `TooltipController`, `CommandPaletteController`, `FilePickerController`,
  `LogController`, `SelectionAreaController`, `ScrollPosition`) join the
  `DisposalTracker`, so `testTwk` reports the ones a test made and did not
  dispose, now that it tracks by default (see twk_test).

Added:

- A hot restart in the app's process, for a tool over the VM service (the
  twk extension for VS Code): `ext.twk.teardown` ends the app as `quit`
  does, `runApp` then never returning, and
  `package:twk/src/platform/hot_restart.dart` runs its `main` again in a
  new isolate of the same group (new statics, the app's own
  `Platform.script`), the root isolate kept and the new app's end ending
  the process. Tens of milliseconds where a new process took a second or
  more.
- Shortcuts work on any keyboard layout where the terminal has the kitty
  keyboard protocol: a `KeyCombo` accepts a key with Ctrl, Alt or Super by
  the key it is on a US layout too (`KeyEvent.baseChar`), so `ctrl+c` fires
  on Ctrl and `с` of a Russian layout, and `KeyBindings` and `Shortcuts`
  match by it when what the key types is bound to nothing there. Plain
  typing keeps the layout's character. `KeyCombo.layoutOf`. The place is
  used only where the layout cannot type the key: on Dvorak, Colemak or
  AZERTY (a Latin letter or digit typed) what is typed counts, so Ctrl+C
  is never `ctrl+j`. The built-ins follow it (`KeyCombo.charFor`): Ctrl+C
  quits, Ctrl+Z suspends, the text fields' copy, cut, undo and caret keys,
  `NumberInput`, the prompts' Ctrl+C and Ctrl+D work on a Russian layout.
- `ThemeData.cursorColor` (null, the terminal's own, by default): the color
  of the terminal's cursor while a `TextField` or `TextArea` has the caret
  (`OSC 12`), for a terminal that paints a block cursor in the text color of
  the cell under it. `showCaret` takes `color`. `ThemeData.terminalOn(cursor:)`
  and `TerminalBrightness.cursor` carry the cursor color the terminal told,
  else its text color (Konsole answers OSC 10 but not 12), else null;
  `ThemeData.terminal` leaves it null. twk_test:
  `pumpWidget(foregroundRgb:, cursorRgb:)`.
- `ListView.builder` and `ListView.separated` take `itemText`: the text of
  each item for a `SelectionArea` above the list,
  which then selects across the items, those not built too, scrolls the list
  while a drag is past its edge and copies one line for each item, as it does
  in a `LogView`. The items' own `Text`s are left out of the area; the list
  draws what is selected over them.
- `SelectionAreaController.select(start, end)`, `selectAll()`, `start` and
  `end`: select between two places (`SelectionPoint`, a `RenderParagraph` or
  `SelectableSurface` and an offset in its text) or all the text from outside, and
  read where the selection is, so an app that changes its content (folds a
  file) carries the selection across it. As Flutter's `SelectionArea`, whose
  `selectAll` and `SelectableRegionState` serve the same ends.
- `ExcludeSelection`: a subtree a `SelectionArea` above it leaves out, its
  `Text`s and `SelectableSurface`s neither selected nor copied (line numbers, a
  gutter); a `SelectionArea` inside selects on its own. As Flutter's
  `SelectionContainer.disabled`.
- `ProgressTracker.of(context)`: a tracker on the app's clock
  (`AppBinding.of(context).twkApp.clock`), so a driven or fake clock moves
  its times; the constructor keeps the wall clock by default, for the `Cli`.
- `DrivenClock`, a `Clock` that moves only when told to (`advance`,
  `advanceTo`, `advanceToNext`): timers by due time, then by creation; those
  due now run by themselves; `pendingTimers`, `nextDue`, `describeTimers`,
  and a cap on the timers one move fires. It keeps a timer's creation stack
  for `describeTimers` only with `recordStacks: true` (twk_test's `FakeClock`
  and a driven app's clock do).
- `TWK_DRIVEN=<driver pid>[@<ISO-8601 start>]` in `runApp` and the `Cli`'s
  system terminal: where the process's parent is that pid, the app runs on a
  `DrivenClock` that only the driver moves (the binding and the app in a
  zone whose timers go to it; the terminal and what is I/O on real time).
  Ignored in product mode, refused without a VM service. A program the app
  starts is not driven. `CliTerminal.startTime`.
- Inspector and driver extensions; the inspector's version stays 1:
  `ext.twk.flags` `frameEvents` turns on the events `twk.frame` (after every
  frame, drawn or not; `stats` for a drawn one, from `TwkApp.stats`),
  `twk.input` (after a read of the terminal or an event), `twk.scheduled`
  (on a driven clock, when a timer is started or cancelled outside a move of
  the clock and outside input, a frame asked for among them) and `twk.log`
  (the records of `TwkApp.logs` as one event per turn of the event loop,
  `{version, records: [LogRecord.toJson]}`), with the bytes of input the app
  took in, the bytes it wrote, whether a frame is asked for, `quitting` and
  the clock's `nextDue`. `ext.twk.status` is the baseline a driver starts
  from. `ext.twk.clock` (`op`: `status`, `advance`, `advanceTo`, `next`;
  `by`, `to` in microseconds; `describe`) moves a driven clock, each timer's
  microtasks and a running frame awaited. `ext.twk.reassemble` answers
  `frame` and `frameDue`. `ext.twk.find` finds the elements an
  `ElementFinder` given as JSON names, with each one's id, type, key, whole
  text, rect and the cells shown (`ext.twk.layout` answers `shown` too).
  `ext.twk.hitTest` tells what a click at a cell reaches, by the real hit
  test and without calling anything or moving a hover: `takenBy`, the
  elements hit, the `Listener`s among them with the callbacks they have, and
  the `AbsorbPointer` that takes the press.
- `ElementFinder`, a finder as a value (`text`, `textContaining`,
  `textMatches`, `type`, `key`, `descendant`, `ancestor`, `first`, `last`,
  `at`) with `apply`, `evaluate`, `toJson` and `fromJson`, and `shown`
  (returning a `ShownRect`), the cells of a render object the screen shows
  (the inspector's outline and twk_test's `clickOn` use it).
- `editorCommand` is exported (it was hidden): the command that opens a file
  at a line, from `TWK_EDITOR`, `VISUAL` or `EDITOR`.
- `StartTimer` (what `AppClock.startTimer` and `ControllerHost(timerOf:)`
  give and take: a function that starts a `Timer` on the app's clock) and
  `UndisposedObject` (what `DisposalTracker.stop` returns: the `object` and
  the stack it was `createdAt`) are exported.
- `DebugAids.known`, every name `TWK_DEBUG` takes, for the tools that set it.
- `LogController.addOutput` and `followFile` take `map`, which gives each
  line's spans back, changed, or null to leave the line out; what it throws
  ends the source, its `done` completing with it.
- `LogController.where`, which lines are shown by a test of each, beside
  `level` and `filter`; set, the view stays on the lines it shows. A
  predicate that throws leaves the old one and the old `level` and `filter`.
- `showKeyHelp(extra:)`: what no binding in force tells, as pairs of what
  is done and what it does (`('right click', 'menu')`), listed after the
  keys.
- `Table(rowMenu:)`, the entries of a row's menu: a right click on a row
  selects it and opens the menu at the mouse, Shift+F10 the selected row's
  under it; with no row selected Shift+F10 goes on to the bindings above.
- `LogView`: `w` turns the wrapping over (`w wrap` in a `KeyHintsBar`).
- `ListController.jumpToIndex(rows:)`: the item at the top part way into
  it, `rows` of it above the window.
- `runApp(onError:)` and `AppBinding(onError:)`, an `ErrorReporter` told
  of every error the binding reports (build, layout, paint, an input
  handler, uncaught: `ErrorOrigin`) with the widget path where there is
  one, besides what happens to the error.
- `debugAssertsEnabled`, whether asserts are on; `AppBinding` logs one
  info line when a program runs with them off (in a debug run only).
- `DisposalTracker`, an opt-in debug record of the controllers and
  notifiers made and never disposed (`testTwk(trackDisposables: true)`
  reports them); `ValueNotifier`, `ScrollController`, `FocusNode` and
  `AnimationController` join it, and the widgets' controllers (see
  Breaking).
- `overflowIntended` on `Flex`, `Row`, `Column`, `Wrap` and `Grid`: a
  layout that cuts its children off on purpose shows no overflow marker
  and logs no warning.
- The debug aids' overflow marker: a hatch with the cells cut off, at the
  edge of a flex, wrap or grid whose children do not fit
  (`TWK_DEBUG=overflow`, Ctrl+G then `w`, `DebugAids.overflow`,
  `ext.twk.flags`), on while asserts are. `Cli.show` writes none over its
  output; the warning still goes to the console's log.
- `ControllerHost(mounted:)`, whether a host that is no `State` is still
  in the tree.

Changed:

- Controls are built of fewer wrappers: a `Pressable` (so a `Button`, a
  `Checkbox`, a `ListTile` that taps ...) is the node of the focus tree and the
  member of the taps itself, and a `GestureDetector`, a `Pressable` or a
  `TextField`'s mouse is one render object for its press, hover and hand where
  a `Listener`, a `MouseRegion` and a second `Listener` were three. A `Button`
  is 12 elements and 4 render objects instead of 19 and 7, 11.2 KB instead of
  14.1 KB (a `Checkbox` 9.2 KB instead of 11.6 KB). The widgets and their
  behaviour are the same; the path an error in a gesture callback names reads
  `GestureDetector → PointerTarget` where it read `GestureDetector → HandOver
  → MouseRegion`.

- Controls are built of fewer wrappers, second part: a `Button` is its own node
  of the focus tree, of the semantics and of the taps, and its chip's press,
  hover and flash are its own, so that no `Pressable`, `PressChip` or
  `Semantics` is between it and its text: 7 elements and 3 render objects
  instead of 12 and 4, 7.2 KB instead of 10.1 KB. A control's own focus
  marker is gone (the layer of its keys below it is the nearest node for what it
  shows), the key layers share the parsed keys of the names they bind (`enter`,
  `space`, `ctrl+c` are parsed once) and keep their lists at their size, and
  the layer a `TextField`, a `TextArea` and a scroll view put above their
  `Focus` to list their hinted keys is one element where an `Actions`, a
  `Shortcuts` and a state were three, and the `TextField`'s text is rebuilt by
  its mouse's element, not one of its own: a `TextField` is 12 elements instead
  of 17, 9.1 KB instead of 13.4 KB (a `Checkbox` 6.9 KB instead of 8.2 KB).
  The widgets and their behaviour are the same.

- Controls are built of fewer wrappers, third part: a `Checkbox` and a `Switch`
  are stateful widgets that are their own node of the focus tree, of the
  semantics and of the taps (no `_Toggle`, `Semantics` or `Pressable` between
  them and their text: 5 elements and 5.9 KB for a `Checkbox` instead of 8 and
  6.9 KB, a `Switch` 6 and 7.6 KB instead of 9 and 8.5 KB), a tappable
  `ListTile` is one node too (12 elements and 9.1 KB instead of 15 and 10.3
  KB; it hears the mouse while disabled as before), a `ListTile` without
  `onTap` is a stateless widget, and a `TickerProviderStateMixin` makes its
  mute group at its first ticker. `Checkbox`, `Switch` and `ListTile` change
  the kind of widget they extend, not what they take or show.

- Inherited widgets: an element keeps a link to its nearest inherited element
  and a lookup walks that chain instead of each inherited element copying its
  parent's map; the dependents set is made at the first dependent. A control is
  about 0.7 KB smaller (Checkbox row 11784 -> 11098 B), a lookup is about half
  the instructions.

- Element: dirty, in-dirty-list, lifecycle, had-dependencies and depth packed
  in one int (32 B less per element; Button 13364 -> 12757 B, Checkbox 11098 ->
  10539 B).

- A key allocates two objects fewer (about 430 B): `AppBinding` walks
  `FocusManager.keyPath` with a reused cursor, and the layers read the first node
  of it without a walk, where both were `sync*` generators. `keyPath` stays an
  `Iterable<FocusNode>`, now not a generator; the order, the skips and a change
  of the tree during a walk are as before.
- `RenderParagraph.locateText`/`locatedStart`/`locatedEnd`; `SelectionArea`
  keeps its key bindings the same selected or not (null callbacks while
  nothing is selected), so starting or ending a selection reparses no
  bindings; frame callbacks and word bounds allocate less.

- Debug runs assert, with a hint, on what was lost or wrong without a
  word: `setState` of an element inside its own `build` (the update was
  dropped); `State.setState` given a callback that returns a `Future` (an
  `async` closure, or the arrow form `setState(() => _future = fetch())`;
  use a block body); a lookup of an inherited widget or an ancestor from an
  element out of the tree, in `dispose` or after an await (it gave null or
  a default; keep the value from `didChangeDependencies`); a `State`
  disposed with a `Ticker` still active, naming both (a controller it did
  not dispose); two choices with one value in `Select`, `MultiSelect` and
  `SegmentedButton`, two items with one key in `SelectionList`, two rows
  with one `rowKey` in `Table` (the check reads at most the first 1000);
  `requestFocus` on a disposed `FocusNode` (the focus handed back by a
  route or a dialog skips a node disposed meanwhile);
  `StepperController.next`, `back` or `goTo` after its dispose, at the call
  (a validator that resolves after it stays silent); a negative `duration`,
  `reverseDuration`, `animateTo` duration or `repeat` period of an
  `AnimationController` (`Duration.zero` jumps).
- A controller served by two widgets in the tree at once asserts in a debug
  run after a 2 s grace on the app's clock (allowing animated transitions such
  as a `MenuController` handed to a new menu while the old one fades out); a
  `State` host finds its clock automatically, and `ControllerHost(timerOf:)`
  supports non-`State` hosts.
- Tree warnings (a flex, wrap or grid overflow, a viewport or list given
  no room) name the widget path of the render object that raised them.

Fixed:

- An inherited widget is found on the web too: the lookup compared the `Type`s
  of widgets by identity, which the web has several objects of for one type
  (`runApp` failed with "no app above" there); it compares them with `==`
  after the identity walk finds none.
- The debug console's save (`Ctrl+G s`) writes into a private per-process
  directory under system temp (secured via `chmod(2)` on first save) and logs
  `console not saved` on filesystem errors rather than throwing out of the
  key handler.
- `useAnimationController` disposes its ticker on unmount, and `useFuture` /
  `useStream` guard `mounted` before calling `setState`.
- `AnimationController`: a value listener that starts the next run (reverse,
  forward) at the end of one no longer leaves the old run's end as the
  status; the status stays that of the run the listener started, and that
  run's own end is reported. A status listener is not told the old run's end
  where a value listener started the next run. The same where the listener
  ends the run itself at its end: `reset()`, `value =`, or a run of zero
  length keep the status that call set, not `completed`/`dismissed` over it.
- `Provider`/`InheritedProvider`: a throw of the first `update` is kept like
  `create`'s: a later read is the StateError naming it, not a TypeError.
- `Selector`/`context.select`: a `List` and a `Set` (or another kind of
  iterable) of the same elements are not equal, as in package:collection's
  DeepCollectionEquality.
- `useEffect`'s doc said a change it makes to the state of the building
  widget is absorbed, as in flutter_hooks; it is an assertion in debug, as
  any `markNeedsBuild` inside the element's own build: the doc says so.

- `ListController.jumpToIndex` and `ensureIndexVisible` asked while the list
  has no items are made as it first has some, unless it was moved since;
  they were dropped.
- A press whose release the terminal lost no longer leaves a drag going:
  `SelectionArea` stops its timers, `Table` its column resize and
  `Scaffold` its divider drag at the next press or motion with no button
  held, as the slider, scrollbar and dock do.
- `Table` with its columns written in `build` no longer sorts and measures
  its rows again on each rebuild of the parent: the sort stands where the
  new `compare` orders the rows as before (one call for each pair of
  neighbours), and the measure where the titles and widths are the same.
- `LogController.dispose` lets go of its hosts, as the other controllers do.
- `TreeView`'s `*` expands each key once and at most 64 levels below the
  node, and a node below itself shows collapsed, so a cyclic tree or links
  to an ancestor no longer loop to out of memory.
- A `.gitignore` line with a range out of order (`[z-a]`) matches nothing, as
  in git, instead of throwing `FormatException` (a `DirectoryTree` showed
  its failed-load row, its watcher an uncaught error).

- `Autocomplete.suggestions` and `CommandPalette.commandsFor` that answer
  with a failed `Future` are logged as an error and show nothing, where the
  failure was an uncaught error that ended the app.
- A `TextEditingController` keeps line ends as `\n`: `\r\n` and a lone `\r`
  of a text put in (constructor, `text`, `value`, `reset`, `replace`) become
  `\n`, its selection moved with it, so the caret no longer stops between the
  `\r` and the `\n`.
- `TextFormField` takes `enabled`, `readOnly` and `onSubmitted`, as
  `TextField` does; a field that is not enabled still validates.
- The editor of `VISUAL` or `EDITOR` is known by its name in any case
  (`Code.exe`, `VIM.EXE`).
- `updateChildren` that throws in the middle (a child's `didUpdateWidget`,
  `updateRenderObject` or `initState`) no longer leaves the old list written
  over: every child still the element's is deactivated once, none twice, none
  lost. A `State.deactivate` that throws still reaches `dispose` and frees the
  `GlobalKey`; rolling back an activation that threw deactivates only the
  elements it had activated.

- `SelectionAreaController.hasSelection` counts only what is still in the
  tree, as `start`, `end` and `text` do, so it is false once the selected
  `Text` is removed.
- `NumberInput` and `DatePicker` give `onChanged` the text typed on a key
  they leave to the bindings above (a dialog's Ctrl+S), before it goes on,
  where it is a value within the bounds, and leave the text as typed: a
  dialog's Ctrl+S that saves, pressed with 45 typed over 30, found 30. A
  bare Shift, lock or media key hands nothing over, nor does a key of the
  field's own at an edge of the text (a caret key, a deletion, a
  character). The number stays typed until the parent takes it or gives
  another value, across a rebuild too; the parent never taking it, it is
  given up when the focus leaves, the field showing the parent's value
  again. Text that is no value yet (`-`) stays for Enter or the focus
  leaving to take, and Escape gives back the value from before the typing.
- Grabbing a `Scrollbar`'s thumb moves nothing until the pointer moves: the
  content followed the thumb's rounded start, so a press on a list of
  100000 rows jumped it by up to a hundred rows or more. A `Scrollbar` or
  `BorderScrollbar` disposed before its first build finished no longer
  asserts in `dispose`, which hid the build's own error.
- `tailFile` (and `followFile`) on a name whose file is replaced across
  every open of a look tells the identity read before the open, not after:
  the first bytes of the later file were never delivered (nothing at all
  where the sizes were equal); the next look now finds the change and
  starts over.
- `LogView` scrolled across and its controller cleared: the lines added
  next show from their start, not scrolled out of view.
- A CLI on a pseudo-terminal of no size (one `script` opens with no
  terminal around it: a background job, CI) takes it for a terminal, its
  width `COLUMNS` or none; it wrote to it as to a file, without colours or
  a progress line written over. A stdout a test puts in (`IOOverrides`)
  that says it is a terminal by `hasTerminal` still is one, and `/dev/null`
  is none.
- A focus change a mouse event made is told before the next mouse event
  is handled: a click whose press and release came in one frame pressed a
  button before the field it took the focus from had taken its text (a
  `NumberInput` with 45 typed over 30 saved 30).
- A route whose `reverseTransitionDuration` or first step of the slide
  throws, and a route removed before a frame built it, no longer leak its
  focus nodes and animation controller; they are made and disposed once,
  however the route is removed. A `Scrollbar` or a bar on a `Box` border
  disposes its track's notifier, and the window layer its move ticker.
- A scrollable first built in a `LayoutBuilder` while a scrollbar's frame
  lays its child out no longer marks the frame for layout inside its own
  layout.
- A `showFilePicker` dialog no longer overflows by a row and fits a
  terminal shorter than its `height` (Cancel and Open stay on screen), and a
  window narrower than its title buttons logs no overflow.
- `OptionList` no longer fails its paint (a negative clip width) when its
  detail is wider than the list.
- Removing a focused field together with the sibling before it in one
  frame no longer fails the build in a debug run: the focus order walked
  an element already out of the tree.

## 0.3.0

Breaking:

- `Selectable` (`selectableText`, `selectableRangeAt`, `scrollSelectionAcross`)
  is gone: a render object of an app's own that a `SelectionArea` selects in
  mixes in `SelectableSurface`, which says its places (`hitTestSelection`),
  takes the selection to paint (`applySelection`) and writes the selected text
  into a sink (`writeSelectedText`), never as one string of all of it;
  `scrollSelectionBy(rows, columns)` scrolls both ways. A surface whose
  places are not offsets into one text says how an offset maps to its places
  (`anchorAtOffset`, `offsetOfAnchor`), so that
  `SelectionAreaController.select` and `start`/`end` work on a `ListView`
  or a `LogView` too. `ListSelectionHost`, `ItemText`, `ItemTextBuilder`,
  `ItemSelection` and `ListView.selectionOf` are gone: `ListView(itemText:)`
  is a `String Function(int index)` (a row of the item to each line of the
  text), and the list draws the selection itself, over what its items
  painted, without building them again. `penOver` and `CountingSink` are
  exported by twk_core.

- Renamed:

  | Was | Is |
  | --- | --- |
  | `Localizations` | `TwkLocalizations` |
  | `TabView` | `TabBarView` |
  | `WindowTitle` | `TerminalTitle` |
  | `TaskStatus` | `TaskItemStatus` |
  | `Link` | `Hyperlink` |
  | `Mark` | `GlyphMark` |
  | `debugDumpTree` | `debugDumpApp` |
  | `DragDetails` | `DragStartDetails`, `DragUpdateDetails`, `DragEndDetails` |
  | `DragListener` | `GestureDragStartCallback`, `GestureDragUpdateCallback`, `GestureDragEndCallback` |
  | `GestureDetector`: `onDragStart`, `onDragUpdate`, `onDragEnd` | `onPanStart`, `onPanUpdate`, `onPanEnd` |
  | `Listener`, `RenderListener`: `onDown`, `onUp`, `onMove`, `onDrag` | `onPointerDown`, `onPointerUp`, `onPointerHover`, `onPointerMove` |
  | `ScrollMetrics`, `ScrollPosition`: `offset`, `maxOffset`, `viewportExtent` | `pixels`, `maxScrollExtent`, `viewportDimension` |
  | `ScrollController`, `ListController`, `useScrollController`: `initialOffset` | `initialScrollOffset` |
  | `Text`, `Text.rich`, `Text.line`, `Text.richLine`: `align` | `textAlign` |
  | `StatusBar`, `DescriptionList`: `gap` | `spacing` |
  | `Scrollbar`: `hideAfter` | `timeToFade` |
  | `DragTarget`: `onWillAccept`, `onAccept` | `onWillAcceptWithDetails`, `onAcceptWithDetails` |
  | `showDialog`: `dismissible` | `barrierDismissible` |
  | `PopScope`: `onPopInvoked` | `onPopInvokedWithResult` |

- `BoxConstraints`, `Flex`, `Row`, `Column`, `Wrap` and `Terminal`:
  [twk_core's changelog](../twk_core/CHANGELOG.md).
- `TweenAnimationBuilder` takes a `Tween`: `tween: IntTween(begin: 0, end: total)`
  in place of `value:`, `from:` and a constructor. A `Tween` of an app's own
  overrides the new `Tween.withEnds`.
- `Action.invoke` returns `Object?` and `CallbackAction.onInvoke` is an
  `Object? Function(T)`: `onInvoke: (_) {}` is `(_) => null`.
- `Semantics` and `SemanticsNode` take `checked`, `selected`, `expanded` and
  `enabled` in place of `state:`; `SemanticsState` is removed. `disabled: !x` is
  `enabled: x`. `Semantics.child` is optional.
- `Actions` and `Shortcuts` take `actions:` and `shortcuts:` by name.
  `Shortcuts.combos` still takes its map first.
- `showDialog`, `showToast` and `showContextMenu` take `context` by name, with
  `builder`, `message` and `items`:
  `showDialog(context: context, builder: (context) => ...)`.
- `GestureDetector` and `Pressable`: `onTap`, `onDoubleTap` and `onLongPress` are
  `VoidCallback`s. `onTapDown` takes `TapDownDetails` and the new `onTapUp`
  `TapUpDetails`, with `localPosition` and `globalPosition` in cells (`CellOffset`,
  `dx` and `dy`) and the `event`. `onLongPressEnd` still takes the `PointerEvent`.
- The drag details have `localPosition` and `globalPosition`, the update `delta`,
  and keep `event`.
- `log`, `LogLevel`, `LogRecord` and `LogSink` moved to `package:twk/log.dart`;
  `formatBytes`, `formatTook` and `ByteUnits` to `package:twk/format.dart`.
- `twk.dart` no longer exports `ModeReport`, `KeyboardFlagsReport`,
  `DeviceAttributes`, `ColorReport`, `CursorReport` and `UnknownSequence`:
  `package:twk_core/terminal.dart` has them.
- The wheel goes through `ScrollBehavior` and `ScrollConfiguration`:
  `App(scrollBehavior:)` for the app, `ScrollConfiguration` for a subtree. A
  `Scrollable` applies it once a frame, dense events a cell each with an
  acceleration, sparse ones 3. `ScrollBehavior.fixed(3)` is a plain step.
  `wheelStep`, `wheelAcceleration` and `WheelAcceleration` are gone.
- `Popover.onDismiss` is required.
- `Ticker.binding` and `Steps.binding` take what they use of it, not `AppBinding?`;
  twk_test's `FakeFrameClock` is one.
- `Cli.current` is gone: `Cli.run` gives the body its `cli` as a parameter.
- `ThemeData.pointerMode`, `PointerMode.off`, `.auto` or `.on`, replaces
  `ThemeData.handPointer`, `HandPointer` and the `pointerShapes` of `Window`,
  `SplitView`, `Table`, `TreeTable` and `Draggable`. `PointerMode.auto`, the
  default, shows the hand in a local session and asks a terminal that shows
  pointer shapes for the mouse's motion (mode 1003), and for none in a remote one.
  `TerminalStatus.handAsksMotion` is the rule.
- A press on a cell a `GestureDetector`'s `tapAt` refuses goes to the detectors
  around it.
- `runApp` while a `Cli` session has the terminal throws a `TerminalException`:
  `Cli.suspend` around it, or `Cli.close` first.

Added:

- `TwkStrings`, the words twk writes itself and `decimalSeparator`:
  `TwkLocalizations(strings:, child:)` and `TwkStrings.of(context)` for widgets,
  `Cli(strings:)`, `Cli.run` and `Cli.runWithArgs` for a console.
  `formatBytes`, `formatTook` and `ProgressTask.summary` take `decimalSeparator:`.
- `runApp` and `AppBinding` take `maxInputFps`.
- `Table` and `TreeTable` take `marks:`, a `SelectionController<Object>(multiple:
  true)` that marks rows by key, with a checkbox column.
- `ListView(padding:)`, `Table(padding:)` and `SingleChildScrollView(padding:)`,
  which scroll with the content.
- `Cli.session()`, `CliTerminal.promptShown(question)`.
- `AnsiStream.reset()`.
- `Text.line` and `Text.richLine` take `align` and `overflow`.
- `MenuItem(shortcut:)`.
- `copyToClipboard(context, text)`.
- `RadioGroup` and `ValueStepper` take `canRequestFocus`.
- `Pressable(behavior:)`, and `GestureDetector`'s `cursor` and `tapAt`.
- `FocusManager.autofocusPending`.
- `ValueChanged`, `ValueGetter`, `ValueSetter`, `kReleaseMode`, `kDebugMode`.
- `Style.copyWith`, `SizedBox.square(dimension:)`, `DefaultTextStyle.merge` (which
  merges onto the style above, unlike Flutter's).
- `Focus(onFocusChange:)`, `FocusScope(onFocusChange:)`,
  `FocusScopeNode.requestFocus([node])`.
- `SingleTickerProviderStateMixin`. `AnimationController.forward`, `reverse`,
  `animateTo` and `repeat` return a `Future<void>` that completes when the run ends
  or is stopped; `dispose` leaves it pending. `AnimationController.toggle`,
  `isCompleted` and `isDismissed` (also on `AnimationStatus`).
- The rest of Flutter's `Curves`.
- `Navigator.pushAndRemoveUntil`, `pushNamedAndRemoveUntil` and `popAndPushNamed`,
  static and on `NavigatorState`.
- `Slider(onChangeStart:, onChangeEnd:)`.
- `BlockSemantics(blocking:)`, `State.reassemble`, `Element.reassemble` and
  `AppBinding.reassemble`.

Changed:

- A `Text` of eight rows or more that is edited without changing its size repaints
  only the rows that changed.
- The pointer follows the press: a `GestureDetector` with `onTap` shows the hand by
  `ThemeData.pointerMode`, over all that a click presses. Rows of a list keep the
  arrow.
- A confirmation takes the first letters of `TwkStrings.yes` and `no` too.
  `Cli.confirm` says `(y/n)`, Tab moves the highlight, and Enter with no answer
  highlighted says `answer y or n`.
- Esc cancels a prompt of `package:twk/cli.dart`, exit 130; with suggestions open
  it hides them first.
- `Cli.show` of a `Table`, `TreeTable` or `ListView` with items and no height warns.
- A closing dialog, menu or popover gives the focus back to the node that had it,
  and Escape closes the layer the focus is in. A dialog or menu opened from a
  `Popover` no longer dismisses it.
- `twk shell` ignores and logs a frame of a type it does not know, as the VS Code
  extension's shell does.
- A row `SelectionList.itemEnabled` refuses, in a multiple list, has a blank for its
  mark; a selected one keeps its `[x]`.
- A row a `ListView` keeps out of its window builds as it comes back.
- What is dirty below a `LayoutBuilder` given a new widget waits for its build.
- A key flushes an `autofocus` still waiting.
- A `SelectionArea` copies a blank line where rows lie between two `Text`s.
- `GestureDetector.onTapDown` is told only of a press the detector takes part in.

Fixed:

- `tailFile` reads a look through one handle: a rename over the name loses no
  lines, and a look with nothing to read opens nothing.
- A widget that watched a provider and later only selects is told of what it
  selects.
- `Semantics.nodes` keep their hints while the `Semantics` is not focused.
- A popover closes when a layer over it gives the focus elsewhere.
- A `ProgressList` lays out again when `TwkStrings.eta` and `moreTasks` change.
- A row a `ListView` kept can be marked again before the next build.

## 0.2.0

- After a Ctrl+C ended the inline session, a program that handles SIGINT
  and goes on gets a new session for its next prompt or progress. The
  prompt was cancelled at once with `PromptCancelReason.endOfInput`, and a
  progress was written as lines, because stdin was taken for closed.
  `Cli.close()` still ends the console for good. `FakeCliTerminal` opens
  its inline terminal again once the last one is closed.
- `Cli.suspend(run)` hands the terminal to another program while `run`
  runs, one that reads the terminal itself (`sudo` asking for a password, a
  package manager, a pager, an editor), and takes it back after. The inline
  session's region stays with the cursor on the line below it, raw mode is
  off and the session's input paused, and the session is drawn again below
  what was printed. Such a program used to print in the middle of the
  region and never get what was typed.
- Each pipeline that draws a theme mark the terminal can't draw one column
  wide (`Glyphs.cursor: '日'`) is warned once in its own log, where only
  the first of the pipelines sharing a segmenter was: the verdict is kept
  for the segmenter, and the warning came only with measuring it.
- `Cli.close()` closes the terminal when the inline session failed to
  open, where it threw the open's error again and left the terminal open.
- A line `Cli` logs or writes while its inline session is still opening
  (`cli.info` right after `cli.progress`) goes above the session once it is
  open. It was written to stdout while the opening session flushed it, and
  threw "StreamSink is bound to a stream".
- In visual order the rest of the user's text a widget paints itself reads
  as a `Text` draws it, each label through a `TextPainter` the render
  object keeps: the labels of a `ProgressList`, the messages and lines of
  the `Console`, the labels of `Gauge` and `LineGauge`, of `BarChart` and
  `Heatmap` (their legend too), the axis titles, labels and dataset names
  of a `Chart`, the labels a `DotCanvas`'s draw function sets, the month
  and weekday names of a `Calendar` and the key labels of the entries of
  menus. They drew `שלום עולם` where `Text` draws `םלוע םולש`. A label too
  long is cut at its end, where it was, in the same columns. Marks, digits
  and box glyphs stay on `Canvas.text`, in stored order.

- An `OptionList` row's label too long for the row is laid out at the room
  it has and cut at its end with the theme's ellipsis, as a `Text` with
  `TextOverflow.ellipsis` is; it was laid out at its natural width and the
  canvas clipped its right edge, so in visual order a right-to-left label
  lost its start, which is on the right.

- In visual order, where a right-to-left label is drawn as it reads, the
  rows of an `OptionList` (its label with its marks, which are now spans
  of one run in the mark style and no longer split it, and its detail),
  the tabs of a `TabBar` and the titles and entries of a `MenuBar`'s and
  a context menu's menus read as a `Text` draws them: they drew
  `שלום עולם` where `Text` draws `םלוע םולש`. Each paints its labels
  through a `TextPainter` it keeps while the label is the same, laid out
  again only when it, the segmenter or the text order changes. Their
  cuts, widths and the columns a click finds are those of stored order, as
  before.

- In visual order, where a row of right-to-left text is drawn as it reads,
  a click finds the target drawn under it: the crumb of `Breadcrumbs`, the
  segment of `SegmentedButton`, the page of `Pagination`, the step of
  `Stepper`, the arrow of `ValueStepper`, the key of a pressable
  `KeyHintsBar`, and a `ChipList` chip's `×`, which a click on the label
  took for it while the `×` was drawn on the left. They found it in a table
  of columns summed in stored order; they now ask the row's paragraph which
  text it drew there (`RenderParagraph.cellAt`). The hidden cursor rests
  on the active one where it is drawn too: `ActiveItem(text: (start, end))`
  rests it on the first cell its child `Text` draws of that text, found at
  each layout, as `column` gives a fixed one.

- The drawn mark of a theme field is one module: `Marks` (a `CellMark` or
  `TextMark` descriptor for each mark of `Glyphs`) and `ThemeMarks`
  (`ThemeMarks.of(context).text(Marks.close)`; in a render object
  `ThemeMarks.ofObject(this, canvas.segmenter).cell(Marks.cursor, glyphs)`),
  which keeps the one width rule (a mark is used only where it is one column
  and one code point, else it is `Glyphs.ascii`'s), a cache for each
  segmenter and the one warning for each (field, glyph). `Glyphs` stays
  plain strings. The helpers `cellRune`, `optionalCellRune`, `textMark`,
  `checkboxMarks`, `switchMarks`, `radioMarks`, `buttonEdgeMarks` and
  `lineMark` (internal, hidden from the exports) and `rampOf` are gone, as
  are the private copies of the rule in the charts, the dot grid, the
  skeleton, the scrollbar, the menu, the split, the window and twk_rich.
  Behaviour that the one rule changes:
  - a mark in text is checked wherever it is drawn: the close of a `Chip`,
    `Callout` and `Window`, the arrows of a `ValueStepper`, a `Pagination`
    (`previous`, `next`), the `separator` and `check` of a
    `SegmentedButton`, the `up` and `down` of a `NumberInput`, a `Select`
    and a `DatePicker`, the kind icons of a `StatusMessage`, a `Callout` and
    a toast, the `cursor` of a list and a file picker, the `expanded` and
    `collapsed` of an `ExpansionTile`, the `next` of `Breadcrumbs`, the
    `bullet` mask of a `TextField`, the radio brackets, and the marks of
    twk_rich's markdown (bullets, checkboxes, quote bar, table borders and
    lines) and diff; one that is two columns wide is the ASCII one, with one
    warning, where it was drawn as it was and shifted the row;
  - the dash drawn as text in a row (a `Stepper`, a `Callout`'s title, a
    raised `Window`'s minimise) is ASCII where the line is not one column;
  - a `Window`'s focus mark with an empty `cursor` draws nothing, where it
    drew `>`; a `Slider` with an empty `trackHorizontal` draws a blank, where
    it drew `-`, as a `Scrollbar` does;
  - a `SkeletonTheme(glyph:)` or a light shade that is not one column wide is
    the ASCII shade `.` (with one warning), where the skeleton drew a blank
    in reverse video;
  - `LineGauge(type:)` under `Glyphs.ascii` (lines ASCII) is ASCII, as the
    docs of `Glyphs` said: the ASCII theme beats a widget's `BorderType`;
  - a `Split` and a menu keep a border type whose pieces are all one column
    (as the charts do), where they kept it by the terminal's ambiguous
    width.
- `FocusNode.takesText` (and `Focus(takesText:)`) says that a node takes the
  keys that are characters as text: `TextField` and `TextArea` say it unless
  read-only. `FocusManagerKeys.activeKeys`, so a `KeyHintsBar` and
  `showKeyHelp`, no longer list a binding of a layer above such a node on a
  character key (`q`), which the field takes, and a click on a hint cannot
  type it into the field; keys with Ctrl or Alt stay.
- `KeyBindings(unmatched: UnmatchedKeys.replay)` replays the held first keys
  to the nodes a key walks, past what a dialog's `keysSkip` skips, where it
  gave them to the app's bindings between the navigator and the dialog.
- A cell's style id is a `StyleId` (package:twk_core, exported by
  package:twk), apart from a pen id, which stays an int: the effect cell's
  `EffectCell.style`, `childStyle` and `underStyle` are one, and so are
  the style arguments of a `RenderEffect`'s `effectCell`.

Breaking:

- `Selectable` (`selectableText`, `selectableRangeAt`, `scrollSelectionAcross`)
  is gone: a render object of an app's own that a `SelectionArea` selects in
  mixes in `SelectableSurface`, which says its places (`hitTestSelection`),
  takes the selection to paint (`applySelection`) and writes the selected text
  into a sink (`writeSelectedText`), never as one string of all of it;
  `scrollSelectionBy(rows, columns)` scrolls both ways. A surface whose
  places are not offsets into one text says how an offset maps to its places
  (`anchorAtOffset`, `offsetOfAnchor`), so that
  `SelectionAreaController.select` and `start`/`end` work on a `ListView`
  or a `LogView` too. `ListSelectionHost`, `ItemText`, `ItemTextBuilder`,
  `ItemSelection` and `ListView.selectionOf` are gone: `ListView(itemText:)`
  is a `String Function(int index)` (a row of the item to each line of the
  text), and the list draws the selection itself, over what its items
  painted, without building them again. `penOver` and `CountingSink` are
  exported by twk_core.

- A `Dialog` keeps to 72 columns by default (`Dialog.maxWidth`), where it
  took the width of its child. What is wider is cut on the right, with no
  error; a dialog that sets its own width gives `maxWidth: null`.
- `Gauge` and `LineGauge` show no percentage unless `showPercentage: true`;
  they showed it by default.
- A `Sparkline` with fewer values than columns ends at the right edge
  (`fromRight`, true by default), where it started at the left;
  `fromRight: false` keeps that.
- `Scrollbar` and the bar of `Box` read the axis from the scrollable
  inside, as Flutter's `Scrollbar` does. `Scrollbar(axis:)` is nullable and
  null by default: the outermost scrollable of either axis, where it was
  vertical by default. So `Scrollbar()` around content whose outermost
  scrollable is horizontal now shows that one, in a row at the bottom; to
  keep the column around content that scrolls both ways, give
  `axis: Axis.vertical`. A given axis picks that axis's scrollable, the
  bar to each axis of content that scrolls both. An inner scrollable of the
  other axis never takes the bar of an outer one.
- `Box(scrollbar:)` takes a `ScrollbarVisibility?`, as `LogView` does,
  where it took an `Axis?`: `.always`, `.onScroll` (the border's own line
  shows while the thumb is hidden) or `.never`; null for none. The bar is on
  the right side for a vertical scrollable and on the bottom for a
  horizontal one; the border must have that side and a bottom title cannot
  share it with a horizontal bar, as asserted.

New:

- `App`, the root that puts the theme over the `Overlay` over the app.
- `Glyphs`, the marks widgets draw by meaning, in `ThemeData.glyphs`, with
  the presets `Glyphs.unicode` and `Glyphs.ascii`.
- `ThemeData.handPointer`: `HandPointer.off`, `.auto` (the default) or `.on`
  for the hand over what a click presses.
- `AppBinding.addPostFrameCallback`, called once at the end of a frame;
  `AppBinding.pressKey`, a press of a key from code, as if the terminal had
  sent it; `AppBinding.now`, the app's wall time on its clock, which a
  test's fake clock moves; `AppBinding.startTimer` and `startPeriodic`,
  timers on the app's clock.
- `showConfirm`, a yes-or-no dialog; `Dialog.trailing` and
  `Dialog.scrollable`; `showKeyHelp`, a dialog of the keys in force.
- `Chip`, `ChipList` and `ValueStepper`.
- `Text.line` and `Text.richLine`, one line cut with an ellipsis;
  `Button.rich`; `Span.tap`, a click on a piece of text;
  `Callout(borderType:, titleStyle:)`.
- `KeyHintsBar.fromPairs`, a bar of fixed pairs, and
  `KeyHintsBar(pressable: true)`, a click on a hint presses its key.
- `canRequestFocus` on `Button` and `Pressable`, for a control of the mouse
  only.
- `TickerMode`, set by `Offstage` and `Visibility`, mutes the tickers below
  it; `useInterval`, a hook called every period on the app's clock.
- `LogController.listen`, `addSpans`, and `addOutput` and `followFile`, which
  return a `LogSource`.
- `ScrollPhysics` and `NeverScrollableScrollPhysics`, taken by a `ListView`,
  `Scrollable`, `SingleChildScrollView` and `TreeView`, which leave the wheel
  and the keys to what is around them.
- `TreeView(separateRoots:, maxIndent:, gutter:, gutterWidth:)`.
- From package:twk: `fitText`, `padCells`, `breakLines`, `segmenterOf` and
  `formatBytes` with `ByteUnits`, which `DirectoryTree`, `ProgressList` and
  `Cli.tasks` take as `byteUnits`.
- `'esc'` names the Escape key in a binding, as `'escape'` does.

## 0.1.0

The first release.

- The framework: `Widget`, `StatelessWidget`, `StatefulWidget` and
  `State`, `InheritedWidget`, keys and `GlobalKey`, `LayoutBuilder`,
  `BuildContext`; `ChangeNotifier`, `ValueNotifier` and `Listenable`.
- `runApp`: fullscreen, inline below the shell's history (`Static`
  commits finished lines into the scrollback) or in a fixed viewport;
  `AppBinding` with frame callbacks, notifications, the window title and
  hot reload through `twk run`.
- Style and text: `Style` with colors, attributes, underline colors and
  links; `Text` and `Text.rich`, wrapping, ellipsis and bidirectional
  text; `Theme` with built-in dark and light themes, the default ones
  picked by the terminal's background, `Theme.adaptive` to choose them
  and `Theme.terminal` for the terminal's own colors.
- Layout: `Row`, `Column`, `Flex`, `Stack`, `Grid`, `Wrap`, `Box` with
  borders that merge, `Padding`, `Align`, `SizedBox`, `SplitView`.
- Focus and input: the focus tree, `Focus`, `KeyBindings`, `Shortcuts`
  and hinted keys; the mouse by hit test (`Listener`, `MouseRegion`).
- Scrolling and data: `ListView`, `Scrollbar`, `Table` (also over a data
  source), `TreeView`, `DirectoryTree`, charts, sparklines and gauges.
- Editing: `TextField`, `TextArea`, `Form` and `FormField`.
- Overlays: dialogs, menus, `MenuBar`, `ContextMenu`, toasts, tooltips,
  `CommandPalette`.
- Navigation and controls: `Navigator` and routes, tabs, buttons,
  switches, checkboxes, radio groups, sliders, `Stepper`, progress bars
  and spinners.
- Animation: tickers, `AnimationController`, implicit animations.
- Semantics and a screen-reader mode; debug aids: the frame overlay, the
  repaint rainbow, the log console, tree dumps and VM service extensions.
- Program output with ANSI sequences as styled text: `parseAnsi`,
  `AnsiStream` as it arrives, and `stripAnsi`.
- `package:twk/hooks.dart`, hooks in the flutter_hooks style, and
  `package:twk/provider.dart`, Provider's API.
- `package:twk/cli.dart`, the console of a command-line tool that is no
  app: messages by level, any widget printed, prompts, progress and a
  traceback, as a terminal, a pipe or CI takes them.
- A dart2wasm build for the web.
