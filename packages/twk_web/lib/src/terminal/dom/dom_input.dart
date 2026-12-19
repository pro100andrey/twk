/// The browser's side of the widget's input: a hidden `<textarea>` that
/// takes the focus, the keys, an input method's composition and paste, and
/// hands them to an [InputController] as plain values.
library;

import 'dart:async';

import 'package:twk_core/twk_core.dart' show KeyKind;
import 'package:web/web.dart' as web;

import '../input/dom_key.dart';
import '../input/input_controller.dart';

/// The `DomKey` of a `keydown` or `keyup` [e].
///
/// A key in an input method's composition (`isComposing`, `keyCode` 229,
/// `key` `Process`) is [DomKey.composing]; the type is [KeyKind.repeat] for
/// a `keydown` of a held key and [KeyKind.release] for a `keyup`.
DomKey domKeyOf(web.KeyboardEvent e) => DomKey(
  key: e.key,
  code: e.code,
  ctrl: e.ctrlKey,
  alt: e.altKey,
  shift: e.shiftKey,
  meta: e.metaKey,
  type: e.type == 'keyup'
      ? KeyKind.release
      : e.repeat
      ? KeyKind.repeat
      : KeyKind.press,
  location: e.location,
  capsLock: e.getModifierState('CapsLock'),
  numLock: e.getModifierState('NumLock'),
  altGraph: e.getModifierState('AltGraph'),
  composing: e.isComposing || e.keyCode == 229 || e.key == 'Process',
);

const _compositionStart = web.EventStreamProvider<web.CompositionEvent>(
  'compositionstart',
);
const _compositionUpdate = web.EventStreamProvider<web.CompositionEvent>(
  'compositionupdate',
);
const _compositionEnd = web.EventStreamProvider<web.CompositionEvent>(
  'compositionend',
);

/// The hidden textarea of the widget, in [host]: its events go to
/// [controller].
///
/// The textarea is where the browser puts an input method's candidate window
/// (`moveTo` keeps it at the cursor's cell), where the screen reader's focus
/// is, and the target of every key. Its own `paste` is not taken from the
/// page (`preventDefault`), the text going to `InputController.paste` once.
final class DomInput {
  /// A textarea in [host] feeding [controller].
  DomInput(this.host, this.controller) {
    final area = textarea = web.HTMLTextAreaElement()
      ..setAttribute('aria-label', 'Terminal input')
      ..setAttribute('aria-multiline', 'false')
      ..setAttribute('autocapitalize', 'off')
      ..setAttribute('autocomplete', 'off')
      ..setAttribute('autocorrect', 'off')
      ..setAttribute('spellcheck', 'false')
      ..setAttribute('tabindex', '0')
      ..rows = 1
      ..cols = 1;
    area.style.cssText =
        'position:absolute;left:0;top:0;width:1px;height:1px;margin:0;'
        'padding:0;border:0;outline:0;resize:none;overflow:hidden;'
        'opacity:0;color:transparent;background:transparent;'
        'caret-color:transparent;z-index:-5;white-space:nowrap';
    host.append(area);
    _subscriptions.addAll([
      area.onKeyDown.listen(_key),
      area.onKeyUp.listen(_key),
      // a keyup that goes to another window never comes
      area.onBlur.listen((_) => controller.blur()),
      _compositionStart
          .forTarget(area)
          .listen((_) => controller.compositionStart()),
      _compositionUpdate
          .forTarget(area)
          .listen(
            (e) => controller.compositionUpdate(e.data),
          ),
      _compositionEnd.forTarget(area).listen((e) {
        controller.compositionEnd(e.data);
        area.value = '';
      }),
      area.onInput.listen((e) {
        final data = area.value;
        if (!controller.composing) {
          controller.input(data);
          area.value = '';
        }
      }),
      area.onPaste.listen((e) {
        e.preventDefault();
        final text = e.clipboardData?.getData('text/plain') ?? '';
        controller.paste(text);
      }),
    ]);
  }

  /// The element the textarea is in.
  final web.HTMLElement host;

  /// What the events go to.
  final InputController controller;

  /// The textarea.
  late final web.HTMLTextAreaElement textarea;

  final _subscriptions = <StreamSubscription<void>>[];

  void _key(web.KeyboardEvent e) {
    final outcome = controller.keyEvent(domKeyOf(e));
    if (outcome == KeyOutcome.taken) {
      e.preventDefault();
    }
  }

  /// Puts the textarea at the cursor's cell, [x] and [y] in CSS pixels from
  /// the host's top left, [width] by [height] the cell: the browser's
  /// candidate window follows it.
  void moveTo(double x, double y, double width, double height) {
    textarea.style
      ..left = '${x}px'
      ..top = '${y}px'
      ..width = '${width}px'
      ..height = '${height}px'
      ..lineHeight = '${height}px';
  }

  /// Takes the keyboard focus.
  void focus() => textarea.focus();

  /// Gives the keyboard focus up.
  void blur() => textarea.blur();

  /// Removes the textarea and stops listening.
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    textarea.remove();
  }
}
