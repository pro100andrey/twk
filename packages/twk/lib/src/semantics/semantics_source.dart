/// What a widget says of what it shows to the semantics: [SemanticsSource].
/// Not exported.
library;

import 'semantics.dart' show Semantics, SemanticsNode, SemanticsRole;

/// What a widget says of what it shows to the semantics: a [Semantics], or
/// a widget that is a node of it itself, as a control is, which has no
/// [Semantics] between it and what it builds.
abstract interface class SemanticsSource {
  /// See [Semantics.role].
  SemanticsRole? get role;

  /// See [Semantics.label].
  String? get label;

  /// See [Semantics.value].
  String? get value;

  /// See [Semantics.checked].
  bool? get checked;

  /// See [Semantics.selected].
  bool? get selected;

  /// See [Semantics.expanded].
  bool? get expanded;

  /// See [Semantics.enabled].
  bool? get enabled;

  /// See [Semantics.hint].
  String? get hint;

  /// See [Semantics.nodes].
  List<SemanticsNode>? get nodes;
}
