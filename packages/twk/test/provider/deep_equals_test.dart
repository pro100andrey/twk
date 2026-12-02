// What `deepEquals` calls equal: DeepCollectionEquality's rules.
import 'package:test/test.dart';
import 'package:twk/src/provider/inherited_provider.dart';

void main() {
  test('a list and a set of the same elements are not equal', () {
    expect(deepEquals([1, 2], {1, 2}), isFalse);
    expect(deepEquals({1, 2}, [1, 2]), isFalse);
    expect(deepEquals({1, 2}, {2, 1}), isTrue);
    expect(deepEquals([1, 2], [1, 2]), isTrue);
  });

  test('a list and another kind of iterable are not equal', () {
    expect(deepEquals([1, 2], [1, 2].map((e) => e)), isFalse);
    expect(deepEquals([1, 2].map((e) => e), [1, 2]), isFalse);
  });

  test('nested collections are compared deeply', () {
    expect(
      deepEquals(
        [
          {1, 2},
          {
            'a': [3],
          },
        ],
        [
          {2, 1},
          {
            'a': [3],
          },
        ],
      ),
      isTrue,
    );
    expect(
      deepEquals(
        [
          [1],
        ],
        [
          {1},
        ],
      ),
      isFalse,
    );
  });
}
