// The Images group of the gallery.

import 'dart:math' as math;

import 'package:twk/twk.dart' show Alignment;
import 'package:twk_rich/image.dart';
import 'package:twk_rich/svg.dart';

import '../../page.dart';
import '../pictures.dart';

part 'image.dart';
part 'svg.dart';

/// The group of the catalog these pages are in.
const _group = 'Images';

/// The pages of the Images group that draw.
final imagePages = <GalleryPage>[_image, _svg];
