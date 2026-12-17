// The emulator's mode bits are `static const` (a constant mask in the print
// and cursor paths); they must stay what `TerminalMode.bit` says.
import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

void main() {
  test('each constant mode bit equals TerminalMode.bit', () {
    expect(TerminalEmulator.debugModeBits, isNotEmpty);
    TerminalEmulator.debugModeBits.forEach((mode, bit) {
      expect(bit, mode.bit, reason: '$mode');
    });
  });

  test('origin mode reads through the constant: CUP and DSR in a margin', () {
    final t = TerminalEmulator(width: 10, height: 6)
      ..feedText('\x1b[2;4r\x1b[?6h\x1b[1;1H')
      ..feedText('\x1b[3;2H');
    expect((t.cursorX, t.cursorY), (1, 3));
    t.feedText('\x1b[?6l\x1b[3;2H');
    expect((t.cursorX, t.cursorY), (1, 2));
  });
}
