// The index of a file's lines: the offset of every 256th line start and the
// style the file's colors have left on there, the same however the bytes
// are cut into pieces.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/src/scroll/log_file/line_index.dart';
import 'package:twk/twk.dart';

const red = Style(fg: Color.red);

LineIndex fed(Uint8List bytes, {int piece = 1 << 20}) {
  final index = LineIndex();
  for (var at = 0; at < bytes.length; at += piece) {
    final n = at + piece > bytes.length ? bytes.length - at : piece;
    index.feed(Uint8List.sublistView(bytes, at, at + n), n, at);
  }
  return index;
}

Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  test('the lines counted, and where every 256th starts', () {
    final text = StringBuffer();
    final starts = <int>[];
    var at = 0;
    for (var i = 0; i < 1000; i++) {
      if (i % LineIndex.stride == 0) {
        starts.add(at);
      }
      final line = 'line $i ${'é' * (i % 7)}\n';
      text.write(line);
      at += utf8.encode(line).length;
    }
    final index = fed(bytesOf('$text'));
    expect(index.lineCount, 1000);
    expect(index.end, at);
    expect(index.lineStart, at);
    expect(index.blockCount, 4);
    expect([for (var k = 0; k < 4; k++) index.offsetOfBlock(k)], starts);
  });

  test('a block whose first line has not ended has no offset yet', () {
    final index = fed(bytesOf('${'x\n' * 255}partial'));
    expect(index.lineCount, 255);
    expect(index.blockCount, 1);
    expect(index.lineStart, 510);
    expect(index.end, 517);
    index.feed(bytesOf('\n'), 1, 517);
    expect(index.lineCount, 256);
    expect(index.blockCount, 2);
    expect(index.offsetOfBlock(1), 518);
  });

  test('however it is cut into pieces, a file is indexed the same', () {
    final text = StringBuffer();
    for (var i = 0; i < 1500; i++) {
      text.write(i % 300 == 3 ? '\x1B[31mred é $i\n' : 'plain 漢字 $i\n');
      if (i % 300 == 200) {
        text.write('\x1B[0m');
      }
      if (i % 311 == 5) {
        text.write('\x1B]8;;https://x.dev/é\x1B\\link\n');
      }
    }
    final bytes = bytesOf('$text');
    final whole = fed(bytes);
    // what reading the file from its start leaves on, at each block
    for (var k = 0; k < whole.blockCount; k++) {
      final before = utf8.decode(bytes.sublist(0, whole.offsetOfBlock(k)));
      expect(
        whole.styleOfBlock(k) ?? const Style(),
        parseAnsi('${before}X').last.last.style,
        reason: 'block $k',
      );
    }
    for (final piece in [1, 2, 3, 7, 64, 255, 1000]) {
      final index = fed(bytes, piece: piece);
      expect(index.lineCount, whole.lineCount, reason: 'piece $piece');
      expect(index.blockCount, whole.blockCount);
      for (var k = 0; k < whole.blockCount; k++) {
        expect(index.offsetOfBlock(k), whole.offsetOfBlock(k));
        expect(
          index.styleOfBlock(k),
          whole.styleOfBlock(k),
          reason: 'piece $piece, block $k',
        );
      }
    }
  });

  test('a color set and not reset runs on to the blocks after it, a reset '
      'ends it, and the style is what reading from the start has', () {
    final text = StringBuffer('\x1B[31m');
    for (var i = 0; i < 256 * 4; i++) {
      text.write('line $i\n');
      if (i == 256 * 2 + 10) {
        text.write('\x1B[39m');
      }
    }
    final index = fed(bytesOf('$text'));
    expect(index.styleOfBlock(0), isNull);
    expect(index.styleOfBlock(1), red);
    expect(index.styleOfBlock(2), red);
    expect(index.styleOfBlock(3), isNull);
    // the same object, not one a block
    expect(identical(index.styleOfBlock(1), index.styleOfBlock(2)), isTrue);
  });

  test('a sequence a piece ends within is read whole', () {
    final text = StringBuffer();
    for (var i = 0; i < 256; i++) {
      text.write('a\n');
    }
    // the escape is within the last line of the block, the number after it
    text.write('\x1B[3');
    final index = fed(bytesOf('$text'), piece: 5);
    index.feed(bytesOf('1mb\n'), 4, index.end);
    expect(index.lineCount, 257);
    expect(index.styleOfBlock(1), isNull);
    // the next block starts after the red is set
    final more = StringBuffer();
    for (var i = 0; i < 255; i++) {
      more.write('b\n');
    }
    index.feed(bytesOf('$more'), 510, index.end);
    expect(index.lineCount, 512);
    expect(index.styleOfBlock(2), red);
  });

  test('a hyperlink open at a block start is in its style', () {
    final text = StringBuffer('\x1B]8;;https://x.dev\x07');
    for (var i = 0; i < 300; i++) {
      text.write('l\n');
    }
    final index = fed(bytesOf('$text'));
    expect(index.styleOfBlock(1), const Style(link: 'https://x.dev'));
  });

  test('reset starts over', () {
    final index = fed(bytesOf('\x1B[31m${'x\n' * 600}'))..reset();
    expect(index.lineCount, 0);
    expect(index.end, 0);
    expect(index.blockCount, 1);
    index.feed(bytesOf('y\n' * 300), 600, 0);
    expect(index.lineCount, 300);
    expect(index.styleOfBlock(1), isNull);
  });
}
