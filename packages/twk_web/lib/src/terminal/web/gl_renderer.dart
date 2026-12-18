/// The terminal drawn with WebGL2: a glyph atlas and one instanced draw of
/// every cell.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show CursorShape, kWide;
import 'package:twk_term/emulator.dart' show DecodedGraphic, RgbaImage;
import 'package:web/web.dart' as web;

import '../model/image_settings.dart';
import '../model/metrics.dart';
import '../model/resolved_font.dart';
import '../model/screen_view.dart';
import '../model/theme.dart';
import '../ports.dart';
import '../render/atlas_layout.dart';
import '../render/frame_builder.dart';
import '../render/image_cache.dart';
import 'glyph_painter.dart';
import 'image_decoder.dart' show BitmapGraphic;

const _vertexShader = '''
#version 300 es
precision highp float;
precision highp int;
in uvec4 a_cell;
in uint a_ul;
uniform ivec2 u_grid;
uniform ivec2 u_cell;
uniform int u_slots;
uniform vec2 u_canvas;
uniform int u_cursorIndex;
uniform int u_cursorCells;
uniform int u_cursorShape;
uniform int u_pass;
flat out uvec4 v_cell;
flat out uint v_ul;
flat out ivec2 v_glyph;
flat out ivec2 v_deco;
flat out int v_index;
out vec2 v_pos;

ivec2 origin(uint slot) {
  if (slot == 0xFFFFFFu) {
    return ivec2(-1);
  }
  int s = int(slot);
  return ivec2((s % u_slots) * u_cell.x, (s / u_slots) * u_cell.y);
}

void main() {
  int id = gl_InstanceID;
  if (u_pass == 3) {
    // the cursor's cells alone, drawn again over the images above the text
    int k = id - u_cursorIndex;
    if (u_cursorShape == 0 || k < 0 || k >= u_cursorCells) {
      gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
      return;
    }
  }
  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  vec2 cell = vec2(u_cell);
  vec2 at = vec2(float((id % u_grid.x) * u_cell.x), float((id / u_grid.x) * u_cell.y));
  vec2 px = at + corner * cell;
  gl_Position = vec4(px.x / u_canvas.x * 2.0 - 1.0, 1.0 - px.y / u_canvas.y * 2.0, 0.0, 1.0);
  v_pos = corner * cell;
  v_cell = a_cell;
  v_ul = a_ul;
  v_glyph = origin(a_cell.x & 0xFFFFFFu);
  v_deco = origin(a_cell.w & 0xFFFFFFu);
  v_index = id;
}
''';

const _fragmentShader = '''
#version 300 es
precision highp float;
precision highp int;
uniform sampler2D u_atlas;
uniform ivec2 u_cell;
uniform int u_blink;
uniform int u_cursorIndex;
uniform int u_cursorCells;
uniform int u_cursorShape;
uniform int u_thin;
uniform vec3 u_cursorColor;
uniform int u_pass;
uniform uint u_defaultBg;
flat in uvec4 v_cell;
flat in uint v_ul;
flat in ivec2 v_glyph;
flat in ivec2 v_deco;
flat in int v_index;
in vec2 v_pos;
out vec4 o;

vec3 rgb(uint c) {
  return vec3(float((c >> 16) & 255u), float((c >> 8) & 255u), float(c & 255u)) / 255.0;
}

void main() {
  ivec2 p = min(ivec2(v_pos), u_cell - 1);
  vec3 fg = rgb(v_cell.y);
  vec3 bg = rgb(v_cell.z);
  int k = v_index - u_cursorIndex;
  bool inCursor = u_cursorShape != 0 && k >= 0 && k < u_cursorCells;
  if (inCursor && u_cursorShape == 1) {
    fg = bg;
    bg = u_cursorColor;
  }
  uint flags = v_cell.x;
  bool glyph = v_glyph.x >= 0 && ((flags & 0x2000000u) == 0u || u_blink != 0);
  if (u_pass == 1) {
    // the backgrounds that are not the default one, which the images below
    // the cells' backgrounds show through
    bool plain = (v_cell.z & 0xFFFFFFu) == u_defaultBg &&
        !(inCursor && u_cursorShape == 1);
    o = plain ? vec4(0.0) : vec4(bg, 1.0);
    return;
  }
  if (u_pass == 2) {
    // the text, the decorations and the cursor's bar over what is drawn
    vec4 c = vec4(0.0);
    if (glyph) {
      vec4 g = texelFetch(u_atlas, v_glyph + p, 0);
      c = (flags & 0x1000000u) != 0u ? g : vec4(fg * g.a, g.a);
    }
    if (v_deco.x >= 0) {
      float a = texelFetch(u_atlas, v_deco + p, 0).a;
      c = c * (1.0 - a) + vec4(rgb(v_ul) * a, a);
    }
    if (inCursor) {
      bool on = false;
      if (u_cursorShape == 2) {
        on = p.y >= u_cell.y - u_thin;
      } else if (u_cursorShape == 3) {
        on = k == 0 && p.x < u_thin;
      } else if (u_cursorShape == 4) {
        on = p.y < u_thin || p.y >= u_cell.y - u_thin ||
            (k == 0 && p.x < u_thin) ||
            (k == u_cursorCells - 1 && p.x >= u_cell.x - u_thin);
      }
      if (on) {
        c = vec4(u_cursorColor, 1.0);
      }
    }
    o = c;
    return;
  }
  vec3 col = bg;
  if (glyph) {
    vec4 g = texelFetch(u_atlas, v_glyph + p, 0);
    if ((flags & 0x1000000u) != 0u) {
      col = col * (1.0 - g.a) + g.rgb;
    } else {
      col = mix(col, fg, g.a);
    }
  }
  if (v_deco.x >= 0) {
    float a = texelFetch(u_atlas, v_deco + p, 0).a;
    col = mix(col, rgb(v_ul), a);
  }
  if (inCursor) {
    bool on = false;
    if (u_cursorShape == 2) {
      on = p.y >= u_cell.y - u_thin;
    } else if (u_cursorShape == 3) {
      on = k == 0 && p.x < u_thin;
    } else if (u_cursorShape == 4) {
      on = p.y < u_thin || p.y >= u_cell.y - u_thin ||
          (k == 0 && p.x < u_thin) ||
          (k == u_cursorCells - 1 && p.x >= u_cell.x - u_thin);
    }
    if (on) {
      col = u_cursorColor;
    }
  }
  o = vec4(col, 1.0);
}
''';

const _imageVertexShader = '''
#version 300 es
precision highp float;
uniform vec4 u_dst;
uniform vec4 u_src;
uniform vec2 u_canvas;
out vec2 v_uv;
void main() {
  vec2 c = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  vec2 px = u_dst.xy + c * u_dst.zw;
  gl_Position = vec4(px.x / u_canvas.x * 2.0 - 1.0, 1.0 - px.y / u_canvas.y * 2.0, 0.0, 1.0);
  v_uv = mix(u_src.xy, u_src.zw, c);
}
''';

const _imageFragmentShader = '''
#version 300 es
precision highp float;
uniform sampler2D u_image;
in vec2 v_uv;
out vec4 o;
void main() {
  o = texture(u_image, v_uv);
}
''';

/// Draws the cells of a [ScreenView] with WebGL2.
///
/// Every cell is one instance of a quad; five 32-bit words per cell say its
/// glyph's and decoration's slots in the atlas, its two colors and its
/// blink bit ([FrameBuilder]). A frame uploads the instance data of the rows
/// that changed, in one `bufferSubData` per run of rows, and whatever glyphs
/// the atlas did not have (one `texSubImage2D` each), then draws every cell
/// with one `drawArraysInstanced`: the cost in calls is the same for a frame
/// of one cell and of all of them. The fragment shader reads the atlas with
/// `texelFetch`, a texel to a pixel, so a glyph is as the canvas rasterised it.
/// The cursor is not in the instance data but in uniforms: moving or blinking
/// it uploads nothing.
///
/// Images are one textured quad per placement ([ScreenView.images]), drawn
/// after the cells where all of them are at z 0 or above, and, where one is
/// below the text, around three draws of the cells: the images under the
/// backgrounds, the backgrounds that are not the default (a pass of the
/// fragment shader), the images above them, the text (another pass,
/// blended), the rest. A frame with no placement runs none of it.
final class GlRenderer implements CellRenderer {
  GlRenderer._(this.canvas, this._gl);

  /// A renderer on [canvas], or null where the browser has no WebGL2 (or the
  /// shaders do not build): the caller falls back to
  /// `Canvas2dRenderer`. The canvas then has a WebGL context or none, and a
  /// canvas keeps its kind of context, so a fallback is on a new canvas.
  static GlRenderer? tryCreate(web.HTMLCanvasElement canvas) {
    final context = canvas.getContext(
      'webgl2',
      {
        'antialias': false,
        'alpha': false,
        'depth': false,
        'stencil': false,
        'powerPreference': 'high-performance',
      }.jsify(),
    );
    if (context == null) {
      return null;
    }
    final renderer = GlRenderer._(
      canvas,
      context as web.WebGL2RenderingContext,
    );
    return renderer._init() ? renderer : null;
  }

  /// The canvas drawn on.
  final web.HTMLCanvasElement canvas;

  final web.WebGL2RenderingContext _gl;

  /// Called once when the browser takes the context away; the canvas is then
  /// useless and the owner draws on a new one with another renderer.
  void Function()? onContextLost;

  late final web.WebGLBuffer _buffer;
  late final web.WebGLVertexArrayObject _vao;
  web.WebGLTexture? _texture;
  late final CanvasGlyphPainter _painter;
  late final FrameBuilder _builder;
  late final int _maxTexture;

  late final web.WebGLUniformLocation _uGrid;
  late final web.WebGLUniformLocation _uCell;
  late final web.WebGLUniformLocation _uSlots;
  late final web.WebGLUniformLocation _uCanvas;
  late final web.WebGLUniformLocation _uBlink;
  late final web.WebGLUniformLocation _uCursorIndex;
  late final web.WebGLUniformLocation _uCursorCells;
  late final web.WebGLUniformLocation _uCursorShape;
  late final web.WebGLUniformLocation _uThin;
  late final web.WebGLUniformLocation _uCursorColor;
  late final web.WebGLUniformLocation _uPass;
  late final web.WebGLUniformLocation _uDefaultBg;
  late final web.WebGLProgram _cellProgram;
  web.WebGLProgram? _imageProgram;

  // The image program did not build: not tried again.
  var _imageProgramFailed = false;

  // The cursor is drawn in this frame (_cursor's last).
  var _cursorShown = false;

  /// The image program's fragment shader, in place of the stock one. For
  /// tests of a program that does not build.
  String? imageFragmentSource;

  /// How many times the image program was built, or tried. For tests.
  var imageProgramAttempts = 0;
  web.WebGLUniformLocation? _uDst;
  web.WebGLUniformLocation? _uSrc;
  web.WebGLUniformLocation? _uImageCanvas;
  var _pass = 0;
  late final ImageTextureCache<web.WebGLTexture> _images;

  @override
  final imageSettings = ImageSettings();

  ResolvedFont? _font;
  var _columns = 0;
  var _rows = 0;
  var _atlas = 0;
  var _instances = Uint32List(0);
  var _dirty = Uint8List(0);
  var _needFull = true;
  var _generation = -1;
  var _lost = false;
  JSFunction? _lostListener;
  var _blinkRows = Uint8List(0);
  var _blinking = 0;

  static const int _target = web.WebGLRenderingContext.TEXTURE_2D;

  /// Builds the program and the buffers; false where a shader does not
  /// compile or the program does not link.
  bool _init() {
    final gl = _gl;
    _maxTexture =
        (gl.getParameter(web.WebGLRenderingContext.MAX_TEXTURE_SIZE)!
                as JSNumber)
            .toDartInt;
    final program = gl.createProgram();
    for (final (type, source) in [
      (web.WebGLRenderingContext.VERTEX_SHADER, _vertexShader),
      (web.WebGLRenderingContext.FRAGMENT_SHADER, _fragmentShader),
    ]) {
      final shader = gl.createShader(type)!;
      gl
        ..shaderSource(shader, source)
        ..compileShader(shader);
      final ok = gl.getShaderParameter(
        shader,
        web.WebGLRenderingContext.COMPILE_STATUS,
      );
      if ((ok as JSBoolean?)?.toDart != true) {
        return false;
      }
      gl.attachShader(program!, shader);
    }
    gl
      ..linkProgram(program!)
      ..useProgram(program);
    if ((gl.getProgramParameter(
          program,
          web.WebGLRenderingContext.LINK_STATUS,
        ) as JSBoolean?)?.toDart !=
        true) {
      return false;
    }
    _cellProgram = program;
    web.WebGLUniformLocation uniform(String name) =>
        gl.getUniformLocation(program, name)!;
    _uGrid = uniform('u_grid');
    _uCell = uniform('u_cell');
    _uSlots = uniform('u_slots');
    _uCanvas = uniform('u_canvas');
    _uBlink = uniform('u_blink');
    _uCursorIndex = uniform('u_cursorIndex');
    _uCursorCells = uniform('u_cursorCells');
    _uCursorShape = uniform('u_cursorShape');
    _uThin = uniform('u_thin');
    _uCursorColor = uniform('u_cursorColor');
    _uPass = uniform('u_pass');
    _uDefaultBg = uniform('u_defaultBg');
    gl.uniform1i(uniform('u_atlas'), 0);

    _vao = gl.createVertexArray()!;
    gl.bindVertexArray(_vao);
    _buffer = gl.createBuffer()!;
    gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _buffer);
    const stride = kInstanceWords * 4;
    final cell = gl.getAttribLocation(program, 'a_cell');
    gl
      ..enableVertexAttribArray(cell)
      ..vertexAttribIPointer(
        cell,
        4,
        web.WebGLRenderingContext.UNSIGNED_INT,
        stride,
        0,
      )
      ..vertexAttribDivisor(cell, 1);
    final ul = gl.getAttribLocation(program, 'a_ul');
    gl
      ..enableVertexAttribArray(ul)
      ..vertexAttribIPointer(
        ul,
        1,
        web.WebGLRenderingContext.UNSIGNED_INT,
        stride,
        16,
      )
      ..vertexAttribDivisor(ul, 1)
      ..pixelStorei(web.WebGLRenderingContext.UNPACK_PREMULTIPLY_ALPHA_WEBGL, 1)
      ..disable(web.WebGLRenderingContext.BLEND)
      ..disable(web.WebGLRenderingContext.DEPTH_TEST);

    // the atlas takes a glyph's pixels from the scratch canvas, where it
    // is bound
    _painter = CanvasGlyphPainter(
      ResolvedFont(
        font: const TerminalFont(family: 'monospace', size: 1),
        metrics: Metrics(advance: 1, lineHeight: 1),
        advance: 1,
        baseline: 0,
      ),
      _uploadGlyph,
    );
    _builder = FrameBuilder(_painter);
    _images = ImageTextureCache<web.WebGLTexture>(
      settings: imageSettings,
      realize: _realizeImage,
      // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
      free: (texture) => _gl.deleteTexture(texture),
    );
    final listener = (web.Event e) {
      e.preventDefault();
      _lost = true;
      onContextLost?.call();
    }.toJS;
    _lostListener = listener;
    canvas.addEventListener('webglcontextlost', listener);
    return true;
  }

  void _uploadGlyph(
    int x,
    int y,
    int width,
    int height,
    web.HTMLCanvasElement source,
  ) {
    _gl.texSubImage2D(
      _target,
      0,
      x,
      y,
      web.WebGLRenderingContext.RGBA.toJS,
      web.WebGLRenderingContext.UNSIGNED_BYTE.toJS,
      source,
    );
  }

  @override
  bool get hasBlinkingCells => _blinking > 0;

  /// Whether the browser took the context away.
  bool get lost => _lost || _gl.isContextLost();

  @override
  void resize(ResolvedFont font, int columns, int rows) {
    final gl = _gl;
    _font = font;
    _columns = columns;
    _rows = rows;
    final m = font.metrics;
    canvas
      ..width = m.pixelWidth(columns)
      ..height = m.pixelHeight(rows);
    canvas.style
      ..width = '${m.pixelWidth(columns) / m.dpr}px'
      ..height = '${m.pixelHeight(rows) / m.dpr}px';
    gl.viewport(0, 0, canvas.width, canvas.height);

    // an atlas of whole slots, big enough for a screen of different glyphs
    _atlas = atlasSideFor(
      m.cellWidth,
      m.cellHeight,
      columns * rows,
      _maxTexture,
    );
    final old = _texture;
    if (old != null) {
      gl.deleteTexture(old);
    }
    final texture = gl.createTexture();
    _texture = texture;
    gl
      ..activeTexture(web.WebGLRenderingContext.TEXTURE0)
      ..bindTexture(_target, texture)
      ..texStorage2D(
        _target,
        1,
        web.WebGLRenderingContext.RGBA8,
        _atlas,
        _atlas,
      )
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_MIN_FILTER,
        web.WebGLRenderingContext.NEAREST,
      )
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_MAG_FILTER,
        web.WebGLRenderingContext.NEAREST,
      );
    _painter.font = font;
    _builder.configure(m, _atlas, _atlas);
    final slots = _builder.layout!.columns;

    gl
      ..uniform2i(_uGrid, columns, rows)
      ..uniform2i(_uCell, m.cellWidth, m.cellHeight)
      ..uniform1i(_uSlots, slots)
      ..uniform2f(_uCanvas, canvas.width.toDouble(), canvas.height.toDouble())
      ..uniform1i(_uThin, m.dpr.round() < 1 ? 1 : m.dpr.round())
      ..bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _buffer)
      ..bufferData(
        web.WebGLRenderingContext.ARRAY_BUFFER,
        (columns * rows * kInstanceWords * 4).toJS,
        web.WebGLRenderingContext.DYNAMIC_DRAW,
      );
    _instances = Uint32List(columns * rows * kInstanceWords);
    _dirty = Uint8List(rows);
    _blinkRows = Uint8List(rows);
    _blinking = 0;
    _needFull = true;
  }

  @override
  void setTheme(TerminalTheme theme) {
    _needFull = true;
  }

  @override
  void draw(ScreenView view, [FrameState state = const FrameState()]) {
    final font = _font;
    if (font == null ||
        lost ||
        view.columns != _columns ||
        view.rows != _rows) {
      // the emulator was resized and resize() has not followed yet: the
      // owner's next resize() asks for a frame of the new grid
      return;
    }
    final dirty = _dirty;
    final all = _needFull || view.full || view.generation != _generation;
    _generation = view.generation;
    _needFull = false;
    if (all) {
      dirty.fillRange(0, _rows, 1);
    } else {
      dirty.fillRange(0, _rows, 0);
      for (var i = 0; i < view.changedCount; i++) {
        dirty[view.changedAt(i)] = 1;
      }
    }
    _build(view);
    if (_builder.overflowed) {
      // the atlas filled: start it again with what this frame holds, then
      // every row refers to it
      _builder.resetAtlas();
      dirty.fillRange(0, _rows, 1);
      _build(view);
      _builder.clearOverflow();
    }
    _upload();
    _cursor(view, state);
    _gl.uniform1i(_uBlink, state.textBlinkOn ? 1 : 0);
    if (imageSettings.decoder == null || view.images.isEmpty) {
      if (view.takeKeptChange() && _images.length > 0) {
        _images.retain(view.keptImages);
      }
      _cells();
      return;
    }
    _drawWithImages(view);
  }

  void _cells() {
    _gl.drawArraysInstanced(
      web.WebGLRenderingContext.TRIANGLE_STRIP,
      0,
      4,
      _columns * _rows,
    );
  }

  void _setPass(int pass) {
    if (_pass != pass) {
      _pass = pass;
      _gl.uniform1i(_uPass, pass);
    }
  }

  // The frame with images: the cells in the order z says, see the class.
  void _drawWithImages(ScreenView view) {
    final gl = _gl;
    final cache = _images;
    if (view.takeKeptChange()) {
      cache.retain(view.keptImages);
    }
    final m = _font!.metrics;
    final layers = cache.layers(
      view,
      cellWidth: m.cellWidth,
      cellHeight: m.cellHeight,
      columns: _columns,
      rows: _rows,
    );
    if (!layers.underText) {
      _cells();
    } else {
      final bg = view.colors.bg(0);
      gl
        ..uniform1ui(_uDefaultBg, bg)
        ..clearColor(
          ((bg >> 16) & 255) / 255,
          ((bg >> 8) & 255) / 255,
          (bg & 255) / 255,
          1,
        )
        ..clear(web.WebGLRenderingContext.COLOR_BUFFER_BIT);
      _quads(layers.below);
      gl
        ..enable(web.WebGLRenderingContext.BLEND)
        ..blendFunc(
          web.WebGLRenderingContext.ONE,
          web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
        );
      _setPass(1);
      _cells();
      _quads(layers.middle);
      gl.enable(web.WebGLRenderingContext.BLEND);
      _setPass(2);
      _cells();
      _setPass(0);
      gl.disable(web.WebGLRenderingContext.BLEND);
    }
    _quads(layers.above);
    if (layers.above.isNotEmpty && _cursorShown) {
      // the cursor over them, as Canvas 2D's: its cells drawn whole again
      _setPass(3);
      _cells();
      _setPass(0);
    }
    cache.endFrame();
  }

  // Draws the images blended over what the canvas holds.
  void _quads(List<DrawnImage<web.WebGLTexture>> quads) {
    if (quads.isEmpty) {
      return;
    }
    final gl = _gl;
    final program =
        _imageProgram ?? (_imageProgramFailed ? null : _makeImageProgram());
    if (program == null) {
      return;
    }
    gl
      ..useProgram(program)
      ..bindVertexArray(null)
      ..enable(web.WebGLRenderingContext.BLEND)
      ..blendFunc(
        web.WebGLRenderingContext.ONE,
        web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
      )
      ..activeTexture(web.WebGLRenderingContext.TEXTURE1)
      ..uniform2f(
        _uImageCanvas,
        canvas.width.toDouble(),
        canvas.height.toDouble(),
      );
    for (final q in quads) {
      final r = q.quad;
      final w = q.image.width;
      final h = q.image.height;
      gl
        ..bindTexture(_target, q.image.handle)
        ..uniform4f(_uDst, r.dx, r.dy, r.dw, r.dh)
        ..uniform4f(
          _uSrc,
          r.sx / w,
          r.sy / h,
          (r.sx + r.sw) / w,
          (r.sy + r.sh) / h,
        )
        ..drawArrays(web.WebGLRenderingContext.TRIANGLE_STRIP, 0, 4);
    }
    gl
      ..activeTexture(web.WebGLRenderingContext.TEXTURE0)
      ..disable(web.WebGLRenderingContext.BLEND)
      ..useProgram(_cellProgram)
      ..bindVertexArray(_vao);
  }

  web.WebGLProgram? _makeImageProgram() {
    final gl = _gl;
    imageProgramAttempts++;
    final program = gl.createProgram();
    final shaders = <web.WebGLShader>[];
    for (final (type, source) in [
      (web.WebGLRenderingContext.VERTEX_SHADER, _imageVertexShader),
      (
        web.WebGLRenderingContext.FRAGMENT_SHADER,
        imageFragmentSource ?? _imageFragmentShader,
      ),
    ]) {
      final shader = gl.createShader(type)!;
      gl
        ..shaderSource(shader, source)
        ..compileShader(shader)
        ..attachShader(program!, shader);
      shaders.add(shader);
    }
    gl.linkProgram(program!);
    for (final shader in shaders) {
      // a linked program keeps what it needs of them
      gl.deleteShader(shader);
    }
    if ((gl.getProgramParameter(
          program,
          web.WebGLRenderingContext.LINK_STATUS,
        ) as JSBoolean?)?.toDart !=
        true) {
      gl.deleteProgram(program);
      _imageProgramFailed = true;
      return null;
    }
    _imageProgram = program;
    _uDst = gl.getUniformLocation(program, 'u_dst');
    _uSrc = gl.getUniformLocation(program, 'u_src');
    _uImageCanvas = gl.getUniformLocation(program, 'u_canvas');
    gl
      ..useProgram(program)
      ..uniform1i(gl.getUniformLocation(program, 'u_image'), 1)
      ..useProgram(_cellProgram);
    return program;
  }

  // A texture of a decoded graphic, on unit 1 (0 is the atlas's), which the
  // texture then holds alone: the graphic is let go.
  web.WebGLTexture? _realizeImage(DecodedGraphic graphic) {
    final gl = _gl;
    final w = graphic.width;
    final h = graphic.height;
    if (lost || w > _maxTexture || h > _maxTexture) {
      graphic.dispose();
      return null;
    }
    final JSAny source;
    final bool pixels;
    switch (graphic) {
      case BitmapGraphic(:final bitmap):
        source = bitmap;
        pixels = false;
      case RgbaImage(:final rgba):
        source = rgba.toJS;
        pixels = true;
      default:
        graphic.dispose();
        return null;
    }
    final texture = gl.createTexture();
    gl
      ..activeTexture(web.WebGLRenderingContext.TEXTURE1)
      ..bindTexture(_target, texture)
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_MIN_FILTER,
        web.WebGLRenderingContext.LINEAR,
      )
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_MAG_FILTER,
        web.WebGLRenderingContext.LINEAR,
      )
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_WRAP_S,
        web.WebGLRenderingContext.CLAMP_TO_EDGE,
      )
      ..texParameteri(
        _target,
        web.WebGLRenderingContext.TEXTURE_WRAP_T,
        web.WebGLRenderingContext.CLAMP_TO_EDGE,
      );
    if (pixels) {
      gl.texImage2D(
        _target,
        0,
        web.WebGLRenderingContext.RGBA,
        w.toJS,
        h.toJS,
        0.toJS,
        web.WebGLRenderingContext.RGBA,
        web.WebGLRenderingContext.UNSIGNED_BYTE,
        source,
      );
    } else {
      gl.texImage2D(
        _target,
        0,
        web.WebGLRenderingContext.RGBA,
        web.WebGLRenderingContext.RGBA.toJS,
        web.WebGLRenderingContext.UNSIGNED_BYTE.toJS,
        source,
      );
    }
    gl.activeTexture(web.WebGLRenderingContext.TEXTURE0);
    graphic.dispose();
    return texture;
  }

  void _build(ScreenView view) {
    final rowWords = _columns * kInstanceWords;
    for (var y = 0; y < _rows; y++) {
      if (_dirty[y] != 0) {
        final blinks = _builder.buildRow(view, y, _instances, y * rowWords)
            ? 1
            : 0;
        _blinking += blinks - _blinkRows[y];
        _blinkRows[y] = blinks;
      }
    }
  }

  // one upload for each run of rows that changed
  void _upload() {
    final rowWords = _columns * kInstanceWords;
    var y = 0;
    while (y < _rows) {
      if (_dirty[y] == 0) {
        y++;
        continue;
      }
      final first = y;
      while (y < _rows && _dirty[y] != 0) {
        y++;
      }
      _gl.bufferSubData(
        web.WebGLRenderingContext.ARRAY_BUFFER,
        first * rowWords * 4,
        Uint32List.sublistView(
          _instances,
          first * rowWords,
          y * rowWords,
        ).toJS,
      );
    }
  }

  void _cursor(ScreenView view, FrameState state) {
    var shape = 0;
    var index = -1;
    var cells = 1;
    if (view.cursorVisible &&
        view.cursorX >= 0 &&
        view.cursorX < _columns &&
        view.cursorY >= 0 &&
        view.cursorY < _rows) {
      final kind = view.cursorShape;
      final blinking =
          kind == CursorShape.blinkingBlock ||
          kind == CursorShape.blinkingUnderline ||
          kind == CursorShape.blinkingBar;
      if (!state.focused || !blinking || state.cursorBlinkOn) {
        shape = !state.focused
            ? 4
            : switch (kind) {
                CursorShape.underline || CursorShape.blinkingUnderline => 2,
                CursorShape.bar || CursorShape.blinkingBar => 3,
                CursorShape.terminalDefault ||
                CursorShape.blinkingBlock ||
                CursorShape.block => 1,
              };
        index = view.cursorY * _columns + view.cursorX;
        if ((view.row(view.cursorY)[view.cursorX] & kWide) != 0) {
          cells = 2;
        }
      }
    }
    final color = view.cursorColor;
    _cursorShown = shape != 0;
    _gl
      ..uniform1i(_uCursorShape, shape)
      ..uniform1i(_uCursorIndex, index)
      ..uniform1i(_uCursorCells, cells)
      ..uniform3f(
        _uCursorColor,
        ((color >> 16) & 255) / 255,
        ((color >> 8) & 255) / 255,
        (color & 255) / 255,
      );
  }

  /// The canvas's pixels, `width * height * 4` bytes of RGBA, the top row
  /// first. Only until the browser presents the frame: read it in the task
  /// that drew it. For tests.
  Uint8List readPixels() {
    final w = canvas.width;
    final h = canvas.height;
    final js = Uint8List(w * h * 4).toJS;
    _gl.readPixels(
      0,
      0,
      w,
      h,
      web.WebGLRenderingContext.RGBA,
      web.WebGLRenderingContext.UNSIGNED_BYTE,
      js,
    );
    final bottomUp = js.toDart;
    final out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      out.setRange(
        y * w * 4,
        (y + 1) * w * 4,
        bottomUp,
        (h - 1 - y) * w * 4,
      );
    }
    return out;
  }

  @override
  void dispose() {
    _font = null;
    if (!lost) {
      _images.dispose();
    }
    // letting go on purpose is not a loss to report
    onContextLost = null;
    final listener = _lostListener;
    if (listener != null) {
      canvas.removeEventListener('webglcontextlost', listener);
      _lostListener = null;
    }
    final ext = _gl.getExtension('WEBGL_lose_context');
    if (ext != null) {
      ext.callMethod<JSAny?>('loseContext'.toJS);
    }
  }
}
