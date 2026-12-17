// The parser's buffer: fixed in size however long a feed is, and a feed
// longer than it read in slices gives what the same bytes in small feeds do
// (a sequence cut at a slice's end is resumed like one cut at a feed's).
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/src/emulator/parser.dart';

/// Takes ASCII text and line controls itself, as the emulator does, and
/// records what it is told as strings, text joined and the fast paths as
/// the CSI they stand for.
class _Log implements VtHandler {
  final events = <String>[];
  final _text = StringBuffer();

  void _flush() {
    if (_text.isNotEmpty) {
      events.add('text $_text');
      _text.clear();
    }
  }

  void _add(String e) {
    _flush();
    events.add(e);
  }

  List<String> finish() {
    _flush();
    return events;
  }

  @override
  int printAscii(Uint8List data, int start, int end) {
    var i = start;
    while (i < end &&
        ((data[i] >= 0x20 && data[i] < 0x7F) ||
            data[i] == 10 ||
            data[i] == 13)) {
      _text.writeCharCode(data[i++]);
    }
    return i;
  }

  @override
  int printUtf8(Uint8List data, int start, int end) => start;

  @override
  void printText(String text) => _text.write(text);

  @override
  void printUnits(Uint16List units, int length) =>
      _text.write(String.fromCharCodes(units, 0, length));

  @override
  void execute(int byte) {
    if (byte == 10 || byte == 13) {
      _text.writeCharCode(byte);
    } else {
      _add('c0 $byte');
    }
  }

  @override
  void escDispatch(int intermediates, int finalByte) =>
      _add('esc $intermediates $finalByte');

  @override
  void sgr(VtParams params) => _add('csi ${_values(params)} 0 0 109');

  @override
  void cursorPosition(VtParams params) => _add('csi ${_values(params)} 0 0 72');

  @override
  void csiDispatch(
    VtParams params,
    int prefix,
    int intermediates,
    int final_,
  ) => _add('csi ${_values(params)} $prefix $intermediates $final_');

  @override
  void oscDispatch(Uint8List data, int length, {required bool bel}) =>
      _add('osc ${utf8.decode(data.sublist(0, length))} $bel');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');

  static String _values(VtParams p) => [
    for (var i = 0; i < p.length; i++) p.at(i),
  ].join(',');
}

/// A log whose handler of C0 controls feeds its parser again.
class _Reentrant extends _Log {
  late VtParser parser;

  @override
  void execute(int byte) => parser.feed([0x61, 0x62]);
}

/// Resets its parser at an ESC c (the RIS of an emulator) and feeds it
/// again at a BEL.
class _ResetsThenFeeds extends _Log {
  late VtParser parser;

  @override
  void escDispatch(int intermediates, int finalByte) {
    super.escDispatch(intermediates, finalByte);
    parser.reset();
  }

  @override
  void execute(int byte) => parser.feed([0x61]);
}

/// Asserts are off (AOT, release): the guard is debug-only.
final Object _assertsOff = () {
  var on = false;
  assert((on = true), 'sets a flag');
  return on ? false : 'asserts are off';
}();

List<String> run(Uint8List bytes, int piece, [int pad = 0]) {
  final log = _Log();
  final p = VtParser(log);
  final all = Uint8List(pad + bytes.length)
    ..fillRange(0, pad, 0x61)
    ..setRange(pad, pad + bytes.length, bytes);
  if (piece == 0) {
    p.feed(all);
    expect(p.bufferLength, 1 << 16);
  } else {
    for (var i = 0; i < all.length; i += piece) {
      final e = i + piece > all.length ? all.length : i + piece;
      p.feed(all.sublist(i, e));
    }
  }
  return log.finish();
}

void main() {
  test('a long feed leaves the buffer its size and reads as small ones', () {
    final unit = utf8.encode(
      'héllo \x1b[1;31mX\x1b[0m 日本 \x1b]0;t\x07 \x1b[12;40H\n'
      '\u{1F600}\x1b(0q',
    );
    final b = BytesBuilder();
    while (b.length < 3 * 65536 + 1000) {
      b.add(unit);
    }
    final bytes = b.toBytes();
    // the padding moves the end of the first slice across the whole unit
    for (var pad = 0; pad < unit.length; pad++) {
      // compared as strings: the matcher is slow on lists of this length
      final a = run(bytes, 0, pad);
      final c = run(bytes, 1000, pad);
      var d = 0;
      while (d < a.length - 3 && a[d] == c[d]) {
        d++;
      }
      expect(
        a.length,
        c.length,
        reason: 'pad $pad at $d ${a.sublist(d, d + 3)} ${c.sublist(d, d + 3)}',
      );
      expect(
        a.join('\n') == c.join('\n'),
        isTrue,
        reason: 'pad $pad at $d ${a.sublist(d, d + 3)} ${c.sublist(d, d + 3)}',
      );
    }
  });

  test('a list that is not a Uint8List is sliced too', () {
    final log = _Log();
    final p = VtParser(log);
    final bytes = <int>[
      for (var i = 0; i < 70000; i++)
        if (i % 7 == 0) 0x0A else 0x62,
    ];
    p.feed(bytes);
    expect(p.bufferLength, 1 << 16);
    expect(log.finish().join().split('\n').length - 1, 10000);
  });

  test('a handler that feeds its parser again throws in debug', () {
    final log = _Reentrant();
    final p = VtParser(log);
    log.parser = p;
    expect(() => p.feed([0x61, 0x07, 0x62]), throwsStateError);
    // the failed call ends its feed: the next one is no re-entry
    expect(() => p.feed([0x61, 0x62]), returnsNormally);
  }, skip: _assertsOff);

  test('a reset in a handler leaves the re-entry guard on', () {
    final log = _ResetsThenFeeds();
    final p = VtParser(log);
    log.parser = p;
    // the RIS resets mid-feed; the BEL after it still feeds from a handler
    expect(() => p.feed([0x1b, 0x63, 0x07]), throwsStateError);
  }, skip: _assertsOff);

  test('feeds one after another are not re-entry', () {
    final log = _Log();
    VtParser(log)
      ..feed([0x61])
      ..feed([0x62]);
    expect(log.finish(), ['text ab']);
  });

  test('an empty feed does nothing', () {
    final log = _Log();
    VtParser(log).feed(const []);
    expect(log.finish(), isEmpty);
  });
}
