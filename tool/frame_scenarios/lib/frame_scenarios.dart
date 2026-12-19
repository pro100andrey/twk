/// The frame benchmark's scenarios: workloads of the core rendered a frame
/// at a time on a [FrameRig], the core wired up without a terminal. What
/// `tool/bench.dart` times and checks against the test emulator, and
/// `tool/alloc` counts the allocations of.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart';

import 'src/branch_api.dart';

export 'src/branch_api.dart' show cellGlyphAt, cellRawStyleAt, cellStyleOf;

/// The core wired up as an app's frame drives it, without a terminal: a
/// style table, a glyph table, a surface of `width` × `height` cells, the
/// canvas that paints it and the presenter that writes its changes.
final class FrameRig {
  /// A rig of `width` × `height` cells, the presenter's terminal of
  /// [caps], the default capabilities unless given; its text measured with
  /// ambiguous characters `ambiguousWidth` columns wide (1 or 2).
  FrameRig(
    int width,
    int height, {
    this.ambiguousWidth = 1,
    TerminalCaps caps = const TerminalCaps(),
  }) : styles = StyleTable(),
       glyphs = GlyphTable(),
       surface = Surface(width, height) {
    canvas = Canvas(
      surface,
      styles,
      glyphs,
      segmenter: TextSegmenter(ambiguousWidth: ambiguousWidth),
    );
    presenter = Presenter(width, height, styles, glyphs, caps: caps);
  }

  /// The columns the characters of ambiguous East Asian width take.
  final int ambiguousWidth;

  /// The styles and pens of the frames.
  final StyleTable styles;

  /// The grapheme clusters the cells hold.
  final GlyphTable glyphs;

  /// The cells painted.
  final Surface surface;

  /// What paints the surface.
  late final Canvas canvas;

  /// What writes the surface's changes, to [Presenter.out].
  late final Presenter presenter;
}

/// A scenario that doesn't do what it is meant to: it isn't timed.
final class ScenarioBroken implements Exception {
  /// Broken as [message] says.
  ScenarioBroken(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => message;
}

/// What the scenarios' frames that write nothing return, kept so that
/// their work can't be optimised away; read it.
int get scenarioSink => _sink;
var _sink = 0;

/// A workload. [start] builds it on a [FrameRig], renders its first frame
/// and returns the function that runs frame `i` (from 1): the change,
/// layout, paint and present; it returns the bytes written. Frames of a
/// scenario that doesn't [write] to the terminal return 0.
final class FrameScenario {
  /// The scenario [name], doing what [about] says, started by [start].
  const FrameScenario(
    this.name,
    this.about,
    this.start, {
    this.write = true,
    this.ambiguousWidth = 1,
    this.steps = 2000,
    this.caps = const TerminalCaps(),
  });

  /// Its name in a report: `wrap`, `list-scroll`.
  final String name;

  /// What a frame of it changes.
  final String about;

  /// Builds it on a rig and renders its first frame; the function that
  /// runs frame `i`.
  final int Function(int i) Function(FrameRig hs) start;

  /// Whether its frames write to the terminal.
  final bool write;

  /// The columns a character of ambiguous East Asian width takes on the
  /// terminal it is for: its [FrameRig] and the emulator that checks its
  /// frames are made with it.
  final int ambiguousWidth;

  /// How many frames a profiler counts of it unless told how many
  /// (tool/alloc's `--frames`): fewer for one whose frames allocate
  /// megabytes, where every window of frames the profiler counts in holds a
  /// collection, the windows halve down to a frame, and each of them costs
  /// a full collection.
  final int steps;

  /// What the terminal it is for can do: its [FrameRig]'s presenter and the
  /// emulator that checks its frames are made with it (images).
  final TerminalCaps caps;

  /// The rig of `width` × `height` cells this scenario runs on.
  FrameRig rig(int width, int height) =>
      FrameRig(width, height, ambiguousWidth: ambiguousWidth, caps: caps);
}

const _spinner = <String>['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧'];

const _phrases = <String>[
  'tool: ran 412 tests ✓ all passed',
  'assistant: the presenter diffs only damaged spans',
  'user: проверь прокрутку и ширину эмодзи 🧪',
  'tool: compiled 87 files · 你好 · 0 warnings',
  'assistant: hardware scroll moved the log by one row',
  'tool: grapheme clusters 👨‍👩‍👧 and flags 🇺🇦 are one cell each',
];

String _spin(int i) => '${_spinner[i & 7]} tok/s ${900 + (i * 37) % 400}';

/// The scenarios, in the order of the report.
final frameScenarios = <FrameScenario>[
  FrameScenario('idle', 'nothing changed', (hs) {
    final s = _Chat(hs)..render();
    return (_) => s.render();
  }),
  FrameScenario('spinner', 'the spinner and the rate in the header', (hs) {
    final s = _Chat(hs)..render();
    return (i) {
      s.right.text = _spin(i);
      return s.render();
    };
  }),
  FrameScenario('typing', 'a character typed or deleted mid-line', (hs) {
    final s = _Chat(hs);
    final p = hs.presenter
      ..cursorVisible = true
      ..cursorShape = CursorShape.bar;
    void type(int i) {
      // one character more or less each frame: 0, 1, …, 32, 31, …, 0
      final k = i % 64 <= 32 ? i % 64 : 64 - i % 64;
      s.input.text = '> explain the ${'x' * k}diff in the presenter, please';
      p.cursorX = 14 + k;
    }

    type(0);
    p.cursorY = hs.surface.height - 2;
    s.render();
    return (i) {
      type(i);
      return s.render();
    };
  }),
  FrameScenario('log-line', 'a line appended to the log, the count updated', (
    hs,
  ) {
    final s = _Chat(hs)..render();
    return (i) {
      s.log.add('${_phrases[i % _phrases.length]} #$i');
      s.status.text = ' ${s.log.length} messages';
      return s.render();
    };
  }),
  FrameScenario(
    'log-bar',
    'the same, the log beside a scrollbar column (no DECSLRM margins)',
    (hs) {
      final s = _Chat(hs, scrollbar: true)..render();
      return (i) {
        s.log.add('${_phrases[i % _phrases.length]} #$i');
        s.status.text = ' ${s.log.length} messages';
        return s.render();
      };
    },
  ),
  FrameScenario('repaint-all', 'every object repainted, the spinner changed', (
    hs,
  ) {
    final s = _Chat(hs)..render();
    return (i) {
      s.owner.markAllDirty();
      s.right.text = _spin(i);
      return s.render();
    };
  }),
  FrameScenario('full-frame', 'the screen forgotten: every cell written', (hs) {
    final s = _Chat(hs)..render();
    return (i) {
      hs.presenter.invalidate();
      s.owner.markAllDirty();
      s.right.text = _spin(i);
      return s.render();
    };
  }),
  FrameScenario(
    'tree',
    'one text changed in rows × 6 texts, no inner boundary',
    (
      hs,
    ) {
      final s = _Grid(hs)..render();
      return (i) {
        s.cells[(i * 7) % s.cells.length].text = 'cell $i';
        return s.render();
      };
    },
  ),
  FrameScenario(
    'tree-all',
    'every text in rows × 6 repaint boundaries changed',
    (hs) {
      final s = _BoundedGrid(hs)..render();
      return (i) {
        for (final cell in s.cells) {
          cell.text = 'cell $i';
        }
        return s.render();
      };
    },
  ),
  FrameScenario(
    'wrap',
    'a word typed into a mixed-script paragraph, re-wrapped, as a Text is: '
        'keeping its paint by itself',
    (
      hs,
    ) {
      final s = _Prose(hs, autoKeepsPaint: true)..render();
      return (i) {
        s.type(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'wrap-plain',
    'the same with the paragraph not keeping its paint: what wrap measures '
        'against a core from before it could',
    (hs) {
      final s = _Prose(hs)..render();
      return (i) {
        s.type(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'shift',
    'a paragraph of words of one length at its full size, shifted by a word '
        'each frame so that every row changes, as a Text is: turning plain '
        'by itself',
    (hs) {
      final s = _Shift(hs, autoKeepsPaint: true)..render();
      return (i) {
        s.shift(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'shift-plain',
    'the same with the paragraph not keeping its paint',
    (hs) {
      final s = _Shift(hs)..render();
      return (i) {
        s.shift(i);
        return s.render();
      };
    },
  ),
  FrameScenario('ellipsis', 'the same cut off at 2/3 of the rows with "…"', (
    hs,
  ) {
    final s = _Prose(hs, maxLines: hs.surface.height * 2 ~/ 3)..render();
    final w = hs.surface.width;
    final last = (s.paragraph.maxLines! - 1) * w;
    var cut = false;
    for (var x = 0; x < w; x++) {
      cut = cut || (cellGlyphAt(hs.surface, last + x) & kGlyphMask) == 0x2026;
    }
    if (!cut) {
      throw ScenarioBroken('no ellipsis on line ${s.paragraph.maxLines}');
    }
    return (i) {
      s.type(i);
      return s.render();
    };
  }),
  if (hasParagraphEllipsis)
    FrameScenario(
      'ellipsis-dots',
      'the same cut off at 2/3 of the rows with the ASCII ellipsis "..."',
      (hs) {
        final s = _Prose(
          hs,
          maxLines: hs.surface.height * 2 ~/ 3,
          ellipsis: '...',
        )..render();
        _requireCut(hs, s.paragraph.maxLines!, '...');
        return (i) {
          s.type(i);
          return s.render();
        };
      },
    ),
  FrameScenario(
    'wrap-ambig',
    'a word typed into the mixed-script paragraph on a terminal whose '
        'ambiguous characters (Cyrillic, quotes, dashes) take two cells',
    (hs) {
      final s = _Prose(hs)..render();
      return (i) {
        s.type(i);
        return s.render();
      };
    },
    ambiguousWidth: 2,
  ),
  FrameScenario(
    'ellip-ambig',
    'the same cut off at 2/3 of the rows with "…", on that terminal, '
        'where the ellipsis takes two cells',
    (hs) {
      final s = _Prose(hs, maxLines: hs.surface.height * 2 ~/ 3)..render();
      _requireCut(hs, s.paragraph.maxLines!, '\u2026');
      return (i) {
        s.type(i);
        return s.render();
      };
    },
    ambiguousWidth: 2,
  ),
  FrameScenario(
    'wrap-bidi',
    'a word typed into a Latin, Hebrew and Arabic paragraph in visual order',
    (hs) {
      final s = _Prose(hs, sentences: _bidiSentences, visual: true)..render();
      return (i) {
        s.type(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'tint',
    'a translucent pen over the whole screen of text, its color changed each '
        'frame: every cell restyled over its own style, glyphs kept',
    (hs) {
      final w = hs.surface.width;
      final h = hs.surface.height;
      final base = hs.styles.pen(
        const Pen(fg: Color.rgb(200, 200, 200), bg: Color.rgb(16, 18, 24)),
      );
      final accent = hs.styles.pen(const Pen(fg: Color.rgb(255, 140, 0)));
      hs.canvas.fill(0, 0, w, h, base);
      for (var y = 0; y < h; y++) {
        hs.canvas.text(
          0,
          y,
          _phrases[y % _phrases.length],
          y % 3 == 0 ? accent : base,
        );
      }
      hs.presenter.present(hs.surface);
      return (i) {
        final tint = hs.styles.pen(
          Pen(bg: Color.rgb(i * 7 % 256, 40, 90), bgAlpha: 90),
        );
        hs.canvas.fill(0, 0, w, h, tint);
        return hs.presenter.present(hs.surface);
      };
    },
  ),
  FrameScenario(
    'pens',
    'a sentence of the paragraph highlighted: new pens, no layout',
    (hs) {
      final s = _Prose(hs)..render();
      return (i) {
        s.highlight(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'layout-40k',
    'a new paragraph of 40k characters of word-wrapped Latin text, laid out '
        'for the first time',
    (hs) {
      final s = _Doc(hs, _latinText(40000))..render();
      return (i) {
        s.open(i);
        return s.render();
      };
    },
    steps: 60,
  ),
  FrameScenario(
    'layout-160k',
    'the same with a paragraph of 160k characters',
    (hs) {
      final s = _Doc(hs, _latinText(160000))..render();
      return (i) {
        s.open(i);
        return s.render();
      };
    },
    steps: 20,
  ),
  FrameScenario(
    'rewrap',
    'a paragraph of 40k characters re-wrapped, 200 and 120 columns wide in '
        'turn',
    (hs) {
      final s = _Doc(hs, _latinText(40000), narrowTo: 120)..render();
      return (i) {
        s.resize(i);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'long-line-cut',
    'a new line of 20k characters, wrap none, one line, cut off with "…" '
        "at the screen's width",
    (hs) {
      final s = _Doc(
        hs,
        _latinText(20000, newlines: false),
        wrap: TextWrap.none,
        maxLines: 1,
      )..render();
      _requireCut(hs, 1, '…');
      return (i) {
        s.open(i);
        return s.render();
      };
    },
    steps: 100,
  ),
  FrameScenario(
    'mixed-visual',
    'a new paragraph of 10k characters of CJK, Hebrew, Arabic, emoji (ZWJ, '
        'flags), combining marks and Latin, laid out in visual order',
    (hs) {
      final s = _Doc(hs, _mixedText(10000), visual: true)..render();
      return (i) {
        s.open(i);
        return s.render();
      };
    },
    steps: 60,
  ),
  FrameScenario(
    'type-40k',
    'a character typed into a paragraph of 40k characters near its start '
        'and taken back, in turn',
    (hs) {
      final s = _Doc(hs, _latinText(40000))..render();
      final text = s.text;
      final typed = '${text.substring(0, 200)}x${text.substring(200)}';
      return (i) {
        s.edit(i.isEven ? typed : text);
        return s.render();
      };
    },
  ),
  FrameScenario(
    'log-visual',
    'a new log of 200 lines, Hebrew in every 20th, laid out in visual order',
    (hs) {
      final s = _Doc(hs, _logText(200), visual: true)..render();
      return (i) {
        s.open(i);
        return s.render();
      };
    },
    steps: 60,
  ),
  FrameScenario(
    'list-scroll',
    'a row scrolled in a list of 100k items of 1 to 3 rows, built as they come',
    (hs) {
      final s = _List(hs)..render();
      return (i) {
        // down a row a frame for 200 frames, then back up
        final k = i % 400;
        s.list.scrollOffset = k <= 200 ? k : 400 - k;
        return s.render();
      };
    },
  ),
  FrameScenario('keys', '2000 key and mouse events decoded', (_) {
    final bytes = _keyBytes(200);
    final parser = InputParser();
    final n = parser.feed(bytes).length;
    if (n != 2000 || parser.hasPending) {
      throw ScenarioBroken('decoded $n events, expected 2000');
    }
    return (_) {
      _sink += parser.feed(bytes).length;
      return 0;
    };
  }, write: false),
  if (hasKeepsPaint) ...[
    FrameScenario(
      'wrap-kept',
      'the wrap scenario with the paragraph keeping its paint',
      (hs) {
        final s = _Prose(hs, keepsPaint: true)..render();
        return (i) {
          s.type(i);
          return s.render();
        };
      },
    ),
    FrameScenario(
      'wrap-auto',
      'the wrap scenario with the paragraph left to keep its paint itself',
      (hs) {
        final s = _Prose(hs, autoKeepsPaint: true)..render();
        return (i) {
          s.type(i);
          return s.render();
        };
      },
    ),
    FrameScenario(
      'ellipsis-kept',
      'the ellipsis scenario with the paragraph keeping its paint',
      (hs) {
        final s = _Prose(
          hs,
          maxLines: hs.surface.height * 2 ~/ 3,
          keepsPaint: true,
        )..render();
        _requireCut(hs, s.paragraph.maxLines!, '\u2026');
        return (i) {
          s.type(i);
          return s.render();
        };
      },
    ),
    FrameScenario(
      'wrap-ambig-kept',
      'the wrap-ambig scenario with the paragraph keeping its paint',
      (hs) {
        final s = _Prose(hs, keepsPaint: true)..render();
        return (i) {
          s.type(i);
          return s.render();
        };
      },
      ambiguousWidth: 2,
    ),
  ],
  FrameScenario(
    'dash',
    'the dashboard of Hawk TUI as twk widgets build it: 40 list rows whose '
        'text changes, the selected row moved, the progress bar grown',
    (hs) {
      final s = _Dash(hs)..render();
      return (i) {
        s
          ..rows(i)
          ..select(i)
          ..progress(i);
        return s.render();
      };
    },
    steps: 1000,
  ),
  FrameScenario(
    'dash-rows',
    "the same, only the rows' text changed",
    (hs) {
      final s = _Dash(hs)..render();
      return (i) {
        s.rows(i);
        return s.render();
      };
    },
    steps: 1000,
  ),
  FrameScenario('dash-one', 'the same, only the progress bar grown', (hs) {
    final s = _Dash(hs)..render();
    return (i) {
      s.progress(i);
      return s.render();
    };
  }),
  FrameScenario(
    'dash-bd',
    'dash with its List and Body panels in repaint boundaries',
    (hs) {
      final s = _Dash(hs, boundaries: true)..render();
      return (i) {
        s
          ..rows(i)
          ..select(i)
          ..progress(i);
        return s.render();
      };
    },
    steps: 1000,
  ),
  if (hasKittyAnimation)
    FrameScenario(
      'img-kitty-anim',
      'an animation of $_imageFrames frames kitty plays itself, sent and '
          'painted before, on screen beside the spinner that changes',
      (hs) {
        final s = _Images(hs);
        final image = animatedKittyImage(
          s.frames(GraphicsProtocol.kitty).first.data,
          [for (final f in s.frames(GraphicsProtocol.kitty).skip(1)) f.data],
          List.filled(_imageFrames, const Duration(milliseconds: 80)),
          pixelWidth: _imageCols * 10,
          pixelHeight: _imageRows * 20,
        );
        s.render(image, 0);
        // the image's widget paints it once: the terminal plays it
        return s.spin;
      },
      caps: kittyAnimationCaps,
    ),
  FrameScenario(
    'img-kitty',
    'the next of $_imageFrames frames of an image of $_imageCols × '
        "$_imageRows cells on kitty's protocol without its animation, as an "
        'Image draws it: each frame sent once and kept, then placed again',
    (hs) {
      final s = _Images(hs);
      final frames = keptKittyFrames(
        [for (final f in s.frames(GraphicsProtocol.kitty)) f.data],
        pixelWidth: _imageCols * 10,
        pixelHeight: _imageRows * 20,
      );
      s.render(frames.first, 0);
      return (i) => s.render(frames[i % frames.length], i);
    },
    caps: const TerminalCaps(graphics: GraphicsProtocol.kitty),
  ),
  FrameScenario(
    'img-sixel',
    'the next of $_imageFrames frames of the image drawn in sixel',
    (hs) {
      final s = _Images(hs);
      final frames = s.frames(GraphicsProtocol.sixel);
      s.render(frames.first, 0);
      return (i) => s.render(frames[i % frames.length], i);
    },
    caps: const TerminalCaps(graphics: GraphicsProtocol.sixel),
  ),
  FrameScenario(
    'img-blocks',
    'the next of $_imageFrames frames of the image drawn in half blocks: '
        'its ${_imageCols * _imageRows} cells recolored',
    (hs) {
      final s = _Images(hs)..blocks(0);
      return s.blocks;
    },
  ),
];

/// The image of the image scenarios: [_imageFrames] frames of
/// [_imageCols] × [_imageRows] cells of 10 × 20 pixels.
const _imageFrames = 12;
const _imageCols = 40;
const _imageRows = 12;

/// The bytes of a kitty frame: about what a PNG of a GIF's frame of
/// 400 × 240 pixels takes. The emulator reads base64 and not the image.
const _kittyFrameBytes = 12000;

/// The sixels of a frame, the rows of six pixels drawn in one color each.
const int _sixelBands = _imageRows * 20 ~/ 6;

/// An image's frames on a rig, beside a spinner in the top row: sent as
/// kitty or sixel images, or drawn in half blocks.
final class _Images {
  _Images(this.hs)
    : _pen = hs.styles.pen(
        const Pen(fg: Color.rgb(200, 200, 200), bg: Color.rgb(16, 18, 24)),
      ) {
    hs.canvas.fill(0, 0, hs.surface.width, hs.surface.height, _pen);
  }

  final FrameRig hs;
  final int _pen;

  /// Where the image's top left cell is.
  static const _x = 4;
  static const _y = 3;

  /// [_imageFrames] images of [protocol], made once, each of other bytes.
  List<TerminalImage> frames(GraphicsProtocol protocol) => [
    for (var f = 0; f < _imageFrames; f++)
      TerminalImage(
        protocol,
        protocol == GraphicsProtocol.sixel ? _sixel(f) : _bytes(f),
        pixelWidth: _imageCols * 10,
        pixelHeight: _imageRows * 20,
      ),
  ];

  static Uint8List _bytes(int seed) => Uint8List.fromList([
    for (var k = 0; k < _kittyFrameBytes; k++)
      (k * 31 + seed * 7 + k ~/ 97) & 0xFF,
  ]);

  /// A sixel image of the frame's size, each band's sixels of two colors
  /// and of no runs to compress, as a photo's are: about as many bytes as
  /// a kitty frame.
  static Uint8List _sixel(int seed) {
    const w = _imageCols * 10;
    final b = StringBuffer('0;1;0q"1;1;$w;${_sixelBands * 6}')
      ..write('#1;2;${seed * 8 % 100};40;80#2;2;90;${seed * 5 % 100};20');
    for (var band = 0; band < _sixelBands; band++) {
      for (final color in const [1, 2]) {
        b.write('#$color');
        for (var x = 0; x < w; x++) {
          final bits = (x * 7 + band * 13 + seed * 5) % 63 + 1;
          b.writeCharCode(0x3F + (color == 1 ? bits : 63 - bits));
        }
        b.write(color == 1 ? r'$' : '-');
      }
    }
    return Uint8List.fromList(b.toString().codeUnits);
  }

  /// Writes frame [i]'s spinner, the image as it was; the bytes written.
  int spin(int i) {
    hs.canvas.text(0, 0, _spin(i), _pen);
    return hs.presenter.present(hs.surface);
  }

  /// Places [image] and writes frame [i]'s spinner; the bytes written.
  int render(TerminalImage image, int i) {
    hs.canvas
      ..image(_x, _y, _imageCols, _imageRows, image)
      ..text(0, 0, _spin(i), _pen);
    return hs.presenter.present(hs.surface);
  }

  /// The pens of the half blocks: colors that move with the frame.
  late final List<int> _blockPens = [
    for (var c = 0; c < 64; c++)
      hs.styles.pen(
        Pen(
          fg: Color.rgb(c * 4, 255 - c * 4, 128),
          bg: Color.rgb(255 - c * 4, 64, c * 4),
        ),
      ),
  ];

  /// Frame [i] in half blocks, each cell's upper and lower pixel in
  /// [_blockPens]; the bytes written.
  int blocks(int i) {
    final f = i % _imageFrames;
    for (var y = 0; y < _imageRows; y++) {
      for (var x = 0; x < _imageCols; x++) {
        hs.canvas.text(
          _x + x,
          _y + y,
          '▀',
          _blockPens[(x + y * 3 + f * 5) & 63],
        );
      }
    }
    hs.canvas.text(0, 0, _spin(i), _pen);
    return hs.presenter.present(hs.surface);
  }
}

/// Throws [ScenarioBroken] unless line [line] (from 1) of the rig's
/// surface holds [ellipsis], the cells of its glyphs in a row.
void _requireCut(FrameRig hs, int line, String ellipsis) {
  final w = hs.surface.width;
  final at = (line - 1) * w;
  final row = StringBuffer();
  for (var x = 0; x < w; x++) {
    final c = cellGlyphAt(hs.surface, at + x);
    if ((c & kCont) == 0) {
      row.write(hs.glyphs.stringOf(c));
    }
  }
  if (!row.toString().contains(ellipsis)) {
    throw ScenarioBroken('no "$ellipsis" on line $line');
  }
}

/// [n] repetitions of ten events: letters, a Cyrillic letter, arrows with
/// and without modifiers, a kitty-protocol key, SGR mouse press, release
/// and wheel.
Uint8List _keyBytes(int n) {
  const one =
      'ab'
      'ж'
      '\x1b[A'
      '\x1b[1;5C'
      '\x1b[97;5u'
      '\x1b[<0;10;5M'
      '\x1b[<0;10;5m'
      '\x1b[<64;10;5M'
      'z';
  final b = BytesBuilder(copy: false);
  final unit = Uint8List.fromList(one.runes.expand(_utf8).toList());
  for (var i = 0; i < n; i++) {
    b.add(unit);
  }
  return b.takeBytes();
}

List<int> _utf8(int cp) => cp < 0x80
    ? [cp]
    : cp < 0x800
    ? [0xC0 | cp >> 6, 0x80 | cp & 0x3F]
    : [0xE0 | cp >> 12, 0x80 | cp >> 6 & 0x3F, 0x80 | cp & 0x3F];

/// The text of the dashboard's Header and Body.
const _lorem =
    'The quick brown fox jumps over the lazy dog while the terminal renderer '
    'diffs two frame buffers and emits the minimal escape sequence stream '
    'required to bring the screen up to date without flicker or tearing on '
    'any modern emulator.';

/// Hawk TUI's dashboard on a 200 × 50 rig, of the render objects twk's
/// widgets make for it (the adapter of a third party's benchmark,
/// rtwk-hawk-benchmark: Column, Row, Expanded, SizedBox, Box with a border
/// and a title, Text): a Header, a List of 40 rows in boxes, a Body of
/// word-wrapped text in green, a progress bar. A frame changes the rows'
/// text ([rows]), the selected row ([select]), the bar ([progress]) as a
/// widget update sets them; with `boundaries` the List and the Body are in
/// repaint boundaries, as twk's `RepaintBoundary` makes them.
final class _Dash extends _Scene {
  _Dash(super.hs, {bool boundaries = false}) {
    if (hs.surface.width < 40 || hs.surface.height < 46) {
      throw ScenarioBroken('the dashboard needs 40 × 46 cells at least');
    }
    RenderObject boxed(RenderObject child) =>
        boundaries ? (_Boundary()..child = child) : child;
    for (var i = 0; i < 40; i++) {
      final text = RenderParagraph([
        (_row(i, 0), const Pen()),
      ], autoKeepsPaint: true);
      _rows.add(text);
      _boxes.add(RenderDecoratedBox(background: _plain, child: text));
    }
    _boxes.first.background = _reverse;
    _bar = RenderParagraph(
      [(_barText(0), const Pen())],
      wrap: TextWrap.none,
      autoKeepsPaint: true,
    );
    final middle = RenderFlex(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _expanded(
          boxed(
            _panel(
              'List',
              _plain,
              RenderFlex(
                direction: Axis.vertical,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _boxes,
              ),
            ),
          ),
        ),
        _expanded(
          boxed(
            _panel(
              'Body',
              _green,
              RenderParagraph([(_lorem, const Pen())], autoKeepsPaint: true),
            ),
          ),
        ),
      ],
    );
    owner.root = RenderFlex(
      direction: Axis.vertical,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tall(
          3,
          _panel(
            'Header',
            _plain,
            RenderParagraph(
              [(_lorem, const Pen())],
              wrap: TextWrap.none,
              autoKeepsPaint: true,
            ),
          ),
        ),
        _expanded(middle),
        _tall(3, _panel('Progress', _plain, _bar)),
      ],
    );
  }

  static const _plain = Pen();
  static const _green = Pen(fg: Color.green);
  static const _reverse = Pen(attrs: Attr.reverse);

  final _rows = <RenderParagraph>[];
  final _boxes = <RenderDecoratedBox>[];
  late final RenderParagraph _bar;
  var _selected = 0;

  static String _row(int i, int frame) =>
      'item ${i.toString().padLeft(3)} - tick ${frame % 1000}';

  static String _barText(int frame) {
    final label = '${frame % 100}%';
    final left = (198 - label.length) ~/ 2;
    final bar = (198 * ((frame % 100) / 100)).round();
    final chars = List.generate(198, (i) => i < bar ? '█' : ' ')
      ..setRange(left, left + label.length, label.split(''));
    return chars.join();
  }

  static RenderDecoratedBox _panel(
    String title,
    Pen pen,
    RenderObject child,
  ) => RenderDecoratedBox(
    background: pen,
    border: BoxBorder.all(pen: pen),
    titles: [BoxTitle(title)],
    child: child,
  );

  static RenderObject _expanded(RenderObject child) {
    final data = FlexParentData()..flex = 1;
    return child..parentData = data;
  }

  static RenderObject _tall(int rows, RenderObject child) =>
      RenderConstrainedBox(
        additionalConstraints: BoxConstraints.tightFor(height: rows),
        child: child,
      );

  /// The rows' text of frame [i].
  void rows(int i) {
    for (var k = 0; k < 40; k++) {
      _rows[k].spans = [(_row(k, i), const Pen())];
    }
  }

  /// The row of frame [i] selected, the one before not.
  void select(int i) {
    _boxes[_selected].background = _plain;
    _selected = i % 40;
    _boxes[_selected].background = _reverse;
  }

  /// The progress bar of frame [i].
  void progress(int i) => _bar.spans = [(_barText(i), const Pen())];
}

/// A repaint boundary as twk's `RepaintBoundary` widget makes it.
final class _Boundary extends RenderEffect {
  @override
  bool get hasEffect => false;

  @override
  void effectCell(
    int x,
    int y,
    int glyph,
    StyleId style,
    int underGlyph,
    StyleId underStyle,
  ) {
    effectGlyph = glyph;
    effectStyle = style;
  }
}

/// A render tree on a rig, driven the way `TwkApp` drives it.
abstract base class _Scene {
  _Scene(this.hs)
    : ctx = PaintContext(hs.canvas, hs.surface, hs.presenter),
      owner = PipelineOwner(() {}, segmenter: hs.canvas.segmenter);
  final FrameRig hs;
  final PaintContext ctx;
  final PipelineOwner owner;

  int render() {
    owner
      ..flushLayout(hs.surface.width, hs.surface.height)
      ..flushPaint(ctx);
    return hs.presenter.present(hs.surface);
  }
}

/// The screen of `example/chat_demo.dart`: header, log, input and status;
/// with `scrollbar`, a column right of the log: its track, and the thumb
/// at its foot.
final class _Chat extends _Scene {
  _Chat(super.hs, {bool scrollbar = false}) {
    final t = hs.styles;
    final bg = t.pen(
      const Pen(bg: Color.rgb(16, 18, 24), fg: Color.rgb(200, 200, 200)),
    );
    final header = t.pen(
      const Pen(
        fg: .rgb(255, 255, 255),
        bg: .rgb(0, 90, 180),
        attrs: Attr.bold,
      ),
    );
    final headerDim = t.pen(
      const Pen(fg: Color.rgb(200, 220, 255), bg: Color.rgb(0, 90, 180)),
    );
    final inputPen = t.pen(
      const Pen(
        fg: Color.rgb(255, 140, 0),
        bg: Color.rgb(24, 26, 34),
        attrs: Attr.bold,
      ),
    );
    final statusPen = t.pen(
      const Pen(
        fg: Color.rgb(150, 150, 160),
        bg: Color.rgb(30, 30, 40),
        attrs: Attr.italic,
      ),
    );
    final user = t.pen(const Pen(fg: Color.rgb(80, 160, 255)));
    final tool = t.pen(
      const Pen(
        fg: Color.rgb(90, 200, 120),
        link: 'file:///tmp/twk_core_build.log',
      ),
    );
    final assistant = t.pen(const Pen(fg: Color.rgb(220, 220, 220)));
    right = RenderText(_spin(0), headerDim, boundary: true);
    log = RenderLog(
      pen: bg,
      itemPen: (_, line) => line.startsWith('user')
          ? user
          : (line.startsWith('tool') ? tool : assistant),
    );
    input = RenderText('> ', inputPen, boundary: true);
    status = RenderText('', statusPen, boundary: true);
    owner.root = RenderBox(
      pen: bg,
      boundary: true,
      child: RenderColumn(<(RenderObject, int?)>[
        (
          RenderRow(<(RenderObject, int?)>[
            (RenderText(' twk_core · bench', header, boundary: true), null),
            (right, 26),
          ]),
          1,
        ),
        if (scrollbar)
          (
            RenderRow(<(RenderObject, int?)>[
              (log, null),
              (
                RenderColumn(<(RenderObject, int?)>[
                  (
                    RenderBox(pen: t.pen(const Pen(bg: Color.rgb(40, 42, 50)))),
                    null,
                  ),
                  (
                    RenderBox(
                      pen: t.pen(const Pen(bg: Color.rgb(120, 124, 140))),
                    ),
                    3,
                  ),
                ]),
                1,
              ),
            ]),
            null,
          )
        else
          (log, null),
        (input, 1),
        (status, 1),
      ]),
    );
    for (var i = 0; i < hs.surface.height; i++) {
      log.add('${_phrases[i % _phrases.length]} #$i');
    }
  }

  late final RenderText right;
  late final RenderLog log;
  late final RenderText input;
  late final RenderText status;
}

/// A tree with no repaint boundary below the root: one row of six texts
/// per screen row, so a change anywhere repaints all of it.
final class _Grid extends _Scene {
  _Grid(super.hs) {
    final t = hs.styles;
    final bg = t.pen(const Pen(bg: Color.rgb(16, 18, 24)));
    final pens = <int>[
      t.pen(const Pen(fg: Color.rgb(80, 160, 255))),
      t.pen(const Pen(fg: Color.rgb(90, 200, 120), attrs: Attr.bold)),
      t.pen(const Pen(fg: Color.rgb(220, 220, 220), bg: Color.rgb(38, 44, 58))),
    ];
    final w = hs.surface.width ~/ 6;
    RenderText cell(int x, int y) {
      final t = RenderText('r$y c$x · ячейка', pens[(x + y) % pens.length]);
      cells.add(t);
      return t;
    }

    owner.root = RenderBox(
      pen: bg,
      boundary: true,
      child: RenderColumn(<(RenderObject, int?)>[
        for (var y = 0; y < hs.surface.height; y++)
          (
            RenderRow(<(RenderObject, int?)>[
              for (var x = 0; x < 6; x++) (cell(x, y), x == 5 ? null : w),
            ]),
            1,
          ),
      ]),
    );
  }

  final cells = <RenderText>[];
}

/// Six independently repainted texts per screen row.
final class _BoundedGrid extends _Scene {
  _BoundedGrid(super.hs) {
    final w = hs.surface.width ~/ 6;
    RenderText cell(int x, int y) {
      final t = RenderText(
        'row $y column $x',
        hs.styles.pen(const Pen()),
        boundary: true,
      );
      cells.add(t);
      return t;
    }

    owner.root = RenderColumn(<(RenderObject, int?)>[
      for (var y = 0; y < hs.surface.height; y++)
        (
          RenderRow(<(RenderObject, int?)>[
            for (var x = 0; x < 6; x++) (cell(x, y), x == 5 ? null : w),
          ]),
          1,
        ),
    ]);
  }

  final cells = <RenderText>[];
}

const _latin = Pen(fg: Color.rgb(220, 220, 220));
const _cyrillic = Pen(fg: Color.rgb(120, 180, 255), attrs: Attr.italic);
const _cjk = Pen(fg: Color.rgb(255, 190, 90), attrs: Attr.bold);
const _emoji = Pen(fg: Color.rgb(90, 200, 120));
const _highlight = Pen(fg: Color.rgb(16, 18, 24), bg: Color.rgb(250, 200, 80));

/// The sentences of [_Prose], each a span in the pen of its script.
const _sentences = <(String, Pen)>[
  (
    'The presenter compares every row with what the terminal shows and '
        'writes only the cells that changed since the last frame. ',
    _latin,
  ),
  (
    'Абзац переносится по словам, а не по буквам: слово, которое не '
        'помещается, целиком уходит на следующую строку. ',
    _cyrillic,
  ),
  ('中文段落可以在任意两个汉字之间换行，但不会在句号或逗号之前断开。 ', _cjk),
  (
    'Emoji take two cells 🧪 🚀 and a family 👨‍👩‍👧 or a flag 🇺🇦 is one '
        'grapheme of several code points. ',
    _emoji,
  ),
  (
    'Hyphenated words like well-known and self-contained may break after '
        'the hyphen; spaces at the end of a line hang beyond it. ',
    _latin,
  ),
  ('日本語の文章も同じように折り返されます。「括弧」の内側では改行しません。 ', _cjk),
  (
    'Числа 1234 и 5678, тире — и «кавычки» остаются на своих местах. ',
    _cyrillic,
  ),
  ('한국어 문장은 음절 사이에서 줄이 바뀔 수 있습니다. ', _cjk),
];

/// The sentences of the bidi [_Prose]: a paragraph that runs left to
/// right, with right-to-left runs of Hebrew and Arabic in it, numbers and
/// brackets among them.
const _bidiSentences = <(String, Pen)>[
  (
    'The presenter compares every row with what the terminal shows and '
        'writes only the cells that changed since the last frame. ',
    _latin,
  ),
  (
    'פסקה נשברת לפי מילים ולא לפי אותיות: מילה שאינה נכנסת עוברת כולה '
        'לשורה הבאה (כמו 1234 ו-5678). ',
    _cyrillic,
  ),
  (
    'A line mixes שלום עולם with مرحبا بالعالم and [brackets] that mirror '
        'in a right-to-left run. ',
    _emoji,
  ),
  (
    'تنكسر الفقرة بين الكلمات، والأرقام ١٢٣ و456 تبقى في أماكنها «هنا». ',
    _cjk,
  ),
];

/// Where [_Prose.type] types [_typed]: after this start of the first
/// sentence.
const _lead = 'The presenter ';
const _typed = 'of the core, written in plain Dart with no dependencies, ';

/// A paragraph of mixed-script text (Latin, Cyrillic, CJK, emoji, or the
/// sentences given), word wrapped, about as long as fills 85% of the
/// screen's cells, on a box; in visual order when asked for.
final class _Prose extends _Scene {
  _Prose(
    super.hs, {
    int? maxLines,
    List<(String, Pen)> sentences = _sentences,
    bool visual = false,
    String ellipsis = '\u2026',
    bool keepsPaint = false,
    bool autoKeepsPaint = false,
  }) {
    if (visual) {
      owner.textOrder = TextOrder.visual;
    }
    final target = hs.surface.width * hs.surface.height * 17 ~/ 20;
    for (var k = 0, cells = 0; cells < target; k++) {
      final s = sentences[k % sentences.length];
      base.add(s);
      cells += stringWidth(s.$1);
    }
    _tail = base.first.$1.substring(_lead.length);
    paragraph = cutParagraph(
      base,
      maxLines: maxLines,
      ellipsis: ellipsis,
      keepsPaint: keepsPaint,
      autoKeepsPaint: autoKeepsPaint,
    );
    owner.root = RenderBox(
      pen: hs.styles.pen(const Pen(bg: Color.rgb(16, 18, 24))),
      boundary: true,
      child: paragraph,
    );
  }

  final base = <(String, Pen)>[];
  late final RenderParagraph paragraph;
  late final String _tail;

  /// [_typed] typed into the first sentence a character a frame, then
  /// deleted again.
  void type(int i) {
    const n = 2 * _typed.length;
    final k = i % n <= _typed.length ? i % n : n - i % n;
    paragraph.spans = List.of(base)
      ..[0] = ('$_lead${_typed.substring(0, k)}$_tail', base.first.$2);
  }

  /// Sentence `i % spans` highlighted, the one before it no longer.
  void highlight(int i) {
    final h = i % base.length;
    paragraph.spans = [
      for (var k = 0; k < base.length; k++)
        if (k == h) (base[k].$1, _highlight) else base[k],
    ];
  }
}

/// A paragraph of the screen's size of words of five digits and a space (six
/// cells), cut at the screen's height, the text moved on by a word at each
/// [shift]: the lines of words of one length break at the same places, so
/// every row changes (in prose of words of different lengths the breaks
/// meet again within two rows).
final class _Shift extends _Scene {
  _Shift(super.hs, {bool autoKeepsPaint = false}) {
    paragraph = cutParagraph(
      _spans(0),
      maxLines: hs.surface.height,
      ellipsis: '\u2026',
      autoKeepsPaint: autoKeepsPaint,
    );
    owner.root = RenderBox(
      pen: hs.styles.pen(const Pen(bg: Color.rgb(16, 18, 24))),
      boundary: true,
      child: paragraph,
    );
  }

  late final RenderParagraph paragraph;

  static const _pen = Pen(fg: Color.rgb(200, 200, 200));

  List<(String, Pen)> _spans(int from) {
    final perRow = hs.surface.width ~/ 6;
    final words = perRow * hs.surface.height + perRow;
    return [
      (
        [
          for (var k = from; k < from + words; k++)
            (k % 100000).toString().padLeft(5, '0'),
        ].join(' '),
        _pen,
      ),
    ];
  }

  /// The text moved on to the word [i].
  void shift(int i) => paragraph.spans = _spans(i);
}

/// A [RenderList] of 100k items over the screen, 1 to 3 rows of text each,
/// built as they come into view.
final class _List extends _Scene implements ListItemManager {
  _List(super.hs) {
    list = RenderList(
      items: this,
      itemCount: 100000,
      background: const Pen(bg: Color.rgb(16, 18, 24)),
    );
    owner.root = list;
  }

  late final RenderList list;

  static const _pen = Pen(fg: Color.rgb(220, 220, 220));

  @override
  void buildItem(int index) => list.insertItem(
    RenderParagraph([
      (
        [
          for (var k = 0; k <= index % 3; k++)
            '${_phrases[(index + k) % _phrases.length]} #$index',
        ].join('\n'),
        _pen,
      ),
    ]),
    index,
  );

  @override
  void dropItem(RenderObject item) => list.remove(item);
}

const _words = <String>[
  'the',
  'presenter',
  'writes',
  'only',
  'cells',
  'that',
  'changed',
  'since',
  'last',
  'frame',
  'terminal',
  'paragraph',
  'breaks',
  'lines',
  'at',
  'words',
  'and',
  'a',
  'log',
  'of',
  'tool',
  'calls',
  'was',
  'loaded',
  'from',
  'disk',
  'with',
  'well-known',
  'self-contained',
  'tokens',
  'per',
  'second',
  'in',
  'plain',
  'Dart',
  'no',
  'dependencies',
  'layout',
  'width',
  'height',
];

/// About [n] characters of Latin words in sentences, from a fixed
/// pseudo-random sequence; with `newlines`, a line break after about every
/// tenth sentence.
String _latinText(int n, {bool newlines = true}) {
  final b = StringBuffer();
  var len = 0;
  var seed = 12345;
  int next(int m) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return (seed >> 8) % m;
  }

  for (var sentence = 1; len < n; sentence++) {
    final count = 6 + next(10);
    for (var k = 0; k < count; k++) {
      var w = _words[next(_words.length)];
      if (k == 0) {
        w = '${w[0].toUpperCase()}${w.substring(1)}';
      }
      b.write(w);
      len += w.length;
      if (k < count - 1) {
        b.write(' ');
        len++;
      }
    }
    final end = newlines && sentence % 10 == 0 ? '.\n' : '. ';
    b.write(end);
    len += 2;
  }
  return b.toString();
}

/// The pieces [_mixedText] cycles through: Latin words, CJK, Hebrew,
/// Arabic, emoji with ZWJ, flags, emoji with a skin tone, and letters
/// with combining marks.
const _mixedPieces = <String>[
  'The quick brown fox jumps over the lazy dog, ',
  '中文段落可以在任意两个汉字之间换行，日本語の文章も同じです。',
  ' שלום עולם, פסקה נשברת לפי מילים ולא לפי אותיות 1234 ',
  ' مرحبا بالعالم، تنكسر الفقرة بين الكلمات ١٢٣ و456 ',
  'family 👨‍👩‍👧‍👦 and 🧑‍💻 at work ',
  'flags 🇺🇦 🇯🇵 🇩🇪 🇧🇷 and 👍🏽 ',
  'combining: é ñ ä ô ž ǖ ',
  '한국어 문장은 음절 사이에서 줄이 바뀔 수 있습니다. ',
  'A line mixes שלום with مرحبا and [brackets] (in a run). ',
];

/// A log of [lines] lines, each a request served but every 20th, a
/// message in Hebrew: a text of many paragraphs, a few of them with
/// right-to-left text.
String _logText(int lines) {
  final b = StringBuffer();
  for (var i = 0; i < lines; i++) {
    if (i % 20 == 7) {
      b.write('[$i] user wrote: שלום עולם, מה שלומך היום 42\n');
    } else {
      b.write(
        '[$i] GET /api/items?page=$i 200 OK in ${i % 97} ms, cache hit\n',
      );
    }
  }
  return b.toString();
}

/// About [n] characters (UTF-16 code units) of [_mixedPieces], in order.
String _mixedText(int n) {
  final b = StringBuffer();
  var len = 0;
  for (var k = 0; len < n; k++) {
    final p = _mixedPieces[k % _mixedPieces.length];
    b.write(p);
    len += p.length;
  }
  return b.toString();
}

/// One long paragraph on a box, in a box that limits its width: a document
/// opened or a log loaded. [open] puts a new paragraph of the text in
/// place, to be laid out for the first time; [resize] changes the width the
/// same paragraph is laid out at.
final class _Doc extends _Scene {
  _Doc(
    super.hs,
    this.text, {
    this.wrap = TextWrap.word,
    this.maxLines,
    bool visual = false,
    this.narrowTo = 0,
  }) {
    if (visual) {
      owner.textOrder = TextOrder.visual;
    }
    wide = hs.surface.width;
    limit = RenderConstrainedBox(
      additionalConstraints: constraintsUpTo(wide, hs.surface.height),
    );
    owner.root = RenderBox(
      pen: hs.styles.pen(const Pen(bg: Color.rgb(16, 18, 24))),
      boundary: true,
      child: limit,
    );
    open(0);
  }

  final String text;
  final TextWrap wrap;
  final int? maxLines;

  /// The width [resize] alternates with the screen's.
  final int narrowTo;
  late final int wide;
  late final RenderConstrainedBox limit;

  /// A new paragraph of the text, the frame's number in front of it so
  /// that the screen differs from the last frame's.
  void open(int i) {
    limit.child = RenderParagraph(
      [('#$i $text', _latin)],
      wrap: wrap,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      maxLines: maxLines,
    );
  }

  /// The paragraph [open] made given [text] as its one span: an edit of
  /// it, split and laid out again about where it changed.
  void edit(String text) {
    (limit.child! as RenderParagraph).spans = [(text, _latin)];
  }

  /// The paragraph laid out at the narrow width on odd frames, at the
  /// screen's on even ones.
  void resize(int i) {
    limit.additionalConstraints = constraintsUpTo(
      i.isOdd ? narrowTo : wide,
      hs.surface.height,
    );
  }
}
