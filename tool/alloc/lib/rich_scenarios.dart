/// Apps of twk_rich at the sizes its spec names (`twk-rich-vnext` 10.2):
/// selection over a long document, Markdown streamed in small pieces and
/// read from hostile text, code, diffs and JSON scrolled, images drawn in
/// blocks. [richScenarios] joins `appScenarios`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/twk_rich.dart';

import 'app_run.dart';
import 'app_scenarios.dart' show AppScenario;
import 'profiler.dart';

const _keyRight = [0x1B, 0x5B, 0x43];
const _keyLeft = [0x1B, 0x5B, 0x44];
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

/// The bytes of the select-all of `rich-copy-100k`: the whole source.
int _copiedBytes() => utf8.encode(_source(100000)).length;

/// The time of a toggle of the 100k-item array of the 50 MB JSON document
/// alone (`json-toggle-100k`): [n] expansions and [n] folds through
/// `JsonController.toggle`, as `json-50mb-parse-expand-100k` calls it, but
/// no frame pumped between them. Each is timed by itself, in ns; the
/// `overhead` is an empty `clock.run`, which every toggle is inside of.
Future<({List<int> expand, List<int> fold, int overhead})> timeToggles(
  int w,
  int h,
  int n,
) async {
  final c = JsonController();
  final r = await AppRun.start(
    JsonView.parse(_json50mb(), controller: c, autofocus: true),
    width: w,
    height: h,
  );
  // as the scenario starts: one toggle and a frame, which loads the
  // document; from then on toggles only
  void toggle() => r.clock.run(() => c.toggle(r'$.items'));
  toggle();
  r.pump();
  for (var i = 0; i < 400; i++) {
    toggle();
  }
  final sw = Stopwatch();
  final expand = <int>[];
  final fold = <int>[];
  for (var i = 0; i < 2 * n; i++) {
    final expanding = !c.isExpanded(r'$.items');
    sw
      ..reset()
      ..start();
    toggle();
    sw.stop();
    (expanding ? expand : fold).add(
      sw.elapsedTicks * 1000000000 ~/ sw.frequency,
    );
  }
  final empty = <int>[];
  for (var i = 0; i < n; i++) {
    sw
      ..reset()
      ..start();
    r.clock.run(() {});
    sw.stop();
    empty.add(sw.elapsedTicks * 1000000000 ~/ sw.frequency);
  }
  await r.stop();
  if (expand.isEmpty || fold.isEmpty) {
    throw StateError('the array never toggled: the document did not load');
  }
  return (expand: expand, fold: fold, overhead: _med(empty));
}

int _med(List<int> v) => (List.of(v)..sort())[v.length ~/ 2];

/// The scenarios whose style table must not grow over their steady frames
/// (`alloc.dart` asserts it, as for a `quiet` one): pens and styles that
/// come and go with the frames are interned and swept, not accumulated.
const styleStable = {
  'image-blocks-alpha-blit',
  'image-webp-vp8',
  'image-webp-vp8l',
};

/// Counters a scenario reads from what it built, by scenario name, set by
/// its `start` (`--probe` reads them before and after single steps).
final richProbes = <String, Map<String, int> Function()>{};

/// With `--trace`, the profiler and classes a scenario may trace its own
/// start with (`code-scroll-*`: its first 300 frames), and what it found.
Profiler? startTracer;
var startTraceClasses = const <String>[];
var startTraceFrames = 5;
List<({String cls, int count, String stack})> startTraced = const [];

final richScenarios = <AppScenario>[
  AppScenario(
    'rich-select-drag-100k',
    'a mouse drag a frame over 100k wrapped lines of a CodeView, pressed '
        'again every 60 frames',
    (w, h) async {
      final pool = PainterPool();
      // the lines of the window and around: what their painters have
      // broken into lines, which a layout (TextInvalidation.layout) adds to
      richProbes['rich-select-drag-100k'] = () => {
        'linesBroken': _linesBroken(pool),
        'painters': pool.size,
        ..._linesBrokenByKey(pool),
      };
      final r = await AppRun.start(
        SelectionArea(
          child: CodeView.source(
            SourceDocument.fromString(_source(100000)),
            language: languageNamed('dart'),
            wrap: TextWrap.word,
            pool: pool,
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
  AppScenario(
    'rich-select-drag-control-100k',
    'the events of rich-select-drag-100k over the same CodeView without a '
        'SelectionArea (nothing selects, no frame is written): what the '
        'events cost in the harness and the app shell alone',
    (w, h) async {
      final r = await AppRun.start(
        CodeView.source(
          SourceDocument.fromString(_source(100000)),
          language: languageNamed('dart'),
          wrap: TextWrap.word,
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
  AppScenario(
    'rich-select-drag-control-frame-100k',
    'the events of rich-select-drag-100k over the same CodeView without a '
        'SelectionArea, a foreground CellPainter painting the cells the drag '
        'selects (same rows and columns, the theme selection background) '
        'from state the step sets, so a frame of about the bytes of the drag '
        'is written: the drag less this is the selection itself',
    (w, h) async {
      const lines = 100000;
      final painter = _DragPaint(_lineWidths(lines));
      final r = await AppRun.start(
        CustomPaint(
          foregroundPainter: painter,
          child: CodeView.source(
            SourceDocument.fromString(_source(lines)),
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
            painter.select(2, 2, null, null);
          } else {
            final x = (2 + k * 3) % w;
            final y = (2 + k) % h;
            r.input(_mouse(32, x, y));
            painter.select(2, 2, x, y);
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
  _codeScroll('code-scroll-100k', 100000),
  _codeScroll('code-scroll-10k', 10000),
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
    'rich-copy-100k',
    'Alt+C of a SelectionArea over a select-all of 100k lines of a '
        'CodeView (11 MB): the selection is written to the clipboard '
        'writer as a stream, under a policy that lets all of it through',
    (w, h) async {
      final area = SelectionAreaController();
      final r = await AppRun.start(
        SelectionArea(
          controller: area,
          copyKey: 'alt+c',
          clipboardPolicy: const ClipboardPolicy(maxOsc52WireBytes: 1 << 30),
          child: CodeView.source(
            SourceDocument.fromString(_source(100000)),
            language: languageNamed('dart'),
            controller: CodeController(selectionArea: area),
            autofocus: true,
          ),
        ),
        width: w,
        height: h,
      );
      r.clock.run(area.selectAll);
      r.pump();
      return (
        r,
        (int i) {
          r.input([0x1B, 0x63]);
          return r.pump();
        },
      );
    },
    unit: 'copy',
    steps: 20,
    payload: _copiedBytes,
  ),
  AppScenario(
    'highlight-1mb-line',
    'a CodeView of one JSON line of 1 MB, scrolled sideways by Right and '
        'Left',
    (w, h) async {
      final b = StringBuffer('[');
      for (var i = 0; b.length < 1 << 20; i++) {
        b.write('{"id":$i,"name":"item $i","tags":["a","b"],"ok":true},');
      }
      b.write('0]');
      final r = await AppRun.start(
        CodeView(
          b.toString(),
          language: languageNamed('json'),
          autofocus: true,
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          for (var k = 0; k < 20; k++) {
            r.input(i % 400 < 200 ? _keyRight : _keyLeft);
          }
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'highlight-html-js-css-embed',
    'a CodeView of 20k lines of HTML with a <style> and a <script> every '
        'few lines (CSS and JavaScript embedded), scrolled by Down and Up',
    (w, h) async {
      final b = StringBuffer();
      for (var i = 0; i < 2500; i++) {
        b.writeln(
          '<div class="c$i" data-n="$i">\n'
          '<style>.c$i > a:hover { color: #${(i * 977 % 0xFFFFFF).toRadixString(16).padLeft(6, '0')}; margin: ${i}px }</style>\n'
          '<script>const f$i = (a, b) => `v\${a + b}` + "str $i"; // $i</script>\n'
          '<p onclick="go($i)">text $i &amp; more</p>\n'
          '<!-- comment $i -->\n'
          '<a href="/p/$i">link $i</a>\n'
          '<script type="module">import x$i from "./m$i.js"; x$i(/re$i/g);</script>\n'
          '</div>',
        );
      }
      final r = await AppRun.start(
        CodeView(
          b.toString(),
          language: languageNamed('html'),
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
    'highlight-jsx-escaped-braces',
    'a CodeView of 20k lines of JSX with escaped braces ({"}"}, {`}`}, '
        'nested expressions and strings), scrolled by Down and Up',
    (w, h) async {
      final b = StringBuffer();
      for (var i = 0; i < 2500; i++) {
        b.writeln(
          'const C$i = ({ a, b }) => (\n'
          '  <div className="c$i" onClick={() => go({ id: $i })}>\n'
          '    {"}"} text $i {`}\${a}{`} {\'{\'}\n'
          '    <Item key={$i} style={{ color: "red", w: { x: 1 } }}>{b ? "}" : "{"}</Item>\n'
          '    {/* } */}\n'
          '    {list.map((x) => <i>{x}</i>)}\n'
          '  </div>\n'
          ');',
        );
      }
      final r = await AppRun.start(
        CodeView(b.toString(), language: languageNamed('jsx'), autofocus: true),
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
    'diff-align-shifted-insert',
    'a side-by-side DiffView of 10k lines all edited and one line '
        'inserted before them, so that the one hunk of 10k against 10k '
        'lines is aligned by similarity, scrolled by Down and Up',
    (w, h) async {
      final a = [for (var i = 0; i < 10000; i++) 'line $i of the text'];
      final b = [
        'an inserted line',
        for (var i = 0; i < 10000; i++) 'line $i of the edited text',
      ];
      final r = await AppRun.start(
        DiffView(
          Diff.between(a.join('\n'), b.join('\n')),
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
    'diff-word-20k',
    'a side-by-side DiffView of 40 changed lines of 20k characters each '
        '(one word changed in a hunk each), moved from hunk to hunk by ] '
        'and [: the changed words of a pair are found as it comes into view',
    (w, h) async {
      final words = [for (var i = 0; i < 3000; i++) 'word${i % 97}'];
      String line(int n, int edit) => [
        for (var i = 0; i < words.length; i++)
          if (i == edit) 'changed$n' else words[(i + n) % words.length],
      ].join(' ');
      final a = <String>[];
      final b = <String>[];
      for (var n = 0; n < 40; n++) {
        for (var k = 0; k < 8; k++) {
          a.add('same line $n.$k');
          b.add('same line $n.$k');
        }
        a.add(line(n, -1));
        b.add(line(n, 1500 + n));
      }
      final r = await AppRun.start(
        DiffView(
          Diff.between(a.join('\n'), b.join('\n'), context: 2),
          layout: DiffLayout.sideBySide,
          autofocus: true,
        ),
        width: w,
        height: h,
      );
      return (
        r,
        (int i) {
          r.type(i % 80 < 40 ? ']' : '[');
          return r.pump();
        },
      );
    },
    steps: 80,
  ),
  AppScenario(
    'json-50mb-parse-expand-100k',
    'a JsonView of 50 MB of JSON: the parse (warm-up), then the array of '
        '100k numbers folded and expanded again each frame',
    (w, h) async {
      final c = JsonController();
      final r = await AppRun.start(
        JsonView.parse(_json50mb(), controller: c, autofocus: true),
        width: w,
        height: h,
      );
      r.clock.run(() => c.toggle(r'$.items'));
      r.pump();
      return (
        r,
        (int i) {
          r.clock.run(() => c.toggle(r'$.items'));
          return r.pump();
        },
      );
    },
    steps: 100,

    payload: () => _json50mb().length,
  ),
  AppScenario(
    'json-path-query-50mb',
    'a JSONPath query over 50 MB of JSON (the slices of the search, a frame '
        'each, run in the warm-up), then n and N from match to match',
    (w, h) async {
      final c = JsonController();
      final r = await AppRun.start(
        JsonView.parse(_json50mb(), controller: c, autofocus: true),
        width: w,
        height: h,
      );
      r.clock.run(
        () => c.searchQuery = const DocSearchQuery(
          r'$.records[?@.id > 5].tags[0]',
        ),
      );
      // the document is gone through a slice a frame
      for (var k = 0; k < 20000 && (c.isQuerying || k < 3); k++) {
        r.pump();
      }
      return (
        r,
        (int i) {
          r.clock.run(i % 400 < 200 ? c.nextMatch : c.previousMatch);
          return r.pump();
        },
      );
    },
    steps: 400,
  ),
  AppScenario(
    'json-50mb-baseline',
    'the 50 MB of JSON of json-50mb-parse-expand-100k held as a string and '
        'nothing else (a Text on screen): the heap and RSS --peak shows for '
        'it, to take from those of the JsonView',
    (w, h) async {
      final text = _json50mb();
      final r = await AppRun.start(
        Text('${text.length}'),
        width: w,
        height: h,
      );
      return (r, (int i) => r.pump());
    },
    steps: 100,
    payload: () => _json50mb().length,
  ),
  _webp('image-webp-vp8', 'webp_lossy_size_130x66.webp', 'VP8 (lossy)'),
  _webp('image-webp-vp8l', 'webp_mixed.webp', 'VP8L (lossless)'),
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

/// The `.webp` of twk_rich's test fixtures called [file], decoded afresh
/// each frame and shown in blocks.
AppScenario _webp(String name, String file, String kind) => AppScenario(
  name,
  "a $kind WebP ($file of twk_rich's fixtures) decoded again each frame "
  'and shown in blocks',
  (w, h) async {
    final bytes = File('${_fixtures()}/$file').readAsBytesSync();
    final shown = ValueNotifier<Bitmap>(decodeWebp(bytes).bitmapAt(0));
    final r = await AppRun.start(
      ValueListenableBuilder<Bitmap>(
        valueListenable: shown,
        builder: (_, bitmap, _) => Image.bitmap(
          bitmap,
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
        final bitmap = decodeWebp(bytes).bitmapAt(0);
        r.clock.run(() => shown.value = bitmap);
        return r.pump();
      },
    );
  },
  steps: 200,
);

/// twk_rich's image fixtures, found from the repository's root or from
/// this package.
String _fixtures() {
  const tail = 'packages/twk_rich/test/image/fixtures';
  for (final base in ['.', '../..', '..']) {
    if (Directory('$base/$tail').existsSync()) {
      return '$base/$tail';
    }
  }
  throw StateError('$tail not found: run from the repository root');
}

String? _json;

/// About 50 MB of JSON, as an API's dump is: an array of 100k numbers and
/// some 700k small records.
String _json50mb() => _json ??= () {
  final b = StringBuffer('{"name":"big","items":[');
  for (var i = 0; i < 100000; i++) {
    b.write(i == 0 ? '$i' : ',$i');
  }
  b.write('],"records":[');
  for (var i = 0; b.length < 50 * 1000 * 1000; i++) {
    b
      ..write(i == 0 ? '' : ',')
      ..write(
        '{"id":$i,"name":"item $i","tags":["a","b"],"value":${i * 0.5}, '
        '"ok":${i.isEven}}',
      );
  }
  b.write(']}');
  return b.toString();
}();

/// The widths in cells of the first [n] lines of [_source], by line.
Int32List _lineWidths(int n) {
  final out = Int32List(n < 200 ? n : 200);
  var i = 0;
  for (final line in _source(out.length).split('\n')) {
    if (i == out.length) {
      break;
    }
    out[i++] = line.length;
  }
  return out;
}

/// Paints, over the rows of a CodeView at its top, the background a
/// selection from (ax, ay) to (fx, fy) would give the text between them,
/// for `rich-select-drag-control-frame-100k`: the same cells change as in the
/// drag, with no selection behind them.
final class _DragPaint extends CellPainter {
  _DragPaint(this._widths) : super(repaint: _tick);

  // one notifier is enough: a run paints one painter
  static final _tick = _Tick();

  final Int32List _widths;
  var _ax = 0;
  var _ay = 0;
  var _fx = 0;
  var _fy = 0;
  var _on = false;
  var _pen = -1;

  /// The selection from (ax, ay) to (fx, fy), none where [fx] is null.
  void select(int ax, int ay, int? fx, int? fy) {
    _on = fx != null && fy != null;
    if (_on) {
      _ax = ax;
      _ay = ay;
      _fx = fx!;
      _fy = fy!;
    }
    _tick.bump();
  }

  @override
  void paint(Canvas canvas, int width, int height) {
    if (!_on) {
      return;
    }
    _pen = _pen >= 0
        ? _pen
        : canvas.styles.pen(const Pen(bg: Color.rgb(0x2b, 0x45, 0x66)));
    final forward = _ay < _fy || (_ay == _fy && _ax <= _fx);
    final r0 = forward ? _ay : _fy;
    final c0 = forward ? _ax : _fx;
    final r1 = forward ? _fy : _ay;
    final c1 = forward ? _fx : _ax;
    for (var row = r0; row <= r1 && row < height; row++) {
      final len = row < _widths.length ? _widths[row] : 0;
      final a = row == r0 ? c0 : 0;
      var b = row == r1 ? c1 : len;
      if (b > len) {
        b = len;
      }
      if (b > a) {
        canvas.composeStyleRange(a, row, b - a, _pen);
      }
    }
  }

  @override
  bool shouldRepaint(_DragPaint oldDelegate) => false;
}

final class _Tick extends ChangeNotifier {
  void bump() => notifyListeners();
}

/// `line K` for each line K of the pool that has broken lines, with how
/// many: `--probe` shows the ones that changed.
Map<String, int> _linesBrokenByKey(PainterPool pool) => {
  'lowest line':
      [
        for (var k = 0; k < 400; k++)
          if (pool.contains(k)) k,
      ].firstOrNull ??
      -1,
  'highest line':
      [
        for (var k = 0; k < 400; k++)
          if (pool.contains(k)) k,
      ].lastOrNull ??
      -1,
  for (var k = 0; k < 400; k++)
    if (pool.peek(k) case final item?)
      'line $k': [
        for (final slot in item.slots) slot.painter.debugLinesBroken,
      ].fold(0, (a, b) => a + b),
};

int _linesBroken(PainterPool pool) {
  var n = 0;
  for (var k = 0; k < 400; k++) {
    final item = pool.peek(k);
    if (item == null) {
      continue;
    }
    for (final slot in item.slots) {
      n += slot.painter.debugLinesBroken;
    }
  }
  return n;
}

/// A CodeView over a SourceDocument of [lines] lines scrolled by Down and
/// Up; its probe is the strings the document made for lines.
AppScenario _codeScroll(String name, int lines) => AppScenario(
  name,
  'a CodeView over a SourceDocument of $lines lines scrolled by Down and Up',
  (w, h) async {
    final doc = SourceDocument.fromString(_source(lines));
    var atOpen = 0;
    var firstTotal = 0;
    var firstMax = 0;
    var firstLast = 0;
    richProbes[name] = () => {
      'linesMade': doc.linesMade,
      'madeAtOpen': atOpen,
      'madeFirst300Frames': firstTotal,
      'mostInOneOfFirst300': firstMax,
      'lastFrameWithAny': firstLast,
    };
    final r = await AppRun.start(
      CodeView.source(
        doc,
        language: languageNamed('dart'),
        lineNumbers: true,
        autofocus: true,
      ),
      width: w,
      height: h,
    );
    atOpen = doc.linesMade;
    // the first 300 frames: the strings the document makes as the
    // highlighter and the window settle
    void first300() {
      for (var k = 1; k <= 300; k++) {
        final was = doc.linesMade;
        r
          ..input(k % 400 < 200 ? keyDown : keyUp)
          ..pump();
        final made = doc.linesMade - was;
        firstTotal += made;
        if (made > firstMax) {
          firstMax = made;
        }
        if (made > 0) {
          firstLast = k;
        }
      }
    }

    final p = startTracer;
    if (p == null) {
      first300();
    } else {
      // with --trace: where the classes were allocated in those frames
      startTraced = await p.trace(
        startTraceClasses,
        (_) {},
        steps: 0,
        frames: startTraceFrames,
        during: first300,
      );
    }
    return (
      r,
      (int i) {
        r.input(i % 400 < 200 ? keyDown : keyUp);
        return r.pump();
      },
    );
  },
  steps: 400,
);

/// The streams of `--linear`, by scenario name: each at 1 and 4 times its
/// size.
const streamLinear = [
  'markdown-stream-table-500',
  'markdown-stream-list-500',
  'markdown-stream-mega-paragraph-100k',
];

String _streamText(String name, int scale) => switch (name) {
  'markdown-stream-table-500' =>
    '| name | value | note |\n|------|------:|------|\n'
        '${_lines(500 * scale, (i) => '| row $i | ${i * 7} | note $i |')}\n',
  'markdown-stream-list-500' =>
    '${_lines(500 * scale, (i) => '- item $i of the list, with *emphasis*')}'
        '\n',
  'markdown-stream-mega-paragraph-100k' => '${'word ' * (20000 * scale)}\n',
  _ => throw ArgumentError(name),
};

/// The cost of a piece of 16 bytes late in a stream of [name] at [scale]
/// times its input: the pieces before the last 450 added unpumped, 150
/// pumped as a warm-up, then [frames] counted by [p]. The step that feeds a
/// piece is the same at every scale, so what differs between scales is the
/// stream's own cost at that length.
Future<
  ({
    Sample sample,
    int from,
    int to,
    int pieces,
    List<({String cls, int count, String stack})> traced,
  })
>
measureStreamLate(
  Profiler p,
  String name,
  int scale,
  int w,
  int h, {
  int frames = 60,
  List<String> trace = const [],
  int traceFrames = 5,
}) async {
  const piece = 16;
  final text = _streamText(name, scale);
  final pieces = (text.length / piece).ceil();
  final stream = MarkdownStream();
  final r = await AppRun.start(
    SingleChildScrollView(
      child: MarkdownView.stream(stream, mode: RichScrollMode.inline),
    ),
    width: w,
    height: h,
  );
  var at = 0;
  void feed() {
    final from = at * piece;
    at++;
    if (from >= text.length) {
      return;
    }
    stream.add(text.substring(from, (from + piece).clamp(0, text.length)));
  }

  final start = pieces - (trace.isEmpty ? 450 : 650);
  while (at < start) {
    feed();
  }
  r.pump();
  for (var k = 0; k < 150; k++) {
    feed();
    r.pump();
  }
  var from = at;
  final sample = await p.measure(
    (_) {
      feed();
      r.pump();
    },
    frames: frames,
    warmup: 0,
    warmupMicros: 0,
    counting: () => from = at,
  );
  final to = at;
  // a hundred pieces more, with the classes traced
  final traced = trace.isEmpty
      ? const <({String cls, int count, String stack})>[]
      : await p.trace(
          trace,
          (_) {
            feed();
            r.pump();
          },
          steps: 100,
          frames: traceFrames,
        );
  stream.dispose();
  await r.stop();
  return (sample: sample, from: from, to: to, pieces: pieces, traced: traced);
}
