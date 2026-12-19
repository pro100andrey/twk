/// The screen reader's view of the terminal: the rows as text in the DOM.
///
/// A canvas has no accessibility tree. This keeps a visually hidden
/// `role="log"` list of the viewport's rows, one `role="listitem"` each, that
/// follows the rows that change (`ScreenView.changedRows`) at most every
/// `updateInterval`, the cursor's row marked `aria-current`, and a polite
/// live region the lines newly written are announced in, as VS Code's own
/// terminal does. Off by default (the host turns it on with
/// `editor.accessibilitySupport`): an off mirror has no elements and does no
/// work.
library;

import 'dart:async';

import 'package:twk_core/twk_core.dart' show Clock, kCont, kGlyphMask;
import 'package:web/web.dart' as web;

import 'terminal_widget.dart';

/// The mirror of a [TwkTerminalWidget]'s rows for screen readers.
///
/// The widget has one `onFrame` host (the pointer's), so the mirror is not
/// set on it: whoever owns the frame hook calls [frame] from it
/// (`TerminalPointer.afterFrame`).
final class AccessibilityMirror {
  /// A mirror of [widget] in its host, timed by [clock]; [enabled] builds it
  /// at once.
  AccessibilityMirror(this.widget, this.clock, {bool enabled = false}) {
    this.enabled = enabled;
  }

  /// The widget mirrored.
  final TwkTerminalWidget widget;

  /// Times the updates.
  final Clock clock;

  /// How long after a change the rows are written to the DOM.
  static const updateInterval = Duration(milliseconds: 100);

  /// The most lines one announcement holds.
  static const maxAnnounced = 20;

  web.HTMLDivElement? _log;
  web.HTMLDivElement? _live;
  final _items = <web.HTMLElement>[];
  var _texts = <String>[];
  final _dirty = <int>{};
  var _allDirty = true;
  var _cursorRow = -1;
  var _seenAdded = 0;
  Timer? _timer;
  var _enabled = false;

  /// Whether the mirror exists in the page.
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (value == _enabled) {
      return;
    }
    _enabled = value;
    if (value) {
      _build();
    } else {
      _tearDown();
    }
  }

  /// The `role="log"` element of the rows; null while off.
  web.HTMLElement? get log => _log;

  /// The polite live region of the announcements; null while off.
  web.HTMLElement? get liveRegion => _live;

  static const _hidden =
      'position:absolute;left:0;top:0;width:1px;height:1px;overflow:hidden; '
      'clip:rect(0 0 0 0);clip-path:inset(50%);white-space:pre; '
      'pointer-events:none';

  void _build() {
    final log = web.HTMLDivElement()
      ..setAttribute('role', 'log')
      ..setAttribute('aria-live', 'off')
      ..setAttribute('aria-label', 'Terminal output')
      ..setAttribute('aria-readonly', 'true');
    log.style.cssText = _hidden;
    final live = web.HTMLDivElement()
      ..setAttribute('role', 'status')
      ..setAttribute('aria-live', 'polite')
      ..setAttribute('aria-atomic', 'false')
      ..setAttribute('aria-relevant', 'additions');
    live.style.cssText = _hidden;
    widget.host
      ..append(log)
      ..append(live);
    _log = log;
    _live = live;
    _items.clear();
    _texts = [];
    _allDirty = true;
    _cursorRow = -1;
    _seenAdded = widget.emulator.scrollbackAdded;
    _write(announce: false);
  }

  void _tearDown() {
    _timer?.cancel();
    _timer = null;
    _log?.remove();
    _live?.remove();
    _log = _live = null;
    _items.clear();
    _texts = [];
    _dirty.clear();
  }

  /// Told that a frame was drawn, with whether the rows or cursor changed
  /// (what `TwkTerminalWidget.onFrame` is called with).
  void frame(bool changed) {
    if (!_enabled || !changed) {
      return;
    }
    final view = widget.view;
    if (view.full) {
      _allDirty = true;
    } else {
      _dirty.addAll(view.changedRows);
    }
    _timer ??= clock.timer(updateInterval, () {
      _timer = null;
      flush();
    });
  }

  /// Writes what changed to the DOM now, and announces the lines newly
  /// written.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_enabled) {
      _write(announce: true);
    }
  }

  void _write({required bool announce}) {
    final log = _log;
    if (log == null) {
      return;
    }
    final view = widget.view;
    final rows = view.rows;
    final em = widget.emulator;
    final old = _texts;
    final shift = em.alternateScreen ? 0 : em.scrollbackAdded - _seenAdded;
    _seenAdded = em.scrollbackAdded;
    final resized = old.length != rows;
    final texts = <String>[
      for (var y = 0; y < rows; y++)
        if (_allDirty || resized || _dirty.contains(y)) _rowText(y) else old[y],
    ];
    while (_items.length < rows) {
      final item = web.HTMLDivElement()..setAttribute('role', 'listitem');
      log.append(item);
      _items.add(item);
    }
    while (_items.length > rows) {
      _items.removeLast().remove();
    }
    for (var y = 0; y < rows; y++) {
      if (_allDirty || resized || _dirty.contains(y)) {
        if (_items[y].textContent != texts[y]) {
          _items[y].textContent = texts[y];
        }
      }
    }
    // the cursor's row
    final cursor = view.cursorVisible && view.atBottom ? view.cursorY : -1;
    if (cursor != _cursorRow) {
      if (_cursorRow >= 0 && _cursorRow < rows) {
        _items[_cursorRow].removeAttribute('aria-current');
      }
      if (cursor >= 0 && cursor < rows) {
        _items[cursor].setAttribute('aria-current', 'true');
      }
      _cursorRow = cursor;
    }
    if (announce && !em.alternateScreen && view.atBottom) {
      _announce(old, texts, shift);
    }
    _texts = texts;
    _dirty.clear();
    _allDirty = false;
  }

  // The rows whose text differs from what the row `shift` lines further
  // down said before: lines written, not lines that only scrolled.
  void _announce(List<String> old, List<String> now, int shift) {
    final lines = <String>[];
    for (var y = 0; y < now.length; y++) {
      final was = y + shift;
      final before = was >= 0 && was < old.length ? old[was] : null;
      if (now[y].isNotEmpty && now[y] != before && y != _cursorRow) {
        lines.add(now[y]);
      }
    }
    final live = _live;
    if (live == null || lines.isEmpty) {
      return;
    }
    final shown = lines.length > maxAnnounced
        ? lines.sublist(lines.length - maxAnnounced)
        : lines;
    // one block of additions per announcement; the older ones are dropped
    while (live.children.length > 3) {
      live.firstElementChild?.remove();
    }
    live.append(
      web.HTMLDivElement()..textContent = shown.join('\n'),
    );
  }

  String _rowText(int y) {
    final words = widget.view.row(y);
    final glyphs = widget.emulator.glyphs;
    final b = StringBuffer();
    for (var x = 0; x < words.length; x++) {
      final w = words[x];
      if ((w & kCont) != 0) {
        continue;
      }
      final g = w & kGlyphMask;
      b.write(g == 0 || g == 0x20 ? ' ' : glyphs.stringOf(w));
    }
    final s = b.toString();
    var n = s.length;
    while (n > 0 && s.codeUnitAt(n - 1) == 0x20) {
      n--;
    }
    return n == s.length ? s : s.substring(0, n);
  }

  /// Removes the mirror and its timer.
  void dispose() {
    _enabled = false;
    _tearDown();
  }
}
