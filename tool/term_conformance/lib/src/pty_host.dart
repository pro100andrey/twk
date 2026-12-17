/// A program in a pseudo-terminal with twk_term's emulator as its terminal:
/// what the census and the esctest host both wire.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:twk_term/twk_term.dart';

/// A program run in a `Pty`, its output handed to `onBytes`, the emulator
/// answering it through the pty.
final class PtyHost {
  PtyHost._(this.pty, this.term, this._ended, this._sub);

  /// Starts [executable] in a pseudo-terminal of [width] x [height], throwing
  /// the `ProcessException` where it does not start.
  ///
  /// Each chunk the program writes goes to [onBytes], which feeds [term]
  /// (it may split the chunk, and sees it before the emulator does). What the
  /// emulator answers goes to the program, and to [onReply] first. With
  /// [followResize] a resize the program asks for (XTWINOPS 8) resizes the
  /// emulator and the pty alike. [onUnsupported] is the emulator's hook.
  factory PtyHost.start(
    String executable,
    List<String> arguments, {
    required int width,
    required int height,
    required void Function(PtyHost host, Uint8List bytes) onBytes,
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    void Function(Uint8List bytes)? onReply,
    void Function(UnsupportedSequence s)? onUnsupported,
    bool followResize = false,
  }) {
    final pty = Pty.start(
      executable,
      arguments,
      width: width,
      height: height,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
    );
    late final TerminalEmulator term;
    term = TerminalEmulator(
      width: width,
      height: height,
      onOutput: (b) {
        onReply?.call(b);
        pty.write(b);
      },
      onUnsupported: onUnsupported,
      onEvent: followResize
          ? (e) {
              if (e is ResizeRequested) {
                term.resize(e.width, e.height);
                pty.resize(e.width, e.height);
              }
            }
          : null,
    );
    final ended = Completer<void>();
    late final PtyHost host;
    // ignore: cancel_subscriptions, cancelled by close
    final sub = pty.output.listen(
      (b) => onBytes(host, b),
      onDone: ended.complete,
    );
    return host = PtyHost._(pty, term, ended.future, sub);
  }

  /// The pseudo-terminal.
  final Pty pty;

  /// The terminal the program's output is fed to.
  final TerminalEmulator term;

  final Future<void> _ended;
  final StreamSubscription<Uint8List> _sub;

  /// Whether the program's output has ended.
  Future<void> get ended => _ended;

  /// The program's exit code. Without [within] it is waited for as long as it
  /// takes. With it, a program still running after [within] is ended through
  /// the pty by the pid it holds, [onOverrun] called first: TERM, and KILL
  /// where it is still there after [killWithin].
  Future<int?> waitExit({
    Duration? within,
    Duration killWithin = const Duration(seconds: 3),
    void Function()? onOverrun,
  }) async {
    final exit = pty.exitCode;
    if (within == null) {
      return exit;
    }
    const overrun = -999;
    var code = await Future.any([
      exit,
      Future<int?>.delayed(within, () => overrun),
    ]);
    if (code == overrun) {
      onOverrun?.call();
      pty.kill();
      code = await Future.any([
        exit,
        Future<int?>.delayed(killWithin, () => overrun),
      ]);
      if (code == overrun) {
        pty.kill(ProcessSignal.sigkill);
        code = await exit;
      }
    }
    return code;
  }

  /// Waits up to [within] for the output to end (what the program wrote
  /// last), then lets go of it and closes the pty.
  Future<void> close({Duration within = const Duration(seconds: 2)}) async {
    await _ended.timeout(within, onTimeout: () {});
    await _sub.cancel();
    pty.close();
  }
}
