import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Attr;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/model/theme.dart';

void main() {
  // the style id of the cell at (0, 0) of a view fed [text]
  int styleOf(ScreenView view, String text) {
    view.emulator.feedText('\x1b[H$text');
    view.update();
    return view.row(0)[0] >>> 32;
  }

  test("the default style is the emulator's default colors", () {
    final em = TerminalEmulator(width: 10, height: 2)
      ..defaultForeground = 0x112233
      ..defaultBackground = 0x445566;
    final view = ScreenView(em)..update();
    final s = styleOf(view, 'a');
    expect(view.colors.fg(s), 0x112233);
    expect(view.colors.bg(s), 0x445566);
    expect(view.colors.underline(s), 0x112233);
    expect(view.colors.attrs(s), 0);
  });

  test('palette entries and 24-bit colors', () {
    final view = ScreenView(TerminalEmulator(width: 10, height: 2))..update();
    final red = styleOf(view, '\x1b[31;48;2;1;2;3mx');
    expect(view.colors.fg(red), 0xcd0000);
    expect(view.colors.bg(red), 0x010203);
    final cube = styleOf(view, '\x1b[38;5;196mx');
    expect(view.colors.fg(cube), 0xff0000);
  });

  test('bold and the underline style stay attributes, with their color', () {
    final view = ScreenView(TerminalEmulator(width: 10, height: 2))..update();
    final s = styleOf(view, '\x1b[1;4:3;58;2;9;8;7mx');
    expect(view.colors.attrs(s), Attr.bold | Attr.curlyUnderline);
    expect(view.colors.underline(s), 0x090807);
  });

  test('reverse swaps the colors and is not left in the attributes', () {
    final view = ScreenView(TerminalEmulator(width: 10, height: 2))
      ..emulator.defaultForeground = 0xaaaaaa
      ..emulator.defaultBackground = 0x111111
      ..update();
    final s = styleOf(view, '\x1b[7;1mx');
    expect(view.colors.fg(s), 0x111111);
    expect(view.colors.bg(s), 0xaaaaaa);
    expect(view.colors.attrs(s), Attr.bold);
  });

  test('DECSCNM swaps every cell, and reverse under it swaps back', () {
    final view = ScreenView(TerminalEmulator(width: 10, height: 2))
      ..emulator.defaultForeground = 0xaaaaaa
      ..emulator.defaultBackground = 0x111111
      ..update();
    final plain = styleOf(view, 'x');
    final reversed = styleOf(view, '\x1b[7my');
    final generation = view.generation;
    view.emulator.feedText('\x1b[?5h');
    view.update();
    expect(view.generation, greaterThan(generation));
    expect(view.full, isTrue);
    expect(view.colors.fg(plain), 0x111111);
    expect(view.colors.bg(plain), 0xaaaaaa);
    expect(view.colors.fg(reversed), 0xaaaaaa);
  });

  test("a program's OSC 4, 10 and 11 recolor what is drawn", () {
    final view = ScreenView(TerminalEmulator(width: 10, height: 2))..update();
    final red = styleOf(view, '\x1b[31mx');
    final plain = styleOf(view, '\x1b[0my');
    expect(view.colors.fg(red), 0xcd0000);
    final generation = view.generation;
    view.emulator.feedText('\x1b]4;1;rgb:12/34/56\x07');
    view.update();
    expect(view.generation, greaterThan(generation));
    expect(view.full, isTrue);
    expect(view.colors.fg(red), 0x123456);
    view.emulator.feedText('\x1b]10;rgb:ab/cd/ef\x07\x1b]11;rgb:01/02/03\x07');
    view.update();
    expect(view.colors.fg(plain), 0xabcdef);
    expect(view.colors.bg(plain), 0x010203);
  });

  group('the theme', () {
    test('is what the emulator answers with and draws from', () {
      final answers = <int>[];
      final em = TerminalEmulator(
        width: 10,
        height: 2,
        onOutput: answers.addAll,
      );
      final theme = TerminalTheme(
        foreground: 0x102030,
        background: 0x405060,
        cursor: 0x708090,
        ansi: [for (var i = 0; i < 16; i++) 0x010101 * i],
      );
      final view = ScreenView(em, theme: theme)..update();
      final red = styleOf(view, '\x1b[31mx');
      expect(view.colors.fg(red), 0x010101);
      expect(view.colors.bg(red), 0x405060);
      expect(view.cursorColor, 0x708090);
      em.feedText('\x1b]11;?\x07');
      expect(String.fromCharCodes(answers), contains('rgb:4040/5050/6060'));
    });

    test("is where a program's OSC 104 and RIS return the palette to", () {
      final theme = TerminalTheme(
        ansi: [for (var i = 0; i < 16; i++) 0x010101 * (i + 1)],
      );
      final view = ScreenView(TerminalEmulator(width: 10, height: 2))
        ..theme = theme
        ..update();
      final red = styleOf(view, '\x1b[31mx');
      expect(view.colors.fg(red), 0x020202);
      view.emulator.feedText('\x1b]4;1;rgb:12/34/56\x07');
      view.update();
      expect(view.colors.fg(red), 0x123456);
      view.emulator.feedText('\x1b]104\x07');
      view.update();
      expect(view.colors.fg(red), 0x020202);
      view.emulator.feedText('\x1b]4;1;rgb:12/34/56\x07\x1bc');
      view.update();
      expect(view.colors.fg(styleOf(view, '\x1b[31mx')), 0x020202);
      // an entry past the theme's sixteen keeps xterm's
      view.emulator.feedText('\x1b]4;196;rgb:12/34/56\x07\x1b]104;196\x07');
      expect(view.emulator.palette[196], 0xff0000);
    });

    test('set later, redraws every row', () {
      final view = ScreenView(TerminalEmulator(width: 10, height: 2))..update();
      final generation = view.generation;
      view
        ..theme = TerminalTheme(foreground: 0xffffff, background: 0x202020)
        ..update();
      expect(view.generation, greaterThan(generation));
      expect(view.full, isTrue);
      expect(view.changedCount, 2);
    });

    test('has 16 ansi colors and compares by value', () {
      expect(() => TerminalTheme(ansi: [1, 2]), throwsArgumentError);
      expect(TerminalTheme(), TerminalTheme());
      expect(TerminalTheme(), isNot(TerminalTheme(background: 1)));
      expect(TerminalTheme().hashCode, TerminalTheme().hashCode);
    });
  });
}
