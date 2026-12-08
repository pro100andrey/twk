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
  final seg = segmenter ?? _plainSegmenter;
  final m = marks ?? ThemeMarks.ofObject(null, seg);
  final bullet = m.text(Marks.bullet, glyphs);
  final bullets = [bullet, m.text(Marks.taskPending, glyphs), bullet];
  final open = m.text(Marks.checkboxOpen, glyphs);
  final close = m.text(Marks.checkboxClose, glyphs);
  final on = m.text(Marks.checkboxOn, glyphs);
  final off = m.text(Marks.checkboxOff, glyphs);
  final items = list.items;
  final start = list.start;
  String box(bool checked) => '$open${checked ? on : off}$close';
  final markers = [
    for (var k = 0; k < items.length; k++)
      switch ((start, items[k].checked)) {
        (null, null) => bullets[depth % bullets.length],
        (null, final checked?) => box(checked),
        (final start?, null) => '${start + k}${list.marker}',
        (final start?, final checked?) =>
          '${start + k}${list.marker} ${box(checked)}',
      },
  ];
  final column = start == null
      ? markers.toSet().toList()
      : [
          markers.reduce(
            (a, b) => seg.width(b) > seg.width(a) ? b : a,
          ),
        ];
  return (markers: markers, column: column);
}

// what measures the marks of a list drawn with no terminal to ask
final _plainSegmenter = TextSegmenter();
