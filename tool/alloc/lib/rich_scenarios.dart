/// Apps of twk_rich at the sizes its spec names (`twk-rich-vnext` 10.2):
/// selection over a long document, Markdown streamed in small pieces and
/// read from hostile text, code, diffs and JSON scrolled, images drawn in
/// blocks. [richScenarios] joins `appScenarios`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/twk_rich.dart';

import 'app_run.dart';
import 'app_scenarios.dart' show AppScenario;

const _keyEnd = [0x1B, 0x5B, 0x46];
const _keyHome = [0x1B, 0x5B, 0x48];

List<int> _mouse(int code, int x, int y, {bool release = false}) =>
    ascii.encode('\x1b[<$code;${x + 1};${y + 1}${release ? 'm' : 'M'}');

/// [n] lines of Dart-like source, each a little different.
String _source(int n) {
  final b = StringBuffer();
  for (var i = 0; i < n; i++) {
    b.writeln(
      'final value$i = compute($i, "text $i", [1, 2, 3]); // line $i of the '
      'file, long enough to wrap in a window of 80 columns or so, ok',
    );
  }
  return b.toString();
}

final richScenarios = <AppScenario>[
  AppScenario(
    'rich-select-drag-100k',
    'a mouse drag a frame over 100k wrapped lines of a CodeView, pressed '
        'again every 60 frames',
    (w, h) async {
      final r = await AppRun.start(
        SelectionArea(
          child: CodeView.source(
            SourceDocument.fromString(_source(100000)),
            language: languageNamed('dart'),
            wrap: TextWrap.word,
          ),
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          final k = (i - 1) % 60;
          if (k == 0) {
            r.input(_mouse(0, 2, 2));
          } else {
            r.input(_mouse(32, (2 + k * 3) % w, (2 + k) % h));
          }
          if (k == 59) {
            r.input(_mouse(0, 2, 2, release: true));
          }
          return r.pump();
        },
      );
    },
  ),
  _streamed(
    'markdown-stream-table-500',
    'a table of 500 rows streamed into a MarkdownView in pieces of 16 bytes',
    '| name | value | note |\n|------|------:|------|\n'
        '${_lines(500, (i) => '| row $i | ${i * 7} | note $i |')}\n',
  ),
  _streamed(
    'markdown-stream-list-500',
    'a list of 500 items streamed into a MarkdownView in pieces of 16 bytes',
    '${_lines(500, (i) => '- item $i of the list, with *emphasis*')}\n',
  ),
  _streamed(
    'markdown-stream-mega-paragraph-100k',
    'one paragraph of 100k characters streamed in pieces of 16 bytes',
    '${'word ' * 20000}\n',
  ),
  _streamed(
    'markdown-dos-autolink',
    'www.a_ x 50k (one unterminated autolink candidate) streamed in pieces '
        'of 1 KB',
    '${'www.a_' * 50000}\n',
    piece: 1024,
  ),
  _streamed(
    'markdown-dos-trailing-blanks',
    'a paragraph followed by 50k lines of only blanks, in pieces of 1 KB',
    'para\n${' \n' * 50000}',
    piece: 1024,
  ),
  AppScenario(
    'code-scroll-100k',
    'a CodeView over a SourceDocument of 100k lines scrolled by Down and Up',
    (w, h) async {
      final r = await AppRun.start(
        CodeView.source(
          SourceDocument.fromString(_source(100000)),
          language: languageNamed('dart'),
          lineNumbers: true,
          autofocus: true,
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.input(i % 400 < 200 ? keyDown : keyUp);
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'highlight-100k-jump-end',
    'a CodeView of 100k lines jumping between its start and its end (End, '
        'Home): the lexer reaches the window from the nearest checkpoint',
    (w, h) async {
      final r = await AppRun.start(
        CodeView.source(
          SourceDocument.fromString(_source(100000)),
          language: languageNamed('dart'),
          autofocus: true,
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.input(i.isOdd ? _keyEnd : _keyHome);
          return r.pump();
        },
      );
    },
    steps: 100,
  ),
  AppScenario(
    'diff-align-10k',
    'a side-by-side DiffView of 10k lines with every 7th changed, scrolled '
        'by Down and Up',
    (w, h) async {
      final a = [for (var i = 0; i < 10000; i++) 'line $i of the text'];
      final b = [
        for (var i = 0; i < 10000; i++)
          if (i % 7 == 0)
            'line $i of the changed text'
          else
            'line $i of the text',
      ];
      final r = await AppRun.start(
        DiffView(
          Diff.between(a.join('\n'), b.join('\n'), context: 10000),
          layout: DiffLayout.sideBySide,
          autofocus: true,
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.input(i % 400 < 200 ? keyDown : keyUp);
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'json-expand-100k',
    'a JsonView of an array of 100k numbers inside an object, scrolled by '
        'Down and Up with its root expanded',
    (w, h) async {
      final text = jsonEncode({
        'name': 'big',
        'items': [for (var i = 0; i < 100000; i++) i],
        'rest': {for (var i = 0; i < 1000; i++) 'key$i': 'value $i'},
      });
      final r = await AppRun.start(
        JsonView.parse(text, autofocus: true),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.input(i % 400 < 200 ? keyDown : keyUp);
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'image-blocks-alpha-blit',
    'a bitmap with an alpha channel in half blocks, a new bitmap of 4 '
        'a frame, so that its pens come and go',
    (w, h) async {
      final shown = ValueNotifier<int>(0);
      final frames = [for (var k = 0; k < 4; k++) _alphaBitmap(k)];
      final r = await AppRun.start(
        ValueListenableBuilder<int>(
          valueListenable: shown,
          builder: (_, k, _) => Image.bitmap(
            frames[k % 4],
            forceBlocks: true,
            blockMode: BlockMode.half,
            fit: ImageFit.fill,
          ),
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.clock.run(() => shown.value = i);
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'image-resize-drag-60fps',
    'a 400 x 300 bitmap in blocks, its box a cell wider or narrower every '
        'frame, as a resized window or a dragged divider makes it',
    (w, h) async {
      final width = ValueNotifier<int>(40);
      final bitmap = _alphaBitmap(0, w: 400, h: 300);
      final r = await AppRun.start(
        ValueListenableBuilder<int>(
          valueListenable: width,
          builder: (_, v, _) => Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: v,
              child: Image.bitmap(bitmap, forceBlocks: true),
            ),
          ),
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          final k = i % 80;
          r.clock.run(() => width.value = 20 + (k < 40 ? k : 80 - k));
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
];

String _lines(int n, String Function(int i) line) =>
    [for (var i = 0; i < n; i++) line(i)].join('\n');

/// [text] streamed into a MarkdownView in pieces of [piece] bytes, from the
/// start again after the last.
AppScenario _streamed(
  String name,
  String about,
  String text, {
  int piece = 16,
}) {
  final pieces = (text.length / piece).ceil();
  return AppScenario(name, about, (w, h) async {
    var stream = MarkdownStream();
    final changed = ValueNotifier<int>(0);
    final r = await AppRun.start(
      ValueListenableBuilder<int>(
        valueListenable: changed,
        builder: (_, _, _) => SingleChildScrollView(
          child: MarkdownView.stream(stream, mode: RichScrollMode.inline),
        ),
      ),
      width: w,
      height: h,
    );
    return (
      r,
      (int i) {
        final at = (i - 1) % pieces;
        if (at == 0) {
          final old = stream;
          stream = MarkdownStream();
          r.clock.run(() => changed.value++);
          old.dispose();
        }
        final from = at * piece;
        stream.add(text.substring(from, (from + piece).clamp(0, text.length)));
        return r.pump();
      },
    );
  }, steps: pieces < 150 ? pieces : 150);
}

/// A 64 x 64 bitmap of soft-edged discs with alpha, [k] moving them.
Bitmap _alphaBitmap(int k, {int w = 64, int h = 64}) {
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final dx = x - w / 2 - k * 3;
      final dy = y - h / 2;
      final d = (dx * dx + dy * dy) / (w * w / 4);
      final a = d >= 1 ? 0 : ((1 - d) * 255).round();
      final i = (y * w + x) * 4;
      px[i] = (x * 255 ~/ w + k * 40) & 255;
      px[i + 1] = y * 255 ~/ h;
      px[i + 2] = 128;
      px[i + 3] = a;
    }
  }
  return Bitmap.fromRgba(w, h, px);
}
