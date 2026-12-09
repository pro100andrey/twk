/// What a [Highlighter] reads its lines from: [LineSource].
///
/// @docImport '../highlight/highlighter.dart';
library;

/// Lines of text read by index, each without its line break.
///
/// Offsets inside a line are UTF-16 code units of [line], whatever the text
/// is kept as.
abstract interface class LineSource {
  /// How many lines there are, at least one: text that ends in a line break
  /// ends in an empty line.
  int get lineCount;

  /// The text of line [index], without its line break.
  String line(int index);

  /// The text of line [index] as [line] has it, for a line read once on the
  /// way through the lines (lexing them, measuring them): a source that
  /// keeps the lines lately asked for does not keep this one, so that going
  /// through them all does not drive out those in view.
  String readLine(int index);

  /// The length of [line] in UTF-16 code units, which a source that can may
  /// tell without making the string.
  int lineLength(int index);
}
