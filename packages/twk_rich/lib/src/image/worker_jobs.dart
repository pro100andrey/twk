import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show KittyFormat;

import 'animated.dart';
import 'bitmap.dart';
import 'blocks.dart';
import 'image_file.dart';
import 'jpeg.dart';
import 'protocols.dart';
import 'scale.dart';
import 'sixel.dart';
import 'vector_fit.dart';
import 'vector_picture.dart';
import 'worker_pool.dart';

// The tasks the image widget gives an `ImageWorkerPool`: each takes and
// gives what an isolate's port carries (records, lists, numbers, packed
// bytes), and what it makes it makes from a picture it decodes itself, so
// that the pixels are not sent.

/// What a task decodes: the file's bytes or, for a picture that is only
/// pixels, those, both packed (`packBytes`); `id` tells the picture apart,
/// so that a worker that decoded it keeps it for the next job; `index` is
/// the frame of an animation the task is made of.
typedef PoolSource = ({
  int id,
  int index,
  Object? file,
  Object? pixels,
  int pixelWidth,
  int pixelHeight,
  Object? vector,
});

/// The box the picture is fitted to: cells of `cellWidth` × `cellHeight`
/// pixels, `columns` × `rows` of them, `fit` the index of an `ImageFit`.
typedef PoolBox = ({
  int columns,
  int rows,
  int cellWidth,
  int cellHeight,
  int fit,
});

/// A source for the frame [index] of `file` (or, where it is null, for
/// [bitmap], or for the picture [vector] made as `VectorPicture.toTransfer`
/// has it), told apart by [id].
PoolSource makePoolSource(
  int id,
  Uint8List? file,
  Bitmap? bitmap, [
  int index = 0,
  Object? vector,
]) => (
  id: id,
  index: index,
  file: file == null ? null : packBytes(file),
  pixels: bitmap == null ? null : packBytes(bitmap.pixels),
  pixelWidth: bitmap?.width ?? 0,
  pixelHeight: bitmap?.height ?? 0,
  vector: vector,
);

/// The box `columns` × [rows] of [cell] pixels with [fit].
PoolBox makePoolBox(int columns, int rows, CellSize cell, ImageFit fit) => (
  columns: columns,
  rows: rows,
  cellWidth: cell.width,
  cellHeight: cell.height,
  fit: fit.index,
);

CellSize _cell(PoolBox b) => CellSize(b.cellWidth, b.cellHeight);

// the pictures a worker decoded, the least recently used first, each as
// the frames it composes as they are asked for; kept in a worker only (an
// inline pool decodes each time and holds nothing)
final _decoded = <int, AnimatedImage>{};
const _decodedKept = 2;

// the pictures a worker made from a vector's commands, as [_decoded]
final _vectors = <int, VectorPicture>{};

VectorPicture _vectorOf(PoolSource s) {
  final kept = _vectors.remove(s.id);
  final picture = kept ?? VectorPicture.fromTransfer(s.vector!);
  if (inWorker) {
    _vectors[s.id] = picture;
    while (_vectors.length > _decodedKept) {
      _vectors.remove(_vectors.keys.first);
    }
  }
  return picture;
}

AnimatedImage _tableOf(PoolSource s) {
  if (s.vector != null) {
    final picture = _vectorOf(s);
    final (width, height) = vectorPixelSize(picture);
    return AnimatedImage([
      ImageFrame(picture.render(width, height), Duration.zero),
    ]);
  }
  final kept = _decoded.remove(s.id);
  if (kept != null) {
    _decoded[s.id] = kept;
    return kept;
  }
  final AnimatedImage table;
  if (s.file case final packed?) {
    final file = unpackBytes(packed);
    // the chroma of a JPEG is interpolated here: the cost is the worker's
    table = ImageFormat.of(file) == ImageFormat.jpeg
        ? AnimatedImage([
            ImageFrame(decodeJpeg(file, smooth: true), Duration.zero),
          ])
        : decodeAnimation(file);
  } else {
    table = AnimatedImage([
      ImageFrame(
        Bitmap.fromRgba(s.pixelWidth, s.pixelHeight, unpackBytes(s.pixels!)),
        Duration.zero,
      ),
    ]);
  }
  if (inWorker) {
    _decoded[s.id] = table;
    while (_decoded.length > _decodedKept) {
      _decoded.remove(_decoded.keys.first);
    }
  }
  return table;
}

Bitmap _bitmapOf(PoolSource s) => _tableOf(s).bitmapAt(s.index);

/// What the widget needs of an animation before a frame of it is made: its
/// canvas, each frame's delay in microseconds and how many times it plays.
typedef PoolTimeline = ({
  int width,
  int height,
  List<int> delays,
  int loops,
});

/// The timeline of the picture: no frame is sent, and the worker keeps what
/// it decoded for the frames that are asked for after.
PoolTimeline timelineTask(PoolSource source) {
  final t = _tableOf(source);
  return (
    width: t.width,
    height: t.height,
    delays: [for (final d in t.delays) d.inMicroseconds],
    loops: t.loops,
  );
}

/// The [AnimatedImage] of [t] with no pixels: what indexes the frames at a
/// time. Its frames are not made here.
AnimatedImage timelineOfPool(PoolTimeline t) => AnimatedImage.composed(
  width: t.width,
  height: t.height,
  delays: [for (final d in t.delays) Duration(microseconds: d)],
  compose: () => throw StateError('A timeline has no pixels'),
  rewind: () {},
  loops: t.loops,
  windowBytes: 1,
);

/// The picture as blocks of mode `BlockMode.values[mode]` in the box.
BlockImage blocksTask(({PoolSource source, PoolBox box, int mode}) a) =>
    a.source.vector != null
    ? BlockImage.vector(
        _vectorOf(a.source),
        columns: a.box.columns,
        rows: a.box.rows,
        cell: _cell(a.box),
        fit: ImageFit.values[a.box.fit],
        mode: BlockMode.values[a.mode],
      )
    : BlockImage(
        _bitmapOf(a.source),
        columns: a.box.columns,
        rows: a.box.rows,
        cell: _cell(a.box),
        fit: ImageFit.values[a.box.fit],
        mode: BlockMode.values[a.mode],
      );

/// What `scaledTask` and `wholeTask` make: an encoded image whose `data` is
/// packed, and the cells it takes.
typedef PoolEncoded = ({
  Object data,
  int pixelWidth,
  int pixelHeight,
  int columns,
  int rows,
  int kittyFormat,
});

PoolEncoded _encoded(EncodedImage e, int columns, int rows) => (
  data: packBytes(e.data),
  pixelWidth: e.pixelWidth,
  pixelHeight: e.pixelHeight,
  columns: columns,
  rows: rows,
  kittyFormat: e.kittyFormat.index,
);

/// The picture scaled to the box and encoded: sixel where `sixel`, else a
/// PNG padded to the cells it takes (for kitty or iTerm2).
PoolEncoded scaledTask(({PoolSource source, PoolBox box, bool sixel}) a) {
  final vector = a.source.vector == null ? null : _vectorOf(a.source);
  final pixels = vector == null ? _bitmapOf(a.source) : null;
  final (iw, ih) = pixels == null
      ? vectorPixelSize(vector!)
      : (pixels.width, pixels.height);
  final box = a.box;
  final cell = _cell(box);
  final f = CellFit(
    iw,
    ih,
    columns: box.columns,
    rows: box.rows,
    cell: cell,
    fit: ImageFit.values[box.fit],
    bandHeight: a.sixel ? 6 : 1,
  );
  // a vector picture is drawn at the size it is shown at, not scaled
  final scaled = pixels == null ? rasterVector(vector!, f) : f.scale(pixels);
  if (a.sixel) {
    return _encoded(
      EncodedImage(
        encodeSixel(scaled),
        pixelWidth: f.width,
        pixelHeight: f.height,
      ),
      f.columns,
      f.rows,
    );
  }
  final padded = paddedBitmap(
    scaled,
    f.columns * cell.width,
    f.rows * cell.height,
  );
  return _encoded(pngImage(padded), f.columns, f.rows);
}

/// What `framesTask` makes: the PNG files of the frames, packed, the size
/// of each and the cells they take.
typedef PoolFrames = ({
  List<Object> data,
  int pixelWidth,
  int pixelHeight,
  int columns,
  int rows,
});

/// The frames `from` up to `from + count` (as many as the animation has) of
/// the picture, each fitted to the box as a PNG padded to the cells it
/// takes: what a kitty animation is made of, a few at a time.
PoolFrames framesTask(
  ({PoolSource source, PoolBox box, int from, int count}) a,
) {
  final table = _tableOf(a.source);
  final box = a.box;
  final cell = _cell(box);
  final end = a.from + a.count < table.frameCount
      ? a.from + a.count
      : table.frameCount;
  final data = <Object>[];
  var pixelWidth = 0;
  var pixelHeight = 0;
  var columns = 0;
  var rows = 0;
  for (var i = a.from; i < end; i++) {
    final pixels = table.bitmapAt(i);
    final f = CellFit(
      pixels.width,
      pixels.height,
      columns: box.columns,
      rows: box.rows,
      cell: cell,
      fit: ImageFit.values[box.fit],
    );
    final png = pngImage(
      paddedBitmap(
        f.scale(pixels),
        f.columns * cell.width,
        f.rows * cell.height,
      ),
    );
    data.add(packBytes(png.data));
    pixelWidth = png.pixelWidth;
    pixelHeight = png.pixelHeight;
    columns = f.columns;
    rows = f.rows;
  }
  return (
    data: data,
    pixelWidth: pixelWidth,
    pixelHeight: pixelHeight,
    columns: columns,
    rows: rows,
  );
}

/// The picture's pixels as a whole for kitty (raw, deflated) where
/// `kitty`, else as a PNG: what a terminal that scales it itself is given
/// where the file is not one it takes as it is.
PoolEncoded wholeTask(({PoolSource source, bool kitty}) a) {
  final pixels = _bitmapOf(a.source);
  return _encoded(
    a.kitty ? kittyPixelsImage(pixels) : pngImage(pixels),
    0,
    0,
  );
}

/// [image] at the top left of [width] × [height] pixels, transparent where
/// it does not reach; [image] itself where it is of that size.
Bitmap paddedBitmap(Bitmap image, int width, int height) {
  if (image.width == width && image.height == height) {
    return image;
  }
  final out = Bitmap(width, height);
  final row = image.width * 4;
  for (var y = 0; y < image.height && y < height; y++) {
    out.pixels.setRange(
      y * width * 4,
      y * width * 4 + row,
      image.pixels,
      y * row,
    );
  }
  return out;
}

/// The [EncodedImage] of [r].
EncodedImage encodedOf(PoolEncoded r) => EncodedImage(
  unpackBytes(r.data),
  pixelWidth: r.pixelWidth,
  pixelHeight: r.pixelHeight,
  kittyFormat: KittyFormat.values[r.kittyFormat],
);
