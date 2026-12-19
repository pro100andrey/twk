// What a hostile or buggy terminal can send the parser: modifier values
// beyond the bits there are, code points that are no text, an SS3 given up
// for length, a size too large to allocate.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/src/input/events.dart';
import 'package:twk_core/src/input/parser.dart';

List<InputEvent> parse(String s) {
  final p = InputParser();
  return [...p.feed(utf8.encode(s)), ...p.flush()];
}

void main() {
  test('a CSI u modifier parameter keeps only the bits Shift to Meta', () {
    // 261 = 1 + Ctrl (4) + 256
    final key = parse('\x1b[97;261u').single as KeyEvent;
    expect(key.modifiers, Mod.ctrl);
    expect(key.char, 'a');
    expect(key.kittyCode, 0);
    final big = parse('\x1b[97;99999999u').single as KeyEvent;
    expect(big.modifiers, lessThan(256));
  });

  test('a CSI u code that is a surrogate or a C1 control is no key', () {
    for (final code in [0xD800, 0xDFFF, 0x80, 0x9F]) {
      final events = parse('\x1b[${code}u');
      expect(events.whereType<KeyEvent>(), isEmpty, reason: '$code');
    }
    expect((parse('\x1b[127u').single as KeyEvent).code, KeyCode.backspace);
    expect((parse('\x1b[233u').single as KeyEvent).char, 'é');
  });

  test('a given-up SS3 drops to its final byte like a CSI, not to a BEL '
      'or an ESC', () {
    final digits = '1' * (InputParser.sequenceLimit + 10);
    for (final intro in ['\x1b[', '\x1bO']) {
      final p = InputParser();
      final events = [
        ...p.feed(utf8.encode('$intro$digits')),
        ...p.feed(utf8.encode('x typed')),
        ...p.flush(),
      ];
      expect(events.first, isA<UnknownSequence>(), reason: intro);
      final text = events.whereType<KeyEvent>().map((k) => k.char).join();
      expect(text, ' typed', reason: intro);
    }
  });

  test('an in-band resize report is bounded', () {
    final big = parse('\x1b[48;100000;100000;0;0t').single as ResizeEvent;
    expect(big.width, InputParser.maxReportedSize);
    expect(big.height, InputParser.maxReportedSize);
    // a cut grid is not the one the pixels are of: the cell size stays
    final p = InputParser()
      ..feed(utf8.encode('\x1b[48;10;20;100;400t'))
      ..feed(utf8.encode('\x1b[48;100000;100000;400000;800000t'));
    expect((p.cellPixelWidth, p.cellPixelHeight), (20, 10));
    // wider than the cap by one column: 8 pixels a cell would be 2, not 4
    final edge = InputParser()
      ..feed(utf8.encode('\x1b[48;10;20;100;400t'))
      ..feed(
        utf8.encode(
          '\x1b[48;10;${InputParser.maxReportedSize + 1};'
          '100;${InputParser.maxReportedSize * 8}t',
        ),
      );
    expect(edge.cellPixelWidth, 20);
    // at the cap it is uncut
    final capped = InputParser()
      ..feed(
        utf8.encode(
          '\x1b[48;10;${InputParser.maxReportedSize};'
          '100;${InputParser.maxReportedSize * 3}t',
        ),
      );
    expect(capped.cellPixelWidth, 3);
    // a cell above 0xffff pixels is no size (a pty's size holds no more): the
    // grid is taken, the cell size stays
    final huge = InputParser()..feed(utf8.encode('\x1b[48;10;20;100;400t'));
    expect(
      huge.feed(utf8.encode('\x1b[48;1;1;100000;100000t')),
      [const ResizeEvent(1, 1)],
    );
    expect((huge.cellPixelWidth, huge.cellPixelHeight), (20, 10));
    huge.feed(utf8.encode('\x1b[48;1;1;65535;65536t'));
    expect((huge.cellPixelWidth, huge.cellPixelHeight), (20, 10));
    huge.feed(utf8.encode('\x1b[48;1;1;65535;65535t'));
    expect((huge.cellPixelWidth, huge.cellPixelHeight), (65535, 65535));
    expect(parse('\x1b[48;6;40;0;0t'), [const ResizeEvent(40, 6)]);
    expect(
      parse('\x1b[48;0;40;0;0t').whereType<ResizeEvent>(),
      isEmpty,
    );
    expect(
      parse('\x1b[48;6;0;0;0t').whereType<ResizeEvent>(),
      isEmpty,
    );
  });
}
