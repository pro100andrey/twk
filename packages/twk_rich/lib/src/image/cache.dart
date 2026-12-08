/// @docImport 'widget.dart';
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:twk/twk.dart';

import 'animated.dart';
import 'bitmap.dart';
import 'files_io.dart' if (dart.library.js_interop) 'files_web.dart';
import 'gif_size.dart';
import 'hash.dart';
import 'image_file.dart';
import 'vector_fit.dart';
import 'vector_picture.dart';
import 'webp.dart' show webpHasFrames;
import 'worker_jobs.dart';
import 'worker_pool.dart';

// Examples can assume:
// import 'dart:io';
// import 'package:twk/twk.dart';
// late Widget child;

/// What images decoded are kept in, shared by the widgets that show them: a
/// file's bytes, its size, its pixels or its frames, each decoded once
/// however many widgets show it, and kept (the least recently used going
/// first) within [limit] bytes.
///
/// It is an object of its own, passed explicitly, to an `Image` or to a
/// subtree with [ImageCacheScope]: there is no cache of the process. An
/// app that serves several clients (one `AppBinding` each) gives each its
/// own, so that none of them reads what another showed. An `Image` without
/// one has a cache of its own that nothing else shares.
///
/// The images in it are the source's own, not what the terminal is sent: a
/// box, a protocol and a fit make different images from the same one, and
/// those are the presenter's to keep (`Presenter.graphics`).
///
/// An image is told by what it is: the file's bytes' 64-bit hash (all of
/// them, the same bytes under another object being the same image), a
/// file's real path with its size and time of change (changed, it is read
/// again), a bitmap's identity.
///
/// ```dart
/// final cache = ImageDecodeCache(limit: 16 << 20);
/// final app = ImageCacheScope(cache: cache, child: child);
/// ```
final class ImageDecodeCache {
  /// A cache of at most [limit] bytes, more only for the image just used
  /// when it alone is larger.
  ///
  /// Given a [pool], the widgets that show its pictures decode, scale and
  /// encode them on its isolates, not on the one the app draws on; the cache
  /// owns it from then on and [dispose]s it with itself.
  ImageDecodeCache({this.limit = defaultLimit, this.pool});

  /// What it holds at most, by default: 64 MiB.
  static const int defaultLimit = 64 << 20;

  /// The most bytes it holds, but for the image just used.
  final int limit;

  /// The isolates the pictures are decoded and made on; null, the default,
  /// for the isolate that paints them. Owned: [dispose] ends it.
  final ImageWorkerPool? pool;

  var _ids = 0;
  var _disposed = false;
  var _decodes = 0;

  /// Whether [dispose] was called.
  bool get disposed => _disposed;

  /// How many times a file was decoded, and a frame composed, on the
  /// isolate that uses the cache (the one that draws), by its images'
  /// [DecodedImage.frames]: what the pool's workers do is not counted, so
  /// that a test, or an app, can tell what still runs where it should
  /// not.
  int get decodes => _decodes;

  // the least recently used first
  final _entries = <Object, DecodedImage>{};
  final _reading = <String, Future<DecodedImage>>{};
  // the key of the bytes of each file, so that the same buffer is hashed
  // once
  final _hashes = Expando<Object>('image content hash');
  var _bytes = 0;

  /// How many images it holds.
  int get length => _entries.length;

  /// What they take, in bytes.
  int get bytes => _bytes;

  /// The image of the file [bytes]: the one held where the same bytes were
  /// shown before, else new (its size and pixels are read when asked for).
  DecodedImage bytesImage(Uint8List bytes) {
    final key = _hashes[bytes] ??= (xxHash64(bytes), bytes.length);
    return _take(key) ?? _add(DecodedImage._(key, bytes, null));
  }

  /// The image of [bitmap], held by identity.
  DecodedImage bitmapImage(Bitmap bitmap) {
    final key = _BitmapKey(bitmap);
    return _take(key) ?? _add(DecodedImage._(key, null, bitmap));
  }

  /// The image of [renderer], held by identity: a picture drawn for each
  /// box it is shown in.
  DecodedImage vectorImage(VectorRenderer renderer) {
    final key = _VectorKey(renderer);
    return _take(key) ?? _add(DecodedImage._(key, null, null, renderer));
  }

  /// The image of the file at [path], read without blocking where the cache
  /// holds none of it as it is (the same real path, size and time of
  /// change). A read of a path in progress is shared.
  ///
  /// Fails as the read does, with a `FileSystemException` where it can't
  /// be.
  Future<DecodedImage> fileImage(String path) {
    final pending = _reading[path];
    if (pending != null) {
      return pending;
    }
    final read = _read(path).whenComplete(() {
      // a block: a future given back would be waited for, which is this
      // ignore: discarded_futures, the entry's own future, not waited for
      _reading.remove(path);
    });
    _reading[path] = read;
    return read;
  }

  Future<DecodedImage> _read(String path) async {
    final stat = await statImageFile(path);
    final key = (stat.path, stat.size, stat.modified);
    if (_take(key) case final hit?) {
      return hit;
    }
    final bytes = await readImageFile(path);
    return _take(key) ?? _add(DecodedImage._(key, bytes, null));
  }

  /// Lets go every image and ends the [pool], if there is one: the isolates
  /// are gone when the returned future completes. The cache holds nothing
  /// after, and can be disposed again. A job of the pool still to run is
  /// dropped, and a widget that asked for it paints what it has.
  Future<void> dispose() {
    _disposed = true;
    clear();
    return pool?.dispose() ?? Future<void>.value();
  }

  /// Lets go every image.
  void clear() {
    for (final e in _entries.values) {
      e._cache = null;
    }
    _entries.clear();
    _bytes = 0;
  }

  DecodedImage? _take(Object key) {
    final e = _entries.remove(key);
    if (e != null) {
      _entries[key] = e;
    }
    return e;
  }

  DecodedImage _add(DecodedImage e) {
    e
      .._cache = this
      .._id = ++_ids;
    _entries[e.key] = e;
    e._counted = e.cost;
    _bytes += e._counted;
    _trim(e);
    return e;
  }

  // [e] now takes what it does
  void _reweigh(DecodedImage e) {
    _bytes += e.cost - e._counted;
    e._counted = e.cost;
    _trim(e);
  }

  void _trim(DecodedImage keep) {
    if (_bytes <= limit) {
      return;
    }
    for (final e in _entries.values.toList()) {
      if (_bytes <= limit) {
        break;
      }
      if (identical(e, keep)) {
        continue;
      }
      _entries.remove(e.key);
      _bytes -= e._counted;
      e._cache = null;
    }
  }
}

final class _VectorKey {
  _VectorKey(this.renderer);

  final VectorRenderer renderer;

  @override
  bool operator ==(Object other) =>
      other is _VectorKey && identical(other.renderer, renderer);

  @override
  int get hashCode => identityHashCode(renderer);
}

final class _BitmapKey {
  _BitmapKey(this.bitmap);

  final Bitmap bitmap;

  @override
  bool operator ==(Object other) =>
      other is _BitmapKey && identical(other.bitmap, bitmap);

  @override
  int get hashCode => identityHashCode(bitmap);
}

/// A picture as an [ImageDecodeCache] holds it: the bytes of its file (none
/// for a bitmap), its size, whether it plays, and its frames as they are
/// reached. Nothing in it changes as a widget shows it: each widget reads
/// the frames through an [ImageFrames] of its own ([frames]).
final class DecodedImage {
  DecodedImage._(this.key, this.file, this._bitmap, [this.vector]);

  /// What the cache knows it by.
  final Object key;

  /// The bytes of its file; null for a bitmap.
  final Uint8List? file;
  final Bitmap? _bitmap;

  /// What a picture that is drawn at the size it is shown at is made by;
  /// null for any other.
  final VectorRenderer? vector;

  /// Whether the pool's workers can make it: any picture but one that a
  /// renderer of the app's own makes.
  bool get isPoolable => vector == null || vector is VectorPicture;

  Object? _transfer;

  ImageDecodeCache? _cache;
  var _counted = 0;
  var _id = 0;

  // what the widgets that decode on the pool know of an animation before a
  // frame of it is made: its delays and loops (a timeline, no pixels)
  AnimatedImage? _timeline;

  ({int width, int height})? _size;
  AnimatedImage? _table;
  var _shared = 0;
  // the frames composed, the least recently used first, for every reader
  final _composed = <int, Bitmap>{};
  bool? _isAnimated;

  /// The format of its file; null for a bitmap, or a file of none known.
  ImageFormat? get format => file == null ? null : ImageFormat.of(file!);

  /// The EXIF orientation of its file (1 for what has none or is no JPEG).
  int get orientation => file == null ? 1 : imageOrientation(file!);

  /// Its width and height in pixels, as the header says; the cost of the
  /// pixels is paid only for what the frames are asked of.
  ///
  /// Throws a [FormatException] for a file whose header it can't read.
  ({int width, int height}) get size => _size ??= switch ((_bitmap, vector)) {
    (final b?, _) => (width: b.width, height: b.height),
    (_, final v?) => () {
      final (width, height) = vectorPixelSize(v);
      return (width: width, height: height);
    }(),
    _ => imageSize(file!),
  };

  /// What it takes: its file and the frames kept.
  int get cost {
    final table = _table;
    return (file?.length ?? 0) +
        switch (_bitmap) {
          final b? => b.pixels.length,
          _ when table != null && table.windowBytes == 0 =>
            table.frameCount * table.width * table.height * 4,
          _ => _shared,
        };
  }

  AnimatedImage get _frameTable {
    var table = _table;
    if (table == null) {
      table = _table = switch (_bitmap) {
        final b? => AnimatedImage([ImageFrame(b, Duration.zero)]),
        _ when vector != null => AnimatedImage([
          // the picture at its own size, for what has no box to be made for
          ImageFrame(
            vector!.render(size.width, size.height),
            Duration.zero,
          ),
        ]),
        _ => _decodeHere(),
      };
      _cache?._reweigh(this);
    }
    return table;
  }

  AnimatedImage _decodeHere({int? windowBytes}) {
    _cache?._decodes++;
    return windowBytes == null
        ? decodeAnimation(file!)
        : decodeAnimation(file!, windowBytes: windowBytes);
  }

  /// Whether it has more than one frame, told as cheaply as the format
  /// allows: a still PNG or JPEG file is not decoded for it, a GIF or WebP
  /// file's headers are read, not its pixels.
  bool get isAnimated => _isAnimated ??= switch (file) {
    null => false,
    final f => switch (ImageFormat.of(f)) {
      ImageFormat.jpeg => false,
      ImageFormat.png => isApng(f) && _frameTable.isAnimated,
      ImageFormat.gif => gifHasFrames(f, 2),
      ImageFormat.webp => webpHasFrames(f, 2),
      null => _frameTable.isAnimated,
    },
  };

  /// A reader of its frames, from the first, of its own: another widget
  /// showing the same picture moves it not at all.
  ///
  /// Throws a [FormatException] where the file does not decode.
  ImageFrames frames() => ImageFrames._(this, _frameTable);

  Bitmap? _sharedAt(int index) {
    final b = _composed.remove(index);
    if (b != null) {
      _composed[index] = b;
    }
    return b;
  }

  void _share(int index, Bitmap bitmap) {
    final table = _table!;
    if (_composed.remove(index) case final old?) {
      _shared -= old.pixels.length;
    }
    _composed[index] = bitmap;
    _shared += bitmap.pixels.length;
    while (_composed.length > 1 && _shared > table.windowBytes) {
      final oldest = _composed.keys.first;
      _shared -= _composed.remove(oldest)!.pixels.length;
    }
    _cache?._reweigh(this);
  }

  @override
  String toString() => 'DecodedImage($key)';
}

/// One reader of a [DecodedImage]'s frames: what [AnimatedImage] is for a
/// picture of one widget, but for the composing of the frames, which the
/// readers of a picture share as far as they have gone: a frame one
/// composed, another gets from the picture, and the one that stands at the
/// start of the file need not go over the frames the other went past.
///
/// A frame composed on the way is decoded from the file once for as many
/// readers as show it at once, which makes two widgets on one animation
/// cost one decode of each frame, where one [AnimatedImage] read by two
/// widgets in turn composed from the first again at each of their turns.
final class ImageFrames {
  ImageFrames._(this._image, this._table);

  final DecodedImage _image;
  final AnimatedImage _table;

  // composes the frames in order for this reader alone, and keeps one
  AnimatedImage? _own;

  var _composed = 0;
  // the frame the own composing composes next
  var _ownNext = 0;

  /// How many frames this reader composed itself, not got shared.
  int get composed => _composed;

  /// The canvas's width in pixels.
  int get width => _table.width;

  /// The canvas's height in pixels.
  int get height => _table.height;

  /// How many frames it has.
  int get frameCount => _table.frameCount;

  /// Whether it has more than one frame.
  bool get isAnimated => _table.isAnimated;

  /// How long each frame shows, by its index.
  List<Duration> get delays => _table.delays;

  /// How many times the frames play; 0 for ever.
  int get loops => _table.loops;

  /// The index of the frame showing [elapsed] after the start
  /// ([AnimatedImage.indexAt]).
  int indexAt(Duration elapsed) => _table.indexAt(elapsed);

  /// When the frame after the one showing at [elapsed] starts
  /// ([AnimatedImage.nextChangeAfter]).
  Duration? nextChangeAfter(Duration elapsed) =>
      _table.nextChangeAfter(elapsed);

  /// The canvas at frame [index]: the one the picture has composed, else
  /// composed now by this reader from the frame it stands at. The bitmap is
  /// not changed by anything after.
  ///
  /// Throws a [FormatException] where the file's data for a frame, or one
  /// it is composed on, does not decode.
  Bitmap bitmapAt(int index) {
    if (_table.windowBytes == 0) {
      return _table.bitmapAt(index); // all in memory
    }
    if (_image._sharedAt(index) case final shared?) {
      return shared;
    }
    final own = _own ??= _image._decodeHere(windowBytes: 0);
    // from where the own composing stands, or from the first where it
    // must go back; every frame on the way is the picture's for the others
    final from = index >= _ownNext
        ? _ownNext
        : index == _ownNext - 1
        ? index
        : 0;
    final before = own.composedFrames;
    late Bitmap bitmap;
    for (var i = from; i <= index; i++) {
      bitmap = own.bitmapAt(i);
      _image._share(i, bitmap);
    }
    _ownNext = index + 1;
    _composed += own.composedFrames - before;
    _image._cache?._decodes += own.composedFrames - before;
    return bitmap;
  }
}

/// Gives the [ImageDecodeCache] to the images below it, in place of the
/// one each has of its own.
///
/// Two lists showing the same pictures, one cache for both:
///
/// ```dart
/// final cache = ImageDecodeCache();
/// final app = ImageCacheScope(
///   cache: cache,
///   child: Column(
///     children: [
///       Image.file('photo.jpg', width: 20),
///       Image.file('photo.jpg', width: 10),
///     ],
///   ),
/// );
/// ```
final class ImageCacheScope extends StatefulWidget {
  /// Gives [cache] to [child] and what is below it. The scope does not
  /// own it, unless [disposeCache]: whoever made it keeps it as long as
  /// it is wanted.
  const ImageCacheScope({
    required this.cache,
    required this.child,
    this.disposeCache = false,
    super.key,
  });

  /// The cache the images below take their pictures from.
  final ImageDecodeCache cache;

  /// What the cache is given to.
  final Widget child;

  /// Whether the scope [ImageDecodeCache.dispose]s the cache (and so its
  /// worker pool's isolates) when it leaves the tree, as it would when the
  /// app that holds it ends.
  final bool disposeCache;

  /// The cache of the scope [context] is in; null where it is in none.
  static ImageDecodeCache? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CacheScope>()?.cache;

  @override
  State<ImageCacheScope> createState() => _ImageCacheScopeState();
}

final class _ImageCacheScopeState extends State<ImageCacheScope> {
  @override
  void initState() {
    super.initState();
    _wire(widget.cache);
  }

  // the pool's idle timer is the app's clock, where the pool has no other
  void _wire(ImageDecodeCache cache) {
    final pool = cache.pool;
    if (pool != null && pool.startTimer == null) {
      pool.startTimer = AppBinding.maybeOf(context)?.startTimer;
    }
  }

  @override
  void didUpdateWidget(ImageCacheScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cache, widget.cache)) {
      if (oldWidget.disposeCache) {
        unawaited(oldWidget.cache.dispose());
      }
      _wire(widget.cache);
    }
  }

  @override
  void dispose() {
    if (widget.disposeCache) {
      unawaited(widget.cache.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _CacheScope(cache: widget.cache, child: widget.child);
}

final class _CacheScope extends InheritedWidget {
  const _CacheScope({required this.cache, required super.child});

  final ImageDecodeCache cache;

  @override
  bool updateShouldNotify(_CacheScope oldWidget) =>
      !identical(cache, oldWidget.cache);
}

/// What a worker of [image]'s cache's pool decodes it from, told apart by
/// its number, for the frame [index]. For the widgets, not the apps.
PoolSource poolSourceOf(DecodedImage image, [int index = 0]) => makePoolSource(
  image._id,
  image.file,
  image._bitmap,
  index,
  switch (image.vector) {
    final VectorPicture p => image._transfer ??= p.toTransfer(),
    _ => null,
  },
);

/// The worker that has most likely decoded [image]: one picture, one worker.
int poolAffinityOf(DecodedImage image) => image._id;

/// The timeline a pool job gave for [image]: its delays and loops with no
/// pixels; null before it did.
AnimatedImage? timelineOf(DecodedImage image) => image._timeline;

/// Records the [timeline] of [image], for every widget that shows it.
void setTimelineOf(DecodedImage image, AnimatedImage timeline) {
  image._timeline = timeline;
}
