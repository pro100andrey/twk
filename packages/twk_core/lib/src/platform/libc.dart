/// The libc calls twk's packages bind on Linux and macOS, through
/// `dart:ffi` (no `package:ffi`), with the constants those give them: what
/// the core reads the terminal with, and what a `Pty` of twk_term and twk's
/// file watch take too. A symbol is looked up in the process on its first
/// call, so one a platform lacks is never touched there.
library;

import 'dart:convert' show utf8;
import 'dart:ffi';
import 'dart:io' show Platform;

final bool _macos = Platform.isMacOS;

/// Bionic names errno's accessor `__errno`, not glibc's `__errno_location`.
final bool _android = Platform.isAndroid;

/// `struct pollfd`, the same on Linux and macOS.
final class PollFd extends Struct {
  /// The file descriptor polled.
  @Int()
  external int fd;

  /// The events waited for: [pollIn], [pollOut].
  @Short()
  external int events;

  /// The events that happened, set by [poll]: those of [events], and
  /// [pollErr], [pollHup] or [pollNval].
  @Short()
  external int revents;
}

/// POLLIN: there is data to read.
const pollIn = 0x1;

/// POLLOUT: a write would not block.
const pollOut = 0x4;

/// POLLERR: the descriptor has an error.
const pollErr = 0x8;

/// POLLHUP: the other end hung up.
const pollHup = 0x10;

/// POLLNVAL: the descriptor is not open.
const pollNval = 0x20;

/// O_WRONLY, for [open]: for writing.
const oWronly = 1;

/// O_NOCTTY, for [open]: a terminal does not become the controlling one.
final oNoctty = _macos ? 0x20000 : 0x100;

/// O_NONBLOCK, for [open]: a call on the descriptor does not block.
final oNonblock = _macos ? 0x4 : 0x800;

/// SIGTSTP, for [signal]: what stops a job.
final sigtstp = _macos ? 18 : 20;

/// EINTR: a call interrupted by a signal.
const eintr = 4;

/// ENOMEM: not enough memory.
const _enomem = 12;

/// EAGAIN: a non-blocking call would block.
final eagain = _macos ? 35 : 11;

/// TCSANOW, for [tcsetattr]: the attributes change at once.
const tcsanow = 0;

/// FIONREAD, for [ioctl]: how many bytes a descriptor holds to be read (an
/// `int`).
final fionread = _macos ? 0x4004667F : 0x541B;

/// calloc(3): [count] zeroed elements of [size] bytes, or `nullptr`.
@Native<Pointer<Void> Function(Size, Size)>(isLeaf: true)
external Pointer<Void> calloc(int count, int size);

/// free(3): frees [p], taken from [calloc].
@Native<Void Function(Pointer<Void>)>(isLeaf: true)
external void free(Pointer<Void> p);

@Native<Pointer<Int> Function()>(symbol: '__errno_location', isLeaf: true)
external Pointer<Int> _errnoLinux();

@Native<Pointer<Int> Function()>(symbol: '__error', isLeaf: true)
external Pointer<Int> _errnoMacos();

@Native<Pointer<Int> Function()>(symbol: '__errno', isLeaf: true)
external Pointer<Int> _errnoAndroid();

/// errno, read right after the leaf call that set it: after one that is
/// not a leaf call the VM may have changed it.
int get errno =>
    (_macos
            ? _errnoMacos()
            : _android
            ? _errnoAndroid()
            : _errnoLinux())
        .value;

/// close(2): closes [fd]; 0, or -1.
@Native<Int Function(Int)>(isLeaf: true)
external int close(int fd);

/// getuid(2): the process's real user id.
@Native<Uint32 Function()>(isLeaf: true)
external int getuid();

/// read(2): reads at most [count] bytes of [fd] into [buf]; how many,
/// 0 at the end, or -1. A leaf call: read only what is there (after
/// [poll], or as many as [fionread] says), or it blocks the isolate's
/// thread.
@Native<Long Function(Int, Pointer<Void>, Size)>(isLeaf: true)
external int read(int fd, Pointer<Void> buf, int count);

/// write(2): writes at most [count] bytes of [buf] to [fd]; how many, or
/// -1. A leaf call, like [read].
@Native<Long Function(Int, Pointer<Void>, Size)>(isLeaf: true)
external int write(int fd, Pointer<Void> buf, int count);

/// open(2): opens [path] as [flags] say, a new file of [mode]; a descriptor,
/// or -1. A leaf call, like [read].
@Native<Int Function(Pointer<Char>, Int, VarArgs<(Int,)>)>(isLeaf: true)
external int open(Pointer<Char> path, int flags, int mode);

/// chmod(2): sets the mode of the file at [path] (a NUL-terminated string) to
/// [mode]; 0, or -1. A leaf call, like [read]. [chmodPath] takes a Dart
/// string.
@Native<Int Function(Pointer<Char>, Uint32)>(isLeaf: true)
external int chmod(Pointer<Char> path, int mode);

/// chmod(2) on the file or directory at [path], the process not forked:
/// 0 when its mode is now [mode] (permission bits, e.g. 448 for octal
/// 700), else the errno it failed with. Not for Windows, which has no such
/// call.
int chmodPath(String path, int mode) {
  final bytes = utf8.encode(path);
  final text = calloc(bytes.length + 1, 1).cast<Uint8>();
  if (text == nullptr) {
    return _enomem;
  }
  try {
    text.asTypedList(bytes.length).setAll(0, bytes);
    return chmod(text.cast(), mode) == 0 ? 0 : errno;
  } finally {
    free(text.cast());
  }
}

/// ttyname(3): the path of the terminal [fd] is, in memory of libc's that
/// the next call overwrites; null where it is none.
@Native<Pointer<Char> Function(Int)>(isLeaf: true)
external Pointer<Char> ttyname(int fd);

/// isatty(3): 1 where [fd] is a terminal, else 0. Not every character
/// device is one: `/dev/null` is not.
@Native<Int Function(Int)>(isLeaf: true)
external int isatty(int fd);

/// signal(2): [handler] called on [number] from now on; the one before it,
/// or SIG_ERR. A leaf call, like [read]. Only for a signal Dart can't watch:
/// it replaces what `ProcessSignal.watch` set. The handler runs outside Dart,
/// so it is a native function. The process's terminal holds SIGTSTP while
/// raw (`PosixTty`).
@Native<Pointer<Void> Function(Int, Pointer<Void>)>(isLeaf: true)
external Pointer<Void> signal(int number, Pointer<Void> handler);

/// sigaction(2): [number]'s disposition set from [action] unless that is
/// `nullptr`, and the one before it put in [old] unless that is; 0, or -1.
/// A leaf call, like [read]. The structs are the caller's to lay out.
@Native<Int Function(Int, Pointer<Void>, Pointer<Void>)>(isLeaf: true)
external int sigaction(int number, Pointer<Void> action, Pointer<Void> old);

/// getppid(2), which can't fail and is safe in a signal handler.
@Native<Int Function()>(isLeaf: true)
external int getppid();

/// pipe(2): a pipe, its read end in `fds[0]`, its write end in `fds[1]`;
/// 0, or -1.
@Native<Int Function(Pointer<Int>)>(isLeaf: true)
external int pipe(Pointer<Int> fds);

/// poll(2): waits for the events of [count] descriptors of [fds], at most
/// [timeout] milliseconds (-1 for ever); how many have some, 0 when the
/// time ran out, or -1 (a signal came: EINTR).
///
/// Not a leaf call, as it blocks: the VM goes on while it waits, and errno
/// after it can't be trusted.
@Native<Int Function(Pointer<PollFd>, UnsignedLong, Int)>()
external int poll(Pointer<PollFd> fds, int count, int timeout);

/// ioctl(2): the [request] ([fionread], …) on [fd] with [arg]; -1 on an
/// error.
@Native<Int Function(Int, UnsignedLong, VarArgs<(Pointer<Void>,)>)>(
  isLeaf: true,
)
external int ioctl(int fd, int request, Pointer<Void> arg);

/// tcgetattr(3): reads the attributes of the terminal [fd] into
/// [termios]; 0, or -1.
@Native<Int Function(Int, Pointer<Void>)>(isLeaf: true)
external int tcgetattr(int fd, Pointer<Void> termios);

/// tcsetattr(3): sets the attributes of the terminal [fd] to [termios],
/// [when] ([tcsanow], …) says when; 0, or -1.
///
/// Not a leaf call: TCSAFLUSH and TCSADRAIN wait for the output to be
/// sent.
@Native<Int Function(Int, Int, Pointer<Void>)>()
external int tcsetattr(int fd, int when, Pointer<Void> termios);
