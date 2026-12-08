import 'package:twk/twk.dart';

import 'content.dart';
import 'rich_document.dart';

/// What identifies an item of a document across changes of its index.
typedef DocItemKey = Object;

/// What [RichDocument.buildItem] is told of where the item is drawn.
final class DocBuildContext {
  /// A context of columns [width] wide.
  const DocBuildContext({required this.width});

  /// The columns the item may take.
  final int width;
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
    this.chrome,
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

  /// What is drawn around its rows.
  final DocRowChrome? chrome;

  /// What is written between its panes when it is copied.
  final String copySeparator;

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
    super.estimatedHeight,
  });

  /// What it shows.
  final Widget widget;
}
