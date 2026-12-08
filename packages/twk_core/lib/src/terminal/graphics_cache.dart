/// @docImport '../presenter.dart';
library;

import '../graphics.dart';

// Examples can assume:
// import 'dart:typed_data';
// late Uint8List png;
// late Canvas canvas;

/// What a [GraphicsCache] makes an image with: the image, built over the
/// [ImageKeep] the cache gives it, and whatever its maker wants to find
/// again with it ([CacheLease.tag]).
typedef GraphicsMade = ({TerminalImage image, Object? tag});

/// Makes the image of an entry the cache has none of, over [keep].
typedef GraphicsMaker = GraphicsMade Function(ImageKeep keep);

/// The images a presenter's terminal shows or keeps, held for whoever shows
/// them again: one cache for each presenter ([Presenter.graphics]), so that
/// the clients of a server that serves several (each has a presenter) never
/// share an image, an id or an entry.
///
/// An entry is an image under a key of its maker's choice: any object
/// that is equal where the image is the same. It is held by [CacheLease]s,
/// one for each widget that shows it. Once none holds it, it stays, over the
/// terminal's [ImageKeep], for as long as the limits allow: a kitty
/// terminal keeps the image meanwhile (placed again, not sent, where it is
/// shown again), and the presenter keeps the bytes it was made of.
/// Past a limit the entries nobody holds go, the least recently used first,
/// and an entry that goes lets its [ImageKeep] go ([ImageKeep.kept] false)
/// and asks for a frame ([onLetGo]), in which the presenter deletes it from
/// the terminal.
///
/// The limits are two: [hostLimit] for what the process holds, the image's
/// data and its base64 (2.33 times the data, the buffers it is a view of
/// counted whole), and [vramLimit] for what a kitty terminal holds, the
/// pixels decoded (4 bytes each; the terminal itself drops images past
/// 320 MB).
///
/// ```dart
/// final cache = GraphicsCache(hostLimit: 8 << 20, vramLimit: 32 << 20);
/// final lease = cache.obtain(
///   'logo',
///   (keep) => (
///     image: TerminalImage(
///       GraphicsProtocol.kitty,
///       png,
///       pixelWidth: 64,
///       pixelHeight: 32,
///       keep: keep,
///     ),
///     tag: null,
///   ),
/// );
/// canvas.image(0, 0, 8, 4, lease.image);
/// lease.release(); // no more shown by this widget; the cache keeps it
/// ```
final class GraphicsCache {
  /// A cache of at most [hostLimit] bytes of host memory and [vramLimit]
  /// bytes in a kitty terminal, over those held; [onLetGo] is called when
  /// an entry is let go.
  GraphicsCache({
    this.hostLimit = defaultHostLimit,
    this.vramLimit = defaultVramLimit,
    this.onLetGo,
  });

  /// What the host holds at most, by default: 32 MiB.
  static const int defaultHostLimit = 32 << 20;

  /// What a kitty terminal holds of the images at most, by default:
  /// 128 MiB.
  static const int defaultVramLimit = 128 << 20;

  /// The most bytes the images' data takes here, base64 included, past
  /// which the entries nobody holds go.
  int hostLimit;

  /// The most bytes the images take in a kitty terminal, past which the
  /// entries nobody holds go.
  int vramLimit;

  /// Called when an entry's [ImageKeep] was let go, to ask for a frame,
  /// in which the presenter deletes the image from the terminal; null
  /// where the frame is coming anyway. Whoever runs the presenter's
  /// frames sets it.
  void Function()? onLetGo;

  // by key, the least recently used first
  final _entries = <Object, _Entry>{};
  var _host = 0;
  var _vram = 0;

  /// How many entries it holds.
  int get length => _entries.length;

  /// What the entries take of the host's memory, in bytes.
  int get hostBytes => _host;

  /// What the entries take in a kitty terminal, in bytes.
  int get vramBytes => _vram;

  /// Whether an entry under [key] is held.
  bool contains(Object key) => _entries.containsKey(key);

  /// A lease on the entry under [key], made by [make] where there is none.
  /// Past a limit the entries nobody holds are let go first, the least
  /// recently used.
  CacheLease obtain(Object key, GraphicsMaker make) {
    var e = _entries.remove(key);
    if (e == null) {
      final keep = ImageKeep();
      final made = make(keep);
      assert(
        identical(made.image.keep, keep),
        'the image of an entry is made over the keep it is given',
      );
      e = _Entry(key, made.image, made.tag, keep);
      _host += e.host;
      _vram += e.vram;
    }
    _entries[key] = e;
    e.refs++;
    e.keep.kept = true;
    _trim();
    return CacheLease._(this, e);
  }

  /// Lets go every entry nobody holds.
  void clear() {
    _trimTo(0, 0);
  }

  void _release(_Entry e) {
    e.refs--;
    if (e.refs == 0) {
      _trim();
    }
  }

  void _trim() => _trimTo(hostLimit, vramLimit);

  void _trimTo(int host, int vram) {
    if (_host <= host && _vram <= vram) {
      return;
    }
    var letGo = false;
    for (final e in _entries.values.toList()) {
      if (_host <= host && _vram <= vram) {
        break;
      }
      // an entry that takes nothing of the limit that is over frees none
      if (e.refs > 0 ||
          !((_host > host && e.host > 0) || (_vram > vram && e.vram > 0))) {
        continue;
      }
      _entries.remove(e.key);
      _host -= e.host;
      _vram -= e.vram;
      e.keep.kept = false;
      letGo = true;
    }
    if (letGo) {
      onLetGo?.call();
    }
  }
}

final class _Entry {
  _Entry(this.key, this.image, this.tag, this.keep)
    : host = _hostBytes(image),
      vram = _vramBytes(image);

  final Object key;
  final TerminalImage image;
  final Object? tag;
  final ImageKeep keep;
  final int host;
  final int vram;
  var refs = 0;

  // the data and its base64 (4 bytes for 3, and the encoder's copy: 2.33
  // times in all), of a buffer a view of which the data is whole
  static int _hostBytes(TerminalImage image) {
    var bytes = image.data.buffer.lengthInBytes;
    if (image.animation case final a?) {
      for (final f in a.frames) {
        bytes += f.buffer.lengthInBytes;
      }
    }
    return (bytes * 7) ~/ 3;
  }

  static int _vramBytes(TerminalImage image) {
    if (image.protocol != GraphicsProtocol.kitty) {
      return 0;
    }
    final frames = 1 + (image.animation?.frames.length ?? 0);
    return image.pixelWidth * image.pixelHeight * 4 * frames;
  }
}

/// A hold on an entry of a [GraphicsCache]: while it is not [release]d the
/// entry stays whatever the limits.
final class CacheLease {
  CacheLease._(this._cache, this._entry);

  final GraphicsCache _cache;
  final _Entry _entry;
  var _released = false;

  /// The image the entry holds.
  TerminalImage get image => _entry.image;

  /// What its maker gave with it (`GraphicsMade.tag`).
  Object? get tag => _entry.tag;

  /// The key the entry is under.
  Object get key => _entry.key;

  /// Whether this lease was given back.
  bool get released => _released;

  /// Gives the hold back, once: the entry stays under the limits, held by
  /// whoever else holds it or by nobody, and goes when the limits ask.
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _cache._release(_entry);
  }
}
