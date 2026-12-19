import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_term/emulator.dart';

ImageCommand _kitty(String controls, List<int> data, {bool b64 = true}) =>
    ImageCommand(
      protocol: ImageProtocol.kitty,
      payload: Uint8List.fromList(
        latin1.encode('$controls;${b64 ? base64.encode(data) : ''}'),
      ),
      row: 0,
      column: 0,
    );

ImageCommand _iterm(String args, List<int> file) => ImageCommand(
  protocol: ImageProtocol.iterm2,
  payload: Uint8List.fromList(
    latin1.encode('1337;File=$args:${base64.encode(file)}'),
  ),
  row: 0,
  column: 0,
);

Future<Uint8List?> _inflate(Uint8List z, int length) async {
  final out = ZLibCodec().decode(z);
  return out.length == length ? Uint8List.fromList(out) : null;
}

Future<DecodedGraphic?> _png(Uint8List file) async {
  final b = decodePng(file);
  return RgbaImage(b.width, b.height, b.pixels);
}

final _rgba = Uint8List.fromList([
  for (var i = 0; i < 12 * 5; i++) (i * 37 + 11) & 0xFF,
]);

void main() {
  const plain = CommandImageDecoder();
  const full = CommandImageDecoder(inflate: _inflate, file: _png);

  group('kitty', () {
    test('raw RGBA', () async {
      final got = await plain.decode(_kitty('a=T,f=32,s=3,v=5', _rgba));
      expect(got, isA<RgbaImage>());
      expect((got! as RgbaImage).rgba, _rgba);
      expect((got.width, got.height), (3, 5));
    });

    test('raw RGB gets an opaque alpha', () async {
      final rgb = [for (var i = 0; i < 2 * 2 * 3; i++) i + 1];
      final got = await plain.decode(_kitty('f=24,s=2,v=2', rgb));
      expect((got! as RgbaImage).rgba, [
        1, 2, 3, 255, 4, 5, 6, 255, //
        7, 8, 9, 255, 10, 11, 12, 255,
      ]);
    });

    test('f defaults to 32', () async {
      expect(await plain.decode(_kitty('s=3,v=5', _rgba)), isNotNull);
    });

    test('zlib, RGBA and RGB', () async {
      final z = ZLibCodec().encode(_rgba);
      final got = await full.decode(_kitty('f=32,s=3,v=5,o=z', z));
      expect((got! as RgbaImage).rgba, _rgba);
      final rgb = Uint8List.fromList(_rgba.sublist(0, 3 * 5 * 3));
      final got24 = await full.decode(
        _kitty('f=24,s=3,v=5,o=z', ZLibCodec().encode(rgb)),
      );
      expect((got24! as RgbaImage).rgba.sublist(0, 4), [
        rgb[0],
        rgb[1],
        rgb[2],
        255,
      ]);
    });

    test('zlib with no inflater, or of the wrong length: null', () async {
      final z = ZLibCodec().encode(_rgba);
      expect(await plain.decode(_kitty('f=32,s=3,v=5,o=z', z)), isNull);
      expect(await full.decode(_kitty('f=32,s=4,v=5,o=z', z)), isNull);
      expect(await full.decode(_kitty('f=32,s=3,v=5,o=z', [1, 2, 3])), isNull);
    });

    test('PNG goes to the file decoder', () async {
      final b = Bitmap(3, 2)..setPixel(1, 1, 0xFF336699);
      final got = await full.decode(_kitty('f=100', encodePng(b)));
      expect((got!.width, got.height), (3, 2));
      expect((got as RgbaImage).pixel(1, 1), 0xFF336699);
      expect(await plain.decode(_kitty('f=100', encodePng(b))), isNull);
    });

    test(
      'refused: chunks, media other than direct, bad sizes and data',
      () async {
        expect(await full.decode(_kitty('f=32,s=3,v=5,m=1', _rgba)), isNull);
        expect(await full.decode(_kitty('f=32,s=3,v=5,t=s', _rgba)), isNull);
        expect(await full.decode(_kitty('f=32,s=3,v=5,t=f', _rgba)), isNull);
        expect(await full.decode(_kitty('f=32,s=0,v=5', _rgba)), isNull);
        expect(await full.decode(_kitty('f=32,s=3,v=4', _rgba)), isNull);
        expect(await full.decode(_kitty('f=16,s=3,v=5', _rgba)), isNull);
        expect(await full.decode(_kitty('f=32,s=3,v=5,o=x', _rgba)), isNull);
        expect(
          await full.decode(_kitty('f=32,s=3,v=5', [], b64: false)),
          isNull,
        );
        final bad = ImageCommand(
          protocol: ImageProtocol.kitty,
          payload: Uint8List.fromList(latin1.encode('f=32,s=3,v=5;***')),
          row: 0,
          column: 0,
        );
        expect(await full.decode(bad), isNull);
      },
    );

    test(
      'actions with no image: null; query decodes like a transmit',
      () async {
        expect(await full.decode(_kitty('a=p,i=1', [])), isNull);
        expect(await full.decode(_kitty('a=d', [])), isNull);
        expect(await full.decode(_kitty('a=q,f=32,s=3,v=5', _rgba)), isNotNull);
      },
    );

    test('a size past maxPixels is refused before anything is read', () async {
      const small = CommandImageDecoder(maxPixels: 14);
      expect(await small.decode(_kitty('f=32,s=3,v=5', _rgba)), isNull);
      expect(
        await full.decode(_kitty('f=32,s=100000,v=100000', _rgba)),
        isNull,
      );
    });
  });

  group('iTerm2', () {
    test('an inline file goes to the file decoder', () async {
      final png = encodePng(Bitmap(2, 2));
      final got = await full.decode(_iterm('inline=1;name=YQ==', png));
      expect((got!.width, got.height), (2, 2));
    });

    test('not inline, no decoder or no data: null', () async {
      final png = encodePng(Bitmap(2, 2));
      expect(await full.decode(_iterm('name=YQ==', png)), isNull);
      expect(await plain.decode(_iterm('inline=1', png)), isNull);
      expect(await full.decode(_iterm('inline=1', [])), isNull);
    });
  });

  group('sixel', () {
    test('through the command', () async {
      final c = ImageCommand(
        protocol: ImageProtocol.sixel,
        payload: Uint8List.fromList(latin1.encode('"1;1;2;6#1;2;100;0;0~~')),
        params: const [0, 1, 0],
        row: 0,
        column: 0,
      );
      final got = await plain.decode(c);
      expect((got! as RgbaImage).pixel(1, 5), 0xFFFF0000);
    });
  });

  test('a refused command and a decoder that throws are null', () async {
    final refused = ImageCommand(
      protocol: ImageProtocol.kitty,
      payload: Uint8List(0),
      row: 0,
      column: 0,
      refused: true,
    );
    expect(await full.decode(refused), isNull);
    final throwing = CommandImageDecoder(
      file: (_) => throw StateError('no codec'),
    );
    expect(await throwing.decode(_kitty('f=100', [1, 2, 3])), isNull);
  });

  group('the strings', () {
    test('base64 as terminals send it', () {
      Uint8List t(String s) => Uint8List.fromList(latin1.encode(s));
      expect(base64Bytes(t('YQ==')), [0x61]);
      expect(base64Bytes(t('YQ')), [0x61]);
      expect(base64Bytes(t('YWI=')), [0x61, 0x62]);
      expect(base64Bytes(t('YW\nJj')), [0x61, 0x62, 0x63]);
      expect(base64Bytes(t('-_-_')), base64Url.decode('-_-_'));
      expect(base64Bytes(t('')), isEmpty);
      expect(base64Bytes(t('Y')), isNull);
      expect(base64Bytes(t('YQ=x')), isNull);
      expect(base64Bytes(t('Y!Q=')), isNull);
    });

    test('kitty keys', () {
      final g = KittyGraphics.parse(
        Uint8List.fromList(latin1.encode('a=T,f=100,i=7,bad,s=x;AAAA')),
      );
      expect(g.action, 'T');
      expect(g.number('i'), 7);
      expect(g.number('s', -1), -1);
      expect(g.number('z', 5), 5);
      expect(g.data, [0, 0, 0]);
      expect(KittyGraphics.parse(Uint8List(0)).action, 't');
    });

    test('the iTerm2 file', () {
      final f = ITerm2File.parse(
        Uint8List.fromList(
          latin1.encode('1337;File=inline=1;width=10:AAAA'),
        ),
      )!;
      expect(f.inline, isTrue);
      expect(f.args['width'], '10');
      expect(f.data, [0, 0, 0]);
      expect(
        ITerm2File.parse(Uint8List.fromList(latin1.encode('1337;SetMark'))),
        isNull,
      );
      expect(
        ITerm2File.parse(Uint8List.fromList(latin1.encode('1337;File=x'))),
        isNull,
      );
    });
  });
}
