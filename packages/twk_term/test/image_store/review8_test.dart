// Fixes of a review of the image store, the decoders, the region scroll and
// the parser's image strings.
// ignore_for_file: cascade_invocations
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';

TerminalEmulator _term({int width = 20, int height = 6, int scrollback = 100}) {
  final t = TerminalEmulator(
    width: width,
    height: height,
    scrollbackLimit: scrollback,
  );
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

String _sixel(int w, int h) => '\x1bPq"1;1;$w;$h#0;2;0;0;0~\x1b\\';

String _kitty(String controls, [String data = '']) =>
    '\x1b_G$controls${data.isEmpty ? '' : ';$data'}\x1b\\';

String _at(int row, int col) => '\x1b[${row + 1};${col + 1}H';

void main() {
  group('erasing acts on the screen shown', () {
    test("ED 2 on the alternate screen leaves the primary's images", () {
      final t = _term();
      t.feedText(_sixel(8, 16));
      t.feedText('\x1b[?1049h${_at(0, 0)}${_sixel(8, 16)}\x1b[2J');
      expect(t.images.placements, isEmpty);
      t.feedText('\x1b[?1049l');
      expect(t.images.placements, hasLength(1));
    });

    test('EL and ED 0 on the alternate screen do the same', () {
      final t = _term();
      t.feedText(_sixel(8, 16));
      t.feedText('\x1b[?1049h${_at(0, 0)}${_sixel(8, 16)}${_at(0, 0)}\x1b[K');
      expect(t.images.placements, isEmpty);
      t.feedText('\x1b[?1049l');
      expect(t.images.placements, hasLength(1));
    });

    test("a kitty delete on the alternate screen leaves the primary's", () {
      final t = _term();
      t.feedText(_kitty('a=T,f=32,s=1,v=1,i=3', 'AAAAAA=='));
      t.feedText('\x1b[?1049h');
      t.feedText(_kitty('a=d,d=a'));
      t.feedText('\x1b[?1049l');
      expect(t.images.placements, hasLength(1));
    });

    test('data freed by d=I goes from both screens', () {
      final t = _term();
      t.feedText(_kitty('a=T,f=32,s=1,v=1,i=3', 'AAAAAA=='));
      t.feedText('\x1b[?1049h');
      t.feedText(_kitty('a=d,d=I,i=3'));
      expect(t.images.image(3), isNull);
      t.feedText('\x1b[?1049l');
      expect(t.images.placements, isEmpty);
    });
  });

  group('a chunked kitty transmission', () {
    test('is stored as one whole image the decoder reads', () async {
      final t = _term();
      // 1 x 1 pixel RGBA, "AAAAAA==" in two chunks
      t.feedText(_kitty('a=t,f=32,s=1,v=1,i=9,m=1', 'AAAA'));
      t.feedText(_kitty('m=0', 'AA=='));
      final image = t.images.image(9)!;
      final decoded = await const CommandImageDecoder().decode(
        ImageCommand(
          protocol: ImageProtocol.kitty,
          payload: image.payload,
          row: 0,
          column: 0,
        ),
      );
      expect(decoded, isA<RgbaImage>());
      expect((decoded! as RgbaImage).width, 1);
    });

    test('past the image limit is dropped, with the chunks that follow', () {
      final t = _term();
      t.imageLimit = 1 << 20;
      final chunk = 'A' * (600 << 10);
      t.feedText(_kitty('a=t,f=100,i=9,m=1', chunk));
      t.feedText(_kitty('m=1', chunk));
      t.feedText(_kitty('m=1', chunk));
      t.feedText(_kitty('m=0', 'AAAA'));
      expect(t.images.images, isEmpty);
      // the next transmission is not taken for the end of the dropped one
      t.feedText(_kitty('a=t,f=32,s=1,v=1,i=4', 'AAAAAA=='));
      expect(t.images.image(4), isNotNull);
    });
  });

  group('a size that overflows', () {
    test('kitty raw s and v of 2^32 are refused', () async {
      const huge = 'a=T,f=32,s=4294967296,v=4294967296';
      final command = ImageCommand(
        protocol: ImageProtocol.kitty,
        payload: Uint8List.fromList('$huge;AAAA'.codeUnits),
        row: 0,
        column: 0,
      );
      final decoder = CommandImageDecoder(
        inflate: (compressed, length) async => Uint8List(length),
      );
      expect(await decoder.decode(command), isNull);
      final zipped = ImageCommand(
        protocol: ImageProtocol.kitty,
        payload: Uint8List.fromList('$huge,o=z;AAAA'.codeUnits),
        row: 0,
        column: 0,
      );
      expect(await decoder.decode(zipped), isNull);
    });
  });

  group('a margin region from the top row', () {
    test('keeps the images below its bottom margin on their rows', () {
      final t = _term();
      t.feedText('${_at(4, 0)}${_sixel(8, 16)}');
      expect(t.images.placements.single.row, 4);
      // region of rows 1 to 4, a line feed at its bottom scrolls it
      t.feedText('\x1b[1;4r${_at(3, 0)}\n');
      // the text under the margin did not move on the screen; the screen
      // went one row down the history
      expect(t.images.placements.single.row, 5);
    });

    test('and leaves the ones in the region where the text is', () {
      final t = _term();
      t.feedText('${_at(1, 0)}${_sixel(8, 16)}');
      t.feedText('\x1b[1;4r${_at(3, 0)}\n');
      expect(t.images.placements.single.row, 1);
    });
  });

  group("the parser's string buffer", () {
    test('after an image string an OSC 52 is still cut at 1 MiB', () {
      final t = _term();
      final events = <TerminalEvent>[];
      t.onEvent = events.add;
      t.feedText('\x1bPq#0;2;0;0;0${'~' * (3 << 20)}\x1b\\');
      // 1.5 MiB of base64: 1.1 MB of text, which the cap leaves 0.75 of
      t.feedText('\x1b]52;c;${'QUFB' * (384 << 10)}\x07');
      final writes = events.whereType<ClipboardWrite>();
      for (final w in writes) {
        expect(w.text.length, lessThan(800 << 10));
      }
    });
  });

  group('the size of a sixel', () {
    test('a trailing band separator is not a band', () {
      final t = _term();
      // 4 x 12 pixels: one row of cells, not two
      t.feedText('\x1bPq#0;2;0;0;0~~~~-~~~~-\x1b\\');
      final p = t.images.placements.single;
      expect(p.rows, 1);
      final decoded = decodeSixel(
        Uint8List.fromList('#0;2;0;0;0~~~~-~~~~-'.codeUnits),
      )!;
      expect(decoded.height, 12);
    });

    test("the reserved cells are the decoded image's, with raster too", () {
      final cases = [
        '"1;1;8;20#0;2;0;0;0~~~~~~~~-~~~~~~~~-~~~~~~~~',
        '"1;1;8;16#0;2;0;0;0~-~-~-',
        '#0;2;0;0;0!20~-!20~-',
        '"1;1;0;0#0;2;0;0;0~~~',
        '"1;1;8;16',
      ];
      for (final body in cases) {
        final t = _term(height: 30, width: 40);
        t.feedText('\x1bPq$body\x1b\\');
        final decoded = decodeSixel(Uint8List.fromList(body.codeUnits));
        if (decoded == null) {
          expect(t.images.placements, isEmpty, reason: body);
          continue;
        }
        final p = t.images.placements.single;
        expect(p.columns, (decoded.width + 7) ~/ 8, reason: body);
        expect(p.rows, (decoded.height + 15) ~/ 16, reason: body);
      }
    });
  });
}
