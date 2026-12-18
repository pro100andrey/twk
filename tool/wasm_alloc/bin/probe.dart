// The program the gate compiles with dart2wasm and runs under node
// (js/run.mjs): the emulator fed the loads, as `lib/harness.dart` says. The
// loads that need the emulator's events (images) are `bin/images_probe.dart`'s.
import 'package:twk_wasm_alloc/harness.dart';

void main() => runHarness();
