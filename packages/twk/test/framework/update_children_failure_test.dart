// What an update that throws in the middle of updateChildren, a State that
// throws in deactivate, and an activation that throws leave behind: every
// element deactivated once and disposed, none twice, none left over.
import 'dart:async';

import 'package:test/test.dart';
import 'package:twk/twk.dart';

import 'harness.dart';

/// A stateful widget whose state logs `name call` into [log], and throws in
/// the call named by [throwIn] (`didUpdateWidget`, `deactivate`, `activate`).
final class _Bad extends StatefulWidget {
  const _Bad(
    this.name,
    this.log, {
    super.key,
    this.throwIn,
    this.child = const Leaf('leaf'),
  });

  final String name;
  final List<String> log;
  final String? throwIn;
  final Widget child;

  @override
  State<_Bad> createState() => _BadState();
}

final class _BadState extends State<_Bad> {
  void _call(String what) {
    widget.log.add('${widget.name} $what');
    if (widget.throwIn == what) {
      throw StateError('${widget.name} $what');
    }
  }

  @override
  void didUpdateWidget(_Bad oldWidget) {
    super.didUpdateWidget(oldWidget);
    _call('didUpdateWidget');
  }

  @override
  void deactivate() {
    _call('deactivate');
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _call('activate');
  }

  @override
  void dispose() {
    widget.log.add('${widget.name} dispose');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

(Tree, List<String>) reporting() {
  final reports = <String>[];
  final tree = Tree(
    onBuildError: (element, error, stack) {
      reports.add('$error');
      return const Leaf('error');
    },
  );
  return (tree, reports);
}

int count(List<String> log, String entry) =>
    log.where((e) => e == entry).length;

void main() {
  test('keyed children reordered, one throwing in didUpdateWidget: each is '
      'deactivated and disposed once', () {
    final (tree, reports) = reporting();
    final log = <String>[];
    Widget row(List<String> names, {String? throwing}) => Wrapper(
      Multi([
        for (final n in names)
          _Bad(
            n,
            log,
            key: ValueKey(n),
            throwIn: n == throwing ? 'didUpdateWidget' : null,
          ),
      ]),
    );
    tree
      ..pump(row(['a', 'b', 'c']))
      ..pump(row(['c', 'b', 'a'], throwing: 'a'));
    expect(reports, ['Bad state: a didUpdateWidget']);
    expect(tree.host.child.toString(), 'error');
    for (final n in ['a', 'b', 'c']) {
      expect(count(log, '$n deactivate'), 1, reason: n);
      expect(count(log, '$n dispose'), 1, reason: n);
    }
  });

  test('unkeyed children, a middle one throwing: nothing is left over', () {
    final (tree, reports) = reporting();
    final log = <String>[];
    Widget row(List<Widget> children) => Wrapper(Multi(children));
    tree
      ..pump(
        row([
          _Bad('a', log, key: const ValueKey('a')),
          _Bad('b', log, key: const ValueKey('b')),
          const Leaf('x'),
        ]),
      )
      ..pump(
        row([
          const Leaf('x'),
          _Bad('b', log, key: const ValueKey('b'), throwIn: 'didUpdateWidget'),
          _Bad('a', log, key: const ValueKey('a')),
        ]),
      );
    expect(reports, hasLength(1));
    for (final n in ['a', 'b']) {
      expect(count(log, '$n deactivate'), 1, reason: n);
      expect(count(log, '$n dispose'), 1, reason: n);
    }
  });

  test('a State.deactivate that throws still reaches dispose, the children '
      'below it are deactivated, and the GlobalKey is free', () {
    final (tree, reports) = reporting();
    final log = <String>[];
    final key = GlobalKey();
    tree
      ..pump(
        Wrapper(
          Multi([
            _Bad(
              'p',
              log,
              key: key,
              throwIn: 'deactivate',
              child: _Bad('q', log),
            ),
          ]),
        ),
      )
      ..pump(const Wrapper(Multi([])));
    expect(reports, ['Bad state: p deactivate']);
    expect(count(log, 'p dispose'), 1);
    expect(count(log, 'q deactivate'), 1);
    expect(count(log, 'q dispose'), 1);
    expect(key.currentContext, isNull);
  });

  test(
    'a child whose deactivate throws does not stop its later siblings, the '
    'parent removed whole: each is deactivated once, the first error surfaces',
    () {
      final (tree, reports) = reporting();
      final log = <String>[];
      tree
        ..pump(
          Wrapper(
            Multi([
              _Bad('a', log, throwIn: 'deactivate'),
              _Bad('b', log),
              _Bad('c', log),
            ]),
          ),
        )
        ..pump(const Wrapper(Leaf('gone')));
      expect(reports, ['Bad state: a deactivate']);
      for (final n in ['a', 'b', 'c']) {
        expect(count(log, '$n deactivate'), 1, reason: n);
        expect(count(log, '$n dispose'), 1, reason: n);
      }
    },
  );

  test('two that throw: the first error surfaces, the second goes to the '
      'zone', () {
    final (tree, reports) = reporting();
    final log = <String>[];
    final zoned = <String>[];
    runZoned(
      () {
        tree
          ..pump(
            Wrapper(
              Multi([
                _Bad('a', log, throwIn: 'deactivate'),
                _Bad('b', log, throwIn: 'deactivate'),
                _Bad('c', log),
              ]),
            ),
          )
          ..pump(const Wrapper(Leaf('gone')));
      },
      zoneSpecification: ZoneSpecification(
        handleUncaughtError: (self, parent, zone, error, stack) =>
            zoned.add('$error'),
      ),
    );
    expect(reports, ['Bad state: a deactivate']);
    expect(count(log, 'c deactivate'), 1);
    expect(count(log, 'c dispose'), 1);
    // the microtask has run by the time the test's own is awaited
    return Future<void>.microtask(() {
      expect(zoned, ['Bad state: b deactivate']);
    });
  });

  test('an activation that throws: only what was activated is deactivated '
      'again', () {
    final (tree, reports) = reporting();
    final log = <String>[];
    final key = GlobalKey();
    Widget subtree() => _Bad(
      'outer',
      log,
      key: key,
      child: _Bad(
        'inner',
        log,
        throwIn: 'activate',
        child: _Bad('deep', log),
      ),
    );
    tree
      ..pump(Wrapper(Multi([subtree()])))
      // the key moves under another widget in the same frame
      ..pump(Wrapper(Multi([Wrapper(subtree())])));
    expect(reports, ['Bad state: inner activate']);
    expect(count(log, 'outer deactivate'), 2, reason: 'activated, then left');
    expect(count(log, 'inner deactivate'), 1, reason: 'not activated');
    expect(count(log, 'deep deactivate'), 1, reason: 'not reached');
    for (final n in ['outer', 'inner', 'deep']) {
      expect(count(log, '$n dispose'), 1, reason: n);
    }
  });
}
