/// What [MarkdownView] and [markdownLines] both make of a block: the links
/// of its inlines, and the markers of its lists.
///
/// @docImport 'markdown_lines.dart';
/// @docImport 'markdown_view.dart';
library;

import 'package:twk/twk.dart';

import 'nodes.dart';

/// A link or an image of a paragraph, a heading or a table cell: the text
/// it covers, from `start` to `end` of the paragraph's, where it leads and
/// its title.
typedef InlineLink = ({int start, int end, String destination, String? title});

/// The marker of each item of [list], a list [depth] lists deep, and the
/// markers its column is as wide as the widest of: all the different
/// bullets, the widest number (in columns of [segmenter], a plain one's
/// where null). The bullets are [glyphs]' [Glyphs.bullet] and
/// [Glyphs.taskPending] in turn, a task's box its checkbox marks.
({List<String> markers, List<String> column}) listMarkers(
  MdList list,
  int depth, [
  Glyphs glyphs = Glyphs.unicode,
  ThemeMarks? marks,
  TextSegmenter? segmenter,
]) {
  final texts = ListMarkerTexts(depth, glyphs, marks, segmenter);
  final items = list.items;
  final markers = [
    for (var k = 0; k < items.length; k++)
      texts.of(list.start, list.marker, k, items[k].checked),
  ];
  final column = ListColumn(list.start != null, texts);
  markers.forEach(column.add);
  return (markers: markers, column: column.column);
}

/// The marks of the items of the lists a list [depth] lists deep has: what
/// `listMarkers` makes its markers of, one at a time.
final class ListMarkerTexts {
  /// The texts of a list [depth] deep, [glyphs]' by [marks], measured by
  /// [segmenter] (a plain one's where null).
  factory ListMarkerTexts(
    int depth, [
    Glyphs glyphs = Glyphs.unicode,
    ThemeMarks? marks,
    TextSegmenter? segmenter,
  ]) {
    final seg = segmenter ?? _plainSegmenter;
    final m = marks ?? ThemeMarks.ofObject(null, seg);
    final bullet = m.text(Marks.bullet, glyphs);
    return ListMarkerTexts._(
      seg,
      [bullet, m.text(Marks.taskPending, glyphs), bullet],
      depth,
      m.text(Marks.checkboxOpen, glyphs),
      m.text(Marks.checkboxClose, glyphs),
      m.text(Marks.checkboxOn, glyphs),
      m.text(Marks.checkboxOff, glyphs),
    );
  }

  ListMarkerTexts._(
    this._seg,
    this._bullets,
    this.depth,
    this._open,
    this._close,
    this._on,
    this._off,
  );

  final TextSegmenter _seg;
  final List<String> _bullets;

  /// How deep the list is.
  final int depth;
  final String _open;
  final String _close;
  final String _on;
  final String _off;

  String _box(bool checked) => '$_open${checked ? _on : _off}$_close';

  /// The marker of the item [k] of a list that starts at [start] (null for
  /// a bullet list) and has [delimiter]; [checked] is its box.
  String of(int? start, String delimiter, int k, bool? checked) => switch ((
    start,
    checked,
  )) {
    (null, null) => _bullets[depth % _bullets.length],
    (null, final checked?) => _box(checked),
    (final start?, null) => '${start + k}$delimiter',
    (final start?, final checked?) => '${start + k}$delimiter ${_box(checked)}',
  };

  /// The columns [marker] is wide.
  int width(String marker) => _seg.width(marker);
}

/// What the markers of a list, taken one after the other, are as wide as
/// the widest of: all the different bullets, or the widest number.
final class ListColumn {
  /// A column of an ordered list where [ordered], measured by `texts`.
  ListColumn(this.ordered, this._texts);

  /// Whether the list is numbered.
  final bool ordered;
  final ListMarkerTexts _texts;
  final _all = <String>[];
  var _widest = -1;

  /// Takes the marker of the next item.
  void add(String marker) {
    if (ordered) {
      final width = _texts.width(marker);
      if (_widest < 0 || width > _widest) {
        _widest = width;
        _all
          ..clear()
          ..add(marker);
      }
    } else if (!_all.contains(marker)) {
      _all.add(marker);
    }
  }

  /// The markers the column is as wide as the widest of.
  List<String> get column => List.of(_all);

  /// The column with the same markers taken.
  ListColumn copy() => ListColumn(ordered, _texts)
    .._all.addAll(_all)
    .._widest = _widest;
}

// what measures the marks of a list drawn with no terminal to ask
final _plainSegmenter = TextSegmenter();
