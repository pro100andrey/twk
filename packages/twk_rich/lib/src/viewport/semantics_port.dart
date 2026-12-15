import 'dart:collection';

import 'package:twk/twk.dart';

import '../document/document.dart';
import 'selection_port.dart';

/// How many UTF-16 code units of an item a node reads out at most.
const _labelLimit = 400;

/// The semantics of a viewport as a list of virtual nodes, one for each
/// item in view (a `listItem`, or the role [roleOf] gives it: a heading),
/// read from the document's own text with no widget and no painter.
///
/// It is the `nodes` of the [Semantics] around the viewport: a list that
/// makes its nodes when it is read, so that a screen reader finds the items
/// in view as the last layout placed them, with nothing rebuilt as the
/// window moves. It is empty until a viewport binds it.
final class ViewportSemanticsPort extends ListBase<SemanticsNode> {
  /// A port that gives an item the role [roleOf] says (null for a list
  /// item).
  ViewportSemanticsPort({this.roleOf});

  /// The role of an item, null for the default of a list item.
  final SemanticsRole? Function(DocItem item)? roleOf;

  SelectionHost? _host;

  /// Reads the viewport [host]'s items; null lets go of it.
  void bind(SelectionHost? host) => _host = host;

  List<SemanticsNode> _nodes() {
    final host = _host;
    if (host == null || host.firstVisible < 0) {
      return const [];
    }
    final first = host.firstVisible;
    final last = host.lastVisible;
    final doc = host.document;
    final nodes = <SemanticsNode>[];
    for (var i = first; i <= last && i < doc.itemCount; i++) {
      final placed = host.placedFor(i);
      final item = placed?.item ?? host.itemAt(i);
      final out = StringBuffer();
      if (item is TextDocItem) {
        doc.writePlainText(i, 0, _labelLimit, out);
      } else {
        continue;
      }
      var label = out.toString();
      // the limit may cut a surrogate pair: its high half is left over
      if (label.length >= _labelLimit &&
          (label.codeUnitAt(label.length - 1) & 0xFC00) == 0xD800) {
        label = label.substring(0, label.length - 1);
      }
      if (label.isEmpty) {
        continue;
      }
      nodes.add(
        SemanticsNode(
          role: roleOf?.call(item) ?? SemanticsRole.listItem,
          label: label,
        ),
      );
    }
    return nodes;
  }

  @override
  int get length => _nodes().length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  SemanticsNode operator [](int index) => _nodes()[index];

  @override
  void operator []=(int index, SemanticsNode value) =>
      throw UnsupportedError('read only');

  @override
  Iterator<SemanticsNode> get iterator => _nodes().iterator;
}
