/// A terminal UI core with no dependency but `package:meta`'s
/// annotations: [TwkApp], the
/// frame loop that runs a render tree ([RenderObject]) on a [Terminal];
/// [Screen], a [Surface] of cells painted through a [Canvas] with
/// [StyleTable] pens, which a [Presenter] writes as the fewest bytes for
/// what [TerminalCaps] says the terminal has; input decoded into
/// [InputEvent]s; Unicode segmentation and widths ([TextSegmenter],
/// [stringWidth]) and bidirectional text ([BidiText]); and, for tests and
/// one-off output, [HeadlessTerminal], [renderToString] and
/// [LineEncoder], lines of text in the SGR sequences of their styles.
///
/// @docImport 'src/app.dart';
/// @docImport 'src/canvas.dart';
/// @docImport 'src/headless.dart';
/// @docImport 'src/input/events.dart';
/// @docImport 'src/line_encoder.dart';
/// @docImport 'src/presenter.dart';
/// @docImport 'src/render/render.dart';
/// @docImport 'src/screen.dart';
/// @docImport 'src/style.dart';
/// @docImport 'src/surface.dart';
/// @docImport 'src/terminal/terminal.dart';
/// @docImport 'src/unicode/bidi.dart';
/// @docImport 'src/unicode/unicode.dart';
library;

export 'src/app.dart' show FrameStats, TwkApp;
export 'src/asserts.dart' show debugAssertsEnabled;
export 'src/byte_sink.dart' show ByteSink;
export 'src/canvas.dart' show Canvas, GlyphBuffer, GlyphRun;
export 'src/cell_pixels.dart' show cellPixelsOver, isCellPixels, maxCellPixels;
export 'src/cell_words.dart'
    show CellWords, kBlank, kGlyphHalf, kGlyphMask, kStyleHalf, packCell;
export 'src/clock.dart' show Clock, ClockElapsed, SystemClock;
export 'src/fill.dart' show fillU64;
export 'src/graphics.dart'
    show
        GraphicsProtocol,
        ImageAnimation,
        ImageKeep,
        ImagePlacement,
        KittyFormat,
        TerminalImage;
export 'src/headless.dart' show HeadlessTerminal, renderToString;
export 'src/input/events.dart';
export 'src/input/parser.dart' show InputParser;
export 'src/line_encoder.dart' show LineEncoder;
export 'src/platform/platform.dart'
    show
        LocalAddress,
        ShellEvent,
        TerminalShell,
        desktopNotificationsAnswer,
        stdioIsTerminal;
export 'src/presenter.dart'
    show CursorShape, LineFeed, PresentStats, Presenter, TerminalCaps, Viewport;
export 'src/render/render.dart';
export 'src/screen.dart' show Screen;
export 'src/style.dart' show Attr, Color, ColorMode, Pen, StyleId, StyleTable;
export 'src/surface.dart'
    show
        CellKeeper,
        GlyphTable,
        Surface,
        kCont,
        kFirstInterned,
        kSkip,
        kUncertain,
        kWide;
export 'src/terminal/clipboard.dart' show ClipboardPolicy, ClipboardWriter;
export 'src/terminal/graphics_cache.dart'
    show CacheLease, GraphicsCache, GraphicsMade, GraphicsMaker;
export 'src/terminal/link.dart'
    show
        DeclaringLink,
        LineFeedLink,
        PixelSizedLink,
        TerminalDeclaration,
        TerminalException,
        TerminalLink;
export 'src/terminal/plain.dart' show plainAsked, runsInCi;
export 'src/terminal/sequences.dart'
    show
        BidiReordering,
        DesktopNotification,
        MouseTracking,
        Multiplexer,
        NotificationProtocol,
        NotificationUrgency,
        PointerNames,
        PointerShape,
        ProgressState,
        clipboardSequence,
        closeNotificationSequence,
        mouseTrackingSequence,
        notificationWireId,
        notifySequence,
        passthroughSequence,
        pointerShapeSequence,
        popTitleSequence,
        progressSequence,
        pushTitleSequence,
        titleSequence;
export 'src/terminal/terminal.dart'
    show
        CapabilitySource,
        CountingBackend,
        MouseTrackingBackend,
        SuspendableBackend,
        Terminal,
        TerminalBackend,
        TerminalInfo,
        TerminalOptions,
        TerminalStateBackend,
        WindowBackend,
        brightnessFor,
        colorModeFor,
        copyStreamToBackend,
        styledUnderlinesFor;
export 'src/terminal/trace.dart'
    show Trace, TraceDirection, TraceRecord, TraceWriter;
export 'src/unicode/bidi.dart'
    show
        BidiClass,
        BidiParagraph,
        BidiRun,
        BidiText,
        TextDirection,
        bidiClassOf,
        bidiMirror,
        mayReorder;
export 'src/unicode/text_layout.dart' show TextAlign, TextOverflow;
export 'src/unicode/unicode.dart'
    show
        ClusterScan,
        TextMode,
        TextSegmenter,
        directLimit,
        fitText,
        gcbCR,
        gcbControl,
        gcbLF,
        gcbOther,
        graphemeBoundaries,
        padCells,
        segmentationProperty,
        segmentationTableDirect,
        stringWidth,
        unicodeVersion,
        widthProperty,
        widthTableDirect;
