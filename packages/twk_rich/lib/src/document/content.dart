import 'dart:typed_data';

import 'package:twk_core/twk_core.dart';

/// A link over a range of one pane's text.
final class DocLink {
  /// A link over `[start, end)` of the pane [paneId] to [destination].
  const DocLink(
    this.start,
    this.end,
    this.destination, {
    this.title,
    this.paneId = 0,
  });

  /// Where it starts: a UTF-16 offset into the pane's `rawText`.
  final int start;

  /// Where it ends, past its last code unit.
  final int end;

  /// Where it leads.
  final String destination;

  /// Its title, if it has one.
  final String? title;

  /// The pane it is in.
  final int paneId;

  @override
  bool operator ==(Object other) =>
      other is DocLink &&
      other.start == start &&
      other.end == end &&
      other.destination == destination &&
      other.title == title &&
      other.paneId == paneId;

  @override
  int get hashCode => Object.hash(start, end, destination, title, paneId);

  @override
  String toString() => 'DocLink($start, $end, $destination)';
}

/// What a pane is drawn from: the text and the pens of it, with no
/// selection and no search match (those are laid over it when drawn).
sealed class DocContent {
  const DocContent();

  /// The text the content is made of, as the painter is given it.
  String get text;
}

/// Mixed rich text (Markdown, table cells): runs of text, each with its pen.
final class SpanDocContent extends DocContent {
  /// The content of [spans], in order.
  const SpanDocContent(this.spans);

  /// The runs.
  final List<(String, Pen)> spans;

  @override
  String get text {
    if (spans.length == 1) {
      return spans[0].$1;
    }
    final out = StringBuffer();
    for (final (text, _) in spans) {
      out.write(text);
    }
    return out.toString();
  }
}

/// A line of code or a diff, held as one [String] and the packed runs of
/// its tokens (`end << 8 | pen`, as [TextPainter.setPackedRuns] reads
/// them): no `substring` and no object for a token.
final class PackedDocContent extends DocContent {
  /// The content of [text] with [runs] (from [runOffset], [runCount] of
  /// them, to the end of the list when null), their pens in [palette].
  ///
  /// [baseOffset] is where [text] starts in the source whose offsets the
  /// runs end at: a window of a very long line is given with it.
  const PackedDocContent(
    this.text,
    this.runs,
    this.palette, {
    this.runOffset = 0,
    this.runCount,
    this.baseOffset = 0,
  });

  @override
  final String text;

  /// The words of the runs.
  final Uint32List runs;

  /// The pens the runs name by index.
  final List<Pen> palette;

  /// The first run's index in [runs].
  final int runOffset;

  /// How many runs; null for those to the end of [runs].
  final int? runCount;

  /// Where [text] starts in the source of the runs.
  final int baseOffset;

  /// Gives the content to [painter], without a copy of the text.
  void applyTo(TextPainter painter) => painter.setPackedRuns(
    text,
    runs,
    palette: palette,
    runOffset: runOffset,
    runCount: runCount,
    baseOffset: baseOffset,
  );
}

/// What a row of an item draws around its panes: the bars of a quote, the
/// marker of a list item, a tree's guides, the frame of a table.
final class DocRowChrome {
  /// A chrome [width] columns wide: [leading] is drawn on each row of the
  /// item, [firstRow] instead of it on its first.
  const DocRowChrome({
    this.width = 0,
    this.leading = const [],
    this.firstRow,
  });

  /// The columns it takes left of the panes.
  final int width;

  /// Its runs on every row.
  final List<(String, Pen)> leading;

  /// Its runs on the first row, where they differ (a list's bullet).
  final List<(String, Pen)>? firstRow;
}

/// One column of a text item: a text with what is drawn beside it.
final class DocPane {
  /// A pane of [content], whose characters [rawText] has too.
  ///
  /// [rawText] keeps the `\t` the content has, in UTF-16: it is what is
  /// searched and copied. Left out, it is the text of [content], made when
  /// first read: of content in many runs that is a copy of it, which a pane
  /// that is drawn and never searched or selected does not need.
  DocPane({
    required this.id,
    required this.content,
    String? rawText,
    this.tabWidth = 1,
    this.tabOriginCol = 0,
    this.gutterWidth = 0,
    this.gutterSpans = const [],
    this.gutterEveryRow = false,
    this.selectable = true,
    this.align = TextAlign.left,
    this.background,
    this.links = const [],
  }) : _rawText = rawText,
       assert(
         rawText == null || content.text == rawText,
         'content and rawText of pane $id are the same characters',
       );

  /// Names it in its item (the column, the side).
  final int id;

  /// What is drawn.
  final DocContent content;

  String? _rawText;

  /// The text of [content], for search and copy.
  String get rawText => _rawText ??= content.text;

  /// The columns a tab advances to a multiple of.
  final int tabWidth;

  /// The column [rawText] starts at, for the tabs of a horizontal slice of
  /// a very long line to stop where the whole line's would.
  final int tabOriginCol;

  /// The columns of the gutter (line numbers), which is neither selected
  /// nor searched.
  final int gutterWidth;

  /// What the gutter draws.
  final List<(String, Pen)> gutterSpans;

  /// Whether the gutter is drawn on every row of the pane rather than the
  /// first (the line between the columns of a table).
  final bool gutterEveryRow;

  /// Whether a press can start a selection in the pane. False for a pane
  /// that only draws (the line between the sides of a diff): a press on it
  /// starts in the nearest pane that is selectable, by column.
  final bool selectable;

  /// How its rows are aligned.
  final TextAlign align;

  /// The pen under the whole pane.
  final Pen? background;

  /// Its links.
  final List<DocLink> links;
}
