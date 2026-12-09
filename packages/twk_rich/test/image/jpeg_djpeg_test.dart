// The smooth chroma against djpeg itself, on a picture made here: skipped
// where djpeg or cjpeg is not on the PATH.
@Tags(['process'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';

bool has(String tool) {
  try {
    return Process.runSync(tool, ['-version']).exitCode >= 0;
  } on ProcessException {
    return false;
  }
}

/// A PPM of [width] × [height] pixels of smooth bands and sharp colour
/// edges, which chroma interpolation shows.
Uint8List ppm(int width, int height) {
  final header = 'P6\n$width $height\n255\n'.codeUnits;
  final out = BytesBuilder()..add(header);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final edge = (x ~/ 7 + y ~/ 5).isEven;
      final r = edge ? 230 : x * 255 ~/ width;
      final g = edge ? y * 255 ~/ height : 40;
      final b = edge ? 30 : 220;
      out.add([r, g, b]);
    }
  }
  return out.toBytes();
}

void main() {
  final missing = has('djpeg') && has('cjpeg')
      ? null
      : 'djpeg and cjpeg are not on the PATH';

  for (final (sampling, name) in [
    ('2x2', '4:2:0'),
    ('2x1', '4:2:2'),
    ('1x2', '4:4:0'),
  ]) {
    for (final (width, height) in [(61, 47), (64, 48), (1, 9), (3, 3)]) {
      test('$name $width × $height: within a level of djpeg -dct int', () {
        final dir = Directory.systemTemp.createTempSync('twk_djpeg');
        addTearDown(() => dir.deleteSync(recursive: true));
        File('${dir.path}/in.ppm').writeAsBytesSync(ppm(width, height));
        final made = Process.runSync('cjpeg', [
          '-quality',
          '90',
          '-sample',
          sampling,
          '-outfile',
          '${dir.path}/a.jpg',
          '${dir.path}/in.ppm',
        ]);
        expect(made.exitCode, 0, reason: '${made.stderr}');
        final jpeg = File('${dir.path}/a.jpg').readAsBytesSync();
        final out = Process.runSync('djpeg', [
          '-dct',
          'int',
          '-ppm',
          '${dir.path}/a.jpg',
        ], stdoutEncoding: null);
        final data = out.stdout as List<int>;
        // P6\nW H\n255\n then the pixels
        var at = 0;
        var lines = 0;
        while (lines < 3) {
          if (data[at++] == 0x0A) {
            lines++;
          }
        }
        final image = decodeJpeg(jpeg, smooth: true);
        expect(data.length - at, width * height * 3);
        var worst = 0;
        for (var i = 0; i < width * height; i++) {
          for (var c = 0; c < 3; c++) {
            final d = (image.pixels[i * 4 + c] - data[at + i * 3 + c]).abs();
            if (d > worst) {
              worst = d;
            }
          }
        }
        expect(worst, lessThanOrEqualTo(1));
      }, skip: missing);
    }
  }
}
