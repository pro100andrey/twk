/// TinySVG: the part of SVG that icons and diagrams use, read as a
/// `VectorPicture` that is drawn crisp at the size and density it is shown
/// in (`ImageSource.vector`).
///
/// A library of its own, which neither `package:twk_rich/twk_rich.dart` nor
/// `package:twk_rich/image.dart` exports: an app that shows no SVG compiles
/// none of the reader.
///
/// Read: `svg` (its `width`, `height`, `viewBox` and `preserveAspectRatio`),
/// `g`, `a`, `switch`, `symbol`, `defs`, `use` (of an element by its id),
/// `path` (every command, arcs too), `rect` (with rounded corners),
/// `circle`, `ellipse`, `line`, `polyline`, `polygon`, `linearGradient`
/// and `radialGradient` (stops, `objectBoundingBox` and `userSpaceOnUse`,
/// `gradientTransform`, `spreadMethod`, `href` to another gradient's stops
/// and attributes, a radial's focus), `transform` lists, and the
/// properties `fill`, `stroke`, `fill-rule`, `fill-opacity`,
/// `stroke-opacity`, `opacity`, `stroke-width`, `stroke-linecap`,
/// `stroke-linejoin`, `stroke-miterlimit`, `color` (`currentColor`),
/// `display`, `stop-color` and `stop-opacity`, as attributes and in
/// `style`. Colours are `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`,
/// `rgba()`, `transparent` and some sixty names. An element's `opacity`
/// weighs each shape in it, not the group drawn as one.
///
/// Left out, without an error: `style` elements and CSS rules, text,
/// dashes, markers, patterns, clips, masks, filters, images, and the sizes
/// and `viewBox` of a nested `svg`.
///
/// A document that is not well formed, has path data, a transform or
/// a `viewBox` that is not one, or goes past the `SvgLimits` (its length,
/// the elements, their depth, a path's length and segments, the elements
/// drawn) fails with an `SvgException`; none loops without end.
library;

export 'src/svg/tiny_svg.dart' show SvgException, SvgLimits, parseSvg;
