// The emulator keeps sixel, kitty graphics and iTerm2 strings where asked to
// (`keepImages`) and skips them, as it always did, where not.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

List<ImageCommand> _images(TerminalEmulator t) {
  final out = <ImageCommand>[];
  t.onEvent = (e) {
    if (e is ImageCommand) {
      out.add(e);
    }
  };
  return out;
}

void main() {
  const sixel = '\x1bP0;1;0q"1;1;4;6#0;2;0;0;0~~~~\x1b\\';
  const kitty = '\x1b_Ga=T,f=100;AAAA\x1b\\';
  const iterm = '\x1b]1337;File=inline=1:AAAA\x07';

  group('kept', () {
    test('a sixel DCS with its parameters and the cursor cell', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      t.feedText('ab$sixel');
      expect(seen, hasLength(1));
      final c = seen.single;
      expect(c.protocol, ImageProtocol.sixel);
      expect(utf8.decode(c.payload), '"1;1;4;6#0;2;0;0;0~~~~');
      expect(c.params, [0, 1, 0]);
      expect((c.row, c.column), (0, 2));
      expect(c.refused, isFalse);
    });

    test('a kitty APC, the G dropped', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      t.feedText(kitty);
      expect(seen.single.protocol, ImageProtocol.kitty);
      expect(utf8.decode(seen.single.payload), 'a=T,f=100;AAAA');
    });

    test('an iTerm2 File OSC, ended by BEL or ST', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      t
        ..feedText(iterm)
        ..feedText('\x1b]1337;File=x=1:BB\x1b\\');
      expect(seen.map((c) => c.protocol), everyElement(ImageProtocol.iterm2));
      expect(utf8.decode(seen.first.payload), '1337;File=inline=1:AAAA');
      expect(utf8.decode(seen.last.payload), '1337;File=x=1:BB');
    });

    test('other OSC 1337 and other APC are not images', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      final unsupported = <UnsupportedSequence>[];
      t
        ..onUnsupported = unsupported.add
        ..feedText('\x1b]1337;SetMark\x07\x1b_Xnope\x1b\\x');
      expect(seen, isEmpty);
      expect(unsupported.map((u) => u.kind), contains(UnsupportedKind.string));
    });

    test('split at every byte gives the same commands', () {
      final bytes = utf8.encode('$sixel$kitty$iterm');
      final whole = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final a = _images(whole);
      whole.feed(bytes);
      final split = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final b = _images(split);
      for (final byte in bytes) {
        split.feed([byte]);
      }
      expect(b.map((c) => c.toString()), a.map((c) => c.toString()));
      expect(a, hasLength(3));
    });

    test('row is absolute: it counts lines scrolled away', () {
      final t = TerminalEmulator(width: 10, height: 2)..keepImages = true;
      final seen = _images(t);
      t.feedText('1\r\n2\r\n3\r\n$kitty');
      expect(seen.single.row, 3);
    });
  });

  group('limit', () {
    test('a string past the limit is refused, the rest dropped', () {
      final t = TerminalEmulator(width: 20, height: 5)
        ..keepImages = true
        ..imageLimit = 2 << 20;
      final seen = _images(t);
      t.feedText('\x1b_Ga=T;${'A' * (3 << 20)}\x1b\\ok');
      expect(seen.single.refused, isTrue);
      expect(seen.single.payload, isEmpty);
      expect(t.text, contains('ok'));
    });

    test('an image under the limit is whole past the 1 MiB string cap', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      t.feedText('\x1b_Ga=T;${'A' * (3 << 20)}\x1b\\');
      expect(seen.single.refused, isFalse);
      expect(seen.single.payload.length, 3 * (1 << 20) + 4);
    });
  });

  group('off', () {
    test('sixel, kitty and iTerm2 are skipped and told as unsupported', () {
      final t = TerminalEmulator(width: 20, height: 5);
      final seen = _images(t);
      final unsupported = <UnsupportedSequence>[];
      t
        ..onUnsupported = unsupported.add
        ..feedText('a$sixel$kitty${iterm}b');
      expect(seen, isEmpty);
      expect(t.keepImages, isFalse);
      expect(
        unsupported.where((u) => u.kind == UnsupportedKind.string),
        hasLength(2),
      );
    });

    test('switched off again, strings are skipped', () {
      final t = TerminalEmulator(width: 20, height: 5)..keepImages = true;
      final seen = _images(t);
      t
        ..keepImages = false
        ..feedText('$sixel$kitty');
      expect(seen, isEmpty);
    });
  });
}
