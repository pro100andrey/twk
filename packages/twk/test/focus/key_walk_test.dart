// The walk of the key path a key makes (AppBinding._sendToFocus) steps the
// parents as it goes, as FocusManager.keyPath does, and is reused: a
// handler that sends a key itself, one that moves the focus, a dialog's
// keysSkip.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

void main() {
  testTwk('a key goes up the key path in order until one handles it', (
    t,
  ) async {
    final seen = <String>[];
    KeyEventResult listen(String name, KeyEvent e, [bool take = false]) {
      seen.add(name);
      return take ? KeyEventResult.handled : KeyEventResult.ignored;
    }

    await t.pumpWidget(
      Focus(
        debugLabel: 'outer',
        onKeyEvent: (n, e) => listen('outer', e),
        child: Focus(
          debugLabel: 'mid',
          onKeyEvent: (n, e) => listen('mid', e, true),
          child: Focus(
            debugLabel: 'inner',
            autofocus: true,
            onKeyEvent: (n, e) => listen('inner', e),
            child: const Text('x'),
          ),
        ),
      ),
    );
    await t.type('a');
    expect(seen, ['inner', 'mid']);
    final path = [for (final n in t.binding.focusManager.keyPath) n.debugLabel];
    expect(path.take(3), ['inner', 'mid', 'outer']);
    // the iterable walks again, and twice at once
    final keys = t.binding.focusManager.keyPath;
    expect(keys.length, path.length);
    var pairs = 0;
    for (final _ in keys) {
      for (final _ in keys) {
        pairs++;
      }
    }
    expect(pairs, path.length * path.length);
    expect(t.binding.focusManager.keyPathFirst.debugLabel, 'inner');
  });

  testTwk('a handler that moves the focus does not change the walk it is '
      'in; the next key goes the new way', (t) async {
    final seen = <String>[];
    final other = FocusNode(debugLabel: 'other');
    addTearDown(other.dispose);
    await t.pumpWidget(
      Focus(
        debugLabel: 'outer',
        onKeyEvent: (n, e) {
          seen.add('outer');
          return KeyEventResult.ignored;
        },
        child: Column(
          children: [
            Focus(
              debugLabel: 'inner',
              autofocus: true,
              onKeyEvent: (n, e) {
                seen.add('inner');
                other.requestFocus();
                return KeyEventResult.ignored;
              },
              child: const Text('x'),
            ),
            Focus(
              focusNode: other,
              onKeyEvent: (n, e) {
                seen.add('other');
                return KeyEventResult.ignored;
              },
              child: const Text('y'),
            ),
          ],
        ),
      ),
    );
    await t.type('a');
    expect(seen, ['inner', 'outer']);
    seen.clear();
    await t.type('b');
    expect(seen, ['other', 'outer']);
  });

  testTwk('a handler that sends a key itself walks its own path, and the '
      'outer walk goes on after it', (t) async {
    final seen = <String>[];
    var sent = false;
    await t.pumpWidget(
      Focus(
        debugLabel: 'outer',
        onKeyEvent: (n, e) {
          seen.add('outer ${e.char}');
          return KeyEventResult.ignored;
        },
        child: Focus(
          debugLabel: 'inner',
          autofocus: true,
          onKeyEvent: (n, e) {
            seen.add('inner ${e.char}');
            if (!sent) {
              sent = true;
              t.binding.pressKey(KeyCombo.parse('b'));
            }
            return KeyEventResult.ignored;
          },
          child: const Text('x'),
        ),
      ),
    );
    await t.type('a');
    expect(seen, ['inner a', 'inner b', 'outer b', 'outer a']);
  });

  testTwk('a dialog skips the nodes between it and the nodes above', (
    t,
  ) async {
    final seen = <String>[];
    Widget layer(String name, Widget child, {bool take = false}) => Focus(
      debugLabel: name,
      canRequestFocus: false,
      onKeyEvent: (n, e) {
        seen.add(name);
        return take ? KeyEventResult.handled : KeyEventResult.ignored;
      },
      child: child,
    );
    await t.pumpWidget(
      App(
        child: layer(
          'app',
          Navigator(
            home: Builder(
              builder: (context) => layer(
                'screen',
                KeyBindings(
                  {
                    'd': () => showDialog<void>(
                      context: context,
                      builder: (_) => Dialog(
                        title: 'D',
                        child: layer(
                          'body',
                          const Focus(autofocus: true, child: Text('in')),
                        ),
                      ),
                    ),
                  },
                  child: const Focus(autofocus: true, child: Text('open')),
                ),
              ),
            ),
          ),
        ),
      ),
      size: (30, 8),
    );
    await t.type('d');
    await t.pump(const Duration(milliseconds: 300));
    seen.clear();
    final labels = [
      for (final n in t.binding.focusManager.keyPath) n.debugLabel,
    ];
    await t.type('z');
    // the keys go as the key path lists them
    expect(seen, [
      for (final l in labels)
        if (l == 'body' || l == 'screen' || l == 'app') l,
    ]);
    expect(seen, contains('body'));
  });
}
