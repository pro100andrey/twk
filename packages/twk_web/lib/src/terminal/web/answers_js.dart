/// The page's `Answers` object as [FacadeAnswers].
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:twk_term/emulator.dart' show ImageProtocol;

import '../answers.dart';

/// The [FacadeAnswers] of the page's `Answers` object.
FacadeAnswers answersOf(JSObject answers) {
  bool flag(String name) =>
      answers.getProperty<JSAny?>(name.toJS).isA<JSBoolean>() &&
      answers.getProperty<JSBoolean>(name.toJS).toDart;
  final deny = answers.getProperty<JSAny?>('deny'.toJS);
  final version = answers.getProperty<JSAny?>('version'.toJS);
  final graphics = answers.getProperty<JSAny?>('graphics'.toJS);
  return FacadeAnswers(
    deny: deny.isA<JSArray<JSAny?>>()
        ? {
            for (final q in (deny! as JSArray<JSAny?>).toDart)
              if (q.isA<JSString>()) (q! as JSString).toDart,
          }
        : const {},
    version: version.isA<JSString>() ? (version! as JSString).toDart : null,
    cellSize: flag('cellSize'),
    kittyKeyboard: flag('kittyKeyboard'),
    notifications: flag('notifications'),
    progress: flag('progress'),
    pointerShapes: flag('pointerShapes'),
    clipboard: flag('clipboard'),
    images: switch (graphics.isA<JSString>()
        ? (graphics! as JSString).toDart
        : null) {
      'sixel' => ImageProtocol.sixel,
      'kitty' => ImageProtocol.kitty,
      'iterm2' => ImageProtocol.iterm2,
      _ => null,
    },
  );
}
