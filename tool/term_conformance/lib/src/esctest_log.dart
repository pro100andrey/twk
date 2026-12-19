/// Reading esctest2's log: what each test came to.
library;

/// How one esctest2 test ended.
enum EsctestStatus {
  /// It passed.
  pass,

  /// It failed.
  fail,

  /// esctest2 skipped it: the terminal lacks a capability at the VT level
  /// it was told (`--max-vt-level`), or a known bug of the reference.
  skip,

  /// The class's run ended (timeout or crash) before the test did.
  lost,
}

/// One test's outcome, its [reason] the last line of its traceback or the
/// skip's reason.
final class EsctestResult {
  /// A result of [test] ("Class.test_name").
  const EsctestResult(this.test, this.status, this.reason);

  /// "Class.test_name".
  final String test;

  /// How it ended.
  final EsctestStatus status;

  /// Why it failed or was skipped; empty for a pass.
  final String reason;

  /// The class.
  String get cls => test.substring(0, test.indexOf('.'));
}

/// The results in an esctest2 log [text], in order.
List<EsctestResult> parseEsctestLog(String text) {
  final out = <EsctestResult>[];
  String? name;
  var status = EsctestStatus.lost;
  var reason = '';
  var inTrace = false;
  var frame = '';
  var firstAt = '';

  void close() {
    if (name != null) {
      var r = reason;
      if (status == EsctestStatus.fail) {
        r =
            '$reason${firstAt.isEmpty ? '' : ' / $firstAt'}'
            '${frame.isEmpty ? '' : ' [$frame]'}';
      }
      out.add(EsctestResult(name!, status, r));
    }
    frame = '';
    firstAt = '';
    name = null;
    status = EsctestStatus.lost;
    reason = '';
    inTrace = false;
  }

  for (final line in text.split('\n')) {
    if (line.startsWith('Run test: ')) {
      close();
      name = line.substring('Run test: '.length).trim();
    } else if (name == null) {
      continue;
    } else if (line.startsWith('Passed.')) {
      status = EsctestStatus.pass;
    } else if (line.startsWith('Fails as expected: ')) {
      status = EsctestStatus.skip;
      reason = 'known bug: ${line.substring(19)}';
    } else if (line.startsWith('Skipped because ')) {
      status = EsctestStatus.skip;
      reason = line;
    } else if (line.startsWith('*** TEST ') && line.contains(' FAILED')) {
      status = EsctestStatus.fail;
      inTrace = true;
    } else if (line.startsWith('*** ') && line.contains(' passed,')) {
      close();
    } else if (inTrace && line.trim().isNotEmpty) {
      final m = RegExp(r'File ".*/tests/(\w+\.py)", line (\d+)')
          .firstMatch(line);
      if (m != null) {
        frame = '${m.group(1)}:${m.group(2)}';
      } else if (!line.startsWith(' ')) {
        if (line.startsWith('At ') && firstAt.isEmpty) {
          firstAt = line;
        } else if (reason.isEmpty &&
            RegExp(r'^\w+(\.\w+)+(:|$)').hasMatch(line)) {
          reason = line;
        }
      }
    }
  }
  close();
  return out;
}
