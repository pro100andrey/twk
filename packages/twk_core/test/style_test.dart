import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/style.dart';

void main() {
  test('nearBlank keeps of the state what a blank does not show, and takes '
      'the style itself where a blank shows more', () {
    final styles = StyleTable();
    StyleId styleOf(Pen pen) => styles.compose(StyleId.base, styles.pen(pen));
    const red = Color.rgb(255, 0, 0);
    const dark = Color.rgb(0, 0, 40);
    final text = styleOf(const Pen(fg: red, bg: Color.black, attrs: Attr.bold));
    final blank = styleOf(const Pen(fg: Color.defaultColor, bg: dark));
    final near = styles.nearBlank(text, blank);
    expect(styles.fgOf(near), red);
    expect(styles.bgOf(near), dark);
    expect(styles.attrsOf(near) & Attr.bold, Attr.bold);
    expect(styles.blankStyleOf(near), styles.blankStyleOf(blank));
    final reversed = styleOf(
      const Pen(fg: Color.defaultColor, bg: dark, attrs: Attr.reverse),
    );
    expect(styles.nearBlank(text, reversed), reversed);
  });

  test('rgbOf: an RGB its own, a palette entry as told or as xterm shows '
      'it, the default colors as told, null where they were not', () {
    final t = StyleTable();
    expect(t.rgbOf(const Color.rgb(1, 2, 3)), 0x010203);
    expect(t.rgbOf(Color.blue), 0x0000ee);
    t.setPaletteRgb(4, 0x1818b2);
    expect(t.rgbOf(Color.blue), 0x1818b2);
    expect(t.rgbOf(Color.defaultColor), t.defaultBackgroundRgb);
    expect(t.rgbOf(Color.defaultColor, text: true), isNull);
    t.defaultForegroundRgb = 0xfcfcfc;
    expect(t.rgbOf(Color.defaultColor, text: true), 0xfcfcfc);
  });

  test('translucent text blends over the background it ends up on', () {
    final t = StyleTable();
    final red = t.style(bg: const Color.rgb(255, 0, 0));
    final pen = t.pen(
      const Pen(
        fg: Color.rgb(255, 255, 255),
        fgAlpha: 128,
        bg: Color.rgb(0, 0, 255),
      ),
    );
    final id = t.compose(red, pen);
    expect(t.bgOf(id), const Color.rgb(0, 0, 255));
    expect(t.fgOf(id), const Color.rgb(128, 128, 255));
  });

  test('a fully transparent background changes nothing', () {
    final t = StyleTable();
    final pen = t.pen(const Pen(bg: Color.rgb(255, 255, 255), bgAlpha: 0));
    expect(t.bgOf(t.compose(StyleId.base, pen)), Color.defaultColor);
    final blue = t.style(bg: Color.blue);
    expect(t.bgOf(t.compose(blue, pen)), Color.blue);
  });

  test('default-colored text with alpha uses the default text color', () {
    final t = StyleTable();
    final dim = t.pen(const Pen(fg: Color.defaultColor, fgAlpha: 128));
    // unknown default text color: the text stays default, not invisible
    expect(t.fgOf(t.compose(StyleId.base, dim)), Color.defaultColor);
    t
      ..defaultForegroundRgb = 0xFFFFFF
      ..defaultBackgroundRgb = 0x000000;
    expect(
      t.fgOf(t.compose(StyleId.base, dim)),
      const Color.rgb(128, 128, 128),
    );
  });

  test('changing the default colors recomputes blends', () {
    final t = StyleTable();
    final glass = t.pen(const Pen(bg: Color.rgb(255, 255, 255), bgAlpha: 128));
    expect(
      t.bgOf(t.compose(StyleId.base, glass)),
      const Color.rgb(128, 128, 128),
    );
    t.defaultBackgroundRgb = 0xFFFFFF;
    expect(
      t.bgOf(t.compose(StyleId.base, glass)),
      const Color.rgb(255, 255, 255),
    );
  });

  test('a palette color blends as the terminal shows it where it told '
      '(OSC 4), as xterm does where it did not', () {
    final t = StyleTable()..defaultBackgroundRgb = 0x000000;
    final blue = t.pen(const Pen(bg: Color.blue, bgAlpha: 128));
    final red = t.pen(const Pen(bg: Color.red, bgAlpha: 128));
    // xterm's blue is 0x0000ee, its red 0xcd0000
    expect(t.paletteRgb(4), 0x0000ee);
    expect(t.bgOf(t.compose(StyleId.base, blue)), const Color.rgb(0, 0, 119));
    t.setPaletteRgb(4, 0x89b4fa); // a themed terminal's blue
    expect(t.paletteRgb(4), 0x89b4fa);
    expect(t.bgOf(t.compose(StyleId.base, blue)), const Color.rgb(69, 90, 125));
    expect(t.bgOf(t.compose(StyleId.base, red)), const Color.rgb(103, 0, 0));
    // as the color blended over
    final white = t.pen(const Pen(bg: Color.rgb(255, 255, 255), bgAlpha: 128));
    expect(
      t.bgOf(t.compose(t.style(bg: Color.blue), white)),
      const Color.rgb(196, 218, 253),
    );
    // text, too
    final text = t.pen(const Pen(fg: Color.blue, fgAlpha: 128));
    expect(t.fgOf(t.compose(StyleId.base, text)), const Color.rgb(69, 90, 125));
    t.setPaletteRgb(4, null);
    expect(t.paletteRgb(4), 0x0000ee);
    expect(t.bgOf(t.compose(StyleId.base, blue)), const Color.rgb(0, 0, 119));
    expect(() => t.setPaletteRgb(256, 0), throwsRangeError);
  });

  test('a palette entry told leaves other tables as they were', () {
    final themed = StyleTable()..setPaletteRgb(4, 0x89b4fa);
    final plain = StyleTable();
    expect((themed.paletteRgb(4), plain.paletteRgb(4)), (0x89b4fa, 0x0000ee));
    // SGR stays the palette index: the terminal shows its own color
    expect(
      latin1.decode(themed.sgrFromReset(themed.style(fg: Color.blue))),
      '\x1b[0;34m',
    );
  });

  test('a pen id from another table is rejected', () {
    final t = StyleTable()..pen(const Pen(bg: Color.blue));
    expect(() => t.compose(StyleId.base, 5), throwsA(isA<AssertionError>()));
    expect(() => t.opaqueStyleOf(5), throwsA(isA<AssertionError>()));
  });

  group('SGR per color mode', () {
    String sgr(StyleTable t, StyleId id) => latin1
        .decode(t.sgrFromReset(id))
        .replaceAll('\x1b[', '')
        .replaceAll('m', '');
    String tr(StyleTable t, StyleId a, StyleId b) => latin1
        .decode(t.transition(a, b))
        .replaceAll('\x1b[', '')
        .replaceAll('m', '');
    // (fg, bg, attrs, underline color) -> what each mode emits from reset
    const red = Color.rgb(255, 0, 0);
    const cases = <(Pen, Map<ColorMode, String>)>[
      (
        Pen(fg: red),
        {
          ColorMode.trueColor: '0;38;2;255;0;0',
          ColorMode.ansi256: '0;38;5;196',
          ColorMode.ansi16: '0;91',
          ColorMode.none: '0',
        },
      ),
      (
        Pen(fg: Color.rgb(128, 128, 128)),
        {
          ColorMode.trueColor: '0;38;2;128;128;128',
          ColorMode.ansi256: '0;38;5;244', // the gray ramp, not the cube
          ColorMode.ansi16: '0;90',
          ColorMode.none: '0',
        },
      ),
      (
        Pen(bg: Color.rgb(255, 255, 255)),
        {
          ColorMode.trueColor: '0;48;2;255;255;255',
          ColorMode.ansi256: '0;48;5;231',
          ColorMode.ansi16: '0;107',
          ColorMode.none: '0',
        },
      ),
      (
        Pen(fg: Color.indexed(200), bg: Color.indexed(196)),
        {
          ColorMode.trueColor: '0;38;5;200;48;5;196',
          ColorMode.ansi256: '0;38;5;200;48;5;196',
          ColorMode.ansi16: '0;95;101', // nearest of the 16
          ColorMode.none: '0',
        },
      ),
      (
        Pen(fg: Color.yellow, bg: Color.indexed(12)),
        {
          ColorMode.trueColor: '0;33;104',
          ColorMode.ansi256: '0;33;104',
          ColorMode.ansi16: '0;33;104',
          ColorMode.none: '0',
        },
      ),
      (
        Pen(attrs: Attr.underline, underlineColor: red),
        {
          ColorMode.trueColor: '0;4;58:2::255:0:0',
          ColorMode.ansi256: '0;4;58:5:196',
          ColorMode.ansi16: '0;4;58:5:9',
          ColorMode.none: '0;4',
        },
      ),
      (
        Pen(fg: red, attrs: Attr.bold | Attr.italic),
        {
          ColorMode.trueColor: '0;1;3;38;2;255;0;0',
          ColorMode.ansi256: '0;1;3;38;5;196',
          ColorMode.ansi16: '0;1;3;91',
          ColorMode.none: '0;1;3',
        },
      ),
    ];
    for (final mode in ColorMode.values) {
      test(mode.name, () {
        final t = StyleTable(colorMode: mode);
        for (final (pen, want) in cases) {
          final id = t.style(
            fg: pen.fg ?? Color.defaultColor,
            bg: pen.bg ?? Color.defaultColor,
            attrs: pen.attrs,
            underlineColor: pen.underlineColor,
          );
          expect(sgr(t, id), want[mode], reason: '$pen');
        }
        final a = t.style(fg: red);
        final b = t.style(fg: const Color.rgb(128, 128, 128));
        final ul = t.style(attrs: Attr.underline, underlineColor: red);
        // without colors, red text and plain text look the same
        expect(tr(t, a, StyleId.base), mode == ColorMode.none ? '' : '0');
        expect(tr(t, ul, StyleId.base), '0');
        expect(
          tr(t, a, b),
          {
            ColorMode.trueColor: '38;2;128;128;128',
            ColorMode.ansi256: '38;5;244',
            ColorMode.ansi16: '90',
            ColorMode.none: '', // the two look the same without colors
          }[mode],
        );
      });
    }
  });

  test('styled underlines are plain ones on a terminal without them', () {
    String sgr(List<int> bytes) =>
        latin1.decode(bytes).replaceAll('\x1b[', '').replaceAll('m', '');
    final t = StyleTable(styledUnderlines: false);
    final curly = t.style(attrs: Attr.curlyUnderline);
    final dotted = t.style(attrs: Attr.dottedUnderline, fg: Color.red);
    final plain = t.style(attrs: Attr.underline);
    // Terminal.app reads 4:3 as 43, a yellow background
    expect(sgr(t.sgrFromReset(curly)), '0;4');
    expect(sgr(t.transition(curly, dotted)), '31');
    expect(t.transition(curly, plain), isEmpty);
    expect(sgr(t.transition(plain, StyleId.base)), '0');
    // nor an underline color, whose colon form it misreads too
    final red = t.style(attrs: Attr.curlyUnderline, underlineColor: Color.red);
    expect(sgr(t.sgrFromReset(red)), '0;4');
    expect(t.transition(curly, red), isEmpty);
    // a blank under it keeps the text's color for its line, the color the
    // underline has under the text
    final redText = t.style(
      fg: Color.red,
      attrs: Attr.curlyUnderline,
      underlineColor: Color.blue,
    );
    expect(t.fgOf(t.blankStyleOf(redText)), Color.red);

    final styled = StyleTable();
    final c = styled.style(attrs: Attr.curlyUnderline);
    final p = styled.style(attrs: Attr.underline);
    final r = styled.style(
      attrs: Attr.curlyUnderline,
      underlineColor: Color.red,
    );
    expect(sgr(styled.sgrFromReset(c)), '0;4:3');
    expect(sgr(styled.transition(c, p)), '4');
    expect(sgr(styled.sgrFromReset(r)), '0;4:3;58:5:1');
    // with its own color the line needs not the text's on a blank
    final blueOnRed = styled.style(
      fg: Color.red,
      attrs: Attr.curlyUnderline,
      underlineColor: Color.blue,
    );
    expect(styled.fgOf(styled.blankStyleOf(blueOnRed)), Color.defaultColor);
  });

  group('sweepRows', () {
    test('marks exactly the ids in the rows, as sweep does one at a time', () {
      // two tables built alike, one swept by a closure, one by rows
      List<StyleId> build(StyleTable t) => [
        for (var i = 0; i < 12; i++)
          t.style(
            fg: Color.rgb(i, 2 * i, 3 * i),
            link: i.isEven ? 'u$i' : null,
          ),
      ];
      final a = StyleTable();
      final b = StyleTable();
      final ia = build(a);
      final ib = build(b);
      expect(ia, ib);
      final rows = [
        Uint32List.fromList([ia[1].value, ia[1].value, ia[4].value]),
        Uint32List(0),
        Uint32List.fromList([ia[6].value, 0, ia[11].value]),
      ];
      a.sweep((mark) {
        for (final r in rows) {
          for (final id in r) {
            mark(StyleId(id));
          }
        }
      });
      b.sweepRows(rows.forEach);
      expect((b.live, b.sweeps, b.length), (a.live, a.sweeps, a.length));
      expect(b.live, 5, reason: 'the base, and four of the twelve');
      for (final i in [1, 4, 6, 11]) {
        expect(b.linkOf(ib[i]), a.linkOf(ia[i]));
        expect(b.fgOf(ib[i]), Color.rgb(i, 2 * i, 3 * i));
      }
      // the freed ids are given out again, lowest first, as by sweep
      final na = a.style(fg: const Color.rgb(250, 0, 0));
      final nb = b.style(fg: const Color.rgb(250, 0, 0));
      expect(nb, na);
      expect(rows.expand((r) => r), isNot(contains(nb.value)));
    });

    test('with no row everything but the base is freed', () {
      final t = StyleTable()
        ..style(fg: Color.red)
        ..sweepRows((_) {});
      expect((t.live, t.sweeps), (1, 1));
    });
  });

  group('sweepWordRows', () {
    test('marks the ids in the high halves, as sweepRows does', () {
      List<StyleId> build(StyleTable t) => [
        for (var i = 0; i < 12; i++)
          t.style(
            fg: Color.rgb(i, 2 * i, 3 * i),
            link: i.isEven ? 'u$i' : null,
          ),
      ];
      final a = StyleTable();
      final b = StyleTable();
      final ia = build(a);
      final ib = build(b);
      expect(ia, ib);
      final rows = [
        Uint32List.fromList([ia[1].value, ia[1].value, ia[4].value]),
        Uint32List(0),
        Uint32List.fromList([ia[6].value, 0, ia[11].value]),
      ];
      // the glyph words in the low halves, ids that must not be marked
      final words = [
        for (final r in rows)
          Uint64List.fromList([
            for (final id in r) id << 32 | (id == 0 ? 0 : 0x0900 + id),
          ]),
      ];
      a.sweepRows(rows.forEach);
      b.sweepWordRows(words.forEach);
      expect((b.live, b.sweeps, b.length), (a.live, a.sweeps, a.length));
      expect(b.live, 5, reason: 'the base, and four of the twelve');
      for (final i in [1, 4, 6, 11]) {
        expect(b.linkOf(ib[i]), a.linkOf(ia[i]));
        expect(b.fgOf(ib[i]), Color.rgb(i, 2 * i, 3 * i));
      }
      expect(
        b.style(fg: const Color.rgb(250, 0, 0)),
        a.style(fg: const Color.rgb(250, 0, 0)),
      );
    });

    test('with no row everything but the base is freed', () {
      final t = StyleTable()
        ..style(fg: Color.red)
        ..sweepWordRows((_) {});
      expect((t.live, t.sweeps), (1, 1));
    });
  });

  group('sweep', () {
    test(
      'frees the links no style in use has, and gives their ids out again',
      () {
        final t = StyleTable();
        final kept = t.style(link: 'https://kept.example');
        final dropped = t.style(link: 'https://dropped.example');
        final droppedId = t.linkIdOf(dropped);
        t.sweep((mark) => mark(kept));
        expect(t.linkOf(kept), 'https://kept.example');
        expect(t.linkId('https://kept.example'), t.linkIdOf(kept));
        // the freed id is the first given out, to another target
        final other = t.style(link: 'https://other.example');
        expect(t.linkIdOf(other), droppedId);
        expect(t.linkOf(other), 'https://other.example');
        expect(t.linkUri(t.linkIdOf(kept)), 'https://kept.example');
        // a target freed is interned afresh when it comes back
        final back = t.style(link: 'https://dropped.example');
        expect(t.linkOf(back), 'https://dropped.example');
        expect(t.linkIdOf(back), isNot(droppedId));
      },
    );

    test('many distinct links over time leave the tables bounded', () {
      final t = StyleTable();
      var highest = 0;
      StyleId? last;
      for (var round = 0; round < 40; round++) {
        for (var i = 0; i < 100; i++) {
          final s = t.style(link: 'https://x.example/$round/$i');
          last = s;
          final id = t.linkIdOf(s);
          highest = id > highest ? id : highest;
        }
        // only the last of a round is still shown
        final shown = last!;
        t.sweep((mark) => mark(shown));
      }
      // 4000 targets were made, never more than 101 at once
      expect(highest, lessThan(210));
      expect(t.length, lessThan(210));
    });

    test('frees what no root marks, style 0 and the styles of pens kept, '
        'and gives the ids out again, the lowest first', () {
      final t = StyleTable();
      final a = t.style(fg: Color.red);
      final b = t.style(fg: Color.green);
      final c = t.style(fg: Color.blue);
      final pen = t.pen(const Pen(fg: Color.yellow, bg: Color.black));
      final penStyle = t.opaqueStyleOf(pen);
      expect((t.length, t.live, t.sweeps), (5, 5, 0));
      t.sweep((mark) => mark(b));
      expect((t.length, t.live, t.sweeps), (5, 3, 1));
      expect(t.fgOf(b), Color.green);
      expect(t.opaqueStyleOf(pen), penStyle);
      expect(t.fgOf(penStyle), Color.yellow);
      // a style kept is found again; new ones take the ids freed
      expect(t.style(fg: Color.green), b);
      final d = t.style(fg: Color.magenta);
      final e = t.style(fg: Color.cyan);
      expect([d, e], [a, c]);
      expect(t.fgOf(d), Color.magenta);
      expect(t.fgOf(e), Color.cyan);
      expect(t.length, 5, reason: 'no new id while one was free');
      expect(t.style(fg: Color.white), 5);
    });

    test('a style given a freed id writes its own SGR, transitions, blank '
        'and compose', () {
      final t = StyleTable();
      final red = t.style(fg: Color.red, attrs: Attr.bold);
      final under = t.style(bg: Color.blue);
      final tint = t.pen(const Pen(fg: Color.white));
      // fill the caches of the id about to go
      t
        ..sgrFromReset(red)
        ..transition(under, red)
        ..blankStyleOf(red)
        ..compose(red, tint)
        ..sweep((mark) => mark(under));
      final green = t.style(fg: Color.green, attrs: Attr.underline);
      expect(green, red, reason: 'the freed id given out again');
      String sgr(List<int> b) => ascii.decode(b);
      expect(sgr(t.sgrFromReset(green)), contains('32'));
      expect(sgr(t.sgrFromReset(green)), isNot(contains(';1')));
      expect(sgr(t.transition(under, green)), contains('32'));
      expect(t.attrsOf(t.blankStyleOf(green)), Attr.underline);
      expect(t.fgOf(t.compose(green, tint)), Color.white);
      expect(t.attrsOf(t.compose(green, tint)), 0);
    });

    test('with asserts, a freed id read before a style has it again fails', () {
      final t = StyleTable();
      final gone = t.style(fg: Color.red);
      t.sweep((_) {});
      expect(() => t.fgOf(gone), throwsA(isA<AssertionError>()));
      t.style(fg: Color.green);
      expect(t.fgOf(gone), Color.green);
    });
  });
}
