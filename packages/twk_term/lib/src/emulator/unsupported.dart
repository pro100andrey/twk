/// The kind of sequence an [UnsupportedSequence] is.
enum UnsupportedKind {
  /// `ESC` with intermediates and a final byte.
  esc,

  /// A control sequence (`CSI`) with a prefix, parameters, intermediates and a
  /// final byte.
  csi,

  /// A mode number of SM, RM, DECSET or DECRST ([UnsupportedSequence.private]
  /// says which family) that is neither known nor one of those left reset.
  mode,

  /// An operating system command: [UnsupportedSequence.number] is its number,
  /// or -1 where it has none (the text is in [UnsupportedSequence.text]).
  osc,

  /// A device control string, by its final byte.
  dcs,

  /// A string the parser skips whole: an APC, PM or SOS (kitty's graphics
  /// protocol is an APC), or a sixel DCS. [UnsupportedSequence.finalByte] is
  /// its introducer (`_`, `^`, `X` or `P`) and [UnsupportedSequence.text]
  /// the first character of its body, which says which protocol it is.
  string,
}

/// A sequence the emulator did not know, as its `onUnsupported` is told it.
///
/// What the emulator ignores on purpose (a mode left reset, a sequence of a
/// printer or a locator) is not one: only what it has no meaning for. The
/// fields are what the parser had; [key] names the sequence apart from its
/// parameters, for counting kinds, and [description] is the one line a
/// `strict` emulator's error carries.
final class UnsupportedSequence {
  /// A sequence of [kind] with the parts that kind has.
  const UnsupportedSequence(
    this.kind, {
    this.prefix = '',
    this.intermediates = '',
    this.finalByte = 0,
    this.params = const [],
    this.number = -1,
    this.private = false,
    this.text = '',
  });

  /// What kind of sequence it is.
  final UnsupportedKind kind;

  /// The private marker of a CSI (`?`, `>`, `=`, `<`), empty without one.
  final String prefix;

  /// The intermediate bytes of an ESC or a CSI, as characters.
  final String intermediates;

  /// The final byte (`h` or `l` for a mode, the CSI's, the ESC's, the DCS's);
  /// 0 for an OSC.
  final int finalByte;

  /// The parameters of a CSI: each a number, or -1 where it was left out.
  /// Empty for the other kinds.
  final List<int> params;

  /// The mode's number, or the OSC's (-1 where it had none).
  final int number;

  /// Whether a [UnsupportedKind.mode] is a DEC private one (DECSET, DECRST)
  /// and not an ANSI one (SM, RM).
  final bool private;

  /// The whole OSC, where it had no number.
  final String text;

  /// Whether a mode was set (`h`) and not reset (`l`).
  bool get set => finalByte == 0x68;

  /// The sequence without its parameters, one stable line for counting; for
  /// a mode or an OSC the number is part of it, a space among the
  /// intermediates is written `SP`.
  String get key => switch (kind) {
    UnsupportedKind.esc => 'ESC $intermediates${_final()}',
    UnsupportedKind.csi =>
      'CSI $prefix${intermediates.replaceAll(' ', 'SP')}${_final()}',
    UnsupportedKind.mode =>
      'CSI ${private ? '? ' : ''}$number ${set ? 'h' : 'l'}',
    UnsupportedKind.osc => number < 0 ? 'OSC (no number)' : 'OSC $number',
    UnsupportedKind.dcs => 'DCS ${_final()}',
    UnsupportedKind.string => _stringKey(),
  };

  /// The line of a `strict` emulator's [FormatException], after
  /// `unsupported sequence: `.
  String get description => switch (kind) {
    UnsupportedKind.esc => 'ESC $intermediates${_final()}',
    UnsupportedKind.csi =>
      intermediates.isEmpty
          ? 'CSI $prefix${_paramText()} ${_final()}'
          : 'CSI $prefix${_paramText()}$intermediates${_final()}',
    UnsupportedKind.mode =>
      private ? 'CSI ? $number ${_final()}' : 'CSI $number ${_final()}',
    UnsupportedKind.osc => number < 0 ? 'OSC $text' : 'OSC $number',
    UnsupportedKind.dcs => 'DCS ${_final()}',
    UnsupportedKind.string => _stringKey(),
  };

  String _stringKey() {
    final name = switch (finalByte) {
      0x5F => 'APC',
      0x5E => 'PM',
      0x58 => 'SOS',
      _ => 'DCS',
    };
    return text.isEmpty ? name : '$name $text';
  }

  String _final() => String.fromCharCode(finalByte);

  String _paramText() => [
    for (final v in params) ';$v',
  ].join();

  @override
  String toString() => description;
}
