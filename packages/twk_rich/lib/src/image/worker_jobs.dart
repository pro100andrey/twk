import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show KittyFormat;

import 'bitmap.dart';
import 'blocks.dart';
import 'image_file.dart';
import 'protocols.dart';
import 'scale.dart';
import 'sixel.dart';
import 'worker_pool.dart';

// The tasks the image widget gives an `ImageWorkerPool`: each takes and
// gives what an isolate's port carries (records, lists, numbers, packed
// bytes), and what it makes it makes from a picture it decodes itself, so
// that the pixels are not sent.

/// What a task decodes: the file's bytes or, for a picture that is only
/// pixels, those, both packed (`packBytes`); `id` tells the picture apart,
/// so that a worker that decoded it keeps it for the next job.
typedef PoolSource = ({
  int id,
  Object? file,
  Object? pixels,
  int pixelWidth,
  int pixelHeight,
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

/// A source for `file` (or, where it is null, for [bitmap]), told apart by
/// [id].
PoolSource makePoolSource(int id, Uint8List? file, Bitmap? bitmap) => (
  id: id,
  file: file == null ? null : packBytes(file),
  pixels: bitmap == null ? null : packBytes(bitmap.pixels),
  pixelWidth: bitmap?.width ?? 0,
  pixelHeight: bitmap?.height ?? 0,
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

// the pictures a worker decoded, the least recently used first; kept in a
// worker only (an inline pool decodes each time and holds nothing)
final _decoded = <int, Bitmap>{};
const _decodedKept = 2;

Bitmap _bitmapOf(PoolSource s) {
  final kept = _decoded.remove(s.id);
  if (kept != null) {
    _decoded[s.id] = kept;
    return kept;
  }
  final Bitmap bitmap;
  if (s.file case final file?) {
    bitmap = decodeAnimation(unpackBytes(file)).bitmapAt(0);
  } else {
    bitmap = Bitmap.fromRgba(
      s.pixelWidth,
      s.pixelHeight,
      unpackBytes(s.pixels!),
    );
  }
  if (inWorker) {
    _decoded[s.id] = bitmap;
    while (_decoded.length > _decodedKept) {
      _decoded.remove(_decoded.keys.first);
    }
  }
  return bitmap;
}

/// The picture as blocks of mode `BlockMode.values[mode]` in the box.
BlockImage blocksTask(({PoolSource source, PoolBox box, int mode}) a) =>
    BlockImage(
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
  final pixels = _bitmapOf(a.source);
  final box = a.box;
  final cell = _cell(box);
  final f = CellFit(
    pixels.width,
    pixels.height,
    columns: box.columns,
    rows: box.rows,
    cell: cell,
    fit: ImageFit.values[box.fit],
    bandHeight: a.sixel ? 6 : 1,
  );
  if (a.sixel) {
    return _encoded(
      EncodedImage(
        encodeSixel(f.scale(pixels)),
        pixelWidth: f.width,
        pixelHeight: f.height,
      ),
      f.columns,
      f.rows,
    );
  }
  final padded = paddedBitmap(
    f.scale(pixels),
    f.columns * cell.width,
    f.rows * cell.height,
  );
  return _encoded(pngImage(padded), f.columns, f.rows);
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
