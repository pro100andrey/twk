// ClipboardWriter: the OSC 52 of a copy encoded as the text comes, under a
// ClipboardPolicy, refused whole over its limit.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;

import 'fake_link.dart';
import 'on_clock.dart';

/// The sequence as it was made before the writer: the whole text, its
/// base64, and the wrapping of the whole string.
String reference(String text, Multiplexer m) {
  final s = '\x1b]52;c;${base64.encode(utf8.encode(text))}\x1b\\';
  final wrapped = passthroughSequence(s, m);
  return m == Multiplexer.tmux ? '$s$wrapped' : wrapped;
}

String written(
  Iterable<String> pieces,
  Multiplexer m, [
  ClipboardPolicy policy = ClipboardPolicy.standard,
]) {
  final w = ClipboardWriter(multiplexer: m, policy: policy);
  pieces.forEach(w.write);
  final wire = w.finish();
  return wire == null ? '' : ascii.decode(wire);
}

void main() {
  group('ClipboardWriter', () {
    test('writes what the whole text would be, for every multiplexer and '
        'every padding', () {
      for (final m in Multiplexer.values) {
        for (final text in ['', 'a', 'ab', 'abc', 'привет 🧪', 'x' * 700]) {
          expect(written([text], m), reference(text, m), reason: '$m $text');
        }
      }
    });

    test('pieces cut anywhere, a surrogate pair between two included, are '
        'the whole text', () {
      const text = 'a🧪b中🧪🧪';
      for (final m in Multiplexer.values) {
        for (var cut = 0; cut <= text.length; cut++) {
          expect(
            written([text.substring(0, cut), text.substring(cut)], m),
            reference(text, m),
            reason: '$m at $cut',
          );
        }
      }
    });

    test('a lone surrogate is U+FFFD, as utf8.encode has it', () {
      expect(
        written(['a\ud83d', 'b'], Multiplexer.none),
        reference('a\ud83db', Multiplexer.none),
      );
      expect(
        written(['a\ud83d'], Multiplexer.none),
        reference('a\ud83d', Multiplexer.none),
      );
    });

    test('writeAll, writeln and writeCharCode write to the same text', () {
      final w = ClipboardWriter()
        ..writeAll(['a', 'b'], ',')
        ..writeCharCode(0x1F9EA)
        ..writeln('c');
      expect(
        ascii.decode(w.finish()!),
        reference('a,b🧪c\n', Multiplexer.none),
      );
    });

    for (final m in Multiplexer.values) {
      test('$m: the limit is on the wire, to the byte: the longest text '
          'that fits is written and one byte more is refused', () {
        const policy = ClipboardPolicy(maxOsc52WireBytes: 5000);
        var n = 0;
        while (written(['x' * (n + 1)], m, policy).isNotEmpty) {
          n++;
        }
        final fits = written(['x' * n], m, policy);
        expect(fits, reference('x' * n, m));
        expect(fits.length, lessThanOrEqualTo(5000));
        // the last that fits is within one group of base64 of the limit
        expect(fits.length, greaterThan(5000 - 8 - 4 * 2));
        expect(written(['x' * (n + 1)], m, policy), isEmpty);
        expect(reference('x' * (n + 1), m).length, greaterThan(5000));
      });
    }

    test('a wire exactly at the limit is written, one byte over is not', () {
      // none: 9 bytes of framing and 4 of base64 per 3 of text
      expect(
        written(
          ['abc'],
          Multiplexer.none,
          const ClipboardPolicy(maxOsc52WireBytes: 13),
        ),
        reference('abc', Multiplexer.none),
      );
      expect(
        written(
          ['abc'],
          Multiplexer.none,
          const ClipboardPolicy(maxOsc52WireBytes: 12),
        ),
        isEmpty,
      );
    });

    test('over the limit it refuses early and holds nothing: the rest is '
        'dropped, finish answers null', () {
      final w = ClipboardWriter(
        policy: const ClipboardPolicy(maxOsc52WireBytes: 1000),
      );
      var lines = 0;
      for (var i = 0; i < 100000 && !w.refused; i++) {
        w.writeln('line $i of a long selection');
        lines++;
      }
      expect(w.refused, isTrue);
      expect(lines, lessThan(100));
      w.write('more');
      expect(w.finish(), isNull);
    });

    test('a copy of 100K lines is refused with buffers a few KB large, '
        'never the size of the text', () {
      final w = ClipboardWriter();
      final line = 'a line of the document, rather long, ' * 3;
      for (var i = 0; i < 100000; i++) {
        w.writeln(line);
      }
      expect(w.refused, isTrue);
      expect(w.finish(), isNull);
      // 11 MB of text; the largest buffer is the wire's, not a copy of it
      expect(w.peakBufferBytes, lessThanOrEqualTo(128 * 1024));
    });

    test('one 10 MB string is cut in pieces for the encoder', () {
      final w = ClipboardWriter()..write('x' * (10 * 1024 * 1024));
      expect(w.refused, isTrue);
      expect(w.peakBufferBytes, lessThanOrEqualTo(128 * 1024));
    });

    test('a copy that fits has its buffers in proportion to the wire', () {
      final w = ClipboardWriter()..write('x' * 50000);
      final wire = w.finish()!;
      expect(wire.length, lessThanOrEqualTo(74000));
      expect(w.peakBufferBytes, lessThanOrEqualTo(2 * wire.length));
    });

    test('a copy of 10 MB under a large limit is held in blocks of 64 KB, '
        'and finishChunks hands them over in pieces of 64 KB, bytes as '
        'finish has them', () {
      const policy = ClipboardPolicy(maxOsc52WireBytes: 1 << 30);
      for (final m in Multiplexer.values) {
        final text = 'a line of text, with ünïcode ✓\n' * 300000;
        final one = ClipboardWriter(multiplexer: m, policy: policy)
          ..write(text);
        final two = ClipboardWriter(multiplexer: m, policy: policy)
          ..write(text);
        expect(two.peakBufferBytes, lessThanOrEqualTo(64 * 1024), reason: '$m');
        final chunks = two.finishChunks()!.toList();
        expect(
          chunks.map((c) => c.length).reduce((a, b) => a > b ? a : b),
          lessThanOrEqualTo(64 * 1024),
          reason: '$m',
        );
        final wire = BytesBuilder(copy: false);
        chunks.forEach(wire.add);
        expect(wire.takeBytes(), one.finish(), reason: '$m');
      }
    });

    test('finish twice is a StateError', () {
      final w = ClipboardWriter()..finish();
      expect(w.finish, throwsStateError);
    });
  });

  group('Terminal.copyToClipboardFrom', () {
    Future<Terminal> open(FakeClock clock, FakeLink link, {bool? plain}) =>
        clock.open(
          link,
          TerminalOptions(
            probeTimeout: const Duration(seconds: 5),
            plain: plain,
          ),
        );
    final oscs = RegExp('\x1b\\]52;c;');

    test(
      'writes the streamed copy, and nothing at all of a refused one',
      () async {
        final clock = FakeClock();
        final link = FakeLink(environment: const {});
        final term = await open(clock, link);
        expect(
          term.copyToClipboardFrom((out) {
            for (var i = 0; i < 100000; i++) {
              out.writeln('a line of the document');
            }
          }),
          isFalse,
        );
        expect(term.copyToClipboardFrom((out) => out.write('small')), isTrue);
        expect(
          term.copyToClipboard(
            'x' * 100,
            policy: const ClipboardPolicy(maxOsc52WireBytes: 50),
          ),
          isFalse,
        );
        await clock.runUntil(term.close);
        expect(oscs.allMatches(link.text), hasLength(1));
        expect(link.text, contains(base64.encode(utf8.encode('small'))));
      },
    );

    test(
      'an empty copy writes nothing: it would clear the clipboard',
      () async {
        final clock = FakeClock();
        final link = FakeLink(environment: const {});
        final term = await open(clock, link);
        expect(term.copyToClipboardFrom((out) {}), isFalse);
        expect(term.copyToClipboardFrom((out) => out.write('')), isFalse);
        expect(term.copyToClipboard(''), isFalse);
        await clock.runUntil(term.close);
        expect(oscs.allMatches(link.text), isEmpty);
      },
    );

    test('a plain terminal copies nothing and says so', () async {
      final clock = FakeClock();
      final link = FakeLink(environment: const {});
      final term = await open(clock, link, plain: true);
      var called = false;
      expect(
        term.copyToClipboardFrom((out) {
          called = true;
          out.write('text');
        }),
        isFalse,
      );
      expect(term.copyToClipboard('text'), isFalse);
      expect(called, isFalse);
      await clock.runUntil(term.close);
      expect(oscs.allMatches(link.text), isEmpty);
    });

    test('a closed terminal copies nothing, and does not ask for it', () async {
      final clock = FakeClock();
      final link = FakeLink(environment: const {});
      final term = await open(clock, link);
      await clock.runUntil(term.close);
      var called = false;
      expect(term.copyToClipboardFrom((out) => called = true), isFalse);
      expect(called, isFalse);
    });
  });

  group('copyStreamToBackend', () {
    test("is the terminal's own copy for a Terminal", () async {
      final clock = FakeClock();
      final link = FakeLink(environment: const {});
      final term = await clock.open(
        link,
        const TerminalOptions(probeTimeout: Duration(seconds: 5)),
      );
      expect(copyStreamToBackend(term, (out) {}), isFalse);
      expect(copyStreamToBackend(term, (out) => out.write('hi')), isTrue);
      await clock.runUntil(term.close);
      expect(
        RegExp('\x1b\\]52;c;').allMatches(link.text),
        hasLength(1),
      );
      expect(copyStreamToBackend(term, (out) => out.write('late')), isFalse);
    });

    test('writes to any backend by multiplexer, and not an empty copy', () {
      final backend = HeadlessTerminal(multiplexer: Multiplexer.tmux);
      expect(copyStreamToBackend(backend, (out) {}), isFalse);
      expect(copyStreamToBackend(backend, (out) => out.write('hi')), isTrue);
      expect(
        copyStreamToBackend(
          backend,
          (out) => out.write('x' * 100),
          policy: const ClipboardPolicy(maxOsc52WireBytes: 50),
        ),
        isFalse,
      );
      expect(
        [for (final f in backend.frames) ascii.decode(f)].join(),
        reference('hi', Multiplexer.tmux),
      );
    });
  });
}
