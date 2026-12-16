/// The lines of a [CodeView] as a document of a viewport.
///
/// @docImport 'code_view.dart';
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../source/source.dart';
import 'code_view.dart' show CodeSign;
import 'highlighter.dart';
import 'lexer.dart';
import 'syntax_theme.dart';
import 'token.dart';

/// What the items are made with: when it changes, every item is made again.
final class CodePaint {
  /// A paint of [syntax] with the gutter [numbers] (null for none) counting
  /// from [first], and with a column of [signs] or without.
  const CodePaint({
    required this.syntax,
    required this.numbers,
    required this.first,
    required this.signs,
    required this.tabWidth,
    required this.wrap,
    required this.segmenter,
  });

  /// The colors of the code.
  final SyntaxTheme syntax;

  /// The style of the line numbers; null for no numbers.
  final Style? numbers;

  /// The number of the first line.
  final int first;

  /// Whether there is a column of signs.
  final bool signs;

  /// Columns between tab stops.
  final int tabWidth;

  /// How a line breaks.
  final TextWrap wrap;

  /// What measures the columns of a text.
  final TextSegmenter segmenter;

  /// The columns before the code, the numbers [digits] wide and the signs
  /// [signWidth] (null for no column).
  int gutterWidth(int digits, int? signWidth) =>
      (signWidth == null ? 0 : signWidth + 1) +
      (numbers == null ? 0 : digits + 1);
}

/// The lines of source, one item each, known by its index: the text as it
/// is and the tokens of its line packed, the one [Highlighter] lexing them
/// as far as the items in view need. A line that is lit, or has a sign, is
/// made again when that changes, the others kept.
final class CodeDocument extends RichDocument {
  /// An empty document.
  CodeDocument();

  final _log = DocChangeLog(capacity: 16);
  Highlighter? _source;
  Language? _language;
  LineSource? _text;
  String? _code;
  var _count = 0;
  Object? _madeWith;
  late CodePaint _paint;
  var _palette = const <Pen>[];
  final _over = <Style, List<Pen>>{};
  // copies of the maps the last update had, which the next one is told
  // apart from: the caller's own may be changed in place
  Map<int, Style> _lit = const {};
  Map<int, CodeSign> _signs = const {};
  var _widest = 0;

  // the lines before it are measured in _widest
  var _scanned = 0;
  // what knownMaxWidth last answered
  var _given = 0;
  var _digits = 1;
  // whether an item was made since the last reset
  var _built = false;
  var _gutter = 0;
  int? _signWidth;
  (Object, Object)? _signMeasured;
  var _told = false;
  var _disposed = false;

  /// The tokens of the source; null before the first [update].
  Highlighter? get source => _source;

  /// Shows [code], or [source] where it is given instead, in [language]:
  /// its lines [lit] by index with the style that fills them, its [signs] by
  /// line number. The items are made again when [madeWith] is not what the
  /// last call had; the lines an edit, a highlight or a sign changed are the
  /// only ones otherwise.
  void update({
    required Language language,
    required CodePaint paint,
    required Object madeWith,
    required Map<int, Style> lit,
    required Map<int, CodeSign> signs,
    String? code,
    LineSource? source,
  }) {
    final before = _count;
    final oldLit = _lit;
    final oldSigns = _signs;
    // copied only where changed: a parent that builds it again with the
    // same maps makes no copy
    final sameLit = _same(oldLit, lit);
    final sameSigns = _same(oldSigns, signs);
    if (!sameLit) {
      _lit = lit.isEmpty ? const {} : Map.of(lit);
    }
    if (!sameSigns) {
      _signs = signs.isEmpty ? const {} : Map.of(signs);
    }
    var reset = false;
    var edited = false;
    assert((code == null) != (source == null), 'one of code and source');
    final highlighter = _source;
    if (highlighter == null || !identical(language, _language)) {
      _release();
      final text = source ?? SourceDocument.fromString(code!);
      _source = Highlighter.over(language, text)..onCorrected = _corrected;
      _text = text;
      _listen();
      _language = language;
      _code = code;
      reset = true;
    } else if (source != null ? !identical(source, _text) : code != _code) {
      final text = source ?? SourceDocument.fromString(code!);
      _unlisten();
      highlighter.updateSource(text);
      _text = text;
      _listen();
      _code = code;
      edited = true;
    }
    _count = _countOf(_source!);
    final digits = '${paint.first + _count - 1}'.length;
    _digits = digits;
    _paint = paint;
    _signMeasured = null;
    final oldGutter = _gutter;
    _gutter = paint.gutterWidth(digits, _signsWidth(paint.segmenter));
    // a gutter that is wider or narrower moves every line's code
    final repaint = madeWith != _madeWith || _gutter != oldGutter;
    _madeWith = madeWith;
    if (reset || repaint) {
      _palette = _paletteOf(paint.syntax, null);
      _over.clear();
      _widest = 0;
      _scanned = 0;
      _built = false;
      _log.reset();
      notifyListeners();
      return;
    }
    if (edited) {
      _widest = 0;
      _scanned = 0;
      _log.record(0, before, _count);
      notifyListeners();
      return;
    }
    if (sameLit && sameSigns) {
      return;
    }
    final changed = <int>{
      for (final k in {...oldLit.keys, ...lit.keys})
        if (oldLit[k] != lit[k]) k,
      for (final k in {...oldSigns.keys, ...signs.keys})
        if (oldSigns[k] != signs[k]) k - paint.first,
    }..removeWhere((i) => i < 0 || i >= _count);
    if (changed.isEmpty) {
      return;
    }
    if (changed.length > 8) {
      _log.record(0, _count, _count);
    } else {
      for (final i in changed) {
        _log.record(i, 1, 1);
      }
    }
    notifyListeners();
  }

  // whether [a] holds what [b] does, by key and value
  static bool _same<V>(Map<int, V> a, Map<int, V> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final MapEntry(:key, :value) in b.entries) {
      if (a[key] != value || (value == null && !a.containsKey(key))) {
        return false;
      }
    }
    return true;
  }

  // the items of [lines]: its lines, but for an empty one that a final line
  // break ends in
  static int _countOf(Highlighter lines) {
    final n = lines.lineCount;
    return n > 1 && lines.lineLength(n - 1) == 0 ? n - 1 : n;
  }

  void _listen() {
    final text = _text;
    if (text is EditableSourceDocument) {
      text.addEditListener(_edited);
    }
  }

  void _unlisten() {
    final text = _text;
    if (text is EditableSourceDocument) {
      text.removeEditListener(_edited);
    }
  }

  // lets go of the highlighter and the text it was over
  void _release() {
    _unlisten();
    _source
      ?..onCorrected = null
      ..dispose();
  }

  // the text was edited in place: the lines it replaced are the items
  // replaced, but for a gutter that came to be of another width
  void _edited(LineEdit edit) {
    final before = _count;
    _count = _countOf(_source!);
    _digits = '${_paint.first + _count - 1}'.length;
    final oldGutter = _gutter;
    _gutter = _paint.gutterWidth(_digits, _signsWidth(_paint.segmenter));
    _widest = 0;
    _scanned = 0;
    if (_gutter != oldGutter) {
      _over.clear();
      _built = false;
      _log.reset();
    } else {
      final old = math.max(0, math.min(edit.end, before) - edit.start);
      final now = old + _count - before;
      if (now >= 0 && edit.start <= math.min(before, _count)) {
        _log.record(edit.start, old, now);
      } else {
        // the lines at the end that the last line break hid or showed
        final from = math.min(edit.start, math.min(before, _count));
        _log.record(from, before - from, _count - from);
      }
    }
    notifyListeners();
    onEdited?.call();
  }

  /// Called after the text of a document shown ([update]'s `source`) was
  /// edited in place and the document told its listeners: what shows it
  /// has the checkpoints and the widest line to make known again.
  VoidCallback? onEdited;

  // lexing found lines shown to have been lexed from a wrong guess: what
  // shows them asks for them again, after the layout that found it
  void _corrected() {
    if (_told) {
      return;
    }
    _told = true;
    scheduleMicrotask(() {
      _told = false;
      if (!_disposed && _count > 0) {
        _log.record(0, _count, _count);
        notifyListeners();
      }
    });
  }

  /// The columns of the column of signs as [segmenter] measures them: that
  /// of the widest, one at least; null for no column.
  int? _signsWidth(TextSegmenter segmenter) {
    if (!_paint.signs) {
      return null;
    }
    final key = (segmenter.mode, segmenter.ambiguousWidth);
    if (_signMeasured != key) {
      var widest = 1;
      for (final sign in _signs.values) {
        widest = math.max(widest, segmenter.width(sign.glyph));
      }
      _signWidth = widest;
      _signMeasured = key;
    }
    return _signWidth;
  }

  static List<Pen> _paletteOf(SyntaxTheme syntax, Style? onFill) => [
    for (final kind in TokenKind.values)
      (onFill == null
              ? syntax.styleOf(kind)
              : syntax.styleOf(kind).merge(onFill))
          .pen,
  ];

  // ------------------------------------------------------- RichDocument --

  @override
  int get itemCount => _count;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => index;

  @override
  int? indexOfKey(DocItemKey key) =>
      key is int && key >= 0 && key < _count ? key : null;

  /// The widest line, tabs expanded, and the gutter. A document of up to
  /// [eagerLines] lines is measured whole when first asked, each line once;
  /// a larger one is as wide as the widest line seen so far: those built,
  /// and those [measure] has been through, which a job of the view runs in
  /// the background ([CodeWidthJob]). An edit or a new paint measures again
  /// from where it changed.
  @override
  int? get knownMaxWidth {
    if (_source == null) {
      return null;
    }
    if (_count <= eagerLines) {
      measure(1 << 30);
    }
    return _given = _widest + _gutter;
  }

  /// Documents of up to this many lines are measured at once.
  static const eagerLines = 2048;

  /// Whether every line is measured for [knownMaxWidth].
  bool get isMeasured =>
      _source == null || _count <= eagerLines || _scanned >= _count;

  /// Measures lines not yet measured, about [units] code units of them;
  /// returns the units spent. Tells its listeners when none is left and the
  /// widest is not what [knownMaxWidth] last said.
  int measure(int units) {
    final lines = _source;
    if (lines == null) {
      return 0;
    }
    var spent = 0;
    while (_scanned < _count && spent < units) {
      spent += lines.lineLength(_scanned) + 1;
      final width = _lineWidth(_scanned, _paint);
      if (width > _widest) {
        _widest = width;
      }
      _scanned++;
    }
    if (_scanned >= _count &&
        _count > eagerLines &&
        _widest + _gutter != _given) {
      notifyListeners();
    }
    return spent;
  }

  // the columns of line [index]; a line of printable ASCII and tabs is read
  // in place, whatever the document is made of, and any other line, or a
  // text that is not a SourceDocument, is a line string's
  int _lineWidth(int index, CodePaint paint) {
    final text = _text;
    if (text is SourceDocument) {
      final plain = text.plainColumns(index, paint.tabWidth);
      if (plain != null) {
        return plain;
      }
    }
    return _widthOf(_text!.readLine(index), paint);
  }

  @override
  int estimateHeight(int index, int width) {
    if (_paint.wrap == TextWrap.none) {
      return 1;
    }
    final room = math.max(1, width - _gutter);
    final length = _source!.lineLength(index);
    return length <= room ? 1 : (length + room - 1) ~/ room;
  }

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    final paint = _paint;
    final line = _source!.line(index);
    final tokens = _source!.lineTokens(index);
    if (_count > eagerLines && index >= _scanned) {
      // lines in view count for the width before the background reaches them
      final width = _lineWidth(index, paint);
      if (width > _widest) {
        _widest = width;
      }
    }
    final lit = _lit[index];
    final onFill = lit == null ? null : overFill(lit);
    final palette = lit == null
        ? _palette
        : _over.putIfAbsent(lit, () => _paletteOf(paint.syntax, onFill));
    Pen pen(Style s) => (onFill == null ? s : s.merge(onFill)).pen;
    final spans = <(String, Pen)>[];
    final segmenter = ctx.segmenter ?? paint.segmenter;
    final signWidth = _signsWidth(segmenter);
    final gutter = paint.gutterWidth(_digits, signWidth);
    if (gutter != _gutter) {
      // the terminal measures the signs otherwise than first thought: the
      // items shown are made again
      _gutter = gutter;
      if (_built) {
        _corrected();
      }
    }
    _built = true;
    if (signWidth != null) {
      final sign = _signs[paint.first + index];
      final glyph = sign?.glyph ?? '';
      final pad = math.max(0, signWidth - segmenter.width(glyph));
      spans.add(('$glyph${' ' * pad} ', pen(sign?.style ?? const Style())));
    }
    final numbers = paint.numbers;
    if (numbers != null) {
      spans.add((
        '${'${paint.first + index}'.padLeft(_digits)} ',
        pen(numbers),
      ));
    }
    return TextDocItem(
      key: index,
      panes: [
        DocPane(
          id: 0,
          content: PackedDocContent(
            line,
            tokens.arena,
            palette,
            runOffset: tokens.offset,
            runCount: tokens.count,
          ),
          rawText: line,
          tabWidth: paint.tabWidth,
          gutterWidth: gutter,
          gutterSpans: spans,
        ),
      ],
      wrap: paint.wrap,
      rowFill: lit?.pen,
    );
  }

  /// The columns of [line], each tab as far as the next tab stop.
  static int _widthOf(String line, CodePaint paint) {
    final segmenter = paint.segmenter;
    if (!line.contains('\t')) {
      return segmenter.width(line);
    }
    var column = 0;
    var run = 0;
    for (var i = line.indexOf('\t'); i >= 0; i = line.indexOf('\t', run)) {
      column += segmenter.width(line.substring(run, i));
      column += paint.tabWidth - column % paint.tabWidth;
      run = i + 1;
    }
    return column + segmenter.width(line.substring(run));
  }

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    final line = _source!.line(index);
    final s = startOffset < 0 ? 0 : startOffset;
    final e = endOffset > line.length ? line.length : endOffset;
    if (s < e) {
      out.write(line.substring(s, e));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) =>
      matcher.scan(_source!.line(index), index, 0, out);

  @override
  void dispose() {
    _disposed = true;
    _release();
    super.dispose();
  }
}

/// The background work of measuring the lines of a [CodeDocument] for its
/// [CodeDocument.knownMaxWidth], for a `FrameWorkScheduler`: a slice of the
/// lines a frame.
///
/// A document an edit changed is no longer measured, and a job that is done
/// is not called again: schedule another after an edit that matters.
final class CodeWidthJob implements FrameJob {
  /// The job of measuring [document].
  CodeWidthJob(this.document);

  /// The document whose lines it measures.
  final CodeDocument document;

  @override
  bool get isDone => document.isMeasured;

  @override
  int step(int units) => document.measure(units);
}

/// [lit], a line's highlight, as merged onto what is drawn over the line's
/// fill: its background left as the fill painted it, so that a translucent
/// one tints the line once, under the text as under blanks.
Style overFill(Style lit) =>
    lit.bg == null ? lit : lit.merge(Style(bg: lit.bg, bgAlpha: 0));
