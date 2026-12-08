# Images: `package:twk_rich/image.dart`

Images for apps on twk_core and twk, in a library of their own that
`package:twk_rich/twk_rich.dart` does not export, so that an app which shows
no image compiles none of it, nor carries the licences the
[README](../README.md#license) names: PNG, JPEG, GIF and WebP
files decoded, scaled to a box of cells, and encoded for the terminal's
graphics protocol — PNG for kitty and iTerm2, sixel — or drawn with block
characters in colored cells where there is none; the `Image` widget shows one
in an app. The decoders and encoders use nothing but the Dart SDK (dart:io's
zlib inflates and deflates PNG on the VM; on the web, which has no dart:io, an
inflater of the package's own, and stored deflate blocks, so that a PNG
decodes in a browser too, where `Image.memory` takes the bytes and
`Image.file` throws); the widget depends on twk_core and twk, and its tests on
twk_test, as the rest of twk_rich does. The core places what it encodes: its
`TerminalImage` takes an `EncodedImage`'s `data`, `pixelWidth` and
`pixelHeight` for the protocol it was encoded for. An animated GIF or APNG
plays in the `Image` widget on the app's clock, each frame drawn as a still
image is; where the terminal plays kitty's animations itself
(`TerminalCaps.kittyAnimation`, kitty) the frames go to it once, as one
`TerminalImage` with an `ImageAnimation`, and it steps them on its own clock,
which a test's fake clock does not move: the first frame at once, the others
made in the frames after, 4 ms of each, while it plays those it has (its
loading mode); one past 64 MB decoded is drawn frame by frame. A `TickerMode` that is off stands an
animation on the frame it shows.

`lib/image.dart` exports one library per part, `lib/src/image/<part>.dart`;
its tests are in `test/image/`, its examples in `example/image/`.

## `bitmap`

`Bitmap(width, height)`, 8-bit RGBA pixels row by row, alpha not premultiplied
(`pixels`; `pixel(x, y)` and `setPixel` as `0xAARRGGBB`; `isOpaque`);
`Bitmap.fromRgba` over bytes of one's own

## `png`

`decodePng(bytes)`: every color type at every bit depth PNG allows (grey 1,
2, 4, 8 and 16 bits, RGB 8 and 16, palette 1 to 8, grey and RGB with alpha 8
and 16), interlaced (Adam7) or not, with a tRNS chunk's transparency (alpha
for palette entries, a grey or RGB color key compared at the full depth); a
16-bit sample keeps its high byte. Gamma and color space chunks (gAMA, cHRM,
sRGB, iCCP) are ignored, the samples taken as they are, and so are the other
ancillary chunks: an APNG decodes to its default image. `decodeApng(bytes)`
reads an APNG's frames, composed on the canvas by each frame's dispose
(none, background, previous) and blend (source, over) operations, a default
image that no `fcTL` precedes being no frame. Each chunk's CRC is
checked; an unknown critical chunk, a file cut short or one that is not a PNG
is a `FormatException`. `encodePng(image, level: 1)`: 8-bit RGB where the
image is opaque, else RGBA, each row filtered with the filter whose bytes sum
the least (libpng's choice), deflated at zlib `level`, by default 1, the
fastest, since a terminal decodes the file at once. `isPng(bytes)`

## `gif`

`decodeGif(bytes)`: GIF87a and GIF89a, each frame composed on the logical
screen as its disposal method says (leave, background to transparent,
previous), a transparent index leaving what is under it, interlaced frames
and local colour tables read, the delay of each (one of 10 ms or less shows
for 100 ms, as browsers show it) and the plays of a NETSCAPE2.0 extension. A
file cut short after its first frame has the frames before the cut. `isGif(bytes)`

## `animated`

`AnimatedImage` of a GIF or APNG (one frame for a still image): `frameCount`,
`delays`, `loops` (the plays, 0 for ever), `duration` of one play,
`indexAt(elapsed)` and `nextChangeAfter` read from the delays alone. The
pictures are composed as they are reached: `bitmapAt(i)` is the whole canvas
at frame i, composed on the frames before it, in order, and only the last
`windowBytes` of them are kept (32 MB, `decodeGif(bytes, windowBytes:)`; a
frame at least), so that 500 frames of 800 x 600 take a window's memory, not a
gigabyte, and nothing is composed before it is shown. A frame past the window
is composed again from the first: free in the order of playing, dear for a
jump back. `frameAt(elapsed)` is the `ImageFrame` (`bitmap`, `delay`) showing
that long after the start. A frame whose data does not decode throws a
`FormatException` from `bitmapAt`; the first is checked by `decodeGif` and
`decodeApng`. `AnimatedImage(frames)` is one of frames already in memory,
`AnimatedImage.composed` one whose frames a function makes.

`Image` keeps what it drew of each frame (the encoded frame for a protocol,
or its blocks) for the frames drawn one by one, 16 MB at most, the least
recently shown dropped and made again when shown again; the frames kept on a
kitty terminal (`ImageKeep`) are not in it.

## `jpeg`

`decodeJpeg(bytes)`: baseline, extended sequential (16-bit quantization
tables) and progressive JPEG with restart intervals, of one component (grey),
three (YCbCr, or RGB where an Adobe marker says so or the components are named
R, G and B) or four (CMYK and YCCK, the inks inverted as Adobe stores them),
any sampling factors from 1 to 4. Its samples are libjpeg's: the integer IDCT
and color conversion are libjpeg's own, so that it decodes as `djpeg -dct int
-nosmooth` does, byte for byte; subsampled chroma is replicated, not
interpolated. Not read: arithmetic coding, lossless, hierarchical and 12-bit
JPEG, a height given by a DNL marker (each a `FormatException`); colour profiles
are not applied. Exif orientation (1 to 8) is applied by `decodeJpeg` and
`imageSize`. Entropy-coded data cut short
decodes as zeros. `isJpeg(bytes)`

## `webp`

`decodeWebp(bytes)`: a WebP file, a still image as one frame, an animation as
frames composed on its canvas as each frame's blend and dispose bits say, as
libwebp's animation decoder does, with the delays and plays of its `ANIM` and
`ANMF` chunks. Lossless images (`VP8L`) and lossy ones (`VP8 `, a key frame of
RFC 6386 with libwebp's bilinear upsampling of the chroma, its `ALPH` chunk
giving the alpha, the frames of an animation too) are decoded in pure Dart,
byte-exact to libwebp's `dwebp`. A still image is turned by its `EXIF`
orientation. A file that is cut short, asks for more than the limits allow or
has a `VP8L` chunk after an `ALPH` chunk in an animated frame (libwebp refuses
it) is a `FormatException`. `isWebp(bytes)` tells a WebP file by its first
bytes.

## `image_file`

`decodeImage(bytes)`, a PNG, JPEG, GIF or WebP file by its first bytes
(`ImageFormat.of`), the first frame of a GIF or a WebP; `decodeAnimation(bytes)`, the
frames of a GIF, an APNG or a WebP as an `AnimatedImage`, one frame for any other;
`imageSize(bytes)`, its `(width:, height:)` from its header (IHDR, the
frame's SOF, the GIF's screen) without decoding it

## `scale`

`CellSize(width, height)`, a cell's pixels; `CellSize.reported(w, h)` the size
a terminal reports (the core's `TerminalCaps.cellPixelWidth` and
`cellPixelHeight`), `CellSize.fallback` (10 × 20) where it reports none (0).
`CellFit(imageWidth, imageHeight, columns:, rows:, cell:, fit:, bandHeight:
1)`: where an image goes in a box of cells — `ImageFit.contain` (all of it, as
large as fits, aspect kept), `cover` (the box covered, aspect kept, as much
cut from either side), `fill` (stretched), `scaleDown` (contained, never
enlarged); its `columns` and `rows` are the cells it takes from the box's top
left, `width` and `height` the pixels it is scaled to, `cropX`, `cropY`,
`cropWidth`, `cropHeight` the part of the image shown, `scale(image)` the
image so scaled; the box's height is taken down to a multiple of `bandHeight`.
`resize(image, width, height, cropX:, cropY:, cropWidth:, cropHeight:)`:
shrinking, each pixel the mean of those under it, weighed by how much of each
is; growing, bilinear; alpha premultiplied, so that a transparent pixel's
color does not bleed

## `sixel`

`encodeSixel(image, colors: 256, dither: true, background:)`: the bytes a
terminal takes between `ESC P` and `ESC \` — `0;1;0` (pixels not drawn keep
what is under them), `q`, the raster attributes `"1;1;W;H`, the palette in
percent, the bands of six rows a color at a time, runs of four or more `!n`.
The palette is the image's own colors where it has no more than `colors`,
else median cut's (5 bits a channel, the box with the most pixels times its
longest side split at its median), Floyd–Steinberg dithered where `dither`
says. A pixel whose alpha is below 128 is not drawn; where `background` is
given, every pixel is blended over it

## `blocks`

`BlockImage(image, columns:, rows:, cell:, fit:, mode:, background:,
colorMode:, palette:)`, the fallback for a terminal without graphics: the
image fitted to the box (`CellFit`) and drawn in cells held in three packed
arrays, `glyphs`, `fgRgba` and `bgRgba` (`0xAARRGGBB`, alpha 0 for what is
under the cell; 12 bytes a cell; `hasTranslucent`), as `Canvas.blitBlocks`
takes them. A pixel keeps its alpha, and a cell split in two colours keeps
both with the mean alpha of each part (a premultiplied split). With
`ColorMode.ansi256` and `ansi16` (`palette` the terminal's 16 colours) the
pixels are dithered (4 × 4 Bayer) into the palette before the split, and
`ColorMode.none` draws in braille or ascii. `BlockMode.half` (1 × 2 pixels a cell),
`quadrant` (2 × 2), `sextant` (2 × 3), `octant` (2 × 4), `braille` (2 × 4,
monochrome dots by Otsu's luma threshold), or `ascii` (1 × 1).
`defaultBlockMode(sextants:, environment:)` picks the `TWK_IMAGE_BLOCKS`
environment override if set, else `sextant` where supported, else `half`.
`BlockImage.fromPixels(bitmap, mode:)` draws a bitmap's pixels as
they are; `cellAt(column, row)` makes a `BlockCell` (a `glyph` in `fg` on
`bg`, `0xRRGGBB` or null, with `fgAlpha` and `bgAlpha`); `toAnsi()`, the rows as text with
24-bit SGR colors, to print as they are

## `protocols`

`EncodedImage(data, pixelWidth:, pixelHeight:)`, what the core's
`TerminalImage` takes. `kittyImage(file)`: a PNG file as it is, a JPEG one
decoded and encoded as PNG. `iterm2Image(file)`: a PNG, JPEG or GIF file as it is,
which iTerm2 decodes, its size read from its header. `pngImage(bitmap)`: a
bitmap made or cut in memory, for either. `sixelImage(image, columns:, rows:,
cell:, fit:, colors:, dither:, background:)`: scaled to the box, no taller
than it in whole bands of six pixels (`CellFit(bandHeight: 6)`), so that the
last band does not scroll the terminal, and encoded with `encodeSixel`. The
core scales kitty and iTerm2 images to the cells it places them in itself;
sixel is drawn at its pixels, so it is scaled here

## `widget`

`Image(source, width:, height:, fit:, alignment:, blockMode:, forceBlocks:)`,
with `Image.memory(bytes)`, `Image.file(path)` (read when first laid out) and
`Image.bitmap(bitmap)` and `Image(ImageSource.vector(picture))` for the
`ImageSource`s (a vector picture, below); `RenderImage` lays it out and
paints it. The box is `width` × `height` cells where given, within the
constraints; an axis left out follows from the other by the image's aspect at
the cell size the terminal reports (`TerminalCaps.cellPixelWidth`,
`cellPixelHeight`; `CellSize.fallback` where it reports none), and without
either it is the cells the image's pixels take, made smaller or larger within
the constraints with its aspect kept. The image fills it as `fit` says
(`CellFit`), placed by `alignment` in the cells it leaves. It is shown with
the protocol of the presenter it is painted for (`TerminalCaps.graphics`,
which the probe or `TWK_GRAPHICS` picks when the app starts): kitty and iTerm2
get a PNG of the fitted image as big as its cells, transparent past it, so
that the terminal does not stretch it; sixel is scaled in whole bands of six
pixels. How much is sent: a still picture whose shown part has no more pixels
than its box (its cells at the terminal's cell size, 10 × 20 where it reports
none) goes as the file is, kitty cropping it as it places it, and iTerm2 where
the fit does not cut it; a larger one is scaled down to the box's pixels and
encoded, kept per box, so that a 4K picture in an 80 × 24 box sends about
0.5 MB, not 14.5 MB. A larger box (a zoomed preview, fullscreen) sends again
from the source at its size, never from the smaller copy; a picture is never
made larger than it is, the terminal scales up on its own.
`RenderImage.encodesMade` counts the encodes. Konsole's kitty always gets the
box's pixels, it scales coarsely; sixel is drawn at the box's size; an
animation follows the box, each frame drawn at its size. Where the protocol is none, or with `forceBlocks`, it is drawn in
`BlockImage` cells of `blockMode`, a transparent pixel leaving the cell under
it. A `blockMode` left null is `defaultBlockMode`: the mode `TWK_IMAGE_BLOCKS`
names (`half`, `quadrant`, `sextant`, `octant`, `braille` or `ascii`; the
app's environment, `TwkApp.environment`), else `sextant` where the terminal is
known to draw the sextants (U+1FB00..1FB3B) itself, whatever its font
(`TerminalInfo.sextants`, from `sextantsFor`: kitty 0.19.3, foot, Ghostty,
WezTerm 20210814 with `custom_block_glyphs`, Konsole 22.04, VTE 0.78,
Contour 0.3.1, Rio 0.4.6), else `half`. A terminal that is not known to
(Alacritty, Windows Terminal, iTerm2, mintty, xterm.js, xterm, Terminal.app,
or any inside tmux or screen) is not guessed from a font twk cannot see: its
user sets `TWK_IMAGE_BLOCKS=sextant`. The file is read and its size taken from its header at the first layout,
decoded at the first paint; what is drawn is kept until the box, the protocol
or a property changes, so that the presenter places the same image again
without sending it. A file that can't be read or decoded is an error shown in
its place. Clipped, a kitty image shows what is left of it, a sixel or iTerm2
one is not shown

## Vector pictures and `package:twk_rich/svg.dart`

A `VectorPicture` is a retained list of paths, fills (solid and gradient) and
strokes in its own coordinates, drawn by an analytic scanline rasteriser that
gives each pixel its exact coverage into a `PixelCanvas`.
`ImageSource.vector(picture)` makes `Image` draw it again for each box and
cell density it is shown in (a wider `width`, another `BlockMode`), so that it
stays crisp where a bitmap would be scaled; it is made on the cache's worker
pool where the picture can be sent there. `parseSvg(source)`, in
`package:twk_rich/svg.dart` (a library of its own, so an app without SVG
compiles no reader), reads TinySVG, the part of SVG that icons and diagrams
use (shapes, paths, gradients, transforms, `viewBox`), into a picture, and
throws an `SvgException` for a document that is not well formed or goes past
its `SvgLimits`.

## Examples

`example/image/viewer.dart` shows the PNG, JPEG or GIF file it is given below its
name and above the keys: `f` cycles the fit, `p` what it is drawn with — the
terminal's protocol, half blocks, quadrants, sextants, octants, braille, ASCII —
and `q` quits. The protocol is
the terminal's for the whole run, as the probe finds it when the app starts or
as `TWK_GRAPHICS` names it (`kitty`, `sixel`, `iterm2`, `none`):

```bash
dart run example/image/viewer.dart photo.jpg
TWK_GRAPHICS=sixel dart run example/image/viewer.dart photo.png
```

`example/image/konsole_images.dart` shows a kitty image in a header above a
log that scrolls in hardware, for Konsole, which moves every image up on any
scroll up ([the core's
doc/konsole-kitty.md](../../twk_core/doc/konsole-kitty.md)): the picture must
stay in the header.
