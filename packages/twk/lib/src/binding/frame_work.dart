/// Background work cut into slices, one budget of work units a frame: the
/// port a job implements ([FrameJob]), the handle that cancels it
/// ([WorkHandle]) and the queue that runs it ([FrameWorkScheduler]).
library;

/// A piece of background work (lexing a file, a search over a document, a
/// diff's alignment) that goes on in slices.
///
/// The scheduler calls [step] with the units it may spend in this frame; the
/// job does as much of its work as costs about that, keeps where it stopped
/// and returns what it spent. What a unit is, the job says: the scheduler's
/// budget is calibrated for [FrameWorkScheduler.defaultUnitsPerFrame] (one
/// unit is the cost of one byte of text through a lexer-like loop), a job
/// whose steps cost more or less counts so.
///
/// A job holds no time of its own: it never reads a clock, so the same
/// slices result wherever it runs, a test on a fake clock included.
abstract interface class FrameJob {
  /// Whether all the work is done: read after each [step], and a job that is
  /// done is not called again.
  bool get isDone;

  /// Works for about [units] units (more than 0), returns the units spent.
  /// A job may spend more than it was given, when its smallest piece costs
  /// more (the frame then has nothing left for the jobs after it), and less
  /// when it has nothing more to do now, which lets the next job run.
  int step(int units);
}

/// What a scheduled job is held by: cancels it.
abstract interface class WorkHandle {
  /// Whether the job is still to run: neither done, cancelled nor dropped by
  /// the scheduler's end.
  bool get isActive;

  /// Takes the job off the queue: it is not stepped again, and holds nothing
  /// of the scheduler's. Called from inside a step (the job's own, or
  /// another's) it takes effect once that step returns. Cancelling a job
  /// that is not active does nothing.
  void cancel();
}

/// Runs [FrameJob]s a slice a frame, between the frames of an app.
///
/// The order is deterministic: the job of the highest priority first, jobs
/// of one priority in the order they were scheduled. Each frame has a
/// budget of [unitsPerFrame] units; the jobs are stepped in that order, each
/// given what is left, until it is spent. So a job of a high priority that
/// never finishes starves the ones below it: a priority is for what the
/// user waits for (the search he started), not for the background.
///
/// It is the adapter's to say when a frame is: `runFrame` is called once
/// after a frame is painted, and `onWork` is called when a frame is needed
/// for work that waits (a job scheduled, or one left unfinished).
final class FrameWorkScheduler {
  /// A scheduler with `unitsPerFrame` units a frame; `onWork` asks the
  /// adapter for a frame.
  FrameWorkScheduler({
    required this._onWork,
    this.unitsPerFrame = defaultUnitsPerFrame,
  }) {
    RangeError.checkValueInInterval(
      unitsPerFrame,
      1,
      0x7fffffff,
      'unitsPerFrame',
    );
  }

  /// The units a frame spends by default: 2^20, some 2 ms of the reference
  /// work (a byte of text through a lexer-like loop, the cheapest a job
  /// does: a lexer that emits tokens costs up to twice that) on s1, the
  /// benchmark machine, where `tool/alloc/bin/frame_work_calibrate.dart`
  /// timed the slices: 2^18 units 0.50 ms median, 2^19 0.86 ms, 2^20 2.03 ms
  /// (p90 3.0 ms), 1.5 * 2^20 2.79 ms.
  static const int defaultUnitsPerFrame = 1 << 20;

  /// The units of work one frame may spend.
  final int unitsPerFrame;

  final void Function() _onWork;
  // by priority, highest first, then by order of scheduling
  final _jobs = <_Entry>[];
  // scheduled while a pass steps the jobs: they join after it
  final _incoming = <_Entry>[];
  var _stepping = false;
  var _closed = false;
  var _seq = 0;

  /// How many jobs wait: those scheduled and neither done nor cancelled.
  int get pending => _live;
  var _live = 0;

  /// Whether jobs are being stepped: a job scheduled now waits for the next
  /// frame, which `onWork` is asked for.
  bool get isStepping => _stepping;

  /// Queues [job] behind the jobs of its [priority] and of a higher one, and
  /// asks for a frame. After [close] the job is dropped, its handle
  /// inactive.
  WorkHandle schedule(FrameJob job, {int priority = 0}) {
    final entry = _Entry(this, job, priority, _seq++);
    if (_closed) {
      entry.state = _State.dropped;
      return entry;
    }
    _live++;
    (_stepping ? _incoming : _jobs)
      ..add(entry)
      ..sort(_order);
    _onWork();
    return entry;
  }

  static int _order(_Entry a, _Entry b) =>
      a.priority != b.priority ? b.priority - a.priority : a.seq - b.seq;

  /// Spends one frame's budget on the jobs, in order. A job that throws is
  /// taken off and the error goes on to the caller; the jobs after it wait
  /// for the next frame. Asks for another frame while work is left.
  void runFrame() {
    if (_stepping || _jobs.isEmpty) {
      return;
    }
    _stepping = true;
    var left = unitsPerFrame;
    try {
      for (var i = 0; i < _jobs.length && left > 0; i++) {
        final entry = _jobs[i];
        if (entry.state != _State.active) {
          continue;
        }
        try {
          final spent = entry.job.step(left);
          left -= spent > 0 ? spent : 0;
          if (entry.job.isDone) {
            entry._finish(_State.done);
          }
        } on Object {
          entry._finish(_State.done);
          rethrow;
        }
      }
    } finally {
      _jobs.removeWhere((e) => e.state != _State.active);
      if (_incoming.isNotEmpty) {
        _jobs
          ..addAll(_incoming.where((e) => e.state == _State.active))
          ..sort(_order);
        _incoming.clear();
      }
      // asked while it still steps: the frame it ends is not the next one
      if (_live > 0 && !_closed) {
        _onWork();
      }
      _stepping = false;
    }
  }

  /// Ends the scheduler: every job is cancelled and none is accepted later.
  /// Nothing of it is left running: it has no timer of its own.
  void close() {
    _closed = true;
    for (final e in [..._jobs, ..._incoming]) {
      e.cancel();
    }
    _jobs.clear();
    _incoming.clear();
  }
}

enum _State { active, done, cancelled, dropped }

final class _Entry implements WorkHandle {
  _Entry(this._scheduler, this.job, this.priority, this.seq);

  final FrameWorkScheduler _scheduler;
  final FrameJob job;
  final int priority;
  final int seq;
  _State state = _State.active;

  @override
  bool get isActive => state == _State.active;

  @override
  void cancel() {
    if (state != _State.active) {
      return;
    }
    _finish(_State.cancelled);
    if (!_scheduler._stepping) {
      _scheduler._jobs.remove(this);
      _scheduler._incoming.remove(this);
    }
  }

  void _finish(_State to) {
    if (state == _State.active) {
      state = to;
      _scheduler._live--;
    }
  }
}
