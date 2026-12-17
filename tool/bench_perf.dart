// The instruction counter of the frame benchmark (`tool/bench.dart`): user-space
// instructions of the measuring thread, read through `perf_event_open`
// (Linux, `perf_event_paranoid` <= 2), and the parsing and judging of what
// the measuring executable prints about them.
//
// Time between two AOT builds moves by 2 to 5 % with where the code is
// placed; the count of instructions retired over a fixed number of frames
// does not (the same to 0.003 % between runs), so the gate judges work by
// it (`doc/internals/perf/candidates.md`, "Instruction counts in the frame
// benchmark").
// The libc calls are typed once each, as `lookupFunction` wants.
// ignore_for_file: avoid_private_typedef_functions
import 'dart:ffi';
import 'dart:io';

import 'bench_judge.dart';

/// Frames run, uncounted, before the counted ones: the scenario's caches
/// and the heap reach their steady state.
const instructionWarmupFrames = 64;

/// The fixed number of frames the instructions are counted over.
const instructionFrames = 256;

/// A ratio of instruction counts above this fails the gate: 2 %.
const double instructionsWorse = instructionsMore;

/// Where the measuring executable says the counter is not there; the rest
/// of the line is why.
const unavailablePrefix = '# instructions:u not counted: ';

// perf_event_open(2)
const _perfTypeHardware = 0;
const _perfTypeHwCache = 3;
const _perfCountHwCpuCycles = 0;
const _perfCountHwInstructions = 1;
// PERF_COUNT_HW_CACHE_L1I | OP_READ << 8 | RESULT_MISS << 16
const int _perfCountL1iMisses = 1 | (1 << 16);
// PERF_COUNT_HW_CACHE_L1D | OP_READ << 8 | RESULT_MISS << 16
const int _perfCountL1dMisses = 0 | (1 << 16);
const _perfFormatTotalTimeEnabled = 1;
const _perfFormatTotalTimeRunning = 2;
// perf_event_attr's bit field: disabled, exclude_kernel, exclude_hv
const int _flagDisabled = 1 << 0;
const int _flagExcludeKernel = 1 << 5;
const int _flagExcludeHv = 1 << 6;
const _attrSize = 128;
const _ioctlEnable = 0x2400;
const _ioctlDisable = 0x2401;
const _ioctlReset = 0x2403;

/// The syscall number of `perf_event_open` on [abi], or null where it is
/// not known here.
int? perfEventOpenSyscall(Abi abi) => switch (abi) {
  Abi.linuxX64 => 298,
  Abi.linuxArm64 => 241,
  Abi.linuxRiscv64 => 241,
  _ => null,
};

/// What an errno of `perf_event_open` means to a reader of the report.
String describeErrno(int errno) {
  final name = switch (errno) {
    1 => 'EPERM',
    2 => 'ENOENT',
    13 => 'EACCES',
    22 => 'EINVAL',
    24 => 'EMFILE',
    38 => 'ENOSYS',
    95 => 'EOPNOTSUPP',
    _ => 'errno $errno',
  };
  final hint = switch (errno) {
    1 || 13 => ' (perf_event_paranoid too high, or a container)',
    2 || 95 => ' (no hardware counter: a virtual machine or a container)',
    _ => '',
  };
  return 'perf_event_open failed: $name$hint';
}

typedef _SyscallC = Long Function(
  Long,
  VarArgs<(Pointer<Uint8>, Int, Int, Int, Long)>,
);
typedef _SyscallD = int Function(int, Pointer<Uint8>, int, int, int, int);
typedef _IoctlC = Int Function(Int, Long, VarArgs<(Int,)>);
typedef _IoctlD = int Function(int, int, int);
typedef _ReadC = Long Function(Int, Pointer<Uint8>, Size);
typedef _ReadD = int Function(int, Pointer<Uint8>, int);
typedef _CloseC = Int Function(Int);
typedef _CloseD = int Function(int);
typedef _CallocC = Pointer<Uint8> Function(Size, Size);
typedef _CallocD = Pointer<Uint8> Function(int, int);
typedef _FreeC = Void Function(Pointer<Uint8>);
typedef _FreeD = void Function(Pointer<Uint8>);
typedef _ErrnoC = Pointer<Int32> Function();
typedef _ErrnoD = Pointer<Int32> Function();

/// What a [PerfCounter] counts.
enum PerfEvent {
  /// Instructions retired.
  instructions(_perfTypeHardware, _perfCountHwInstructions),

  /// CPU cycles.
  cycles(_perfTypeHardware, _perfCountHwCpuCycles),

  /// Level 1 instruction-cache read misses (not every CPU, and no virtual
  /// machine, has it).
  l1iMisses(_perfTypeHwCache, _perfCountL1iMisses),

  /// Level 1 data-cache read misses (the data side: a footprint that grew
  /// shows here, a loop that moved does not; not every CPU, and no virtual
  /// machine, has it).
  l1dMisses(_perfTypeHwCache, _perfCountL1dMisses);

  const PerfEvent(this.type, this.config);

  /// `perf_event_attr.type`.
  final int type;

  /// `perf_event_attr.config`.
  final int config;
}

/// A counter of the user-space events ([PerfEvent]; instructions unless
/// said) the calling thread has, between [start] and [stop]. Open on the
/// thread that runs the frames (the isolate's), it counts nothing of the
/// kernel, the hypervisor or other threads.
final class PerfCounter {
  PerfCounter._(
    this._fd,
    this._ioctl,
    this._read,
    this._close,
    this._alloc,
    this._free,
  );

  final int _fd;
  final _IoctlD _ioctl;
  final _ReadD _read;
  final _CloseD _close;
  final _CallocD _alloc;
  final _FreeD _free;

  /// Opens the counter, or returns null and says why in [why].
  static PerfCounter? open(
    void Function(String why) why, {
    PerfEvent event = PerfEvent.instructions,
  }) {
    if (!Platform.isLinux) {
      why('${Platform.operatingSystem} has no perf_event_open');
      return null;
    }
    final number = perfEventOpenSyscall(Abi.current());
    if (number == null) {
      why('no perf_event_open syscall number for ${Abi.current()}');
      return null;
    }
    try {
      final libc = DynamicLibrary.process();
      final syscall = libc.lookupFunction<_SyscallC, _SyscallD>('syscall');
      final ioctl = libc.lookupFunction<_IoctlC, _IoctlD>('ioctl');
      final read = libc.lookupFunction<_ReadC, _ReadD>('read');
      final close = libc.lookupFunction<_CloseC, _CloseD>('close');
      final alloc = libc.lookupFunction<_CallocC, _CallocD>('calloc');
      final free = libc.lookupFunction<_FreeC, _FreeD>('free');
      final errno = libc.lookupFunction<_ErrnoC, _ErrnoD>('__errno_location');
      final attr = alloc(1, _attrSize);
      try {
        attr.cast<Uint32>().value = event.type;
        (attr + 4).cast<Uint32>().value = _attrSize;
        (attr + 8).cast<Uint64>().value = event.config;
        (attr + 32).cast<Uint64>().value =
            _perfFormatTotalTimeEnabled | _perfFormatTotalTimeRunning;
        (attr + 40).cast<Uint64>().value =
            _flagDisabled | _flagExcludeKernel | _flagExcludeHv;
        // this thread (pid 0), any CPU, no group, no flags
        final fd = syscall(number, attr, 0, -1, -1, 0);
        if (fd < 0) {
          why(describeErrno(errno().value));
          return null;
        }
        return PerfCounter._(fd, ioctl, read, close, alloc, free);
      } finally {
        free(attr);
      }
    } on Object catch (e) {
      why('perf_event_open is not reachable: $e');
      return null;
    }
  }

  /// Zeroes the count and starts counting.
  void start() {
    _ioctl(_fd, _ioctlReset, 0);
    _ioctl(_fd, _ioctlEnable, 0);
  }

  /// Stops counting; the instructions counted since [start], or null where
  /// the kernel did not keep the counter on the CPU all the time it was
  /// enabled (it shared the hardware: the count is partial).
  int? stop() {
    _ioctl(_fd, _ioctlDisable, 0);
    final buf = _alloc(3, 8);
    try {
      final n = _read(_fd, buf, 24);
      if (n != 24) {
        return null;
      }
      final v = buf.cast<Uint64>();
      final count = v[0];
      final enabled = v[1];
      final running = v[2];
      return enabled == running ? count : null;
    } finally {
      _free(buf);
    }
  }

  void close() => _close(_fd);
}

/// What one measuring executable printed for a scenario: its name, µs per
/// frame, bytes written, and per frame the instructions, cycles and L1
/// instruction-cache and data-cache read misses counted (null where not).
typedef MeasuredScenario = ({
  String name,
  double us,
  int bytes,
  int? instructions,
  int? cycles,
  int? l1iMisses,
  int? l1dMisses,
});

/// What one measuring executable printed: its scenarios' lines, and why
/// the instructions were not counted where they were not.
typedef Measured = ({
  List<MeasuredScenario> scenarios,
  String? unavailable,
});

/// Reads the output of `tool/bench.dart --measure`: a line per scenario,
/// `name`, µs per frame, bytes, instructions, cycles, L1i and L1d misses per
/// frame (`-` where not counted), tab-separated; a line starting with
/// [unavailablePrefix] says
/// why not. Empty lines are skipped.
Measured parseMeasured(String out) {
  final scenarios = <MeasuredScenario>[];
  String? unavailable;
  for (final line in out.trim().split('\n')) {
    if (line.isEmpty) {
      continue;
    }
    if (line.startsWith(unavailablePrefix)) {
      unavailable = line.substring(unavailablePrefix.length).trim();
      continue;
    }
    final parts = line.split('\t');
    if (parts.length != 7) {
      throw FormatException('bad bench line: $line');
    }
    int? count(String s) => s == '-' ? null : int.parse(s);
    scenarios.add((
      name: parts[0],
      us: double.parse(parts[1]),
      bytes: int.parse(parts[2]),
      instructions: count(parts[3]),
      cycles: count(parts[4]),
      l1iMisses: count(parts[5]),
      l1dMisses: count(parts[6]),
    ));
  }
  return (scenarios: scenarios, unavailable: unavailable);
}

/// The scenarios of [before] and [after] (name to instructions per frame)
/// whose count rose by more than [instructionsWorse]: `name ×1.03`. Those
/// missing on a side, or not counted, are left out.
List<String> instructionRegressions(
  Map<String, int> before,
  Map<String, int> after,
) {
  final out = <String>[];
  for (final MapEntry(key: name, value: a) in after.entries) {
    final b = before[name];
    if (b == null || b <= 0) {
      continue;
    }
    final ratio = a / b;
    if (ratio > instructionsWorse) {
      out.add('$name ×${ratio.toStringAsFixed(2)}');
    }
  }
  return out;
}
