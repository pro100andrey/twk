part of '../sample_app.dart';

extension on _SampleAppState {
  List<Widget> _gestures() => [
    SizedBox(
      height: 3,
      child: Row(
        children: [
          MouseRegion(
            onEnter: (_) => _bump(),
            cursor: PointerShape.pointer,
            child: Listener(
              onPointerDown: (event) => _count.value += event.button,
              behavior: HitTestBehavior.opaque,
              child: const Box(
                style: Style(bg: Color.indexed(236)),
                border: Border.all(type: BorderType.rounded),
                titles: [BorderTitle('box', alignment: Alignment.topCenter)],
                padding: EdgeInsets.x(1),
                child: Text('boxed'),
              ),
            ),
          ),
          IgnorePointer(
            ignoring: false,
            child: GestureDetector(
              onTap: _bump,
              onDoubleTap: () => _count.value += 1,
              onPanUpdate: (drag) => _count.value += drag.delta.dx,
              child: const Text('tap'),
            ),
          ),
          AbsorbPointer(
            absorbing: false,
            child: MultiClickScope(
              interval: const Duration(milliseconds: 250),
              child: SelectionArea(
                copyKey: 'ctrl+y',
                clipboardPolicy: const ClipboardPolicy(
                  maxOsc52WireBytes: 60000,
                ),
                onCopy: (text) => _count.value += text.length,
                child: const Column(
                  children: [
                    Text('select'),
                    ExcludeSelection(child: Text('skipped')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    Overlay(
      child: Row(
        children: [
          Draggable<int>(
            data: 2,
            feedback: const Text('[2]'),
            childWhenDragging: const Text('    '),
            onDragCompleted: _bump,
            child: const Text('two '),
          ),
          DragTarget<int>(
            onWillAcceptWithDetails: (drag) => drag.data > 0,
            onAcceptWithDetails: (drop) => _count.value += drop.data,
            builder: (context, candidate, rejected) =>
                Text(candidate == null ? 'drop' : 'drop $candidate'),
          ),
        ],
      ),
    ),
  ];
}

/// What a view of an app's own that is a [SelectableSurface] answers a
/// selection area, and what it writes of the first word it finds.
String sampleSurfaceWord(
  SelectableSurface surface,
  StringSink out, [
  WordRange? rule,
]) {
  final first = surface.firstSelectionAnchor;
  final last = surface.lastSelectionAnchor;
  if (first is! TextAnchor || last is! TextAnchor) {
    return '';
  }
  void blanks(String text, SurfaceHitBuffer range) {
    var s = range.from;
    var e = range.to;
    while (s > 0 && !selectionBlankAt(text, s - 1)) {
      s--;
    }
    while (e < text.length && !selectionBlankAt(text, e)) {
      e++;
    }
    range
      ..from = s
      ..to = e;
  }

  final hit = SurfaceHitBuffer();
  if (!surface.hitTestSelection(
    0,
    0,
    hit,
    granularity: SelectionGranularity.word,
    words: rule ?? blanks,
  )) {
    return '';
  }
  SelectionAnchor placeOf(int offset) => surface.anchorOf(hit, offset);

  final selection = SurfaceSelection(
    placeOf(hit.from),
    placeOf(hit.to),
    paneId: hit.paneId,
  );
  surface
    ..applySelection(selection, const Pen())
    ..writeSelectedText(selection, out, trimTrailingBlanks: true);
  final text = StringBuffer();
  writeSelectedTextRange('${last.offset}', 0, 9, text, trim: false);
  final line = SurfaceHitBuffer();
  selectionLineAt('$text', 0, line);
  return selectionBreaksLine(0x0A) ? '${(line.from, line.to)}' : '';
}
