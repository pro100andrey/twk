/// The table of what twk_term's emulator speaks: one row for each sequence,
/// mode, query or protocol, with its status and the tests that hold it.
///
/// `packages/twk_term/doc/emulation.md` has its lists written from the rows
/// (`renderFeatureTables`, `renderNotSpoken`); `bin/features.dart` holds the
/// rows to the suites (every test a row names exists and passed in a run of
/// the package) and the document to the rows.
library;

/// What the emulator does with a feature.
enum FeatureStatus {
  /// Done, and held by a test: a [Feature.tests] entry is required.
  supported('supported'),

  /// Parsed and left without effect on purpose, as no emulator of a screen
  /// has a use for it (a bell volume, a printer), or as it would do harm.
  ignored('ignored on purpose'),

  /// Answered as not supported (a DECRQM 4 or 0, an XTGETTCAP `0 + r`, a
  /// device attribute not claimed), so that a program that asks falls back.
  refused('answered as not supported'),

  /// Not spoken: the sequence is not known, is dropped and counted by
  /// `onUnsupported` (or is known and does nothing for want of the
  /// feature). [Feature.evidence] names the conformance run that says so.
  notSpoken('not spoken');

  const FeatureStatus(this.label);

  /// The words of the document.
  final String label;
}

/// A row of the table.
final class Feature {
  /// A row.
  const Feature(
    this.group,
    this.seq,
    this.name,
    this.status, {
    this.tests = const [],
    this.note = '',
    this.evidence = const [],
  });

  /// The group of the document's tables it is listed in.
  final String group;

  /// The sequence, as `CSI Ps @`, or the mode or protocol's number.
  final String seq;

  /// Its name (ICH) or what it is.
  final String name;

  /// What the emulator does with it.
  final FeatureStatus status;

  /// The tests that hold it, each `file.dart :: full test name` as the test
  /// runner's JSON reporter gives it, the file under `packages/twk_term/test/`.
  final List<String> tests;

  /// One line for the document: what it does, or why not.
  final String note;

  /// For a row that is not spoken or is a difference, where the other
  /// reports say so: `esctest: <category>` of `esctest/known.tsv`,
  /// `census: <sequence key>` of `corpus/*/census.json`, or `doc: <file>`
  /// (a document of `doc/internals/terminal/`).
  final List<String> evidence;
}

/// The groups of the document, in its order, each with its heading.
const featureGroups = [
  'Controls',
  'ESC',
  'CSI',
  'Modes',
  'SGR',
  'OSC',
  'DCS and strings',
  'Queries',
  'Protocols',
  'Text',
];
