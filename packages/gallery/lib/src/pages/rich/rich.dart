// The Rich group of the gallery.

import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show Pen, RenderParagraph;
import 'package:twk_rich/twk_rich.dart';

import '../../page.dart';
import '../kit/kit.dart';
import '../snippets.g.dart';

part 'bigtext.dart';
part 'codeview.dart';
part 'codeview_samples.dart';
part 'diffview.dart';
part 'jsonview.dart';
part 'markdowncodeblocks.dart';
part 'markdownstream.dart';
part 'markdownview.dart';
part 'qrcode.dart';
part 'richviewport.dart';
part 'syntaxthemescope.dart';

/// The group of the catalog these pages are in.
const _group = 'Rich';

/// The pages of the Rich group that draw.
final richPages = <GalleryPage>[
  _markdownView,
  _markdownStream,
  _markdownCodeBlocks,
  _richViewport,
  _codeView,
  _syntaxThemeScope,
  _diffView,
  _jsonView,
  _bigText,
  _qrCode,
];
