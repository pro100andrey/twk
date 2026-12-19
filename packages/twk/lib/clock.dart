/// The clock an app runs on: `Clock`, what it reads the time and sets
/// timers by, `SystemClock`, the real one, and `ClockElapsed`.
///
/// A library of its own, which `package:twk/twk.dart` does not export, so
/// that an app with a `Clock` of its own imports `twk.dart` without a clash
/// and an app that depends on twk only still reaches the core's clock by
/// `import 'package:twk/clock.dart';`.
library;

export 'package:twk_core/twk_core.dart' show Clock, ClockElapsed, SystemClock;
