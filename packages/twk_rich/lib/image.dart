/// Images for the terminal: PNG, JPEG, GIF, APNG and WebP (lossless and
/// lossy) files decoded to a `Bitmap` (frames, for an animation), scaled to a
/// box of cells (`CellFit`), and encoded for a graphics protocol (`kittyImage`,
/// `iterm2Image`, `sixelImage`) or drawn with block characters where there
/// is none (`BlockImage`); the `Image` widget shows one in an app, with the
/// terminal's protocol or in blocks.
///
/// A library of its own, which `package:twk_rich/twk_rich.dart` does not
/// export: an app that shows no image compiles none of it. Its JPEG decoder
/// is derived in part from the Independent JPEG Group's libjpeg and from
/// jpgjs (pdf.js, package:image), whose licences the package's NOTICE and
/// README.ijg carry for an executable that imports this library.
library;

export 'src/image/animated.dart' show AnimatedImage, ImageFrame;
export 'src/image/bitmap.dart';
export 'src/image/blocks.dart';
export 'src/image/cache.dart'
    show DecodedImage, ImageCacheScope, ImageDecodeCache, ImageFrames;
export 'src/image/gif.dart';
export 'src/image/image_file.dart';
export 'src/image/jpeg.dart';
export 'src/image/png.dart';
export 'src/image/protocols.dart';
export 'src/image/scale.dart';
export 'src/image/sixel.dart';
export 'src/image/vector_paint.dart';
export 'src/image/vector_path.dart';
export 'src/image/vector_picture.dart';
export 'src/image/webp.dart' show decodeWebp, decodeWebpAlpha, isWebp, webpSize;
export 'src/image/widget.dart';
export 'src/image/worker_pool.dart'
    show
        ImageWorkerPool,
        PoolJob,
        WorkerError,
        WorkerTimers,
        packBytes,
        unpackBytes;
