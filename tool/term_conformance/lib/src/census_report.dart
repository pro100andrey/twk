/// The census's corpus on disk (`corpus/<label>/census.json` and the kept
/// bytes) and the report written from it, `doc/internals/terminal/census.md`.
library;

import 'dart:convert';
import 'dart:io';

import 'census.dart';

/// What is to be done about an unknown sequence or an unanswered query.
enum Verdict {
  /// A task makes twk_term speak it.
  implement('implement'),

  /// It is left unknown, for the reason given: nothing is lost.
  ignore('ignore'),

  /// It is left unknown or unanswered on purpose and told so: a program that
  /// asks learns twk_term does not have it.
  honest('not supported, honestly');

  const Verdict(this.label);

  /// How the report says it.
  final String label;
}

/// A decision on one gap: [verdict], why, and the task where there is one.
final class Decision {
  const Decision(this.verdict, this.reason, {this.task});

  /// What is done.
  final Verdict verdict;

  /// Why, in a line.
  final String reason;

  /// The tm task alias that does it, for [Verdict.implement].
  final String? task;
}

/// The decision on each unknown sequence the corpus has, by
/// `UnsupportedSequence.key`. A key without one fails the census test.
const decisions = {
  'CSI ? 2031 h': Decision(
    Verdict.implement,
    'colour-scheme notifications: the query (CSI ? 996 n) is answered, the '
    'subscription is not; tmux subscribes on start',
    task: 'term-gap-color-scheme-notify',
  ),
  'CSI ? 2031 l': Decision(
    Verdict.implement,
    'the end of the subscription above',
    task: 'term-gap-color-scheme-notify',
  ),
  'CSI ? 69 l': Decision(
    Verdict.ignore,
    'DECLRMM is not spoken, on purpose (emulation.md, "Not spoken"; '
    '`mgc` in terminfo.md): ncurses `reset` clears a mode that is never set',
  ),
  'CSI >SPq': Decision(
    Verdict.ignore,
    'neovim sends it once at start; no terminal documents it and nothing '
    'waits for an answer (the next keys and queries are served), so there is '
    'nothing to implement',
  ),
  'APC G': Decision(
    Verdict.honest,
    'kitty graphics: the string is skipped and the query (`a=q`) gets no '
    'answer, so a program falls back to text; images are not spoken '
    '(emulation.md, "Not spoken")',
  ),
};

/// The decision on each query sent more often than it was answered.
const queryDecisions = {
  'window pixels (CSI 14 t)': Decision(
    Verdict.implement,
    'unanswered while the host has not told the cell size in pixels, and the '
    'pty carries none either (`kitten icat` stops: "Terminal does not '
    'support reporting screen sizes in pixels")',
    task: 'term-gap-pty-pixels',
  ),
};

/// Programs the census could not record, and why: what is not here was run.
const notRecorded = [
  (
    'claude, codex',
    "installed, not run: each call its vendor's API, and no recording may "
        'send data off the machine',
  ),
  (
    'ssh to localhost',
    'no sshd listens on this machine, and a login shell would show the '
        "user's own files and history",
  ),
  (
    'vim, mc, lazygit, man, fish, emacs, screen, zellij',
    'not installed here nor on s1 (`command -v`); nothing was installed',
  ),
  (
    'mpv --vo=sixel',
    'mpv aborts in its own libsixel (`vo_sixel.c:464: slice_dither`, an '
        'assertion) before the first image, so no sixel was sent',
  ),
  (
    'htop, btop, top, fastfetch (bytes)',
    "run and counted, their bytes are not kept: they list the machine's "
        'processes, users and host name',
  ),
  (
    'mpv --vo=kitty (bytes)',
    'run and counted, not kept: 1.8 MB of image data, past the fixture '
        'limit of 64 KB',
  ),
  (
    'nvim, less, htop, ncdu, whiptail, mpv, kitten on s1',
    'not installed there; the local run has them',
  ),
];

/// `{label: {program: entry}}` of every `corpus/<label>/census.json`.
Map<String, Map<String, Map<String, Object?>>> loadCorpus(Directory root) {
  final out = <String, Map<String, Map<String, Object?>>>{};
  final dirs = root.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final d in dirs) {
    final file = File('${d.path}/census.json');
    if (!file.existsSync()) {
      continue;
    }
    final json = (jsonDecode(file.readAsStringSync()) as Map)
        .cast<String, Object?>();
    out[d.uri.pathSegments.where((s) => s.isNotEmpty).last] = {
      for (final e in json.entries)
        e.key: (e.value! as Map).cast<String, Object?>(),
    };
  }
  return out;
}

/// The corpus's problems: a kept recording whose replay counts something
/// else than its census.json says, a missing recording, an unknown sequence
/// or query without a decision.
List<String> checkCorpus(Directory root) {
  final bad = <String>[];
  final corpus = loadCorpus(root);
  for (final MapEntry(key: label, value: programs) in corpus.entries) {
    for (final MapEntry(key: name, value: entry) in programs.entries) {
      if (entry.containsKey('missing')) {
        continue;
      }
      final counts = (entry['counts']! as Map).cast<String, int>();
      for (final key in counts.keys) {
        if (!decisions.containsKey(key)) {
          bad.add('$label/$name: unknown sequence "$key" has no decision');
        }
      }
      for (final q in _queryGaps(entry)) {
        if (!queryDecisions.containsKey(q)) {
          bad.add('$label/$name: query "$q" is unanswered, no decision');
        }
      }
      final bin = File('${root.path}/$label/$name.bin');
      if (entry['kept'] == true) {
        if (!bin.existsSync()) {
          bad.add('$label/$name: kept, but $name.bin is missing');
          continue;
        }
        final size = (entry['size']! as String).split('x').map(int.parse);
        final replay = countUnknown(
          bin.readAsBytesSync(),
          width: size.first,
          height: size.last,
        );
        if (jsonEncode(
              Map.fromEntries(
                replay.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
              ),
            ) !=
            jsonEncode(counts)) {
          bad.add('$label/$name: replay counts $replay, census.json $counts');
        }
      } else if (bin.existsSync()) {
        bad.add('$label/$name: not kept, but $name.bin exists');
      }
    }
  }
  return bad;
}

Iterable<String> _queryGaps(Map<String, Object?> entry) sync* {
  final queries = (entry['queries'] as Map?)?.cast<String, List<Object?>>();
  for (final MapEntry(key: name, value: v) in (queries ?? const {}).entries) {
    if ((v[0]! as int) > (v[1]! as int)) {
      yield name;
    }
  }
}

/// The report for [corpus].
String renderReport(Map<String, Map<String, Map<String, Object?>>> corpus) {
  final b = StringBuffer()
    ..writeln('# Unknown sequences in live programs')
    ..writeln()
    ..writeln(
      '<!-- Generated by `dart run tool/term_conformance/bin/census.dart '
      '--report` from `tool/term_conformance/corpus/*/census.json`: do not '
      'edit. -->',
    )
    ..writeln()
    ..writeln(
      "What real programs send that twk_term's emulator has no meaning for, "
      'counted and not thrown. `TerminalEmulator.onUnsupported` is told each '
      'sequence the emulator ignores because it does not know it (an ESC, '
      'CSI, mode number, OSC or DCS; an APC, PM, SOS or sixel string, which '
      'the parser skips whole); `census.dart --record` runs each program in '
      "twk_term's `Pty` with an emulator attached, drives it with fixed "
      'keys that wait for what the screen shows (never for a clock, each '
      'step and the run bounded in real time), and counts. The program gets '
      'a scratch `HOME` with fixed files, a clean environment and '
      '`TERM=xterm-256color`; every answer the emulator gives goes back to '
      'it.',
    )
    ..writeln()
    ..writeln(
      'What the hook does not see: what the emulator knows and does nothing '
      'with on purpose (the lists in `emulation.md`, the intended '
      'differences of `terminfo.md`, `esctest.md` and `oracle-diff.md`), and '
      "what it does wrongly; those are the other conformance reports'.",
    )
    ..writeln();

  // programs
  final rows = <String, List<String>>{};
  final seq = <String, Map<String, int>>{};
  final examples = <String, String>{};
  final queries = <String, Map<String, List<int>>>{};
  final labels = corpus.keys.toList();
  for (final MapEntry(key: label, value: programs) in corpus.entries) {
    for (final MapEntry(key: name, value: e) in programs.entries) {
      if (e.containsKey('missing')) {
        continue;
      }
      final counts = (e['counts']! as Map).cast<String, int>();
      rows
          .putIfAbsent(name, () => [])
          .add(
            '$label: ${e['version']} (${e['bytes']} bytes'
            '${e['kept'] == true ? ', kept' : ''}'
            '${e['failure'] == null ? '' : ', FAILED ${e['failure']}'})',
          );
      for (final MapEntry(:key, :value) in counts.entries) {
        final m = seq.putIfAbsent(key, () => {});
        m[name] = (m[name] ?? 0) > value ? m[name]! : value;
        examples.putIfAbsent(
          key,
          () => (e['examples']! as Map)[key]! as String,
        );
      }
      final q = (e['queries'] as Map?)?.cast<String, List<Object?>>() ?? {};
      for (final MapEntry(key: qn, value: v) in q.entries) {
        final m = queries.putIfAbsent(qn, () => {});
        final cur = m[name] ?? [0, 0];
        if ((v[0]! as int) > cur[0]) {
          m[name] = [v[0]! as int, v[1]! as int];
        }
      }
    }
  }
  b
    ..writeln('## Programs recorded')
    ..writeln()
    ..writeln(
      '${rows.length} programs; where a program ran on both machines '
      '(${labels.join(', ')}; `s1` is the shared build server) it counts '
      'once, with the larger count.',
    )
    ..writeln()
    ..writeln('| program | what it did | where, version, output |')
    ..writeln('| --- | --- | --- |');
  for (final name in rows.keys) {
    final note = corpus.values
        .map((p) => p[name]?['note'])
        .whereType<String>()
        .firstOrNull;
    b.writeln('| `$name` | ${note ?? ''} | ${rows[name]!.join('<br>')} |');
  }
  b
    ..writeln()
    ..writeln('## Not recorded')
    ..writeln()
    ..writeln('| program | why |')
    ..writeln('| --- | --- |');
  for (final (what, why) in notRecorded) {
    b.writeln('| $what | $why |');
  }

  // ranked gaps
  final ranked = seq.entries.toList()
    ..sort((a, b) {
      final byPrograms = b.value.length.compareTo(a.value.length);
      if (byPrograms != 0) {
        return byPrograms;
      }
      final byTotal = _sum(b.value).compareTo(_sum(a.value));
      return byTotal != 0 ? byTotal : a.key.compareTo(b.key);
    });
  b
    ..writeln()
    ..writeln('## Gaps, ranked')
    ..writeln()
    ..writeln(
      'Unknown sequences by the number of programs that sent them, then by '
      'count. `implement` has a task, child of `term-conformance`.',
    )
    ..writeln()
    ..writeln('| # | sequence | programs | count | decision | why |')
    ..writeln('| ---: | --- | --- | ---: | --- | --- |');
  var rank = 0;
  for (final MapEntry(key: k, value: byProgram) in ranked) {
    rank++;
    final d = decisions[k];
    final decision = d == null
        ? '**none**'
        : d.task == null
        ? d.verdict.label
        : '${d.verdict.label}: `${d.task}`';
    b.writeln(
      '| $rank | `${_cell(k)}` (`${_cell(examples[k]!)}`) | '
      '${byProgram.keys.map((n) => '`$n`').join(', ')} | '
      '${_sum(byProgram)} | $decision | ${d?.reason ?? ''} |',
    );
  }

  // queries
  b
    ..writeln()
    ..writeln('## Queries and their answers')
    ..writeln()
    ..writeln(
      'What programs ask the terminal and wait for (counted from their '
      "bytes against the emulator's answers). A query asked more often "
      'than answered is a program that waits, or guesses.',
    )
    ..writeln()
    ..writeln('| query | programs | sent | answered | |')
    ..writeln('| --- | --- | ---: | ---: | --- |');
  for (final qk in queryKinds) {
    final m = queries[qk.name];
    if (m == null) {
      continue;
    }
    final sent = m.values.fold(0, (a, v) => a + v[0]);
    final answered = m.values.fold(0, (a, v) => a + v[1]);
    final d = queryDecisions[qk.name];
    b.writeln(
      '| ${qk.name} | ${m.keys.map((n) => '`$n`').join(', ')} | $sent | '
      '$answered | ${sent > answered ? _decisionText(d) : ''} |',
    );
  }

  // per program
  b
    ..writeln()
    ..writeln('## Per program')
    ..writeln();
  for (final name in rows.keys) {
    final counts = <String, int>{};
    for (final p in corpus.values) {
      final c = (p[name]?['counts'] as Map?)?.cast<String, int>() ?? {};
      for (final MapEntry(:key, :value) in c.entries) {
        counts[key] = (counts[key] ?? 0) > value ? counts[key]! : value;
      }
    }
    b
      ..write('- `$name`: ')
      ..writeln(
        counts.isEmpty
            ? 'none'
            : counts.entries
                  .map((e) => '`${_cell(e.key)}` x${e.value}')
                  .join(', '),
      );
  }
  b
    ..writeln()
    ..writeln('## Fixtures')
    ..writeln()
    ..writeln(
      'The output of each program that is small (at most 64 KB) and holds '
      'nothing of the machine is kept as `<program>.bin` in '
      '`tool/term_conformance/corpus/<where>/`, with its counts in '
      "`census.json`: the programs' own "
      'escape sequences and the text of the scratch files this tool wrote '
      '(`notes.txt`, `long.txt`, a repository of generated commits), no '
      "program's source or data; the host name is the machine's default. "
      "`census.dart --check`, run by the package's tests, replays them "
      'through a fresh emulator and holds the counts, and holds every '
      'unknown sequence and unanswered query to a decision above.',
    );
  return b.toString();
}

String _decisionText(Decision? d) => d == null
    ? '**no decision**'
    : d.task == null
    ? d.verdict.label
    : '${d.verdict.label}: `${d.task}`';

int _sum(Map<String, int> m) => m.values.fold(0, (a, v) => a + v);

String _cell(String s) => s.replaceAll('|', r'\|');
