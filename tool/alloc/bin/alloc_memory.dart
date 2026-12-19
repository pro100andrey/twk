// What a screen keeps in memory once it is mounted: the live heap by class
// before and after (a full collection each), the process's resident set,
// the tree it made (elements by widget type, render objects by type), and
// what a node of each kind costs, retained, with what it owns. Not a
// per-frame figure: tool/alloc/bin/alloc.dart has those.
//
//   dart run tool/alloc/bin/alloc_memory.dart [--size=120x50] [--top=12]
//       [--copies=N] [--cold] [--rss-only]
//       [--trace=CLASS,... [--trace-frames=N]]
//       [--json=PATH] TARGET...
//
// --trace lists where the objects of those classes are allocated while the
// first target is mounted (no measurement); --rss-only prints the process's
// resident set only, and runs as an executable (dart compile exe: AOT).
// --cold measures the first screen of the process as it is: what it builds
// once for any screen (tables, caches) counts. By default a screen of one
// Text is mounted and stopped first, so that only what a screen costs is.
//
// TARGETs (none: the list is printed):
//   empty              one Text, the floor an app costs
//   gallery:G/P        the gallery at the page P of group G (their slugs),
//                      `gallery:*` every page, one after another in this
//                      process; the first line is the shell alone
//   text:ascii, text:cyrillic, text:cjk, text:emoji, text:combining
//                      one Text of those characters: what the first of them
//                      makes once (the Unicode tables)
//   chat               twk_rich's example/chat.dart
//   scenario:NAME      an app scenario of bin/alloc.dart (app-idle,
//                      listview-scroll, table-100k, ...), mounted and
//                      stepped 30 times
//   copies:KIND        --copies=N (1000) rows of KIND in a scroll view's
//                      column, against the same with none: per widget kind
//                      (text, padded, row, box, button, checkbox, switch,
//                      chip, tile, tile-tap, field, stateful, builder,
//                      inherited, depends, focus, mouse, listener,
//                      semantics, gesture), and
//                      logline: lines of a LogView's log, not rows
//
// Each target is measured against the heap just before it: the growth of
// the program's classes (the VM's own, code and caches, are summed apart).
// JIT, like the rest of tool/alloc: object sizes are the VM's and
// the same in AOT. Run one target per process for exact figures; several in
// one process share a heap that code compiled earlier has already grown.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gallery/gallery.dart';
import 'package:twk/twk.dart';
import 'package:twk_alloc/app_run.dart';
import 'package:twk_alloc/app_scenarios.dart';
import 'package:twk_alloc/memory.dart';
import 'package:twk_alloc/profiler.dart';
import 'package:twk_alloc/rich_scenarios.dart';

import '../../../packages/twk_rich/example/chat.dart' as chat;
import '../scenarios/chat.dart';

final List<AppScenario> _scenarios = [
  ...appScenarios,
  ...richScenarios,
  ...chatScenarios,
];

/// What a target makes: the run, and the context at its root.
typedef Mounted = ({AppRun run, BuildContext? top, Future<void> Function() go});

Future<void> main(List<String> args) async {
  var width = 120;
  var height = 50;
  var top = 12;
  var copies = 1000;
  var cold = false;
  var rssOnly = false;
  var trace = const <String>[];
  var traceFrames = 8;
  String? json;
  final targets = <String>[];
  for (final a in args) {
    final eq = a.indexOf('=');
    final key = eq < 0 ? a : a.substring(0, eq);
    final value = eq < 0 ? '' : a.substring(eq + 1);
    switch (key) {
      case '--size':
        final m = RegExp(r'^(\d+)x(\d+)$').firstMatch(value);
        if (m == null) {
          stderr.writeln('bad --size: $value');
          exitCode = 64;
          return;
        }
        width = int.parse(m[1]!);
        height = int.parse(m[2]!);
      case '--top':
        top = int.parse(value);
      case '--copies':
        copies = int.parse(value);
      case '--rss-only':
        rssOnly = true;
      case '--trace-frames':
        traceFrames = int.parse(value);
      case '--trace':
        trace = value.split(',');
      case '--cold':
        cold = true;
      case '--json':
        json = value;
      default:
        if (key.startsWith('--')) {
          stderr.writeln('unknown flag: $a');
          exitCode = 64;
          return;
        }
        targets.add(a);
    }
  }
  final pages = [
    for (final g in catalog)
      for (final p in g.pages) '${slug(g.title)}/${slug(p.title)}',
  ];
  if (targets.isEmpty) {
    stdout
      ..writeln('targets: empty, chat, gallery:*, copies:KIND, scenario:NAME')
      ..writeln('copies kinds: ${_kinds.keys.join(', ')}')
      ..writeln('gallery pages: ${pages.join(' ')}')
      ..writeln('scenarios: ${_scenarios.map((s) => s.name).join(' ')}');
    return;
  }
  final expanded = [
    for (final t in targets)
      if (t == 'gallery:*') ...[for (final p in pages) 'gallery:$p'] else t,
  ];
  if (rssOnly) {
    // no service: runs as an executable (AOT) too
    await _rssOnly(expanded, width, height, copies, cold);
    return;
  }
  final p = await Profiler.connect();
  if (trace.isNotEmpty) {
    // where the objects of these classes are allocated while the first
    // target is mounted: no measurement
    await p
        .trace(
          trace,
          (_) async {
            final m = await _mount(
              expanded.first,
              width,
              height,
              copies,
              empty: false,
            );
            await m.go();
            await m.run.stop();
          },
          steps: 1,
          frames: traceFrames,
        )
        .then((r) {
          stdout.writeln(
            'total: ${r.fold(0, (a, t) => a + t.count)} objects in '
            '${r.length} stacks',
          );
          for (final t in r.take(top * 3)) {
            stdout.writeln(
              '${t.count.toString().padLeft(8)}  ${t.cls}  ${t.stack}',
            );
          }
        });
    await p.close();
    exit(exitCode);
  }
  final out = <Map<String, Object?>>[];
  if (!cold) {
    // what the first screen of a process builds once (tables, caches) is
    // not any screen's: made before the first is measured
    final w0 = await _mount('empty', width, height, 0, empty: false);
    await w0.go();
    await w0.run.stop();
  }
  for (final t in expanded) {
    Map<String, Object?>? floor;
    if (t.startsWith('copies:')) {
      // the same screen with no rows: what an app of it costs by itself
      floor = await _measure(p, t, width, height, top, copies, empty: true);
    }
    out.add(await _measure(p, t, width, height, top, copies, floor: floor));
  }
  if (json != null) {
    File(
      json,
    ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  }
  await p.close();
  exit(exitCode);
}

/// A widget that hands its context to [onContext] when built.
Widget _capture(void Function(BuildContext) onContext, Widget child) => Builder(
  builder: (context) {
    onContext(context);
    return child;
  },
);

final class _Stateful extends StatefulWidget {
  const _Stateful(this.i);
  final int i;
  @override
  State<_Stateful> createState() => _StatefulState();
}

final class _StatefulState extends State<_Stateful> {
  var n = 0;
  @override
  Widget build(BuildContext context) => Text('state ${widget.i} $n');
}

final class _Inherited extends InheritedWidget {
  const _Inherited(this.i, {required super.child});
  final int i;
  @override
  bool updateShouldNotify(_Inherited old) => old.i != i;
}

/// The rows of `copies:KIND`.
final _kinds = <String, Widget Function(int i)>{
  'text': (i) => Text('item number $i'),
  'padded': (i) => Padding(
    padding: const EdgeInsets.all(1),
    child: Text('item number $i'),
  ),
  'row': (i) => Row(children: [Text('left $i'), Text('right $i')]),
  'box': (i) => Container(
    padding: const EdgeInsets.all(1),
    color: const Color.rgb(0x22, 0x33, 0x44),
    child: Text('item number $i'),
  ),
  'button': (i) => Button('Go $i', onPressed: () {}),
  'checkbox': (i) => Checkbox(value: i.isEven, onChanged: (_) {}),
  'switch': (i) => Switch(value: i.isEven, onChanged: (_) {}),
  'chip': (i) => Chip('tag $i'),
  'tile': (i) => ListTile(title: Text('item number $i')),
  'tile-tap': (i) => ListTile(title: Text('item number $i'), onTap: () {}),
  'field': (i) => const TextField(),
  'stateful': _Stateful.new,
  // what the wrappers of a control cost, each around the one Text
  'inherited': (i) => _Inherited(i, child: Text('item number $i')),
  'depends': (i) => Builder(
    builder: (c) {
      Theme.of(c);
      return Text('item number $i');
    },
  ),
  'focus': (i) => Focus(child: Text('item number $i')),
  'mouse': (i) => MouseRegion(child: Text('item number $i')),
  'listener': (i) => Listener(child: Text('item number $i')),
  'semantics': (i) => Semantics(child: Text('item number $i')),
  'gesture': (i) => GestureDetector(
    onTap: () {},
    child: Text('item number $i'),
  ),
  'builder': (i) => Builder(builder: (_) => Text('item number $i')),
};

Future<Mounted> _mount(
  String target,
  int w,
  int h,
  int copies, {
  required bool empty,
}) async {
  BuildContext? ctx;
  void grab(BuildContext c) => ctx ??= c;
  Future<Mounted> app(Widget root, [Future<void> Function()? go]) async {
    final r = await AppRun.start(_capture(grab, root), width: w, height: h);
    return (run: r, top: ctx, go: go ?? () async => r.pump());
  }

  if (target == 'empty') {
    return app(const Text('x'));
  }
  if (target.startsWith('text:')) {
    // one Text of these characters: what the first of them in a process
    // makes once (width and segmentation tables)
    return app(
      Text(
        const {
          'ascii': 'hello world',
          'cyrillic': 'проверь прокрутку',
          'cjk': '你好世界',
          'emoji': '🧪 👨‍👩‍👧 🇺🇦',
          'combining': 'e\u0301 a\u0308',
        }[target.substring(5)]!,
      ),
    );
  }
  if (target == 'chat') {
    return app(const chat.Chat());
  }
  if (target.startsWith('gallery:')) {
    return app(
      galleryApp(route: GalleryRoute.parse('#/${target.substring(8)}')),
    );
  }
  if (target == 'copies:logline') {
    // a LogView holding [copies] lines: what a long log keeps per line
    final log = LogController(maxLines: copies + 1);
    final time = DateTime(2026, 10, 30, 12);
    for (var k = 0; !empty && k < copies; k++) {
      log.add('tool: ran 412 tests all passed, line $k', time: time);
    }
    return app(LogView(controller: log));
  }
  if (target.startsWith('copies:')) {
    final make = _kinds[target.substring(7)];
    if (make == null) {
      throw ArgumentError('no such kind: $target');
    }
    return app(
      SingleChildScrollView(
        child: Column(
          children: [
            if (!empty)
              for (var i = 0; i < copies; i++) make(i),
          ],
        ),
      ),
    );
  }
  if (target.startsWith('scenario:')) {
    final name = target.substring(9);
    final s = _scenarios.firstWhere((s) => s.name == name);
    final (run, step) = await s.start(w, h);
    var i = 1;
    return (
      run: run,
      top: null,
      go: () async {
        for (var k = 0; k < 30; k++) {
          final r = step(i++);
          if (r is Future<void>) {
            await r;
          }
        }
      },
    );
  }
  throw ArgumentError('no such target: $target');
}

/// The classes a tree is made of, from its root context.
({
  Map<String, int> widgets,
  Map<String, int> elements,
  int elementCount,
})
_elements(BuildContext? c) {
  final widgets = <String, int>{};
  final elements = <String, int>{};
  var n = 0;
  if (c == null) {
    return (widgets: widgets, elements: elements, elementCount: 0);
  }
  var root = c as Element;
  c.visitAncestorElements((e) {
    root = e;
    return true;
  });
  void visit(Element e) {
    n++;
    widgets['${e.widget.runtimeType}'] =
        (widgets['${e.widget.runtimeType}'] ?? 0) + 1;
    elements['${e.runtimeType}'] = (elements['${e.runtimeType}'] ?? 0) + 1;
    e.visitChildren(visit);
  }

  visit(root);
  return (widgets: widgets, elements: elements, elementCount: n);
}

Map<String, int> _renders(AppRun run) {
  final out = <String, int>{};
  void visit(Object o) {
    final t = '${o.runtimeType}';
    out[t] = (out[t] ?? 0) + 1;
    (o as dynamic).visitChildren(visit);
  }

  visit(run.binding.twkApp.owner.root);
  return out;
}

Future<void> _rssOnly(
  List<String> targets,
  int w,
  int h,
  int copies,
  bool cold,
) async {
  String mb(int? b) => b == null ? '?' : (b / 1048576).toStringAsFixed(1);
  final start = readRss();
  stdout.writeln('process start: RSS ${mb(start?.rss)} MB');
  if (!cold) {
    final w0 = await _mount('empty', w, h, 0, empty: false);
    await w0.go();
    await w0.run.stop();
    stdout.writeln('after a warm-up screen: RSS ${mb(readRss()?.rss)} MB');
  }
  for (final t in targets) {
    final before = readRss()?.rss;
    final m = await _mount(t, w, h, copies, empty: false);
    await m.go();
    await m.go();
    final after = readRss()?.rss;
    stdout.writeln(
      '$t: RSS ${mb(before)} -> ${mb(after)} MB '
      '(+${_kb(after == null || before == null ? 0 : after - before)} KB)',
    );
    // kept mounted: the next target adds to it
  }
}

String _each(({int bytes, int count}) g) =>
    g.count == 0 ? '0' : (g.bytes / g.count).toStringAsFixed(0);

String _kb(num b) => (b / 1024).toStringAsFixed(1);

Future<Map<String, Object?>> _measure(
  Profiler p,
  String target,
  int w,
  int h,
  int top,
  int copies, {
  bool empty = false,
  Map<String, Object?>? floor,
}) async {
  final before = await p.liveAll();
  final rss0 = readRss()?.rss;
  final m = await _mount(target, w, h, copies, empty: empty);
  await m.go();
  await m.go();
  final after = await p.liveAll();
  final rss1 = readRss()?.rss;
  final el = _elements(m.top);
  final rn = _renders(m.run);
  final frames = m.run.frames;
  await m.run.stop();
  Object? perRow;
  final grown = growth(before, after);
  final dart = bytesOf(grown, vm: false);
  final vm = bytesOf(grown, vm: true);
  final n = el.elementCount;
  final nr = rn.values.fold(0, (a, b) => a + b);
  bool isElement(String c) => bare(c).endsWith('Element');
  final widgets = el.widgets.keys.map(bare).toSet();
  final renders = rn.keys.map(bare).toSet();
  final gE = groupBytes(grown, isElement);
  final gW = groupBytes(grown, (c) => widgets.contains(bare(c)));
  final gR = groupBytes(grown, (c) => renders.contains(bare(c)));
  final gS = groupBytes(grown, (c) => bare(c).endsWith('State'));
  final gP = groupBytes(
    grown,
    (c) => bare(c).endsWith('ParentData') || bare(c) == 'ParentData',
  );
  final named = gE.bytes + gW.bytes + gR.bytes + gS.bytes + gP.bytes;
  stdout
    ..writeln(
      '== $target${empty ? ' [floor: no rows]' : ''} (${w}x$h, $frames frames)',
    )
    ..writeln(
      '  Dart heap +${_kb(dart)} KB, VM (code, caches) +${_kb(vm)} KB, '
      'RSS ${rss0 == null || rss1 == null ? '?' : '+${_kb(rss1 - rss0)} KB'}',
    )
    ..writeln(
      '  tree: $n elements (${el.widgets.length} widget types), '
      '$nr render objects',
    );
  if (floor != null && !empty) {
    final rows = growth(
      {
        for (final c in floor['classes']! as List<Object?>)
          (c! as Map)['name'] as String: (
            bytes: (c as Map)['bytes'] as int,
            count: c['count'] as int,
            vm: false,
          ),
      },
      {
        for (final r in grown.where((r) => !r.vm))
          r.name: (bytes: r.bytes, count: r.count, vm: false),
      },
    );
    final per = (dart - (floor['dartBytes']! as int)) / copies;
    stdout.writeln(
      '  PER ROW: ${per.toStringAsFixed(0)} B retained '
      '(${_kb(per)} KB); elements '
      '${((n - (floor['elements']! as int)) / copies).toStringAsFixed(1)}, '
      'render objects '
      '${((nr - (floor['renderObjects']! as int)) / copies).toStringAsFixed(1)}'
      '; rows - floor, a row each:',
    );
    for (final r in rows.take(top)) {
      stdout.writeln(
        '      ${(r.bytes / copies).toStringAsFixed(0).padLeft(6)} B '
        '${(r.count / copies).toStringAsFixed(2).padLeft(6)}x  ${r.name}',
      );
    }
    perRow = {
      'bytes': per,
      'classes': [
        for (final r in rows.take(30))
          {
            'name': r.name,
            'bytes': r.bytes / copies,
            'count': r.count / copies,
          },
      ],
    };
  }
  if (n > 0) {
    stdout.writeln(
      '  per element: ${(dart / n).toStringAsFixed(0)} B all-in; shallow: '
      'element ${_each(gE)} B, widget ${_each(gW)} B',
    );
  }
  stdout
    ..writeln(
      '  by kind: elements ${_kb(gE.bytes)} KB (${gE.count}), widgets '
      '${_kb(gW.bytes)} KB (${gW.count}), render objects ${_kb(gR.bytes)} KB '
      '(${gR.count}), states ${_kb(gS.bytes)} KB (${gS.count}), parent data '
      '${_kb(gP.bytes)} KB (${gP.count}); the rest '
      '${_kb(dart - named)} KB',
    )
    ..writeln('  largest classes:');
  for (final r in grown.where((r) => !r.vm).take(top)) {
    stdout.writeln(
      '    ${_kb(r.bytes).padLeft(9)} KB ${r.count.toString().padLeft(8)}  '
      '${r.name}',
    );
  }
  final topEl = el.elements.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final topWi = el.widgets.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final topRn = rn.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  String fmt(List<MapEntry<String, int>> e) =>
      e.take(8).map((x) => '${x.key} ${x.value}').join(', ');
  stdout
    ..writeln('  widgets: ${fmt(topWi)}')
    ..writeln('  elements: ${fmt(topEl)}')
    ..writeln('  render: ${fmt(topRn)}');
  return {
    'target': target,
    'size': '${w}x$h',
    'dartBytes': dart,
    'vmBytes': vm,
    'rssDelta': rss1 == null || rss0 == null ? null : rss1 - rss0,
    'elements': n,
    'renderObjects': nr,
    'elementBytes': gE.bytes,
    'widgetBytes': gW.bytes,
    'renderBytes': gR.bytes,
    'stateBytes': gS.bytes,
    'parentDataBytes': gP.bytes,
    'classes': [
      for (final r in grown.where((r) => !r.vm).take(40))
        {'name': r.name, 'bytes': r.bytes, 'count': r.count},
    ],
    'widgets': el.widgets,
    'elementClasses': el.elements,
    'render': rn,
    'perRow': ?perRow,
  };
}
