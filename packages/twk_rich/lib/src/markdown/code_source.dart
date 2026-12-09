/// The lines of a block of code that streams in, given to a highlighter as
/// they come: [FedCode].
library;

import '../highlight/highlight.dart';
import 'nodes.dart';
import 'streamed.dart';

/// A [Highlighter] of the code of a block of a stream, which it is given
/// the lines of that a later version of the block has more: those after
/// the lines the version before it had finished, so that a block that
/// streams in costs the lines it adds and not the lines it has.
final class FedCode {
  /// The code of [block], in [language].
  FedCode(Language language, MdCodeBlock block)
    : source = Highlighter(language, block.code),
      info = block.info,
      lineage = block.lineage,
      fed = block.lineCount,
      finished = block.finishedLineCount {
    fedLines += source.lineCount;
  }

  /// The lines, those of the block and, after them, an empty one.
  final Highlighter source;

  /// The info string of the block.
  final String info;

  /// What the versions of the block share ([MdCodeBlock.lineage]).
  final Object? lineage;

  /// How many lines of the block the highlighter has.
  int fed;

  /// How many of them no text added later changes.
  int finished;

  /// Whether [block] is a later version of the block this has the lines
  /// of.
  bool continuedBy(MdCodeBlock block) =>
      lineage != null &&
      identical(block.lineage, lineage) &&
      block.info == info &&
      block.finishedLineCount >= finished;

  /// Gives the highlighter the lines [block], a later version of the block,
  /// has more than those this knew to be finished, and the line after
  /// them, which may have been the start of a line. The index of the first
  /// line that is not what it was.
  int extend(MdCodeBlock block) {
    final from = finished;
    final lines = Highlighter.splitLines(block.linesFrom(from).join());
    fedLines += lines.length;
    source.replaceLines(from, source.lineCount, lines);
    fed = block.lineCount;
    finished = block.finishedLineCount;
    return from;
  }
}
