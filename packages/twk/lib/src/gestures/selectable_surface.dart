/// What a render object does to be selected in a `SelectionArea` with the
/// `Text`s: `SelectableSurface`, defined by the core (the paragraph of a
/// `Text` is one) and given here with the area.
library;

export 'package:twk_core/twk_core.dart'
    show
        SelectableSurface,
        SelectionAnchor,
        SelectionGranularity,
        SurfaceHitBuffer,
        SurfaceSelection,
        TextAnchor,
        WordRange,
        selectionBlankAt,
        selectionBreaksLine,
        selectionLineAt,
        writeSelectedTextRange;
