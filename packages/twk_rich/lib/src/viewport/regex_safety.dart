// Whether a regular expression is of a shape that takes time exponential in
// the text: one rule, for the search of a viewport and the one of a JsonView.

/// Whether a regular expression nests a repetition in a repetition, as
/// `(a+)+` or `(a*)*`, the shape of the ones that take time exponential
/// in the text. Not a proof of anything: the web's only defense.
bool regexIsUnsafe(String pattern) {
  // for each open group: whether a repetition has been seen in it
  final groups = <bool>[];
  var i = 0;
  while (i < pattern.length) {
    final c = pattern[i];
    if (c == r'\') {
      i += 2;
      continue;
    }
    if (c == '[') {
      i++;
      while (i < pattern.length && pattern[i] != ']') {
        i += pattern[i] == r'\' ? 2 : 1;
      }
      i++;
      continue;
    }
    if (c == '(') {
      groups.add(false);
    } else if (c == ')') {
      final inner = groups.isNotEmpty && groups.removeLast();
      final next = i + 1 < pattern.length ? pattern[i + 1] : '';
      final repeats =
          next == '+' ||
          next == '*' ||
          (next == '{' && _openBrace(pattern, i + 1));
      if (inner && repeats) {
        return true;
      }
      if (repeats && groups.isNotEmpty) {
        groups[groups.length - 1] = true;
      }
    } else if (c == '+' || c == '*' || (c == '{' && _openBrace(pattern, i))) {
      if (groups.isNotEmpty) {
        groups[groups.length - 1] = true;
      }
    }
    i++;
  }
  return false;
}

// `{n,}` or `{n,m}` with m large: a repetition that can repeat much
bool _openBrace(String p, int at) {
  final end = p.indexOf('}', at);
  return end > at &&
      RegExp(r'^\{\d+,\d*\}$').hasMatch(p.substring(at, end + 1));
}
