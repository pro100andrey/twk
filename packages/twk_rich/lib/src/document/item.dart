import 'package:twk/twk.dart';

import 'content.dart';
import 'rich_document.dart';

/// What identifies an item of a document across changes of its index.
typedef DocItemKey = Object;

/// What [RichDocument.buildItem] is told of where the item is drawn.
final class DocBuildContext {
  /// A context of columns [width] wide.
  const DocBuildContext({required this.width, this.segmenter});

  /// The columns the item may take.
  final int width;

  /// What measures and breaks its text, the terminal's; null where it is not
  /// known.
  final TextSegmenter? segmenter;
}

/// One item of a document: a block, a line.
sealed class DocItem {
  /// An item known by [key], thought [estimatedHeight] rows high.
  const DocItem({required this.key, this.estimatedHeight = 1, this.rowFill});

  /// Its identity.
  final DocItemKey key;

  /// Its height in rows, before it is measured.
  final int estimatedHeight;

  /// The pen under its whole rows, if any.
  final Pen? rowFill;

  /// Writes the text a copy takes of the item from [start] to [end]
  /// (clamped to the text) to [out], of the pane [paneId] where it has
  /// panes; see [TextDocItem.writeText] and [WidgetDocItem.plainText].
  void writePlainText(int start, int end, StringSink out, {int? paneId}) =>
      switch (this) {
        final TextDocItem text => text.writeText(
          start,
          end,
          out,
          paneId: paneId,
        ),
        // a pane lock is of text items
        final WidgetDocItem widget =>
          paneId == null && widget.plainText != null
              ? _writeRange(widget.plainText!, start, end, out)
              : null,
      };
}

/// An item of text, drawn directly by a view's painters: no widget and no
/// element for it.
final class TextDocItem extends DocItem {
  /// An item of [panes].
  const TextDocItem({
    required super.key,
    required this.panes,
    this.wrap = TextWrap.none,
    this.indentLeft = 0,
    this.indentRight = 0,
    this.paneWidths,
    this.chrome,
    this.footer,
    this.lockPanes = true,
    this.copySeparator = '\t',
    super.estimatedHeight,
    super.rowFill,
  });

  /// Its panes, side by side in this order.
  final List<DocPane> panes;

  /// How its rows break.
  final TextWrap wrap;

  /// The columns left empty before the panes.
  final int indentLeft;

  /// The columns left empty after the panes.
  final int indentRight;

  /// The columns each pane takes, its gutter included, one for each pane,
  /// side by side from the left; null for panes that share the room
  /// equally (a diff's two sides). The last may be cut by the room.
  final List<int>? paneWidths;

  /// What is drawn around its rows.
  final DocRowChrome? chrome;

  /// The runs drawn on a row of their own under the last row of its panes,
  /// after the chrome (the rule under the header of a table): text of
  /// no pane, neither selected nor searched nor copied.
  final List<(String, Pen)>? footer;

  /// Whether a selection that starts in one of its panes stays in that pane
  /// through the items after it (the sides of a diff); false for panes that
  /// are cells of a row, which a selection crosses.
  final bool lockPanes;

  /// What is written between its panes when it is copied.
  final String copySeparator;

  /// The column and the width of the pane [k] (gutter included) in a row
  /// [width] columns wide.
  (int, int) paneSpan(int width, int k) =>
      (paneColumn(width, k), paneWidth(width, k));

  /// The column of the pane [k] in a row [width] columns wide: the first
  /// of [paneSpan], with no record made for it.
  int paneColumn(int width, int k) {
    final lead = indentLeft + (chrome?.width ?? 0);
    final widths = paneWidths;
    if (widths != null) {
      var x = 0;
      for (var i = 0; i < k; i++) {
        x += widths[i];
      }
      return lead + x;
    }
    final avail = width - lead - indentRight < 0
        ? 0
        : width - lead - indentRight;
    return lead + k * (avail ~/ panes.length);
  }

  /// The width of the pane [k] (gutter included) in a row [width] columns
  /// wide: the second of [paneSpan], with no record made for it.
  int paneWidth(int width, int k) {
    final lead = indentLeft + (chrome?.width ?? 0);
    final avail = width - lead - indentRight < 0
        ? 0
        : width - lead - indentRight;
    final widths = paneWidths;
    if (widths != null) {
      var x = 0;
      for (var i = 0; i < k; i++) {
        x += widths[i];
      }
      final w = widths[k];
      final room = avail - x;
      return room < 0 ? 0 : (w < room ? w : room);
    }
    final n = panes.length;
    final each = avail ~/ n;
    return k == n - 1 ? avail - k * each : each;
  }

  /// The pane [id], null if it has none.
  DocPane? paneById(int id) {
    for (final pane in panes) {
      if (pane.id == id) {
        return pane;
      }
    }
    return null;
  }

  /// Writes the text from [start] to [end] (clamped to the text) to [out]:
  /// of the pane [paneId], or with none of all the panes' `rawText` with
  /// [copySeparator] between them, whose offsets run through the
  /// separators too.
  void writeText(int start, int end, StringSink out, {int? paneId}) {
    if (paneId != null) {
      final text = paneById(paneId)?.rawText;
      if (text != null) {
        _writeRange(text, start, end, out);
      }
      return;
    }
    var base = 0;
    for (var i = 0; i < panes.length; i++) {
      if (i > 0) {
        _writeRange(copySeparator, start - base, end - base, out);
        base += copySeparator.length;
      }
      final text = panes[i].rawText;
      _writeRange(text, start - base, end - base, out);
      base += text.length;
    }
  }
}

void _writeRange(String text, int start, int end, StringSink out) {
  final s = start < 0 ? 0 : start;
  final e = end > text.length ? text.length : end;
  if (s < e) {
    out.write(text.substring(s, e));
  }
}

/// An item of any widget (an image, a renderer of a block of its own).
final class WidgetDocItem extends DocItem {
  /// An item that shows [widget].
  const WidgetDocItem({
    required super.key,
    required this.widget,
    this.plainText,
    super.estimatedHeight,
  });

  /// What it shows.
  final Widget widget;

  /// The text a copy takes of it where it is not mounted, or mounted with no
  /// selectable text in it (the alt of an image); null for none. A mounted
  /// widget with selectable text of its own gives that text instead.
  final String? plainText;
}
