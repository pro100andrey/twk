// What every LineStore answers the same way: the lines kept, numbered one
// after another from 0, each shown; run over the store in memory and the
// one over a file.
import 'package:test/test.dart';
import 'package:twk/log.dart' show LogLevel;
import 'package:twk/src/scroll/line_store.dart';
import 'package:twk/src/scroll/log_file/file_line_store.dart';
import 'package:twk/twk.dart';

import 'log_file/sources.dart';

const _texts = ['alpha', '', 'gamma 漢字', 'δ', 'last one here'];

LineStore _memory() {
  final store = MemoryLineStore();
  for (final (i, text) in _texts.indexed) {
    store.add(LogLine(i, text, LogLevel.info, null, null), shown: true);
  }
  return store;
}

LineStore _file() => FileLineStore(BytesSource.text('${_texts.join('\n')}\n'));

void main() {
  final makes = <String, LineStore Function()>{
    'memory': _memory,
    'file': _file,
  };
  for (final MapEntry(key: name, value: make) in makes.entries) {
    group('the $name store', () {
      late LineStore store;
      setUp(() => store = make());
      tearDown(() => store.dispose());

      test('its lines, numbered from 0, all shown', () {
        expect(store.length, _texts.length);
        expect(store.next, _texts.length);
        expect(store.shownLength, _texts.length);
        for (final (i, text) in _texts.indexed) {
          expect(store.at(i).text, text);
          expect(store.line(i).number, i);
          expect(store.shownNumberAt(i), i);
          expect(store.shownIndexOf(i), i);
          expect(store.kept(i), isTrue);
        }
      });

      test('what is kept: the numbers it has, no others', () {
        expect(store.kept(-1), isFalse);
        expect(store.kept(_texts.length), isFalse);
        expect(store.shownIndexOf(_texts.length), _texts.length);
        expect(store.shownIndexOf(_texts.length + 9), _texts.length);
      });

      test('the widest text, in columns', () {
        // read once a line is asked for, as the file store's is
        for (var i = 0; i < store.length; i++) {
          store.at(i);
        }
        expect(store.widest, 'last one here'.length);
      });

      test('read at once, and let go of twice without harm', () {
        expect(store.scanProgress, 1);
        store
          ..dispose()
          ..dispose();
      });
    });
  }

  test(
    'the store in memory drops and clears, the one over a file does not',
    () {
      final memory = _memory();
      expect(memory.trim(2), isTrue);
      expect(memory.length, 2);
      expect(memory.at(0).number, 3);
      memory.clear();
      expect(memory.length, 0);
      expect(memory.next, _texts.length);
      final file = _file();
      addTearDown(file.dispose);
      expect(file.trim(2), isFalse);
      expect(file.clear, throwsUnsupportedError);
    },
  );
}
