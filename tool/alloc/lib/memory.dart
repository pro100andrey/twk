/// What a mounted screen keeps in memory: the heap by class before and after
/// it is mounted and what its classes are worth, read from the VM's
/// allocation profile of this process (lib/profiler.dart).
library;

/// The heap after a full collection by class name: bytes and objects live,
/// and whether the class is the VM's own (code, inline caches, type
/// objects) rather than the program's.
typedef ClassTable = Map<String, ({int bytes, int count, bool vm})>;

/// One class's growth between two [ClassTable]s.
typedef ClassGrowth = ({String name, int bytes, int count, bool vm});

/// [after] less [before], by class, the classes that grew or shrank only.
List<ClassGrowth> growth(ClassTable before, ClassTable after) {
  final out = <ClassGrowth>[];
  for (final name in {...before.keys, ...after.keys}) {
    final b = before[name];
    final a = after[name];
    final bytes = (a?.bytes ?? 0) - (b?.bytes ?? 0);
    final count = (a?.count ?? 0) - (b?.count ?? 0);
    if (bytes == 0 && count == 0) {
      continue;
    }
    out.add((name: name, bytes: bytes, count: count, vm: (a ?? b)!.vm));
  }
  out.sort((x, y) => y.bytes.compareTo(x.bytes));
  return out;
}

/// The sum of the bytes of [rows] the program owns ([vm] false) or the VM
/// ([vm] true).
int bytesOf(Iterable<ClassGrowth> rows, {required bool vm}) =>
    rows.where((r) => r.vm == vm).fold(0, (s, r) => s + r.bytes);

/// The bytes and objects of the program's classes among [rows] that
/// [isMember] takes.
({int bytes, int count}) groupBytes(
  Iterable<ClassGrowth> rows,
  bool Function(String name) isMember,
) {
  var bytes = 0;
  var count = 0;
  for (final r in rows) {
    if (!r.vm && isMember(r.name)) {
      bytes += r.bytes;
      count += r.count;
    }
  }
  return (bytes: bytes, count: count);
}

/// A class name as the profile prints it, without generic arguments.
String bare(String name) {
  final i = name.indexOf('<');
  return i < 0 ? name : name.substring(0, i);
}
