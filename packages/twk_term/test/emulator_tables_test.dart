// The unicode tables of the text path are read on the first character
// beyond ASCII, not when an emulator is made.
import 'package:test/test.dart';
import 'package:twk_term/src/emulator/emulator.dart';

void main() {
  test('an emulator fed ASCII has not read the tables', () {
    final t = TerminalEmulator();
    expect(t.unicodeTablesRead, isFalse);
    t.feed('plain \x1b[1mtext\x1b[0m\r\nmore'.codeUnits);
    expect(t.unicodeTablesRead, isFalse);
    t.feed('日'.runes.expand((r) => [0xE6, 0x97, 0xA5]).take(3).toList());
    expect(t.unicodeTablesRead, isTrue);
  });
}
