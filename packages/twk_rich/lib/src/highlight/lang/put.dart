/// Emitting a token at a position ahead of the scanner's: [TokenPut].
library;

import '../lexer.dart';
import '../token.dart';

/// For a lexer that finds where a token is before it emits what lies
/// before it.
extension TokenPut on TokenScanner {
  /// Emits `[start, end)` as a token of [kind], the text between [pos] and
  /// [start] as [TokenKind.plain] first. Nothing when `[start, end)` is
  /// empty or ends before [pos]; a token that starts before [pos] starts
  /// there.
  void put(TokenKind kind, int start, int end) {
    if (end <= start || end <= pos) {
      return;
    }
    if (start > pos) {
      emit(TokenKind.plain, start);
    }
    emit(kind, end);
  }
}
