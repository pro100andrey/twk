import 'dart:async';
import 'dart:typed_data';

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart'
    show
        CacheLease,
        GraphicsCache,
        ImageAnimation,
        MouseTrackingBackend,
        TerminalImage;

import 'animated.dart';
import 'bitmap.dart';
import 'blocks.dart';
import 'byte_cache.dart';
import 'cache.dart';
import 'image_file.dart';
import 'protocols.dart';
import 'scale.dart';
import 'sixel.dart';
import 'vector_fit.dart';
import 'vector_picture.dart';
import 'worker_jobs.dart';
import 'worker_pool.dart';

// Examples can assume:
// import 'package:twk/twk.dart';

/// Where the pixels of an [Image] come from. Two sources are equal when
/// they are the same bytes, the same path or the same bitmap: an image
/// given an equal one keeps what it decoded and encoded.
sealed class ImageSource {
  const ImageSource();

  /// A PNG, JPEG or GIF file's [bytes].
  const factory ImageSource.memory(Uint8List bytes) = _Memory;

  /// The PNG, JPEG, GIF or WebP file at [path], read without blocking the
  /// app when the image is first laid out: a cell of it until the bytes
  /// arrive, then its size, and a failed read is an error shown in its
  /// place.
  const factory ImageSource.file(String path) = _File;

  /// Pixels made in memory.
  const factory ImageSource.bitmap(Bitmap bitmap) = _Pixels;

  /// A picture drawn at the size it is shown: not pixels scaled but made
  /// again for the box and for the density of the cell (one pixel across and
  /// two down for [BlockMode.half], 10 × 20 for kitty and sixel), crisp at
  /// each, again when the window is resized. A `VectorPicture` is drawn on
  /// the app's worker pool where it has one, any other renderer on the
  /// isolate that paints. Equal sources are the same renderer.
  const factory ImageSource.vector(VectorRenderer renderer) = _Vector;
}

final class _Vector extends ImageSource {
  const _Vector(this.renderer);

  final VectorRenderer renderer;

  @override
  bool operator ==(Object other) =>
      other is _Vector && identical(other.renderer, renderer);

  @override
  int get hashCode => identityHashCode(renderer);

  @override
  String toString() => 'vector(${renderer.width} × ${renderer.height})';
}

final class _Memory extends ImageSource {
  const _Memory(this.bytes);

  final Uint8List bytes;

  @override
  bool operator ==(Object other) =>
      other is _Memory && identical(other.bytes, bytes);

  @override
  int get hashCode => identityHashCode(bytes);

  @override
  String toString() => 'memory(${bytes.length} bytes)';
}

final class _File extends ImageSource {
  const _File(this.path);

  final String path;

  @override
  bool operator ==(Object other) => other is _File && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'file($path)';
}

final class _Pixels extends ImageSource {
  const _Pixels(this.bitmap);

  final Bitmap bitmap;

  @override
  bool operator ==(Object other) =>
      other is _Pixels && identical(other.bitmap, bitmap);

  @override
  int get hashCode => identityHashCode(bitmap);

  @override
  String toString() => 'bitmap(${bitmap.width} × ${bitmap.height})';
}

/// An image in a box of cells, shown with the terminal's graphics protocol
/// (`TerminalCaps.graphics`: kitty, sixel or iTerm2) and drawn in block
/// characters ([blockMode]) where it has none, or always with
/// [forceBlocks].
///
/// An animated GIF or APNG plays, from its first paint, on the clock of the
/// app ([AppBinding.frameTime], so a test's fake clock moves it): each
/// frame shows for its delay, the plays its file asks for are made and the
/// last frame stays. A frame is drawn as a still image is, in blocks or
/// sent to the terminal again as the protocol takes it, each time the frame
/// changes. Where the terminal plays kitty's animations itself
/// (`TerminalCaps.kittyAnimation`) the frames are sent to it once, the
/// first at once and the others as they are made, a few in each of the
/// app's frames, and it steps them on its own clock, which a fake clock
/// does not move. Under a [TickerMode] that is off the animation stands
/// on the frame it shows, and goes on from it when the mode is on again.
/// Outside an app, an animation shows its first frame.
///
/// The box is [width] × [height] cells where given, within the
/// constraints; along an axis left out it follows from the other by the
/// image's aspect, at the size in pixels the terminal reports for a cell
/// (`TerminalCaps.cellPixelWidth` and `cellPixelHeight`; 10 × 20 where it
/// reports none). Without either, it is as many cells as the image's
/// pixels take, made smaller or larger within the constraints with its
/// aspect kept. The image fills the box as [fit] says, placed in the cells
/// it leaves by [alignment]; a covering image is cut as much from either
/// side.
///
/// Cut off by a clip (a scroll view's edge), a kitty image shows what is
/// left of it, a sixel or iTerm2 one is not shown, its cells blank. A file
/// that can't be read or decoded is an error the image shows in its place.
///
/// A photo 40 cells wide, as tall as its aspect makes it, above its name:
///
/// ```dart
/// Column(
///   children: [
///     Image.file('photo.jpg', width: 40),
///     Text('photo.jpg'),
///   ],
/// )
/// ```
///
/// See also:
///
///  * [BlockImage], the block characters an image is drawn in where the
///    terminal shows none, to print without an app.
///  * [kittyImage], [iterm2Image] and [sixelImage], a file encoded for a
///    protocol without a widget.
final class Image extends LeafRenderObjectWidget {
  /// The image of [source].
  const Image(
    this.source, {
    super.key,
    this.width,
    this.height,
    this.fit = ImageFit.contain,
    this.alignment = Alignment.center,
    this.blockMode,
    this.forceBlocks = false,
    this.cache,
  });

  /// The PNG, JPEG or GIF file [bytes].
  Image.memory(
    Uint8List bytes, {
    super.key,
    this.width,
    this.height,
    this.fit = ImageFit.contain,
    this.alignment = Alignment.center,
    this.blockMode,
    this.forceBlocks = false,
    this.cache,
  }) : source = ImageSource.memory(bytes);

  /// The PNG, JPEG, GIF or WebP file at [path], read without blocking the
  /// app when first laid out ([ImageSource.file]).
  Image.file(
    String path, {
    super.key,
    this.width,
    this.height,
    this.fit = ImageFit.contain,
    this.alignment = Alignment.center,
    this.blockMode,
    this.forceBlocks = false,
    this.cache,
  }) : source = ImageSource.file(path);

  /// The pixels of [bitmap].
  Image.bitmap(
    Bitmap bitmap, {
    super.key,
    this.width,
    this.height,
    this.fit = ImageFit.contain,
    this.alignment = Alignment.center,
    this.blockMode,
    this.forceBlocks = false,
    this.cache,
  }) : source = ImageSource.bitmap(bitmap);

  /// Where the image's pixels come from: a file's bytes, a path or a
  /// bitmap.
  final ImageSource source;

  /// The box's width in cells; null, the default, for what [height] and
  /// the image's aspect make it.
  final int? width;

  /// The box's height in cells; null, the default, for what [width] and
  /// the image's aspect make it.
  final int? height;

  /// How the image fills the box: [ImageFit.contain], the default, shows
  /// all of it as large as fits.
  final ImageFit fit;

  /// Where the image goes in the cells of the box it does not take.
  final Alignment alignment;

  /// How block characters draw the image where the terminal shows none;
  /// null, the default, for [defaultBlockMode]: `TWK_IMAGE_BLOCKS` where
  /// the environment names a mode, else [BlockMode.sextant] where the
  /// terminal is known to draw sextants itself, else [BlockMode.half].
  final BlockMode? blockMode;

  /// Draws the image in block characters even where the terminal shows
  /// images.
  final bool forceBlocks;

  /// Where the picture is kept decoded, shared with the images that show
  /// it too; null, the default, for the cache of the [ImageCacheScope]
  /// above, and where there is none a cache of this image's own, which no
  /// other shares.
  final ImageDecodeCache? cache;

  @override
  RenderImage createRenderObject(BuildContext context) => RenderImage(
    source,
    boxWidth: width,
    boxHeight: height,
    fit: fit,
    alignment: alignment,
    blockMode: _blockModeOf(context),
    forceBlocks: forceBlocks,
    cell: _cellOf(context),
    binding: AppBinding.maybeOf(context),
    muted: !TickerMode.of(context),
    cache: _cacheOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderImage renderObject) {
    renderObject
      ..source = source
      ..boxWidth = width
      ..boxHeight = height
      ..fit = fit
      ..alignment = alignment
      ..blockMode = _blockModeOf(context)
      ..forceBlocks = forceBlocks
      ..cell = _cellOf(context)
      ..muted = !TickerMode.of(context)
      ..cache = _cacheOf(context);
  }

  ImageDecodeCache? _cacheOf(BuildContext context) =>
      cache ?? ImageCacheScope.maybeOf(context);

  /// [blockMode], else the default of the terminal and the environment the
  /// app runs on ([defaultBlockMode]).
  BlockMode _blockModeOf(BuildContext context) {
    final mode = blockMode;
    if (mode != null) {
      return mode;
    }
    final app = AppBinding.maybeOf(context)?.twkApp;
    return defaultBlockMode(
      sextants: app?.terminal.info.sextants ?? false,
      environment: app?.environment ?? const {},
    );
  }

  /// The size of a cell of the terminal the app runs on.
  static CellSize _cellOf(BuildContext context) {
    final terminal = AppBinding.maybeOf(context)?.twkApp.terminal;
    if (terminal == null) {
      return CellSize.fallback;
    }
    if (terminal is MouseTrackingBackend) {
      if (terminal.cellPixels case (final w, final h)) {
        return CellSize.reported(w, h);
      }
    }
    final caps = terminal.info.caps;
    return CellSize.reported(caps.cellPixelWidth, caps.cellPixelHeight);
  }
}

/// What an image in the presenter's cache is made as: the picture whole or
/// scaled to a box.
enum _Kind { whole, scaled }

/// What an [Image] lays out and paints. It shows the image with the
/// protocol of the presenter it is painted for (`TerminalCaps.graphics`),
/// in block characters where that is none or with [forceBlocks]. A file is
/// read, without blocking, when first laid out, its size then taken from
/// its header (a cell until it arrives), its pixels decoded when first
/// painted. A still picture no larger than its box in pixels (the cells at
/// the terminal's cell size) goes to kitty (not Konsole's, which wants the
/// box's pixels) and iTerm2 whole, once, as the file where the terminal
/// takes it (a PNG; a JPEG or GIF for iTerm2 of orientation 1) and else as
/// the pixels decoded; the box, the fit and a resize only change the cells
/// it is placed in and, for kitty, the part of it shown. A larger one, like
/// every other picture, is scaled down to the box and encoded: no more
/// pixels are sent than the box shows, and a larger box is made again from
/// the source at its size. What is drawn
/// scaled to the box and encoded is kept (of each frame of an
/// animation) in the presenter's cache (`Presenter.graphics`), under the
/// picture, the box and the fit, held while this shows it and left there,
/// within the cache's limits, when it does not: shown again, the presenter
/// places the same image without sending it. The picture itself (its
/// file's bytes, size and frames) is the [cache]'s, shared by every image
/// of it. An
/// animation steps on [binding]'s clock from its first paint, a frame
/// callback asked for at the next frame's start while it is attached and
/// not [muted]; where the terminal plays kitty's animations, it is one
/// image of all the frames, which the terminal plays.
final class RenderImage extends RenderObject {
  /// Lays out and paints the image of [_source]; the others are as
  /// [Image]'s properties of the same names, [_cell] the size of the
  /// terminal's cells.
  RenderImage(
    this._source, {
    this._boxWidth,
    this._boxHeight,
    this._fit = ImageFit.contain,
    this._alignment = Alignment.center,
    this._blockMode = BlockMode.half,
    this._forceBlocks = false,
    this._cell = CellSize.fallback,
    this.binding,
    this._muted = false,
    ImageDecodeCache? cache,
  }) : _givenCache = cache,
       _lastBindingCell = _liveCellOf(binding);

  static CellSize? _liveCellOf(AppBinding? binding) {
    final terminal = binding?.twkApp.terminal;
    if (terminal is MouseTrackingBackend) {
      if (terminal.cellPixels case (final w, final h)) {
        return CellSize.reported(w, h);
      }
    }
    return null;
  }

  CellSize? _lastBindingCell;

  /// The app whose clock steps an animation; without one, it shows its
  /// first frame.
  final AppBinding? binding;

  ImageSource _source;

  /// Where the image's pixels come from ([Image.source]); another source
  /// reads and decodes them again.
  ImageSource get source => _source;
  set source(ImageSource s) {
    if (s != _source) {
      final was = _source;
      _source = s;
      // what was drawn of a source that is its own key (not a file, which
      // may change on disk) is kept: shown again, it is not drawn again
      final kept = s is _File || was is _File ? null : _blocksDrawn;
      _reset();
      _blocksDrawn = kept;
      markNeedsLayout();
    }
  }

  int? _boxWidth;

  /// The box's width in cells ([Image.width]); not the [width] laid out.
  int? get boxWidth => _boxWidth;
  set boxWidth(int? w) {
    if (w != _boxWidth) {
      _boxWidth = w;
      markNeedsLayout();
    }
  }

  int? _boxHeight;

  /// The box's height in cells ([Image.height]).
  int? get boxHeight => _boxHeight;
  set boxHeight(int? h) {
    if (h != _boxHeight) {
      _boxHeight = h;
      markNeedsLayout();
    }
  }

  ImageFit _fit;

  /// How the image fills the box ([Image.fit]).
  ImageFit get fit => _fit;
  set fit(ImageFit f) {
    if (f != _fit) {
      _fit = f;
      _blocksDrawn = null;
      _dropShown();
      _played = null;
      markNeedsPaint();
    }
  }

  Alignment _alignment;

  /// Where the image goes in the cells of the box it does not take
  /// ([Image.alignment]).
  Alignment get alignment => _alignment;
  set alignment(Alignment a) {
    if (a != _alignment) {
      _alignment = a;
      markNeedsPaint();
    }
  }

  BlockMode _blockMode;

  /// How block characters draw the image ([Image.blockMode]).
  BlockMode get blockMode => _blockMode;
  set blockMode(BlockMode m) {
    if (m != _blockMode) {
      _blockMode = m;
      _blocksDrawn = null;
      _dropShown();
      markNeedsPaint();
    }
  }

  bool _forceBlocks;

  /// Whether the image is drawn in block characters even where the
  /// terminal shows images ([Image.forceBlocks]).
  bool get forceBlocks => _forceBlocks;
  set forceBlocks(bool b) {
    if (b != _forceBlocks) {
      _forceBlocks = b;
      _dropShown();
      _played = null;
      markNeedsPaint();
    }
  }

  CellSize _cell;

  /// The size of the terminal's cells, which the image is scaled by.
  CellSize get cell => _cell;
  set cell(CellSize c) {
    if (c != _cell) {
      _cell = c;
      _blocksDrawn = null;
      _dropShown();
      _played = null;
      markNeedsLayout();
    }
  }

  bool _muted;

  /// Whether an animation stands on the frame it shows, for a [TickerMode]
  /// that is off: no frame asked for, a kitty animation stopped; from that
  /// frame on when unmuted.
  bool get muted => _muted;
  set muted(bool m) {
    if (m == _muted) {
      return;
    }
    _muted = m;
    final now = binding?.frameTime;
    if (m) {
      _mutedAt = now;
      _cancelStep();
    } else {
      if ((_startedAt, _mutedAt, now) case (final s?, final at?, final n?)) {
        _startedAt = s + (n - at);
      }
      _mutedAt = null;
    }
    markNeedsPaint();
  }

  /// The cache the pictures come from ([Image.cache], else the scope's),
  /// null for one of this image's own.
  ImageDecodeCache? get cache => _givenCache;
  set cache(ImageDecodeCache? c) {
    if (!identical(c, _givenCache)) {
      _givenCache = c;
      _reset();
      markNeedsLayout();
    }
  }

  ImageDecodeCache? _givenCache;
  ImageDecodeCache? _ownCache;
  ImageDecodeCache get _theCache =>
      _givenCache ?? (_ownCache ??= ImageDecodeCache());

  // counts the sources and caches this image had, so that the read of
  // another is not taken for the one wanted
  var _epoch = 0;

  /// Forgets the picture and all made of it: another source or cache.
  void _reset() {
    _epoch++;
    _decoded = null;
    _loading = false;
    _loadError = null;
    _loadStack = null;
    _size = null;
    _framesView = null;
    _blocksDrawn = null;
    _dropShown();
    _cancelJob();
    _geometry = null;
    _changedAt = null;
    _everShown = false;
    _cancelSettle();
    _played = null;
    _startedAt = null;
    _mutedAt = null;
    _cancelStep();
  }

  /// The picture, as the cache has it: once its file is read.
  DecodedImage? _decoded;
  ({int width, int height})? _size;

  /// This image's reader of the frames.
  ImageFrames? _framesView;

  /// What each frame drew last in blocks, by its index, as much as
  /// [_drawnBytes] allows; null where none yet. The images sent to the
  /// terminal are the presenter's cache's ([_shown]).
  ByteCache<_Drawn>? _blocksDrawn;

  /// How many block images this has made of its picture, for a frame, a
  /// box or a source it had not drawn before: what a steady frame, or one
  /// of a box or source shown before, does not add to.
  int get blocksMade => _blocksMade;
  var _blocksMade = 0;

  /// How many pictures this made and encoded for kitty or iTerm2 at a box's
  /// size ([_png]): a size shown before, held in the presenter's cache, is
  /// not made again.
  int get encodesMade => _encodesMade;
  var _encodesMade = 0;

  /// What was drawn last with a protocol, holding its image in the
  /// presenter's cache (`Presenter.graphics`) while this widget shows it.
  /// Where the cache has a worker pool, what the pool made last, blocks
  /// too ([_shownKey] tells which).
  _Drawn? _shown;
  Object? _shownKey;

  /// How long a box, a cell or a fit has to stay as it is for the picture
  /// to be made for it in full, where the cache has a worker pool: before,
  /// while a window is dragged, it is shown as `BlockMode.half` blocks,
  /// made quickly, or as the last picture made. Measured on the app's
  /// frame clock (`AppBinding.frameTime`), a frame callback asked for at
  /// the end of it.
  var settle = const Duration(milliseconds: 100);

  /// Whether the picture drawn last is the quick one, because the box was
  /// changed less than [settle] before; false once it has settled and the
  /// picture is drawn in full, and with no worker pool.
  bool get drafting => _drafting;
  var _drafting = false;

  // what the picture's box was when last painted by the pool's way, and
  // the frame time of its last change
  Object? _geometry;
  Duration? _changedAt;
  int? _settleCallback;

  // the job making what the pool is asked for, told by its key, and its
  // number, so that the result of a job given up is dropped
  Object? _jobKey;
  PoolJob<Object?>? _job;
  Object? _jobResult;
  Object? _jobError;
  StackTrace? _jobStack;
  var _jobId = 0;
  // the frame the job of [_jobKey] makes, which is the frame of its result
  var _jobIndex = 0;
  // whether anything was shown by the pool's way since the last reset
  var _everShown = false;

  /// The animation as one kitty image of all its frames, for a terminal
  /// that plays them; null where not drawn so.
  _Drawn? _played;

  /// The app's time at the first paint of an animation, moved on by the
  /// time it stood muted.
  Duration? _startedAt;

  /// The app's time it was muted at; null while not muted.
  Duration? _mutedAt;
  int? _stepCallback;

  var _loading = false;
  Object? _loadError;
  StackTrace? _loadStack;

  /// Whether the file of the source is being read: the image is laid out
  /// as a cell and paints nothing until the bytes arrive.
  bool get reading => _loading;

  /// The picture: that of a memory source or a bitmap at once, a file's
  /// once read, null while it is being read (the read starts here, the
  /// first time asked). Rethrows what the read failed with.
  DecodedImage? get _image {
    if (_decoded case final d?) {
      return d;
    }
    switch (_source) {
      case _Memory(:final bytes):
        return _decoded = _theCache.bytesImage(bytes);
      case _Pixels(:final bitmap):
        return _decoded = _theCache.bitmapImage(bitmap);
      case _Vector(:final renderer):
        return _decoded = _theCache.vectorImage(renderer);
      case _File(:final path):
        if (_loadError case final error?) {
          Error.throwWithStackTrace(error, _loadStack!);
        }
        if (!_loading) {
          _read(path);
        }
        return null;
    }
  }

  /// Reads the file at [path] without blocking: the image is laid out and
  /// painted again when the picture (or the error) arrives.
  void _read(String path) {
    _loading = true;
    final epoch = _epoch;
    unawaited(
      _theCache
          .fileImage(path)
          .then(
            (image) {
              if (epoch == _epoch) {
                _loading = false;
                _decoded = image;
                markNeedsLayout();
                markNeedsPaint();
              }
            },
            onError: (Object error, StackTrace stack) {
              if (epoch == _epoch) {
                _loading = false;
                _loadError = error;
                _loadStack = stack;
                markNeedsLayout();
                markNeedsPaint();
              }
            },
          ),
    );
  }

  /// The image's size in pixels; null while its file is being read.
  ///
  /// Throws a [FormatException] for one of no width or no height, as a
  /// header may say: its aspect is no number to lay out by.
  ({int width, int height})? get _pixelSize {
    var size = _size;
    if (size == null) {
      final image = _image;
      if (image == null) {
        return null;
      }
      size = _size = image.size;
    }
    if (size.width <= 0 || size.height <= 0) {
      _size = null;
      throw FormatException(
        'The image is ${size.width} × ${size.height} pixels',
      );
    }
    return size;
  }

  /// The image's frames, read by this widget's own reader.
  ImageFrames get _frames => _framesView ??= _image!.frames();

  /// Whether the image is an animation, told as cheaply as the format
  /// allows: a still PNG or JPEG file is not decoded for it.
  bool get _animated => _image!.isAnimated;

  /// The picture whole, made once for [protocol] (kitty or iTerm2) and
  /// placed in any box: a PNG file as it is, a JPEG too for iTerm2 where
  /// its orientation is 1, else the pixels decoded once and sent as kitty
  /// takes them ([kittyPixelsImage]) or as a PNG. In [graphics] under the
  /// picture's key, so that every widget that shows it shares it.
  CacheLease _wholeLease(GraphicsProtocol protocol, GraphicsCache graphics) {
    final image = _image!;
    return graphics.obtain((image.key, _Kind.whole, protocol), (keep) {
      final file = image.file;
      final format = image.format;
      final EncodedImage encoded;
      if (protocol == GraphicsProtocol.kitty) {
        encoded = format == ImageFormat.png
            ? kittyImage(file!)
            : kittyPixelsImage(_frames.bitmapAt(0));
      } else {
        encoded =
            (format == ImageFormat.png ||
                format == ImageFormat.gif ||
                format == ImageFormat.jpeg && image.orientation == 1)
            ? iterm2Image(file!)
            : pngImage(_frames.bitmapAt(0));
      }
      return (
        image: TerminalImage(
          protocol,
          encoded.data,
          pixelWidth: encoded.pixelWidth,
          pixelHeight: encoded.pixelHeight,
          keep: keep,
          kittyFormat: encoded.kittyFormat,
        ),
        tag: null,
      );
    });
  }

  /// The frame of the animation showing in the frame being painted, as the
  /// app's clock says; the first without an app, and 0 for a still image.
  int _frameIndex() {
    final b = binding;
    if (b == null || !_animated) {
      return 0;
    }
    final animation = _frames;
    return _indexAt(b, animation.indexAt, animation.nextChangeAfter);
  }

  /// The frame of an animation showing now by [indexAt], asking for the
  /// frame that follows it by [nextChangeAfter].
  int _indexAt(
    AppBinding b,
    int Function(Duration) indexAt,
    Duration? Function(Duration) nextChangeAfter,
  ) {
    final started = _startedAt ??= b.frameTime;
    final now = _muted ? (_mutedAt ??= b.frameTime) : b.frameTime;
    final elapsed = now - started;
    _cancelStep();
    if (_muted) {
      return indexAt(elapsed);
    }
    if (nextChangeAfter(elapsed) case final next?) {
      _stepCallback = b.scheduleFrameCallback(
        (_) {
          _stepCallback = null;
          markNeedsPaint();
        },
        at: started + next,
      );
    }
    return indexAt(elapsed);
  }

  void _cancelStep() {
    if (_stepCallback case final id?) {
      _stepCallback = null;
      binding?.cancelFrameCallback(id);
    }
  }

  @override
  void detach() {
    // the image stays in the presenter's cache, to be placed again where
    // it is shown again
    _dropShown();
    _cancelJob();
    _cancelSettle();
    _cancelStep();
    // starts again from its first frame when attached again
    _startedAt = null;
    if (_muted) {
      _mutedAt = null; // taken at the next paint
    }
    super.detach();
  }

  @override
  int computeMinIntrinsicWidth(int height) =>
      _sizeFor(_tightFor(height: height)).$1;

  @override
  int computeMaxIntrinsicWidth(int height) =>
      _sizeFor(_tightFor(height: height)).$1;

  @override
  int computeMinIntrinsicHeight(int width) =>
      _sizeFor(_tightFor(width: width)).$2;

  @override
  int computeMaxIntrinsicHeight(int width) =>
      _sizeFor(_tightFor(width: width)).$2;

  /// Exactly [width] or [height] where it is less than unbounded.
  static BoxConstraints _tightFor({int? width, int? height}) =>
      BoxConstraints.tightFor(
        width: width != null && width < BoxConstraints.unbounded ? width : null,
        height: height != null && height < BoxConstraints.unbounded
            ? height
            : null,
      );

  @override
  void performLayout(BoxConstraints c) {
    final live = _liveCellOf(binding);
    if (live != null && live != _lastBindingCell) {
      _lastBindingCell = live;
      if (live != _cell) {
        _cell = live;
        _blocksDrawn = null;
        _dropShown();
        _played = null;
      }
    }
    final (w, h) = _sizeFor(c);
    width = w;
    height = h;
  }

  /// The box within [c]: [boxWidth] and [boxHeight] where given, the rest
  /// by the image's aspect, starting from the cells its pixels take.
  (int, int) _sizeFor(BoxConstraints c) {
    var minW = c.minWidth;
    var maxW = c.maxWidth;
    var minH = c.minHeight;
    var maxH = c.maxHeight;
    if (_boxWidth case final w?) {
      minW = maxW = c.constrainWidth(w);
    }
    if (_boxHeight case final h?) {
      minH = maxH = c.constrainHeight(h);
    }
    if (minW >= maxW && minH >= maxH) {
      return (minW, minH);
    }
    final size = _pixelSize;
    if (size == null) {
      // the file is being read: a cell, until its size is known
      return (
        c.constrainWidth(1).clamp(minW, maxW),
        c.constrainHeight(1).clamp(minH, maxH),
      );
    }
    final cell = _cell;
    // columns per row
    final aspect = size.width * cell.height / (size.height * cell.width);
    var w = ((size.width + cell.width - 1) ~/ cell.width).toDouble();
    var h = ((size.height + cell.height - 1) ~/ cell.height).toDouble();
    if (w > maxW) {
      w = maxW.toDouble();
      h = w / aspect;
    }
    if (h > maxH) {
      h = maxH.toDouble();
      w = h * aspect;
    }
    if (w < minW) {
      w = minW.toDouble();
      h = w / aspect;
    }
    if (h < minH) {
      h = minH.toDouble();
      w = h * aspect;
    }
    int whole(double v, int min, int max) {
      final n = v.round() < 1 ? 1 : v.round();
      return n < min ? min : (n > max ? max : n);
    }

    return (whole(w, minW, maxW), whole(h, minH, maxH));
  }

  // whether what it painted last is blocks some of which let what is under
  // them through
  var _translucentBlocks = false;

  /// Whether what it painted last is blocks with a transparent ground or
  /// ink: they blend with the cells under them, so as a repaint boundary
  /// it keeps what its parent left there ([RenderObject.keepsUnderlay]),
  /// and a repaint on its own does not blend a frame over the one before.
  /// Known from its first paint on. An image sent to the terminal, and
  /// opaque blocks, cover their cells.
  @override
  bool get keepsUnderlay => _translucentBlocks;

  @override
  void paint(PaintContext ctx) {
    final live = _liveCellOf(binding);
    if (live != null && live != _lastBindingCell) {
      _lastBindingCell = live;
      if (live != _cell) {
        cell = live;
      }
    }
    if (width == 0 || height == 0) {
      return;
    }
    if (_image == null) {
      return; // being read: painted when it is
    }
    final caps = ctx.presenter.caps;
    final protocol = _forceBlocks ? GraphicsProtocol.none : caps.graphics;
    if (binding case final b?
        when !_pooled &&
            protocol == GraphicsProtocol.kitty &&
            caps.kittyAnimation &&
            _animated &&
            _fitsKitty()) {
      // the terminal plays it: frames asked for only while some are to be
      // made
      _cancelStep();
      var d = _played;
      if (d == null || d.boxWidth != width || d.boxHeight != height) {
        // the first frame alone now: the rest in the frames after
        d = _played = _drawPlayed();
      } else {
        _makeMore(d.image!);
      }
      final image = d.image!..playing = !_muted;
      if (!image.animation!.complete && !_muted) {
        _stepCallback = b.scheduleFrameCallback((_) {
          _stepCallback = null;
          markNeedsPaint();
        });
      }
      ctx.canvas.image(
        _alignment.dx(width - d.columns),
        _alignment.dy(height - d.rows),
        d.columns,
        d.rows,
        image,
      );
      return;
    }
    if (_pooled) {
      _paintPooled(ctx, protocol, caps.konsoleImages);
      return;
    }
    _drafting = false;
    final index = _frameIndex();
    if (protocol == GraphicsProtocol.none) {
      _paintBlocks(ctx.canvas, index);
      return;
    }
    var d = _shown;
    final graphics = ctx.presenter.graphics;
    if (d == null ||
        d.protocol != protocol ||
        d.boxWidth != width ||
        d.boxHeight != height ||
        d.index != index ||
        !identical(d.graphics, graphics)) {
      if (binding case final b?) {
        graphics.onLetGo ??= b.twkApp.requestFrame;
      }
      // the new image held before the old one is let go of
      final next = _drawImage(
        protocol,
        index,
        graphics,
        konsole: caps.konsoleImages,
      );
      d?.lease?.release();
      d = _shown = next;
    }
    _translucentBlocks = false;
    ctx.canvas.image(
      _alignment.dx(width - d.columns),
      _alignment.dy(height - d.rows),
      d.columns,
      d.rows,
      d.lease!.image,
      srcX: d.srcX,
      srcY: d.srcY,
      srcW: d.srcW,
      srcH: d.srcH,
    );
  }

  /// Lets go of the image in the presenter's cache that this shows.
  void _dropShown() {
    _shown?.lease?.release();
    _shown = null;
    _shownKey = null;
  }

  void _paintBlocks(Canvas canvas, int index) {
    _dropShown();
    final drawn = _blocksDrawn ??= ByteCache(_drawnBytes);
    // by the source, the frame and the box: a box of a size it had, or a
    // source it showed, is not made again
    final key = (
      _source,
      index << 32 | (width & 0xFFFF) << 16 | height & 0xFFFF,
    );
    var d = drawn[key];
    if (d == null) {
      _blocksMade++;
      final vector = _image!.vector;
      final blocks = vector != null
          ? BlockImage.vector(
              vector,
              columns: width,
              rows: height,
              cell: _cell,
              fit: _fit,
              mode: _blockMode,
            )
          : BlockImage(
              _frames.bitmapAt(index),
              columns: width,
              rows: height,
              cell: _cell,
              fit: _fit,
              mode: _blockMode,
            );
      d = _Drawn(
        GraphicsProtocol.none,
        width,
        height,
        blocks.columns,
        blocks.rows,
        index,
        blocks: blocks,
      );
      drawn[key] = d;
    }
    _blitBlocks(canvas, d);
  }

  void _blitBlocks(Canvas canvas, _Drawn d) {
    final blocks = d.blocks!;
    _translucentBlocks = blocks.hasTranslucent;
    canvas.blitBlocks(
      _alignment.dx(width - d.columns),
      _alignment.dy(height - d.rows),
      blocks.columns,
      blocks.rows,
      blocks.glyphs,
      blocks.fgRgba,
      blocks.bgRgba,
    );
  }

  /// The pool the picture is made on: the cache's, where an app gives one.
  ImageWorkerPool? get _pool => _givenCache?.pool;

  /// Whether the pictures are made on the cache's pool: an image of an app
  /// (the frame clock times the reflow and the frames), the pool not
  /// disposed.
  bool get _pooled =>
      binding != null &&
      _pool != null &&
      !_pool!.disposed &&
      _image != null &&
      _image!.isPoolable;

  void _cancelSettle() {
    if (_settleCallback case final id?) {
      _settleCallback = null;
      binding?.cancelFrameCallback(id);
    }
  }

  /// Drops the job under way, if any, and what it would give.
  void _cancelJob() {
    _jobId++;
    _job?.cancel();
    _job = null;
    _jobKey = null;
    _jobResult = null;
  }

  /// What the job of [key] made, once it has; null while it runs, and the
  /// job is started by [start] where none of that key is. A job of another
  /// key is given up. A failure is thrown here.
  T? _made<T>(
    Object key,
    PoolJob<T> Function(ImageWorkerPool) start, {
    int index = 0,
  }) {
    if (_jobError case final e?) {
      final stack = _jobStack!;
      _jobError = null;
      _jobStack = null;
      Error.throwWithStackTrace(e, stack);
    }
    if (_jobKey == key) {
      return _jobResult as T?;
    }
    _cancelJob();
    final id = _jobId;
    _jobKey = key;
    _jobIndex = index;
    final job = start(_pool!);
    _job = job as PoolJob<Object?>;
    unawaited(
      job.result.then(
        (made) {
          if (id != _jobId) {
            return;
          }
          _job = null;
          _jobResult = made;
          // a pool disposed meanwhile makes none: painted the way of
          // none, then
          markNeedsPaint();
        },
        onError: (Object error, StackTrace stack) {
          if (id != _jobId) {
            return;
          }
          _job = null;
          _jobError = error;
          _jobStack = stack;
          markNeedsPaint();
        },
      ),
    );
    return null;
  }

  /// Takes [made]'s place as what is shown, letting go of what was.
  void _show(Object key, _Drawn made) {
    final old = _shown;
    _everShown = true;
    _shown = made;
    _shownKey = key;
    _jobKey = null;
    _jobResult = null;
    old?.lease?.release();
  }

  /// Paints with the pool: what is not made yet is asked of it and the last
  /// picture is shown meanwhile (while a window is dragged, a quick one
  /// of half blocks), and the app is painted again as it arrives.
  void _paintPooled(
    PaintContext ctx,
    GraphicsProtocol protocol,
    bool konsole,
  ) {
    final b = binding!;
    final graphics = ctx.presenter.graphics..onLetGo ??= b.twkApp.requestFrame;
    final image = _image!;
    // an animation's delays are known once a worker has read its file
    AnimatedImage? timeline;
    if (_animated) {
      timeline = timelineOf(image);
      if (timeline == null) {
        final made = _made(
          ('timeline', image.key),
          (pool) => pool.run(
            timelineTask,
            poolSourceOf(image),
            affinity: poolAffinityOf(image),
          ),
        );
        if (made == null) {
          _translucentBlocks = false;
          return;
        }
        _jobKey = null;
        _jobResult = null;
        setTimelineOf(image, timeline = timelineOfPool(made));
      }
      if (!timeline.isAnimated) {
        timeline = null;
      }
    }
    final animated = timeline != null;
    if (animated &&
        protocol == GraphicsProtocol.kitty &&
        ctx.presenter.caps.kittyAnimation &&
        _fitsKittyAs(timeline)) {
      _paintPlayedPooled(ctx, timeline, image);
      return;
    }
    final index = animated
        ? _indexAt(b, timeline.indexAt, timeline.nextChangeAfter)
        : 0;
    final whole = !animated && _sendsWhole(protocol, konsole);
    final geometry = (
      protocol,
      width,
      height,
      _cell.width,
      _cell.height,
      _fit,
      _blockMode,
    );
    if (geometry != _geometry) {
      if (_geometry != null) {
        _changedAt = b.frameTime;
      }
      _geometry = geometry;
    }
    final changedAt = _changedAt;
    final draft = changedAt != null && b.frameTime - changedAt < settle;
    _cancelSettle();
    if (draft) {
      _settleCallback = b.scheduleFrameCallback((_) {
        _settleCallback = null;
        markNeedsPaint();
      }, at: changedAt + settle);
    } else {
      _changedAt = null;
    }
    // a picture sent whole is placed in any box at no cost: no draft; the
    // first one drawn is a draft where it takes work to make
    final first =
        !_everShown && !_isMade(protocol, graphics, image, whole, index);
    _drafting =
        (draft && !whole || first) &&
        (protocol != GraphicsProtocol.none || _blockMode != BlockMode.half);
    final cell = _cell;
    final box = makePoolBox(width, height, cell, _fit);
    _Drawn? ready;
    if (protocol == GraphicsProtocol.none || _drafting) {
      final mode = _drafting ? BlockMode.half : _blockMode;
      final key = ('blocks', image.key, width, height, cell, _fit, mode);
      if (_shownKey == key && _shown!.index == index) {
        ready = _shown;
      } else if (_made(
            key,
            (pool) => pool.run(
              blocksTask,
              (source: poolSourceOf(image, index), box: box, mode: mode.index),
              affinity: poolAffinityOf(image),
            ),
            index: index,
          )
          case final blocks?) {
        final d = _Drawn(
          GraphicsProtocol.none,
          width,
          height,
          blocks.columns,
          blocks.rows,
          _jobIndex,
          blocks: blocks,
        );
        _show(key, d);
        ready = d;
      }
    } else if (whole) {
      ready = _pooledWhole(protocol, graphics, image);
    } else {
      ready = _pooledScaled(protocol, graphics, image, box, index);
    }
    if (first && _drafting && ready != null && !draft) {
      // the draft is up: the picture in full is asked for in the next frame
      _settleCallback = b.scheduleFrameCallback((_) {
        _settleCallback = null;
        markNeedsPaint();
      });
    }
    final d = ready ?? _shown;
    // an image is sent again where it is placed again (sixel is text): a
    // draft is blocks only
    if (d == null ||
        d.columns > width ||
        d.rows > height ||
        _drafting && d.blocks == null) {
      _translucentBlocks = false;
      return;
    }
    if (d.blocks != null) {
      _blitBlocks(ctx.canvas, d);
      return;
    }
    _translucentBlocks = false;
    ctx.canvas.image(
      _alignment.dx(width - d.columns),
      _alignment.dy(height - d.rows),
      d.columns,
      d.rows,
      d.lease!.image,
      srcX: d.srcX,
      srcY: d.srcY,
      srcW: d.srcW,
      srcH: d.srcH,
    );
  }

  /// Whether what is drawn for [protocol] needs no work: the presenter's
  /// cache has it, or the terminal takes the file as it is.
  bool _isMade(
    GraphicsProtocol protocol,
    GraphicsCache graphics,
    DecodedImage image,
    bool whole,
    int index,
  ) {
    if (protocol == GraphicsProtocol.none) {
      return false;
    }
    if (whole) {
      return _wholeAsIs(protocol, image) ||
          graphics.contains((image.key, _Kind.whole, protocol));
    }
    return graphics.contains(_scaledKey(image, protocol, index));
  }

  Object _scaledKey(DecodedImage image, GraphicsProtocol protocol, int index) =>
      (
        image.key,
        _Kind.scaled,
        protocol,
        index,
        width,
        height,
        _fit,
        _cell.width,
        _cell.height,
      );

  bool _wholeAsIs(GraphicsProtocol protocol, DecodedImage image) {
    final format = image.format;
    return protocol == GraphicsProtocol.kitty
        ? format == ImageFormat.png
        : format == ImageFormat.png ||
              format == ImageFormat.gif ||
              format == ImageFormat.jpeg && image.orientation == 1;
  }

  /// Whether [timeline]'s animation, its frames fitted to the box, is
  /// within [_kittyBytes] decoded.
  bool _fitsKittyAs(AnimatedImage timeline) {
    final f = CellFit(
      timeline.width,
      timeline.height,
      columns: width,
      rows: height,
      cell: _cell,
      fit: _fit,
    );
    return timeline.frameCount *
            f.columns *
            _cell.width *
            f.rows *
            _cell.height *
            4 <=
        _kittyBytes;
  }

  /// A kitty animation made on the pool: its first frame by one job, the
  /// rest by jobs of [framesPerPaint] frames, one after the other, the
  /// terminal playing those it has been sent.
  void _paintPlayedPooled(
    PaintContext ctx,
    AnimatedImage timeline,
    DecodedImage image,
  ) {
    final b = binding!;
    _cancelStep();
    _drafting = false;
    final box = makePoolBox(width, height, _cell, _fit);
    var d = _played;
    if (d == null || d.boxWidth != width || d.boxHeight != height) {
      final made = _made(
        ('played', image.key, width, height, _cell, _fit),
        (pool) => pool.run(
          framesTask,
          (source: poolSourceOf(image), box: box, from: 0, count: 1),
          affinity: poolAffinityOf(image),
        ),
      );
      if (made == null) {
        return;
      }
      _jobKey = null;
      _jobResult = null;
      final first = TerminalImage(
        GraphicsProtocol.kitty,
        unpackBytes(made.data.first),
        pixelWidth: made.pixelWidth,
        pixelHeight: made.pixelHeight,
        animation: ImageAnimation.loading(
          timeline.delays.first,
          loops: timeline.loops,
        ),
      );
      d = _played = _Drawn(
        GraphicsProtocol.kitty,
        width,
        height,
        made.columns,
        made.rows,
        0,
        image: first,
      );
      _stepCallback = b.scheduleFrameCallback((_) {
        _stepCallback = null;
        markNeedsPaint();
      });
    } else if (!d.image!.animation!.complete && !_muted) {
      final animation = d.image!.animation!;
      final next = animation.frames.length + 1;
      final made = _made(
        ('played', image.key, width, height, _cell, _fit, next),
        (pool) => pool.run(
          framesTask,
          (
            source: poolSourceOf(image),
            box: box,
            from: next,
            count: framesPerPaint,
          ),
          affinity: poolAffinityOf(image),
        ),
      );
      if (made != null) {
        _jobKey = null;
        _jobResult = null;
        var at = next;
        for (final data in made.data) {
          animation.add(unpackBytes(data), timeline.delays[at]);
          if (at++ == timeline.frameCount - 1) {
            animation.finish();
          }
        }
        if (!animation.complete) {
          _stepCallback = b.scheduleFrameCallback((_) {
            _stepCallback = null;
            markNeedsPaint();
          });
        }
      }
    }
    _translucentBlocks = false;
    final image2 = d.image!..playing = !_muted;
    ctx.canvas.image(
      _alignment.dx(width - d.columns),
      _alignment.dy(height - d.rows),
      d.columns,
      d.rows,
      image2,
    );
  }

  /// The picture whole for [protocol]: a file a terminal takes as it is
  /// wants no work, any other is decoded and encoded on the pool.
  _Drawn? _pooledWhole(
    GraphicsProtocol protocol,
    GraphicsCache graphics,
    DecodedImage image,
  ) {
    final key = (image.key, _Kind.whole, protocol);
    if (_wholeAsIs(protocol, image) || graphics.contains(key)) {
      return _drawnShown(
        ('whole', key, width, height, _cell, _fit),
        () => _drawWhole(protocol, graphics),
      );
    }
    final shownKey = ('whole', key, width, height, _cell, _fit);
    if (_shownKey == shownKey) {
      return _shown;
    }
    final made = _made(
      key,
      (pool) => pool.run(
        wholeTask,
        (
          source: poolSourceOf(image),
          kitty: protocol == GraphicsProtocol.kitty,
        ),
        affinity: poolAffinityOf(image),
      ),
    );
    if (made == null) {
      return null;
    }
    final encoded = encodedOf(made);
    final lease = graphics.obtain(
      key,
      (keep) => (
        image: TerminalImage(
          protocol,
          encoded.data,
          pixelWidth: encoded.pixelWidth,
          pixelHeight: encoded.pixelHeight,
          keep: keep,
          kittyFormat: encoded.kittyFormat,
        ),
        tag: null,
      ),
    );
    final d = _wholeDrawn(protocol, graphics, lease);
    _show(shownKey, d);
    return d;
  }

  // [make] once for what [key] says is shown
  _Drawn _drawnShown(Object key, _Drawn Function() make) {
    final shown = _shown;
    if (shown != null && _shownKey == key && !shown.lease!.released) {
      return shown;
    }
    final d = make();
    _show(key, d);
    return d;
  }

  /// The picture scaled to the box and encoded for [protocol], on the pool;
  /// the presenter's cache's where another widget made it.
  _Drawn? _pooledScaled(
    GraphicsProtocol protocol,
    GraphicsCache graphics,
    DecodedImage image,
    PoolBox box,
    int index,
  ) {
    final wanted = _scaledKey(image, protocol, index);
    if (_shownKey == ('scaled', wanted)) {
      return _shown;
    }
    var made = index;
    PoolEncoded? encoded;
    if (!graphics.contains(wanted)) {
      // one job at a time for the frames of an animation: the frame it makes
      // is shown, then the frame wanted by then is asked for
      encoded = _made(
        ('scaled', image.key, protocol, width, height, _fit, _cell),
        (pool) => pool.run(
          scaledTask,
          (
            source: poolSourceOf(image, index),
            box: box,
            sixel: protocol == GraphicsProtocol.sixel,
          ),
          affinity: poolAffinityOf(image),
        ),
        index: index,
      );
      if (encoded == null) {
        return null;
      }
      made = _jobIndex;
    }
    final key = _scaledKey(image, protocol, made);
    final lease = graphics.obtain(key, (keep) {
      final e = encodedOf(encoded!);
      return (
        image: TerminalImage(
          protocol,
          e.data,
          pixelWidth: e.pixelWidth,
          pixelHeight: e.pixelHeight,
          keep: keep,
        ),
        tag: (encoded.columns, encoded.rows),
      );
    });
    final (columns, rows) = lease.tag! as (int, int);
    final d = _Drawn(
      protocol,
      width,
      height,
      columns,
      rows,
      made,
      lease: lease,
      graphics: graphics,
    );
    _show(('scaled', key), d);
    return d;
  }

  /// The frame [index] for [protocol] (kitty, sixel or iTerm2) in the
  /// box, held in [graphics]: the cache's where it is there, else made,
  /// whole (a still picture where the terminal scales, [_sendsWhole]) or
  /// scaled to the box and encoded.
  _Drawn _drawImage(
    GraphicsProtocol protocol,
    int index,
    GraphicsCache graphics, {
    required bool konsole,
  }) {
    if (!_animated && _sendsWhole(protocol, konsole)) {
      return _drawWhole(protocol, graphics);
    }
    final image = _image!;
    final cell = _cell;
    final key = (
      image.key,
      _Kind.scaled,
      protocol,
      index,
      width,
      height,
      _fit,
      cell.width,
      cell.height,
    );
    final lease = graphics.obtain(key, (keep) {
      switch (protocol) {
        case GraphicsProtocol.sixel:
          // whole bands of six pixels, so that the last does not scroll
          final vector = _image!.vector;
          final pixels = vector == null ? _frames.bitmapAt(index) : null;
          final (iw, ih) = pixels == null
              ? vectorPixelSize(vector!)
              : (pixels.width, pixels.height);
          final f = CellFit(
            iw,
            ih,
            columns: width,
            rows: height,
            cell: cell,
            fit: _fit,
            bandHeight: 6,
          );
          return (
            image: TerminalImage(
              protocol,
              encodeSixel(
                pixels == null ? rasterVector(vector!, f) : f.scale(pixels),
              ),
              pixelWidth: f.width,
              pixelHeight: f.height,
              keep: keep,
            ),
            tag: (f.columns, f.rows),
          );
        case GraphicsProtocol.kitty || GraphicsProtocol.iterm2:
          final (encoded, columns, rows) = _png(index);
          return (
            image: TerminalImage(
              protocol,
              encoded.data,
              pixelWidth: encoded.pixelWidth,
              pixelHeight: encoded.pixelHeight,
              keep: keep,
            ),
            tag: (columns, rows),
          );
        case GraphicsProtocol.none:
          throw StateError('blocks are not made for the presenter');
      }
    });
    final (columns, rows) = lease.tag! as (int, int);
    return _Drawn(
      protocol,
      width,
      height,
      columns,
      rows,
      index,
      lease: lease,
      graphics: graphics,
    );
  }

  /// Whether a still picture goes to the terminal whole: to kitty, which
  /// crops it as placed, but not Konsole, which scales coarsely and wants
  /// the box's pixels ([konsole]); to iTerm2, which does not crop, where the
  /// fit does not cut the picture; and only where the part of it shown has
  /// no more pixels than the box has ([_shownWithinBox]). A larger picture
  /// is scaled down to the box's pixels and encoded, a size at a time, so
  /// that no more is sent than the box shows; a terminal scales up on its
  /// own, and a picture is never made larger than it is.
  bool _sendsWhole(GraphicsProtocol protocol, bool konsole) =>
      _image!.vector == null &&
      switch (protocol) {
        GraphicsProtocol.kitty => !konsole,
        GraphicsProtocol.iterm2 => !_fitCrops(),
        _ => false,
      } &&
      _shownWithinBox();

  /// Whether the part of the picture the fit shows has no more pixels than
  /// the box does in either side: scaling it to the box would not shrink it.
  bool _shownWithinBox() {
    final size = _pixelSize!;
    final f = CellFit(
      size.width,
      size.height,
      columns: width,
      rows: height,
      cell: _cell,
      fit: _fit,
    );
    return f.cropWidth <= f.width && f.cropHeight <= f.height;
  }

  /// Whether the fit cuts the picture to fill the box.
  bool _fitCrops() {
    final size = _pixelSize!;
    final f = CellFit(
      size.width,
      size.height,
      columns: width,
      rows: height,
      cell: _cell,
      fit: _fit,
    );
    return f.cropWidth < size.width || f.cropHeight < size.height;
  }

  /// The picture whole ([_wholeLease]) placed in the box: the cells it
  /// takes and, for kitty, the part of it shown. Resizing computes this and
  /// nothing more; the terminal scales.
  _Drawn _drawWhole(GraphicsProtocol protocol, GraphicsCache graphics) =>
      _wholeDrawn(protocol, graphics, _wholeLease(protocol, graphics));

  _Drawn _wholeDrawn(
    GraphicsProtocol protocol,
    GraphicsCache graphics,
    CacheLease lease,
  ) {
    final image = lease.image;
    final f = CellFit(
      image.pixelWidth,
      image.pixelHeight,
      columns: width,
      rows: height,
      cell: _cell,
      fit: _fit,
    );
    final crops =
        protocol == GraphicsProtocol.kitty &&
        (f.cropWidth < image.pixelWidth || f.cropHeight < image.pixelHeight);
    return _Drawn(
      protocol,
      width,
      height,
      f.columns,
      f.rows,
      0,
      lease: lease,
      graphics: graphics,
      srcX: crops ? f.cropX : 0,
      srcY: crops ? f.cropY : 0,
      srcW: crops ? f.cropWidth : null,
      srcH: crops ? f.cropHeight : null,
    );
  }

  /// The frame [index] scaled to the box as a PNG file, for kitty or
  /// iTerm2, and the columns and rows it takes. The terminal stretches the
  /// image to its cells: the pixels short of them are transparent, so that
  /// it keeps its aspect.
  (EncodedImage, int, int) _png(int index) {
    _encodesMade++;
    final vector = _image!.vector;
    final pixels = vector == null ? _frames.bitmapAt(index) : null;
    final (iw, ih) = pixels == null
        ? vectorPixelSize(vector!)
        : (pixels.width, pixels.height);
    final cell = _cell;
    final f = CellFit(
      iw,
      ih,
      columns: width,
      rows: height,
      cell: cell,
      fit: _fit,
    );
    final padded = paddedBitmap(
      pixels == null ? rasterVector(vector!, f) : f.scale(pixels),
      f.columns * cell.width,
      f.rows * cell.height,
    );
    return (pngImage(padded), f.columns, f.rows);
  }

  /// The animation as one kitty image: its first frame, made now, and
  /// the others for the terminal to play, made in the frames after
  /// ([_makeMore]) while it plays those it has.
  _Drawn _drawPlayed() {
    final animation = _frames;
    final (first, columns, rows) = _png(0);
    final image = TerminalImage(
      GraphicsProtocol.kitty,
      first.data,
      pixelWidth: first.pixelWidth,
      pixelHeight: first.pixelHeight,
      animation: ImageAnimation.loading(
        animation.delays.first,
        loops: animation.loops,
      ),
    );
    return _Drawn(
      GraphicsProtocol.kitty,
      width,
      height,
      columns,
      rows,
      0,
      image: image,
    );
  }

  /// What the frames drawn one by one are kept for at most, encoded: the
  /// least recently shown go first, and are made again where shown again.
  /// Only blocks are: the images sent to the terminal are the presenter's
  /// cache's.
  static const int _drawnBytes = 16 << 20;

  /// The most frames of a kitty animation a paint makes ([_makeMore]): a
  /// count, so that how many a paint makes does not depend on the machine
  /// or, in a test, on the clock.
  static const _defaultFramesPerPaint = 4;

  /// How long a paint makes frames of a kitty animation for at most, a
  /// frame at least, so that the app goes on drawing while large ones are
  /// made: a ceiling over [framesPerPaint], measured in real time.
  static const _defaultMakeFor = Duration(milliseconds: 4);

  /// The most frames of a kitty animation a paint makes, one at least.
  int framesPerPaint = _defaultFramesPerPaint;

  /// The real time after which a paint makes no more frames of a kitty
  /// animation, whatever [framesPerPaint] says; a frame is made always.
  /// A test that counts the frames a paint makes sets it high.
  Duration makeFor = _defaultMakeFor;

  /// The most a kitty animation may take in the terminal, its frames
  /// decoded: kitty keeps 320 MB of images at most and drops the oldest
  /// past it. A larger one is drawn frame by frame as on other terminals.
  static const int _kittyBytes = 64 << 20;

  /// Whether the animation, its frames fitted to the box, is within
  /// [_kittyBytes] decoded.
  bool _fitsKitty() {
    final animation = _frames;
    final f = CellFit(
      animation.width,
      animation.height,
      columns: width,
      rows: height,
      cell: _cell,
      fit: _fit,
    );
    return animation.frameCount *
            f.columns *
            _cell.width *
            f.rows *
            _cell.height *
            4 <=
        _kittyBytes;
  }

  /// Makes the next frames of [image]'s animation, [framesPerPaint] at most
  /// and within [makeFor] but for one, and finishes it after the last.
  void _makeMore(TerminalImage image) {
    final animation = image.animation!;
    if (animation.complete || _muted) {
      return;
    }
    final frames = _frames;
    final clock = Stopwatch()..start();
    var made = 0;
    do {
      final i = animation.frames.length + 1;
      animation.add(_png(i).$1.data, frames.delays[i]);
      made++;
      if (i == frames.frameCount - 1) {
        animation.finish();
        return;
      }
    } while (made < framesPerPaint && clock.elapsed < makeFor);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
      ..add('source', _source)
      ..add('width', _boxWidth, defaultValue: null)
      ..add('height', _boxHeight, defaultValue: null)
      ..add('fit', _fit.name, defaultValue: ImageFit.contain.name)
      ..add(
        'alignment',
        describeAlignment(_alignment),
        defaultValue: describeAlignment(Alignment.center),
      )
      ..add('blockMode', _blockMode.name, defaultValue: BlockMode.half.name)
      ..add('forceBlocks', _forceBlocks, defaultValue: false)
      ..add('cell', '${_cell.width}×${_cell.height}');
  }
}

/// What a [RenderImage] painted last: for [protocol] in a box of
/// [boxWidth] × [boxHeight] cells, the frame [index], the [columns] × [rows]
/// it takes, a [lease] on its image in the presenter's cache ([graphics]),
/// the [image] of an animation the terminal plays, or [blocks].
final class _Drawn implements Costed {
  _Drawn(
    this.protocol,
    this.boxWidth,
    this.boxHeight,
    this.columns,
    this.rows,
    this.index, {
    this.image,
    this.lease,
    this.graphics,
    this.blocks,
    this.srcX = 0,
    this.srcY = 0,
    this.srcW,
    this.srcH,
  });

  /// The part of the image shown is [srcX], [srcY], [srcW] × [srcH] (all
  /// of it where [srcW] is null).
  final int srcX;
  final int srcY;
  final int? srcW;
  final int? srcH;

  final GraphicsProtocol protocol;
  final int boxWidth;
  final int boxHeight;
  final int columns;
  final int rows;
  final int index;
  final TerminalImage? image;
  final CacheLease? lease;
  final GraphicsCache? graphics;
  final BlockImage? blocks;

  /// What it holds, estimated in bytes: its cells (an image is the
  /// presenter's cache's).
  @override
  int get cost => blocks!.byteLength;

  @override
  bool get pinned => false;
}
