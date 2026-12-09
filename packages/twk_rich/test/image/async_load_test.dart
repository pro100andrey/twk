// An Image of a file: laid out before the file is read, shown once it is.

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

Bitmap red(int width, int height) {
  final b = Bitmap(width, height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      b.setPixel(x, y, 0xFFFF0000);
    }
  }
  return b;
}

void main() {
  testTwk('layout does not read the file: a placeholder first, the size of '
      'the image and its pixels when the bytes arrive', (t) async {
    final dir = Directory.systemTemp.createTempSync('twk_async_image');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/red.png';
    File(path).writeAsBytesSync(encodePng(red(30, 20)));
    await t.pumpWidget(
      Align(alignment: Alignment.topLeft, child: Image.file(path)),
    );
    final r = t.renderObject<RenderImage>(find.byType(Image));
    // the pump may have let the read finish: what the first frame wrote is
    // what the layout made before it
    expect(
      utf8.decode(t.terminal.frames.first),
      isNot(contains('▀')),
      reason: 'the first frame is laid out and painted before the read',
    );
    await waitUntil(
      () => (r.width, r.height) == (3, 1),
      'the file read and the image laid out again',
      between: () => t.pump(),
    );
    await t.pump();
    expect(t.cell(2, 0).fg, const Color.rgb(255, 0, 0).value);
  });

  testTwk('a file that is not there is an error once the read fails', (
    t,
  ) async {
    await t.pumpWidget(Image.file('/no/such/file.png'));
    await waitUntil(
      () => t.lines.first.contains('/no/such/file.png'),
      'the error shown',
      between: () => t.pump(),
    );
    expect(t.takeErrors(), isNotEmpty);
  });
}
