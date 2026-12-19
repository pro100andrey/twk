/// The images a program drew, as the cell rectangles they cover: the rules
/// of sixel, kitty graphics and iTerm2 for where an image goes, what moves
/// it, what removes it and where the cursor is left. It holds no pixels
/// decoded (a host decodes [KeptImage.payload]) and knows no emulator: the
/// emulator tells it the screen ([ImageScreen]) and what happened to it.
library;

import 'dart:typed_data';

import 'events.dart';
import 'images/image_strings.dart';
import 'images/sixel_decoder.dart' show sixelSize;

/// The most rows an image is given, whatever its header says.
const _maxRows = 1000;

/// A cell's size in pixels where the host told none.
const _defaultCellWidth = 8;
const _defaultCellHeight = 16;

/// What the store needs of the screen at the moment of a call; the emulator
/// keeps one and sets it before each call. Not for hosts.
final class ImageScreen {
  /// The screen's columns.
  var width = 0;

  /// The screen's rows.
  var height = 0;

  /// The absolute row of the screen's first row: the rows ever scrolled
  /// into the scrollback, so a row stays the same number as the screen
  /// scrolls over it.
  var base = 0;

  /// The first absolute row still held: what is before it fell off the
  /// scrollback's far end.
  var floor = 0;

  /// The cursor's column.
  var x = 0;

  /// The cursor's row on the screen.
  var y = 0;

  /// A cell's width in pixels, 0 where unknown.
  var cellWidth = 0;

  /// A cell's height in pixels, 0 where unknown.
  var cellHeight = 0;

  /// The most bytes of one image string kept, which a chunked kitty
  /// transmission may not pass as a whole.
  int imageLimit = 32 << 20;

  /// The words of screen row `y`, for the text an image sits over.
  Uint64List Function(int y)? rowWords;
}

/// Where the cursor goes after an image: [down] line feeds (which scroll at
/// the bottom margin), then column [column] (`-1`: where it is).
final class ImageAdvance {
  /// An advance.
  const ImageAdvance(this.down, this.column);

  /// The line feeds.
  final int down;

  /// The column after them, or `-1` for the column it had.
  final int column;
}

/// A kitty graphics command's controls, or an iTerm2 or sixel image's, kept
/// with its payload: what a host decodes.
final class KeptImage {
  KeptImage._(
    this.id,
    this.number,
    this.protocol,
    this.payload,
    this.size,
    this.serial,
    this.params,
  );

  /// Its id: kitty's `i`, or one the store made (below zero) for an image
  /// that has none.
  final int id;

  /// Kitty's image number (`I`), 0 for none.
  final int number;

  /// The protocol it came by.
  final ImageProtocol protocol;

  /// The string, assembled where it came in chunks: a sixel's data after
  /// the `q`, kitty's `key=value,...;base64` (the controls of the first
  /// chunk), the iTerm2 OSC string whole.
  final Uint8List payload;

  /// Its width and height in pixels where known: from a header, a raster
  /// attributes string or `s` and `v`; `(0, 0)` where not.
  final (int, int) size;

  /// A number that grows with each image kept: which is older.
  final int serial;

  /// A sixel's DCS parameters (`P1;P2;P3`, of which `P2` = 1 says the
  /// background is left transparent), what a host's decode needs besides the
  /// [payload]; empty for the other protocols.
  final List<int> params;
}

/// One image placed on the screen or in the scrollback: [columns] by [rows]
/// cells at ([column], [row]).
final class ImagePlacement {
  ImagePlacement._(
    this.serial,
    this.image,
    this.placementId,
    this.row,
    this.column,
    this.columns,
    this.rows,
    this.z,
    this.virtual,
    this.sourceX,
    this.sourceY,
    this.sourceWidth,
    this.sourceHeight,
    this.offsetX,
    this.offsetY,
  );

  /// A number that grows with each placement made: draw order within a [z].
  final int serial;

  /// The image placed.
  final KeptImage image;

  /// Kitty's placement id (`p`), 0 for none.
  final int placementId;

  /// The absolute row of its top: counted from the first line of all the
  /// text ever scrolled into the scrollback, so it does not change as the
  /// screen scrolls (`TerminalEmulator.scrollbackAdded` is the absolute row
  /// of the screen's first). Moved up only where text scrolled without
  /// entering the scrollback (a region, the alternate screen).
  int row;

  /// The column of its left edge.
  final int column;

  /// Cells wide.
  final int columns;

  /// Cells tall.
  final int rows;

  /// Kitty's z-index: below zero is under the text, and under cell
  /// backgrounds below -1073741824; sixel and iTerm2 images are at 0.
  final int z;

  /// A kitty virtual placement (`U=1`): no place of its own, drawn where
  /// the placeholder characters U+10EEEE with its id in their color are.
  final bool virtual;

  /// The left edge of the part of the image shown, in pixels (kitty's `x`).
  final int sourceX;

  /// The top edge of that part (kitty's `y`).
  final int sourceY;

  /// The width of that part (kitty's `w`), 0 for the rest of the image.
  final int sourceWidth;

  /// The height of that part (kitty's `h`), 0 for the rest of the image.
  final int sourceHeight;

  /// Where in its first cell the image starts, in pixels (kitty's `X`).
  final int offsetX;

  /// And down (kitty's `Y`).
  final int offsetY;

  /// The protocol it came by.
  ImageProtocol get protocol => image.protocol;

  // The glyphs of the cells it covers when it was placed, rows by columns,
  // for the protocols whose image goes where text is written over it.
  Uint32List? _under;

  /// Whether the cell at absolute row [r] and column [c] is under it.
  bool covers(int r, int c) =>
      !virtual &&
      r >= row &&
      r < row + rows &&
      c >= column &&
      c < column + columns;

  @override
  String toString() =>
      'ImagePlacement(${image.protocol.name} ${image.id}'
      '${placementId == 0 ? '' : '/$placementId'} $columns x $rows at '
      '$row,$column${virtual ? ', virtual' : ''}${z == 0 ? '' : ', z $z'})';
}

/// The images of one emulator. Placements are listed for the screen shown
/// (the primary's, or the alternate's while it is up: leaving it removes its
/// own); kitty's images transmitted and not placed are held too.
final class ImageStore {
  /// A store; the emulator makes it.
  ImageStore({this.byteLimit = 64 << 20});

  /// The most bytes of payload kept for images no placement shows; past it
  /// the oldest of them go. Kitty's `a=t` stores images to place later.
  int byteLimit;

  /// Tells that something changed: a placement made, moved, removed.
  void Function()? onChanged;

  /// Told when the store gets its first placement and loses its last, so
  /// the emulator pays for the hooks only while there is something to keep.
  void Function({required bool live})? onLive;

  /// Counts the changes; a host redraws the images when it moved.
  int get version => _version;
  var _version = 0;

  final Map<int, KeptImage> _images = {};
  var _primary = <ImagePlacement>[];
  var _alternate = <ImagePlacement>[];
  var _alt = false;
  var _serial = 0;
  var _anonymous = 0;
  var _bytes = 0;
  var _live = false;

  // A kitty transmission in chunks (`m=1`) not yet finished.
  KittyGraphics? _chunkControl;
  BytesBuilder? _chunkData;
  Uint8List? _chunkHead;

  // The chunks passed the limit: the rest of the transmission is dropped.
  var _chunkDropped = false;

  // The lowest absolute row any placement ends at: the scroll that does
  // not pass it has nothing to drop.
  int _lowestEnd = 1 << 62;

  List<ImagePlacement> get _list => _alt ? _alternate : _primary;

  /// The placements of the screen shown, by z and then by the order they
  /// were made in. Do not change it; it is replaced when a placement is
  /// added or removed.
  List<ImagePlacement> get placements => _list;

  /// The placements of the screen shown that cover any of the absolute rows
  /// [first] to [last].
  List<ImagePlacement> inRows(int first, int last) => [
    for (final p in _list)
      if (p.virtual || (p.row <= last && p.row + p.rows > first)) p,
  ];

  /// The image [id] (kitty's `i`), or null.
  KeptImage? image(int id) => _images[id];

  /// The images held, placed or not.
  Iterable<KeptImage> get images => _images.values;

  /// Whether anything is kept.
  bool get isEmpty => _images.isEmpty && _primary.isEmpty && _alternate.isEmpty;

  /// Removes every placement and image.
  void clear() {
    _chunkControl = null;
    _chunkData = null;
    _chunkHead = null;
    _chunkDropped = false;
    if (isEmpty) {
      return;
    }
    _images.clear();
    _primary = [];
    _alternate = [];
    _bytes = 0;
    _lowestEnd = 1 << 62;
    _changed();
  }

  void _changed() {
    _version++;
    final live = _primary.isNotEmpty || _alternate.isNotEmpty;
    if (live != _live) {
      _live = live;
      onLive?.call(live: live);
    }
    onChanged?.call();
  }

  // ------------------------------------------------------------ commands --

  /// What a program sent: places the image where the cursor is (or stores
  /// it, or deletes, as kitty's commands say) and tells where the cursor
  /// goes after, or null where it stays.
  ImageAdvance? command(ImageCommand c, ImageScreen s) {
    if (c.refused) {
      return null;
    }
    return switch (c.protocol) {
      ImageProtocol.sixel => _sixel(c, s),
      ImageProtocol.kitty => _kitty(c.payload, s),
      ImageProtocol.iterm2 => _iterm2(c.payload, s),
    };
  }

  /// The screen shown changed: the alternate screen starts empty and leaves
  /// nothing behind.
  void screenSwitched({required bool alternate}) {
    if (_alt == alternate) {
      return;
    }
    final had = _alternate.isNotEmpty;
    _alt = alternate;
    _alternate = [];
    _lowestEnd = _lowest();
    if (had || _primary.isNotEmpty) {
      _freeUnreferenced();
      _changed();
    }
  }

  int _cellWidth(ImageScreen s) =>
      s.cellWidth > 0 ? s.cellWidth : _defaultCellWidth;
  int _cellHeight(ImageScreen s) =>
      s.cellHeight > 0 ? s.cellHeight : _defaultCellHeight;

  // ---------------------------------------------------------------- sixel --

  ImageAdvance? _sixel(ImageCommand c, ImageScreen s) {
    final (w, h) = _sixelSize(c.payload);
    if (w == 0 || h == 0) {
      return null;
    }
    final cw = _cellWidth(s);
    final ch = _cellHeight(s);
    var cols = (w + cw - 1) ~/ cw;
    final rows = _clampRows((h + ch - 1) ~/ ch);
    // wider than what is left of the line: cut at the screen's edge
    final room = s.width - s.x;
    var sourceWidth = 0;
    if (cols > room) {
      cols = room < 1 ? 1 : room;
      sourceWidth = cols * cw;
    }
    final image = _make(0, 0, ImageProtocol.sixel, c.payload, (w, h), c.params);
    final p = _place(
      image,
      s,
      columns: cols,
      rows: rows,
      sourceWidth: sourceWidth,
      cellAttached: true,
    );
    _store(image);
    _add(p);
    // xterm: the cursor goes to the start of the line under the image
    return ImageAdvance(rows, 0);
  }

  // The pixel size of a sixel string, the decoder's own.
  (int, int) _sixelSize(Uint8List d) => sixelSize(d);

  // --------------------------------------------------------------- iTerm2 --

  ImageAdvance? _iterm2(Uint8List payload, ImageScreen s) {
    final file = ITerm2File.parse(payload);
    if (file == null || !file.inline) {
      return null;
    }
    final data = file.data;
    if (data == null) {
      return null;
    }
    final (pw, ph) = imageSize(data) ?? (0, 0);
    final cw = _cellWidth(s);
    final ch = _cellHeight(s);
    final keep = file.args['preserveAspectRatio'] != '0';
    // each of width and height: cells, `Npx`, `N%` of the screen or auto
    final wantW = _length(file.args['width'], cw, s.width);
    final wantH = _length(file.args['height'], ch, s.height);
    var pxW = pw;
    var pxH = ph;
    if (wantW > 0 && wantH > 0) {
      pxW = wantW;
      pxH = wantH;
    } else if (wantW > 0) {
      pxW = wantW;
      pxH = keep && pw > 0 ? wantW * ph ~/ pw : ph;
    } else if (wantH > 0) {
      pxH = wantH;
      pxW = keep && ph > 0 ? wantH * pw ~/ ph : pw;
    }
    if (pxW <= 0 || pxH <= 0) {
      // size unknown (a format without a header read here): one cell, the
      // host's decoder can say more
      pxW = cw;
      pxH = ch;
    }
    var cols = (pxW + cw - 1) ~/ cw;
    var rows = (pxH + ch - 1) ~/ ch;
    if (cols > s.width) {
      // iTerm2 shrinks what does not fit the width, keeping its shape
      rows = (rows * s.width + cols - 1) ~/ cols;
      cols = s.width;
    }
    rows = _clampRows(rows);
    final image = _make(0, 0, ImageProtocol.iterm2, payload, (pw, ph));
    final p = _place(
      image,
      s,
      columns: cols,
      rows: rows,
      cellAttached: true,
    );
    _store(image);
    _add(p);
    return _afterPut(s, cols, rows);
  }

  // A width or height argument in pixels: `N` cells, `Npx`, `N%`, `auto`.
  int _length(String? v, int cell, int screenCells) {
    if (v == null || v == 'auto' || v.isEmpty) {
      return 0;
    }
    if (v.endsWith('px')) {
      return int.tryParse(v.substring(0, v.length - 2)) ?? 0;
    }
    if (v.endsWith('%')) {
      final n = int.tryParse(v.substring(0, v.length - 1)) ?? 0;
      return n * screenCells * cell ~/ 100;
    }
    return (int.tryParse(v) ?? 0) * cell;
  }

  // After kitty's and iTerm2's image: down its rows less one, right by its
  // columns, stopping at the last column.
  ImageAdvance _afterPut(ImageScreen s, int cols, int rows) {
    final x = s.x + cols;
    return ImageAdvance(rows - 1, x >= s.width ? s.width - 1 : x);
  }

  int _clampRows(int rows) => rows < 1
      ? 1
      : rows > _maxRows
      ? _maxRows
      : rows;

  // ---------------------------------------------------------------- kitty --

  ImageAdvance? _kitty(Uint8List payload, ImageScreen s) {
    final ctl = KittyGraphics.parse(payload);
    var control = ctl;
    var data = _kittyData(payload);
    var head = payload;
    if (_chunkControl != null) {
      if (!_isContinuation(ctl)) {
        // another command in the middle of a chunked one: it is dropped
        _chunkControl = null;
        _chunkData = null;
        _chunkHead = null;
        _chunkDropped = false;
      } else {
        final more = ctl.number('m') == 1;
        if (_chunkDropped) {
          if (!more) {
            _chunkControl = null;
            _chunkHead = null;
            _chunkDropped = false;
          }
          return null;
        }
        final builder = _chunkData!..add(data);
        if (builder.length > s.imageLimit) {
          // more than one image string may hold: the transmission is dropped
          _chunkData = null;
          if (more) {
            _chunkDropped = true;
          } else {
            _chunkControl = null;
            _chunkHead = null;
          }
          return null;
        }
        if (more) {
          return null;
        }
        control = _chunkControl!;
        head = _chunkHead!;
        data = builder.takeBytes();
        _chunkControl = null;
        _chunkData = null;
        _chunkHead = null;
        return _kittyTransmit(control, head, data, s);
      }
    }
    switch (ctl.action) {
      case 't' || 'T':
        if (ctl.number('m') == 1) {
          _chunkControl = ctl;
          _chunkHead = payload;
          _chunkData = BytesBuilder(copy: false)..add(data);
          return null;
        }
        return _kittyTransmit(control, head, data, s);
      case 'p':
        final image = _images[ctl.number('i')];
        if (image == null) {
          return null;
        }
        return _kittyPlace(ctl, image, s);
      case 'd':
        _kittyDelete(ctl, s);
        return null;
      default:
        // queries, animation frames and the rest: not drawn here
        return null;
    }
  }

  // A chunk that goes on the transmission: it has none of what starts one.
  bool _isContinuation(KittyGraphics c) =>
      !c.keys.containsKey('a') &&
      !c.keys.containsKey('f') &&
      !c.keys.containsKey('s') &&
      !c.keys.containsKey('v') &&
      !c.keys.containsKey('t');

  Uint8List _kittyData(Uint8List payload) {
    var at = 0;
    while (at < payload.length && payload[at] != 0x3B) {
      at++;
    }
    return Uint8List.sublistView(payload, at < payload.length ? at + 1 : at);
  }

  ImageAdvance? _kittyTransmit(
    KittyGraphics ctl,
    Uint8List head,
    Uint8List data,
    ImageScreen s,
  ) {
    // only data in the escape itself: a file, a temporary file and shared
    // memory are paths and names a browser cannot read
    if ((ctl.keys['t'] ?? 'd') != 'd') {
      return null;
    }
    final format = ctl.number('f', 32);
    var size = (0, 0);
    if (format == 24 || format == 32) {
      size = (ctl.number('s'), ctl.number('v'));
    } else if (format == 100 && ctl.keys['o'] != 'z') {
      final bytes = base64Bytes(data);
      size = bytes == null ? (0, 0) : (imageSize(bytes) ?? (0, 0));
    }
    var id = ctl.number('i');
    final number = ctl.number('I');
    if (id != 0) {
      _removeImage(id);
    } else {
      id = --_anonymous;
    }
    // the payload is the first chunk's controls (without `m`: it is whole
    // now) with all the data
    final controls = _controlsWithout(head, 0x6D);
    final whole = Uint8List(
      controls.length + (data.isEmpty ? 0 : 1) + data.length,
    );
    var n = controls.length;
    whole.setRange(0, n, controls);
    if (data.isNotEmpty) {
      whole[n++] = 0x3B;
      whole.setRange(n, n + data.length, data);
    }
    final image = _make(id, number, ImageProtocol.kitty, whole, size);
    _store(image);
    if (ctl.action != 'T') {
      _changed();
      return null;
    }
    return _kittyPlace(ctl, image, s);
  }

  // The controls of [head] (up to the `;`) less the one named [key].
  Uint8List _controlsWithout(Uint8List head, int key) {
    var end = 0;
    while (end < head.length && head[end] != 0x3B) {
      end++;
    }
    final out = BytesBuilder(copy: false);
    var from = 0;
    while (from < end) {
      var to = from;
      while (to < end && head[to] != 0x2C) {
        to++;
      }
      final named = to > from && head[from] == key;
      if (!named || to - from < 2 || head[from + 1] != 0x3D) {
        if (out.isNotEmpty) {
          out.addByte(0x2C);
        }
        out.add(Uint8List.sublistView(head, from, to));
      }
      from = to + 1;
    }
    return out.takeBytes();
  }

  ImageAdvance? _kittyPlace(KittyGraphics ctl, KeptImage image, ImageScreen s) {
    final cw = _cellWidth(s);
    final ch = _cellHeight(s);
    final offX = ctl.number('X');
    final offY = ctl.number('Y');
    final srcX = ctl.number('x');
    final srcY = ctl.number('y');
    var srcW = ctl.number('w');
    var srcH = ctl.number('h');
    var cols = ctl.number('c');
    var rows = ctl.number('r');
    final (iw, ih) = image.size;
    final shownW = srcW > 0 ? srcW : (iw > srcX ? iw - srcX : 0);
    final shownH = srcH > 0 ? srcH : (ih > srcY ? ih - srcY : 0);
    if (cols <= 0 && rows <= 0) {
      cols = shownW > 0 ? (shownW + offX + cw - 1) ~/ cw : 1;
      rows = shownH > 0 ? (shownH + offY + ch - 1) ~/ ch : 1;
    } else if (cols <= 0) {
      cols = shownW > 0 && shownH > 0
          ? (shownW * rows * ch ~/ shownH + cw - 1) ~/ cw
          : 1;
    } else if (rows <= 0) {
      rows = shownW > 0 && shownH > 0
          ? (shownH * cols * cw ~/ shownW + ch - 1) ~/ ch
          : 1;
    }
    if (cols < 1) {
      cols = 1;
    }
    rows = _clampRows(rows);
    if (srcW > 0 && srcX + srcW > iw && iw > 0) {
      srcW = iw - srcX;
    }
    if (srcH > 0 && srcY + srcH > ih && ih > 0) {
      srcH = ih - srcY;
    }
    final virtual = ctl.number('U') == 1;
    final pid = ctl.number('p');
    if (pid != 0) {
      // a placement of the same image and id is replaced
      _removeWhere((p) => p.image.id == image.id && p.placementId == pid);
    }
    final p = _place(
      image,
      s,
      columns: cols,
      rows: rows,
      z: ctl.number('z'),
      placementId: pid,
      virtual: virtual,
      sourceX: srcX,
      sourceY: srcY,
      sourceWidth: srcW,
      sourceHeight: srcH,
      offsetX: offX,
      offsetY: offY,
    );
    _add(p);
    if (virtual || ctl.number('C') == 1) {
      return null;
    }
    return _afterPut(s, cols, rows);
  }

  void _kittyDelete(KittyGraphics ctl, ImageScreen s) {
    final what = ctl.keys['d'] ?? 'a';
    final free = what.isNotEmpty && what == what.toUpperCase();
    final x = ctl.number('x');
    final y = ctl.number('y');
    final base = s.base;
    bool Function(ImagePlacement) test;
    switch (what.toLowerCase()) {
      case 'a':
        test = (p) => p.virtual || _visible(p, s);
      case 'i':
        final id = ctl.number('i');
        final pid = ctl.number('p');
        test = (p) => p.image.id == id && (pid == 0 || p.placementId == pid);
      case 'n':
        final number = ctl.number('I');
        final pid = ctl.number('p');
        KeptImage? newest;
        for (final i in _images.values) {
          if (i.number == number &&
              (newest == null || i.serial > newest.serial)) {
            newest = i;
          }
        }
        final id = newest?.id;
        if (id == null) {
          return;
        }
        test = (p) => p.image.id == id && (pid == 0 || p.placementId == pid);
      case 'c':
        test = (p) => p.covers(base + s.y, s.x);
      case 'p':
        test = (p) => p.covers(base + y - 1, x - 1);
      case 'q':
        final z = ctl.number('z');
        test = (p) => p.z == z && p.covers(base + y - 1, x - 1);
      case 'r':
        test = (p) => p.image.id >= x && p.image.id <= y;
      case 'x':
        test = (p) =>
            !p.virtual &&
            _visible(p, s) &&
            p.column <= x - 1 &&
            p.column + p.columns > x - 1;
      case 'y':
        test = (p) =>
            !p.virtual &&
            p.row <= base + y - 1 &&
            p.row + p.rows > base + y - 1;
      case 'z':
        final z = ctl.number('z');
        test = (p) => p.z == z;
      default:
        return;
    }
    final gone = <KeptImage>{};
    _removeWhere((p) {
      if (test(p)) {
        gone.add(p.image);
        return true;
      }
      return false;
    });
    if (free) {
      // the data of an image named by id, with all its placements, goes
      // whatever screen shows them
      switch (what.toLowerCase()) {
        case 'i' when ctl.number('p') == 0:
          _removeImage(ctl.number('i'));
        case 'r':
          for (final id in [
            for (final i in _images.values)
              if (i.id >= x && i.id <= y) i.id,
          ]) {
            _removeImage(id);
          }
      }
      // data of an image no placement shows any more
      for (final image in gone) {
        if (!_referenced(image)) {
          _removeImage(image.id);
        }
      }
    }
    _freeUnreferenced();
    _changed();
  }

  bool _visible(ImagePlacement p, ImageScreen s) =>
      p.row < s.base + s.height && p.row + p.rows > s.base;

  // ------------------------------------------------------------ the store --

  KeptImage _make(
    int id,
    int number,
    ImageProtocol protocol,
    Uint8List payload,
    (int, int) size, [
    List<int> params = const [],
  ]) {
    final realId = id != 0 ? id : --_anonymous;
    return KeptImage._(
      realId,
      number,
      protocol,
      payload,
      size,
      ++_serial,
      params,
    );
  }

  void _store(KeptImage image) {
    _images[image.id] = image;
    _bytes += image.payload.length;
    _evict(image);
  }

  void _removeImage(int id) {
    final image = _images.remove(id);
    if (image == null) {
      return;
    }
    _bytes -= image.payload.length;
    _removeFromBoth((p) => identical(p.image, image));
  }

  bool _referenced(KeptImage image) {
    for (final p in _primary) {
      if (identical(p.image, image)) {
        return true;
      }
    }
    for (final p in _alternate) {
      if (identical(p.image, image)) {
        return true;
      }
    }
    return false;
  }

  // Sixel and iTerm2 images live as long as a placement shows them; kitty's
  // anonymous ones too (nothing could place them again).
  void _freeUnreferenced() {
    final drop = <int>[];
    for (final image in _images.values) {
      if ((image.protocol != ImageProtocol.kitty || image.id < 0) &&
          !_referenced(image)) {
        drop.add(image.id);
      }
    }
    for (final id in drop) {
      final image = _images.remove(id);
      if (image != null) {
        _bytes -= image.payload.length;
      }
    }
  }

  // Past the limit, the oldest images no placement shows go.
  void _evict(KeptImage newest) {
    if (_bytes <= byteLimit) {
      return;
    }
    final idle = [
      for (final i in _images.values)
        if (!identical(i, newest) && !_referenced(i)) i,
    ]..sort((a, b) => a.serial.compareTo(b.serial));
    for (final image in idle) {
      if (_bytes <= byteLimit) {
        break;
      }
      _images.remove(image.id);
      _bytes -= image.payload.length;
    }
  }

  ImagePlacement _place(
    KeptImage image,
    ImageScreen s, {
    required int columns,
    required int rows,
    int z = 0,
    int placementId = 0,
    bool virtual = false,
    int sourceX = 0,
    int sourceY = 0,
    int sourceWidth = 0,
    int sourceHeight = 0,
    int offsetX = 0,
    int offsetY = 0,
    bool cellAttached = false,
  }) {
    final p = ImagePlacement._(
      ++_serial,
      image,
      placementId,
      s.base + s.y,
      s.x,
      columns,
      rows,
      z,
      virtual,
      sourceX,
      sourceY,
      sourceWidth,
      sourceHeight,
      offsetX,
      offsetY,
    );
    if (cellAttached) {
      p._under = _snapshot(p, s);
    }
    return p;
  }

  // The glyphs now under the cells of [p]: blank for the rows still to come.
  Uint32List? _snapshot(ImagePlacement p, ImageScreen s) {
    final rowWords = s.rowWords;
    final cols = p.columns;
    final cells = cols * p.rows;
    if (rowWords == null || cells > 1 << 20) {
      return null;
    }
    final under = Uint32List(cells)..fillRange(0, cells, 0x20);
    for (var k = 0; k < p.rows; k++) {
      final y = p.row - s.base + k;
      if (y < 0 || y >= s.height) {
        continue;
      }
      final words = rowWords(y);
      for (var c = 0; c < cols; c++) {
        final x = p.column + c;
        if (x < words.length) {
          under[k * cols + c] = words[x] & 0xFFFFFFFF;
        }
      }
    }
    return under;
  }

  void _add(ImagePlacement p) {
    final list = _list;
    var at = list.length;
    while (at > 0 && list[at - 1].z > p.z) {
      at--;
    }
    final next = [...list]..insert(at, p);
    if (_alt) {
      _alternate = next;
    } else {
      _primary = next;
    }
    if (!p.virtual) {
      final end = p.row + p.rows;
      if (end < _lowestEnd) {
        _lowestEnd = end;
      }
    }
    _changed();
  }

  // Removes from the screen shown: erasing and deleting by rows speak of the
  // rows of that screen (the other one's are not on it).
  void _removeWhere(bool Function(ImagePlacement) test) {
    final list = _list;
    if (!list.any(test)) {
      return;
    }
    final kept = [
      for (final p in list)
        if (!test(p)) p,
    ];
    if (_alt) {
      _alternate = kept;
    } else {
      _primary = kept;
    }
    _lowestEnd = _lowest();
  }

  // Removes from both screens: the data of the image is gone.
  void _removeFromBoth(bool Function(ImagePlacement) test) {
    if (_primary.any(test)) {
      _primary = [
        for (final p in _primary)
          if (!test(p)) p,
      ];
    }
    if (_alternate.any(test)) {
      _alternate = [
        for (final p in _alternate)
          if (!test(p)) p,
      ];
    }
    _lowestEnd = _lowest();
  }

  int _lowest() {
    var low = 1 << 62;
    for (final p in _list) {
      if (!p.virtual && p.row + p.rows < low) {
        low = p.row + p.rows;
      }
    }
    return low;
  }

  // ------------------------------------------------- what happens to rows --

  /// Rows `[top, bottom)` of the screen moved up by [n] (down when
  /// negative). [kept]: the top row went into the scrollback (the screen
  /// scrolled over the text, which is still where it was in absolute
  /// rows); then only what fell off the far end of the scrollback goes.
  /// Else the text moved on the screen, and the images in those rows move
  /// with it, and go where their first row leaves the region.
  void scrolled(
    int top,
    int bottom,
    int n, {
    required bool kept,
    required ImageScreen s,
  }) {
    if (_list.isEmpty) {
      return;
    }
    if (kept) {
      if (bottom < s.height) {
        // The rows under the bottom margin stay on the screen as it scrolls
        // over the text above: their absolute rows are [n] more.
        final under = s.base - n + bottom;
        var below = false;
        for (final p in _list) {
          if (!p.virtual && p.row >= under) {
            p.row += n;
            below = true;
          }
        }
        if (below) {
          _lowestEnd = _lowest();
          _changed();
        }
      }
      if (s.floor >= _lowestEnd) {
        _removeWhere((p) => !p.virtual && p.row + p.rows <= s.floor);
        _freeUnreferenced();
        _changed();
      }
      return;
    }
    var changed = false;
    final first = s.base + top;
    final end = s.base + bottom;
    final moved = <ImagePlacement>[];
    for (final p in _list) {
      if (p.virtual || p.row < first || p.row >= end) {
        moved.add(p);
        continue;
      }
      final row = p.row - n;
      changed = true;
      if (row < first || row >= end) {
        continue;
      }
      p.row = row;
      moved.add(p);
    }
    if (changed) {
      if (_alt) {
        _alternate = moved;
      } else {
        _primary = moved;
      }
      _lowestEnd = _lowest();
      _freeUnreferenced();
      _changed();
    }
  }

  /// Cells of the screen's row [y], columns `[from, to)`, were erased or
  /// shifted. Sixel and iTerm2 images over them go, as in xterm and WezTerm;
  /// kitty's stay (kitty erases images with the screen only).
  void erased(int y, int from, int to, ImageScreen s) {
    if (_list.isEmpty) {
      return;
    }
    final r = s.base + y;
    _removeCellImages((p) => _overlaps(p, r, from, to));
  }

  bool _overlaps(ImagePlacement p, int r, int from, int to) =>
      !p.virtual &&
      r >= p.row &&
      r < p.row + p.rows &&
      p.column < to &&
      p.column + p.columns > from;

  /// The scrollback was cleared (ED 3): what lies above the screen goes.
  void scrollbackCleared(ImageScreen s) {
    if (_primary.isEmpty && _alternate.isEmpty) {
      return;
    }
    var hit = false;
    // the primary screen's history, whichever screen is shown
    _removeFromBoth((p) {
      final gone = !p.virtual && p.row + p.rows <= s.base;
      hit = hit || gone;
      return gone;
    });
    if (hit) {
      _freeUnreferenced();
      _changed();
    }
  }

  /// Rows `[from, to)` of the screen were erased whole, as ED does: the
  /// cell images in them go; with [clearScreen] (ED 2) the kitty placements
  /// the screen shows go too.
  void erasedRows(
    int from,
    int to,
    ImageScreen s, {
    bool clearScreen = false,
  }) {
    if (_list.isEmpty) {
      return;
    }
    final a = s.base + from;
    final b = s.base + to;
    var hit = false;
    _removeWhere((p) {
      final gone =
          !p.virtual &&
          p.row < b &&
          p.row + p.rows > a &&
          (p.image.protocol != ImageProtocol.kitty || clearScreen);
      hit = hit || gone;
      return gone;
    });
    if (hit) {
      _freeUnreferenced();
      _changed();
    }
  }

  void _removeCellImages(bool Function(ImagePlacement) test) {
    var hit = false;
    _removeWhere((p) {
      final gone = p.image.protocol != ImageProtocol.kitty && test(p);
      hit = hit || gone;
      return gone;
    });
    if (hit) {
      _freeUnreferenced();
      _changed();
    }
  }

  /// After a feed: the sixel and iTerm2 images whose cells hold other text
  /// than when they were placed were written over, and go.
  void checkOverwrites(ImageScreen s) {
    final rowWords = s.rowWords;
    if (rowWords == null) {
      return;
    }
    List<ImagePlacement>? gone;
    for (final p in _list) {
      final under = p._under;
      if (under == null) {
        continue;
      }
      final cols = p.columns;
      var hit = false;
      for (var k = 0; k < p.rows && !hit; k++) {
        final y = p.row - s.base + k;
        if (y < 0 || y >= s.height) {
          continue;
        }
        final words = rowWords(y);
        for (var c = 0; c < cols; c++) {
          final x = p.column + c;
          if (x < words.length &&
              (words[x] & 0xFFFFFFFF) != under[k * cols + c]) {
            hit = true;
            break;
          }
        }
      }
      if (hit) {
        (gone ??= []).add(p);
      }
    }
    if (gone != null) {
      final set = gone.toSet();
      _removeWhere(set.contains);
      _freeUnreferenced();
      _changed();
    }
  }
}

/// The pixel size of an image file's bytes read from its header: PNG, GIF,
/// JPEG and WebP; null where not one of them or cut short.
(int, int)? imageSize(Uint8List b) {
  int u16(int at) => b[at] << 8 | b[at + 1];
  int u32(int at) => b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];
  int l16(int at) => b[at] | b[at + 1] << 8;
  if (b.length >= 24 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47) {
    return (u32(16), u32(20));
  }
  if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    return (l16(6), l16(8));
  }
  if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final m = b[i + 1];
      if (m == 0xFF) {
        i++;
        continue;
      }
      if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) {
        i += 2;
        continue;
      }
      final isFrame =
          m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC;
      if (isFrame) {
        return (u16(i + 7), u16(i + 5));
      }
      i += 2 + u16(i + 2);
    }
    return null;
  }
  if (b.length >= 30 &&
      b[0] == 0x52 && // RIFF....WEBP
      b[1] == 0x49 &&
      b[8] == 0x57 &&
      b[9] == 0x45) {
    final kind = String.fromCharCodes(b, 12, 16);
    switch (kind) {
      case 'VP8 ':
        return (l16(26) & 0x3FFF, l16(28) & 0x3FFF);
      case 'VP8L':
        final bits = b[21] | b[22] << 8 | b[23] << 16 | b[24] << 24;
        return ((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
      case 'VP8X':
        return (
          (b[24] | b[25] << 8 | b[26] << 16) + 1,
          (b[27] | b[28] << 8 | b[29] << 16) + 1,
        );
    }
  }
  return null;
}
