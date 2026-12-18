// A KeyHintsBar that builds in the frame a subtree with its own Shortcuts
// layer (or the focused node's element) is removed in: the key path still
// holds the layer, whose element is deactivated, and listing its keys must
// not look anything up from it.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

final class Save extends Intent {
  const Save();
}

final class SaveAction extends Action<Save> {
  @override
  void invoke(Save intent) {}
}

final class Host extends StatefulWidget {
  const Host(this.builder, {super.key});

  final Widget Function(bool open) builder;

  @override
  State<Host> createState() => HostState();
}

final class HostState extends State<Host> {
  var open = true;

  void close() => setState(() => open = false);

  @override
  Widget build(BuildContext context) => widget.builder(open);
}

final host = GlobalKey<HostState>();

void main() {
  testTwk('the layer of a removed Shortcuts, still on the key path while '
      'the bar builds in the frame it is removed in, lists no keys and '
      'fails nothing', (t) async {
    await t.pumpWidget(
      Actions(
        actions: {Save: SaveAction()},
        child: Host(
          key: host,
          (open) => Column(
            children: [
              if (open)
                const Shortcuts(
                  shortcuts: {'ctrl+s': Save()},
                  hints: {'ctrl+s': 'save'},
                  child: Focus(autofocus: true, child: Text('dialog')),
                )
              else
                const Text(''),
              KeyHintsBar(separator: open ? '   ' : '  '),
            ],
          ),
        ),
      ),
    );
    expect(t, containsLine(contains('save')));
    host.currentState!.close();
    await t.pump();
    expect(t, isNot(containsLine(contains('save'))));
    expect(t.takeErrors(), isEmpty);
  });

  testTwk('the same, the bar below the removed layer so it builds after it '
      'is deactivated, and a timer-driven frame after', (t) async {
    await t.pumpWidget(
      Actions(
        actions: {Save: SaveAction()},
        child: Host(
          key: host,
          (open) => Column(
            children: [
              if (open)
                const Shortcuts(
                  shortcuts: {'ctrl+s': Save()},
                  hints: {'ctrl+s': 'save'},
                  child: Focus(autofocus: true, child: Text('dialog')),
                )
              else
                const Text(''),
              Padding(
                padding: EdgeInsets.zero,
                child: Padding(
                  padding: EdgeInsets.zero,
                  child: KeyHintsBar(separator: open ? '   ' : '  '),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    host.currentState!.close();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeErrors(), isEmpty);
  });

  testTwk('the focused node of a layer that stays is removed, the bar '
      'builds in that frame: the layer lists no key it cannot look up for', (
    t,
  ) async {
    await t.pumpWidget(
      Actions(
        actions: {Save: SaveAction()},
        child: Host(
          key: host,
          (open) => Column(
            children: [
              Shortcuts(
                shortcuts: const {'ctrl+s': Save()},
                hints: const {'ctrl+s': 'save'},
                child: open
                    ? const Focus(autofocus: true, child: Text('dialog'))
                    : const Text(''),
              ),
              KeyHintsBar(separator: open ? '   ' : '  '),
            ],
          ),
        ),
      ),
    );
    expect(t, containsLine(contains('save')));
    host.currentState!.close();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeErrors(), isEmpty);
  });
}
