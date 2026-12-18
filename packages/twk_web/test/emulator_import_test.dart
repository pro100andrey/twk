import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';

void main() {
  test('twk_web reaches the emulator through the emulator-only library', () {
    final emulator = TerminalEmulator(width: 8, height: 2)
      ..feed('ok'.codeUnits);
    expect(emulator.cursorX, 2);
  });
}
