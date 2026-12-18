import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('the palette OSC 104 and RIS return to', () {
    test("is xterm's until the host sets its own", () {
      final r = Rig();
      final xterm = r.t.palette[1];
      r.feed(r'\e]4;1;rgb:12/34/56\e\\');
      expect(r.t.palette[1], 0x123456);
      r.feed(r'\e]104\e\\');
      expect(r.t.palette[1], xterm);
      expect(r.t.defaultPalette[1], xterm);
    });

    test("the host's: OSC 104 without a list returns every entry to it", () {
      final r = Rig();
      r.t.defaultPalette
        ..[1] = 0xAA0001
        ..[200] = 0xAA00C8;
      r.t.palette.setAll(0, r.t.defaultPalette);
      r.feed(r'\e]4;1;rgb:12/34/56;200;rgb:01/02/03\e\\');
      expect(r.t.palette[1], 0x123456);
      expect(r.t.palette[200], 0x010203);
      r.feed(r'\e]104\e\\');
      expect(r.t.palette[1], 0xAA0001);
      expect(r.t.palette[200], 0xAA00C8);
    });

    test("the host's: OSC 104 with a list returns those entries only", () {
      final r = Rig();
      r.t.defaultPalette
        ..[1] = 0xAA0001
        ..[2] = 0xAA0002;
      r
        ..feed(r'\e]4;1;rgb:12/34/56;2;rgb:65/43/21\e\\')
        ..feed(r'\e]104;1\e\\');
      expect(r.t.palette[1], 0xAA0001);
      expect(r.t.palette[2], 0x654321);
    });

    test("the host's: RIS returns to it", () {
      final r = Rig();
      r.t.defaultPalette[3] = 0xAA0003;
      r
        ..feed(r'\e]4;3;rgb:12/34/56\e\\')
        ..feed(r'\ec');
      expect(r.t.palette[3], 0xAA0003);
    });
  });
}
