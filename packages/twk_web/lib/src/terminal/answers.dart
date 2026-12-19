/// What the page says the terminal answers and passes on ([FacadeAnswers]),
/// as the emulator's policy ([answersPolicyOf]) and as requests of the page
/// ([requestOf]): nothing of the browser's, so it runs on the VM and under
/// node too.
library;

import 'package:twk_term/emulator.dart';

/// What the page's `Answers` ask of the emulator's answers policy: the
/// queries in [deny] (`synchronizedOutput`, `graphemes`, `inBandResize`,
/// `margins`, `colorSchemeReports`, `colors`, `deviceAttributes`) are not
/// answered, XTVERSION says [version] (none where null) and `CSI 16 t`
/// answers where [cellSize] and the kitty keyboard protocol is spoken where
/// [kittyKeyboard].
AnswersPolicy answersPolicyOf({
  Set<String> deny = const {},
  String? version,
  bool cellSize = false,
  bool kittyKeyboard = true,
}) => AnswersPolicy(
  unrecognisedModes: {
    if (deny.contains('synchronizedOutput')) 2026,
    if (deny.contains('graphemes')) 2027,
    if (deny.contains('margins')) 69,
    if (deny.contains('colorSchemeReports')) 2031,
  },
  inBandResize: !deny.contains('inBandResize'),
  deviceAttributes: !deny.contains('deviceAttributes'),
  colorQueries: deny.contains('colors')
      ? ColorQueries.deny
      : ColorQueries.answer,
  version: version,
  cellSize: cellSize,
  kittyKeyboard: kittyKeyboard,
);

/// What of the page's `Answers` the facade acts on besides the emulator's
/// policy: which requests of the program it passes to the page.
final class FacadeAnswers {
  /// Answers as the page sends them.
  const FacadeAnswers({
    this.deny = const {},
    this.version,
    this.cellSize = false,
    this.kittyKeyboard = false,
    this.notifications = false,
    this.progress = false,
    this.pointerShapes = false,
    this.clipboard = false,
    this.images,
  });

  /// Nothing answered, nothing passed on: until the page says what to.
  static const nothing = FacadeAnswers();

  /// The queries not answered.
  final Set<String> deny;

  /// XTVERSION's name, null for no answer.
  final String? version;

  /// Whether `CSI 16 t` is answered.
  final bool cellSize;

  /// Whether kitty's keyboard protocol is spoken: its query answered, its
  /// flags honoured.
  final bool kittyKeyboard;

  /// Whether OSC 777 notifications are passed on.
  final bool notifications;

  /// Whether OSC 9;4 progress is passed on.
  final bool progress;

  /// Whether OSC 22 changes the pointer's shape.
  final bool pointerShapes;

  /// Whether OSC 52 writes are passed on.
  final bool clipboard;

  /// The one protocol whose images are kept and drawn: the page's
  /// `graphics`; null where it is `none` or missing.
  final ImageProtocol? images;

  /// The emulator's policy for these answers.
  AnswersPolicy get policy => answersPolicyOf(
    deny: deny,
    version: version,
    cellSize: cellSize,
    kittyKeyboard: kittyKeyboard,
  );
}

/// The pointer's shape OSC 22 names, a CSS cursor name: null for the
/// terminal's own (an empty name), `none` (a name that is no cursor's) for
/// anything else.
String? pointerShapeOf(String name) {
  if (name.isEmpty) {
    return null;
  }
  return RegExp(r'^[a-z][a-z-]*$').hasMatch(name) ? name : 'none';
}

/// What the program asks of the page by [event], as `onRequest` of the
/// facade hands it (`{type: 'notify' | 'progress' | 'clipboard' | 'title' |
/// 'cwd', ...}`), where [answers] pass it on; null for any other event.
Map<String, Object?>? requestOf(TerminalEvent event, FacadeAnswers answers) {
  switch (event) {
    case NotificationRequested(:final title, :final body)
        // an OSC 9 notification has no title: the page's policy is for
        // OSC 777's
        when answers.notifications && title.isNotEmpty:
      return {'type': 'notify', 'title': title, 'body': body};
    case ProgressChanged(:final state, :final percent)
        when answers.progress && state >= 0 && state <= 4:
      return {
        'type': 'progress',
        'state': state,
        'percent': state == 0 || state == 3 ? null : percent,
      };
    case ClipboardWrite(:final text) when answers.clipboard:
      return {'type': 'clipboard', 'text': text};
    // what the program says of itself: no policy of the page's
    case TitleChanged(:final title):
      return {'type': 'title', 'title': title};
    case WorkingDirectoryChanged(:final uri):
      return {'type': 'cwd', 'uri': uri.toString()};
    default:
      return null;
  }
}
