/// What a check of one capability is made of, and how it is run.
library;

import 'scene.dart';
import 'terminfo.dart';
import 'tparm.dart';

/// A check of one capability: it sends it to [Ctx.s] and says through the
/// context what it found.
typedef Check = void Function(Ctx c);

/// How a capability came out.
enum Status {
  /// The effect is what terminfo says.
  pass,

  /// The effect is not.
  fail,

  /// There is no effect of a terminal emulator to check.
  notApplicable,
}

/// What is checked of a capability: [what] its effect, in a line, and the
/// [check] that sends it, or the [notApplicable] reason there is none.
final class Entry {
  /// A capability checked by [check].
  const Entry(this.what, this.check) : notApplicable = null;

  /// A capability that is not applicable to an emulator, for [reason].
  const Entry.notApplicable(String reason)
    : what = reason,
      check = null,
      notApplicable = reason;

  /// The effect, in a line (the reason, where not applicable).
  final String what;

  /// The check, null where not applicable.
  final Check? check;

  /// Why there is nothing to check, null where there is.
  final String? notApplicable;
}

/// What running a capability's check found.
final class Result {
  /// The result of [cap]'s check.
  const Result(this.cap, this.status, this.failures);

  /// The capability.
  final Cap cap;

  /// Passed, failed or not applicable.
  final Status status;

  /// What differed, one line each; empty unless failed.
  final List<String> failures;
}

/// The state a check runs in: the screen it sends to, and what it finds.
final class Ctx {
  /// A context for [cap], on a screen of its own.
  Ctx(this.cap, {int width = 40, int height = 12})
    : s = Scene(width: width, height: height);

  /// The capability under check.
  final Cap cap;

  /// The screen.
  Scene s;

  /// What differed.
  final failures = <String>[];

  /// The capability's bytes.
  String get v => cap.value;

  /// The capability expanded with [params].
  String tp([List<Object> params = const []]) => tparm(v, params);

  /// Feeds [seq] to the screen; a sequence it does not know fails the check.
  void send(String seq) {
    try {
      s.feed(seq);
    } on FormatException catch (e) {
      failures.add('${e.message}: ${show(seq)}');
    }
  }

  /// Feeds the capability expanded with [params].
  void sendCap([List<Object> params = const []]) => send(tp(params));

  /// Moves the cursor to column [x], row [y] (0-based) with CUP.
  void at(int x, int y) => send('\x1b[${y + 1};${x + 1}H');

  /// Fails with [message].
  void fail(String message) => failures.add(message);

  /// Fails unless [ok].
  void check(bool ok, String message) {
    if (!ok) {
      failures.add(message);
    }
  }

  /// Fails unless [actual] is [expected], saying [what] it was of.
  void eq(Object? actual, Object? expected, String what) {
    if (actual != expected) {
      failures.add('$what: ${_show(actual)}, expected ${_show(expected)}');
    }
  }

  /// Runs [step] and fails with what it throws, so one broken step does not
  /// hide the others.
  void guard(void Function() step) {
    try {
      step();
    } on Object catch (e) {
      failures.add('threw $e');
    }
  }
}

String _show(Object? o) => o is String ? show(o) : '$o';

/// [s] with the control characters visible: `\e[1m`, `\r`, `\x7f`.
String show(String s) {
  final b = StringBuffer("'");
  for (final u in s.runes) {
    switch (u) {
      case 0x1b:
        b.write(r'\e');
      case 0x0a:
        b.write(r'\n');
      case 0x0d:
        b.write(r'\r');
      case 0x09:
        b.write(r'\t');
      case < 0x20 || 0x7f:
        b.write('\\x${u.toRadixString(16).padLeft(2, '0')}');
      default:
        b.writeCharCode(u);
    }
  }
  return (b..write("'")).toString();
}

/// Runs [entry]'s check of [cap].
Result run(Cap cap, Entry entry) {
  final check = entry.check;
  if (check == null) {
    return Result(cap, Status.notApplicable, const []);
  }
  final c = Ctx(cap);
  c.guard(() => check(c));
  return Result(
    cap,
    c.failures.isEmpty ? Status.pass : Status.fail,
    c.failures.length > 6
        ? [...c.failures.take(6), '... and ${c.failures.length - 6} more']
        : c.failures,
  );
}
