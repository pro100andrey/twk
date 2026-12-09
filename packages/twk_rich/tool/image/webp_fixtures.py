#!/usr/bin/env python3
"""Writes the WebP fixtures of package:twk_rich/image.dart into
test/image/fixtures: `webp_<name>.webp` with, beside each,

* `webp_<name>.rgba`, the pixels libwebp's dwebp decodes it to (8-bit RGBA,
  row by row, straight alpha), for the lossless stills;
* `webp_lossy_<name>.webp` (lossy VP8 images, written by webp_encode.c, built
  here with gcc against libwebp) with `.rgba` likewise, `webp_alph_<name>.rgba`
  for the lossy images with an ALPH chunk, and `webp_lossy_mutants.txt`, the
  mutated copies of lossy files with what dwebp (without its dithering and,
  for the mutants, without its assembly code) makes of them;
* `webp_<name>.frames`, for an animation, what libwebp's animation decoder
  gives (read through Pillow), in the format of anim_fixtures.py;
* `webp_alph_<name>.webp` (a lossy image with an ALPH chunk) with `.alpha`,
  the alpha plane dwebp decodes it to, one byte for each pixel;
* `webp_mutants.txt`, mutated copies of small files, each with what dwebp
  makes of it (its size and a hash of its pixels, or that it refuses it).

The files are made by libwebp's cwebp, webpmux and Pillow from pictures
drawn here; the expected pixels come from libwebp's decoders and no
decoder of this package. Needs cwebp, dwebp and webpmux on the PATH and
Pillow.

Run from packages/twk_rich: python3 tool/image/webp_fixtures.py
(`alph_vp8l` only webp_anim_alph_vp8l.webp, `mutants <count> <seed> <file>` writes only a larger mutant corpus,
`lossy` only the lossy fixtures, `lossy_mutants <count> <seed> <file>` a
larger corpus of lossy mutants.)
"""
import base64
import math
import random
import struct
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageSequence

OUT = Path(__file__).resolve().parents[2] / 'test' / 'image' / 'fixtures'
TMP = Path(tempfile.mkdtemp(prefix='webp_fixtures_'))


def run(*args):
    subprocess.run([str(a) for a in args], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def dwebp_pam(path, *flags):
    """(width, height, RGBA bytes) as dwebp decodes `path`, or None."""
    out = TMP / 'dwebp.pam'
    out.unlink(missing_ok=True)
    r = subprocess.run(['dwebp', '-nodither', *flags, '-pam', '-o', out, path],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if r.returncode != 0 or not out.exists():
        return None
    data = out.read_bytes()
    head, _, body = data.partition(b'ENDHDR\n')
    fields = dict(line.split(b' ', 1) for line in head.split(b'\n')[1:] if b' ' in line)
    return int(fields[b'WIDTH']), int(fields[b'HEIGHT']), body


def fnv32(data):
    h = 2166136261
    for b in data:
        h = ((h ^ b) * 16777619) & 0xffffffff
    return h


# pictures ------------------------------------------------------------------

def photo(w, h, alpha=False, seed=1):
    """Smooth gradients with a little noise, like a photograph."""
    rnd = random.Random(seed)
    img = Image.new('RGBA' if alpha else 'RGB', (w, h))
    px = []
    for y in range(h):
        for x in range(w):
            r = int(127 + 120 * math.sin(x / 9.0 + y / 23.0))
            g = int(127 + 120 * math.sin(y / 7.0))
            b = int(127 + 120 * math.cos((x + y) / 13.0))
            n = rnd.randrange(-3, 4)
            c = (max(0, min(255, r + n)), max(0, min(255, g + n)),
                 max(0, min(255, b + n)))
            if alpha:
                c += (max(0, min(255, int(255 * x / max(1, w - 1)) - 10)),)
            px.append(c)
    img.putdata(px)
    return img


def noise(w, h, seed=2, alpha=False):
    rnd = random.Random(seed)
    img = Image.new('RGBA' if alpha else 'RGB', (w, h))
    img.putdata([tuple(rnd.randrange(256) for _ in range(4 if alpha else 3))
                 for _ in range(w * h)])
    return img


def palette(w, h, colors, seed=3):
    rnd = random.Random(seed)
    pal = [(rnd.randrange(256), rnd.randrange(256), rnd.randrange(256))
           for _ in range(colors)]
    img = Image.new('RGB', (w, h))
    img.putdata([pal[(x * 3 + y * 5 + (x * y) // 7) % colors]
                 for y in range(h) for x in range(w)])
    return img


def pattern(w, h):
    """Repeats at several distances, for the LZ77 distance codes."""
    img = Image.new('RGB', (w, h))
    img.putdata([((x % 5) * 50, (y % 3) * 80, ((x // 4 + y // 2) % 4) * 60)
                 for y in range(h) for x in range(w)])
    return img


def mixed(w, h, seed=5):
    """Regions of different statistics, so that an encoder makes several
    Huffman groups and uses a colour cache."""
    rnd = random.Random(seed)
    img = Image.new('RGBA', (w, h))
    px = []
    for y in range(h):
        for x in range(w):
            if x < w // 3:
                c = (int(127 + 120 * math.sin(x / 8 + y / 11)), 90, 200, 255)
            elif x < 2 * w // 3:
                c = (rnd.choice((10, 200)), rnd.choice((30, 60, 250)),
                     rnd.choice((0, 128)), 255)
            elif y % 16 < 8:
                c = (255, 255, 255, 255 if (x + y) % 9 else 0)
            else:
                c = tuple(rnd.randrange(256) for _ in range(3)) + (
                    rnd.choice((255, 128)),)
            px.append(c)
    img.putdata(px)
    return img


def save_png(img, name):
    path = TMP / (name + '.png')
    img.save(path)
    return path


def cwebp(png, out, *opts):
    run('cwebp', '-quiet', *opts, png, '-o', out)


def write_still(name, png, *opts):
    out = OUT / f'webp_{name}.webp'
    cwebp(png, out, '-lossless', *opts)
    w, h, rgba = dwebp_pam(out)
    (OUT / f'webp_{name}.rgba').write_bytes(rgba)
    return out


def stills():
    imgs = {
        'photo': photo(61, 37),
        'photo_alpha': photo(40, 30, alpha=True),
        'noise': noise(48, 32),
        'noise_alpha': noise(23, 17, alpha=True),
        'pattern': pattern(70, 40),
        'one': photo(1, 1),
        'row': photo(37, 1),
        'column': photo(1, 29),
        'pal2': palette(33, 21, 2),
        'pal4': palette(33, 21, 4),
        'pal16': palette(31, 20, 16),
        'pal17': palette(31, 20, 17),
        'pal200': palette(40, 30, 200),
        'mixed': mixed(200, 120),
    }
    for name, img in imgs.items():
        png = save_png(img, name)
        write_still(name, png)
    # encoder settings: no transforms, the strongest search, near lossless,
    # exact (colours of transparent pixels kept)
    write_still('photo_z0', save_png(imgs['photo'], 'photo'), '-z', '0')
    write_still('photo_z9', save_png(imgs['photo'], 'photo'), '-z', '9')
    write_still('mixed_z9', save_png(imgs['mixed'], 'mixed'), '-z', '9')
    write_still('mixed_z1', save_png(imgs['mixed'], 'mixed'), '-z', '1')
    write_still('mixed_near', save_png(imgs['mixed'], 'mixed'),
                '-near_lossless', '40')
    write_still('alpha_exact', save_png(imgs['photo_alpha'], 'pa'), '-exact')
    write_still('noise_z9', save_png(imgs['noise'], 'noise'), '-z', '9')
    write_still('pattern_z9', save_png(imgs['pattern'], 'pattern'), '-z', '9')
    write_still('pal200_z9', save_png(imgs['pal200'], 'pal200'), '-z', '9')


# EXIF ----------------------------------------------------------------------

def tiff(orientation, big=False):
    e = '>' if big else '<'
    return ((b'MM\0*' if big else b'II*\0') + struct.pack(e + 'I', 8) +
            struct.pack(e + 'H', 1) +
            struct.pack(e + 'HHIHH', 0x0112, 3, 1, orientation, 0) +
            struct.pack(e + 'I', 0))


def transposed(img, orientation):
    ops = {1: None, 2: Image.FLIP_LEFT_RIGHT, 3: Image.ROTATE_180,
           4: Image.FLIP_TOP_BOTTOM, 5: Image.TRANSPOSE, 6: Image.ROTATE_270,
           7: Image.TRANSVERSE, 8: Image.ROTATE_90}
    return img if ops[orientation] is None else img.transpose(ops[orientation])


def exif():
    src = OUT / 'webp_photo_alpha.webp'
    w, h, rgba = dwebp_pam(src)
    img = Image.frombytes('RGBA', (w, h), rgba)
    for name, orientation, big, prefix in [
        ('exif2', 2, False, b''), ('exif3', 3, True, b''),
        ('exif5', 5, False, b''), ('exif6', 6, True, b''),
        ('exif7', 7, False, b''), ('exif8', 8, False, b'Exif\0\0'),
        ('exif1', 1, False, b''),
    ]:
        exif_file = TMP / 'in.exif'
        exif_file.write_bytes(prefix + tiff(orientation, big))
        out = OUT / f'webp_{name}.webp'
        run('webpmux', '-set', 'exif', exif_file, src, '-o', out)
        oriented = transposed(img, orientation)
        (OUT / f'webp_{name}.rgba').write_bytes(oriented.tobytes())


# animations -----------------------------------------------------------------

def write_frames(path, loops, durations):
    # Pillow does not give a frame's duration; the canvas it composes is
    # libwebp's animation decoder's
    with Image.open(path) as im:
        frames = []
        for frame, duration in zip(ImageSequence.Iterator(im), durations):
            frames.append((duration, frame.convert('RGBA').tobytes()))
        assert im.n_frames == len(durations), path
        w, h = im.size
    data = struct.pack('<4I', w, h, loops, len(frames))
    for delay, pixels in frames:
        data += struct.pack('<I', delay) + pixels
    path.with_suffix('.frames').write_bytes(data)


def solid(w, h, color):
    return Image.new('RGBA', (w, h), color)


def anim(name, canvas, loops, frames, bgcolor='0,0,0,0'):
    """frames: (image, duration, x, y, dispose 0|1, blend True|False)."""
    args = []
    for i, (img, dur, x, y, dispose, blend) in enumerate(frames):
        png = save_png(img, f'{name}_{i}')
        part = TMP / f'{name}_{i}.webp'
        cwebp(png, part, '-lossless', '-exact')
        args += ['-frame', part,
                 f'+{dur}+{x}+{y}+{dispose}{"+b" if blend else "-b"}']
    out = OUT / f'webp_{name}.webp'
    run('webpmux', *args, '-loop', loops, '-bgcolor', bgcolor, '-o', out)
    write_frames(out, loops, [f[1] for f in frames])


def animations():
    r, g, b = (255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255)
    half = (255, 255, 0, 128)
    # opaque frames over each other, partial rectangles, disposal
    anim('anim_rects', (16, 12), 2, [
        (solid(16, 12, r), 100, 0, 0, 0, True),
        (solid(6, 4, g), 200, 4, 2, 0, True),
        (solid(8, 6, b), 150, 6, 6, 1, True),
        (solid(4, 4, half), 120, 2, 2, 0, True),
    ])
    # translucent frames: alpha-over against no blending
    anim('anim_blend', (20, 10), 0, [
        (solid(20, 10, (0, 100, 200, 255)), 100, 0, 0, 0, True),
        (solid(12, 8, (255, 255, 0, 100)), 100, 2, 2, 0, True),
        (solid(12, 8, (255, 0, 255, 100)), 100, 4, 0, 0, False),
        (photo(10, 6, alpha=True), 100, 6, 4, 0, True),
        (photo(10, 6, alpha=True, seed=9), 100, 6, 4, 1, True),
        (solid(20, 10, (10, 20, 30, 60)), 90, 0, 0, 1, True),
        (solid(8, 8, (200, 100, 50, 7)), 90, 8, 2, 0, True),
    ])
    # dispose to background, then a frame that is not a key frame
    anim('anim_dispose', (12, 12), 3, [
        (solid(12, 12, (50, 60, 70, 255)), 100, 0, 0, 1, True),
        (solid(6, 6, (200, 0, 0, 150)), 100, 2, 2, 1, True),
        (solid(6, 6, (0, 200, 0, 150)), 100, 4, 4, 0, True),
        (solid(4, 4, (0, 0, 200, 90)), 100, 4, 0, 1, True),
        (solid(12, 12, (0, 0, 0, 0)), 100, 0, 0, 0, True),
    ])
    # a larger animation of photos, frames of different size
    anim('anim_photo', (64, 48), 0, [
        (photo(64, 48, seed=1), 40, 0, 0, 0, True),
        (photo(32, 24, alpha=True, seed=2), 40, 16, 12, 0, True),
        (photo(30, 20, alpha=True, seed=3), 60, 20, 8, 1, True),
        (noise(24, 16, seed=4, alpha=True), 80, 40, 30, 0, True),
    ])


# lossy images with ALPH ------------------------------------------------------

def alph_chunk(path):
    data = path.read_bytes()
    pos = 12
    while pos + 8 <= len(data):
        kind, size = data[pos:pos + 4], struct.unpack('<I', data[pos + 4:pos + 8])[0]
        if kind == b'ALPH':
            return data[pos + 8:pos + 8 + size]
        pos += 8 + size + (size & 1)
    return None


def alph_images():
    rnd = random.Random(7)
    w, h = 45, 30
    img = Image.new('RGBA', (w, h))
    px = []
    for y in range(h):
        for x in range(w):
            a = (x * 5 + y * 3 + rnd.randrange(8)) % 256
            if 10 < x < 20 and 8 < y < 18:
                a = 255
            px.append((x * 5 % 256, y * 8 % 256, 100, a))
    img.putdata(px)
    png = save_png(img, 'alph')
    for name, opts in [
        ('none', ['-alpha_filter', 'none']),
        ('fast', ['-alpha_filter', 'fast']),
        ('best', ['-alpha_filter', 'best']),
        ('raw', ['-alpha_method', '0', '-alpha_filter', 'none']),
        ('raw_fast', ['-alpha_method', '0', '-alpha_filter', 'fast']),
        ('reduced', ['-alpha_q', '30', '-alpha_filter', 'best']),
    ]:
        out = OUT / f'webp_alph_{name}.webp'
        cwebp(png, out, '-q', '70', '-alpha_q', '100', *opts) \
            if name != 'reduced' else cwebp(png, out, '-q', '70', *opts)
        assert alph_chunk(out) is not None, name
        w2, h2, rgba = dwebp_pam(out)
        (OUT / f'webp_alph_{name}.alpha').write_bytes(rgba[3::4])


def alph_before_vp8l():
    """webp_anim_alph_vp8l.webp: an animation whose second frame has an ALPH
    chunk before its VP8L one. libwebp's demuxer (StoreFrame: a VP8L chunk
    after an ALPH one is PARSE_ERROR, "VP8L has its own alpha") refuses the
    file; asserted here by Pillow, which reads it through that demuxer."""
    src = OUT / 'webp_anim_rects.webp'
    data = src.read_bytes()
    alph = alph_chunk(OUT / 'webp_alph_none.webp')
    chunk = b'ALPH' + struct.pack('<I', len(alph)) + alph + b'\0' * (len(alph) & 1)
    pos, seen, out = 12, 0, bytearray(data[:12])
    while pos + 8 <= len(data):
        kind = data[pos:pos + 4]
        size = struct.unpack('<I', data[pos + 4:pos + 8])[0]
        body = data[pos + 8:pos + 8 + size + (size & 1)]
        if kind == b'ANMF':
            seen += 1
            if seen == 2:
                at = body.index(b'VP8L', 16)
                body = body[:at] + chunk + body[at:]
                size = len(body)  # the frame's payload is even-sized
        out += kind + struct.pack('<I', size) + body
        pos += 8 + size + (size & 1) if kind != b'ANMF' or seen != 2 else \
            8 + struct.unpack('<I', data[pos + 4:pos + 8])[0] + \
            (struct.unpack('<I', data[pos + 4:pos + 8])[0] & 1)
    out[4:8] = struct.pack('<I', len(out) - 8)
    target = OUT / 'webp_anim_alph_vp8l.webp'
    target.write_bytes(out)
    try:
        with Image.open(target) as im:
            for frame in ImageSequence.Iterator(im):
                frame.load()
    except Exception:
        return
    raise SystemExit('libwebp accepts ' + str(target))


# mutants ----------------------------------------------------------------------

def mutants(total=420, seed=20231204, target=None):
    rnd = random.Random(seed)
    bases = []
    for name, img, opts in [
        ('a', photo(13, 9, alpha=True), []),
        ('b', noise(11, 7), []),
        ('c', palette(14, 9, 5), []),
        ('d', pattern(16, 10), ['-z', '9']),
        ('e', mixed(40, 20), ['-z', '9']),
        ('f', palette(15, 6, 3), []),
        ('g', photo(10, 10), ['-z', '0']),
    ]:
        out = TMP / f'mut_{name}.webp'
        cwebp(save_png(img, 'mut_' + name), out, '-lossless', *opts)
        bases.append(out.read_bytes())
    lines = []
    count = 0
    seen = set()
    attempts = 0
    while count < total and attempts < total * 12:
        attempts += 1
        data = bytearray(rnd.choice(bases))
        kind = rnd.randrange(6)
        if kind == 0:
            data = data[:rnd.randrange(12, len(data))]
        elif kind == 1:
            for _ in range(rnd.randrange(1, 4)):
                data[rnd.randrange(20, len(data))] ^= 1 << rnd.randrange(8)
        elif kind == 2:
            for _ in range(rnd.randrange(1, 4)):
                data[rnd.randrange(20, len(data))] = rnd.randrange(256)
        elif kind == 3:
            # in the first bytes of the stream: header, transforms, codes
            for _ in range(rnd.randrange(1, 3)):
                data[rnd.randrange(20, min(len(data), 60))] ^= 1 << rnd.randrange(8)
        elif kind == 4:
            at = rnd.randrange(20, len(data))
            del data[at:at + rnd.randrange(1, 6)]
        else:
            at = rnd.randrange(20, len(data))
            data[at:at] = bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 5)))
        data = bytes(data)
        if len(data) >= 12 and kind not in (0,):
            # keep the RIFF size in step, so that the chunk is what is wrong
            size = len(data) - 8
            data = data[:4] + struct.pack('<I', size) + data[8:]
        if data in seen:
            continue
        seen.add(data)
        path = TMP / 'mutant.webp'
        path.write_bytes(data)
        result = dwebp_pam(path)
        if result is None:
            lines.append(base64.b64encode(data).decode() + ' err')
        else:
            w, h, rgba = result
            lines.append(f'{base64.b64encode(data).decode()} ok {w} {h} '
                         f'{fnv32(rgba):08x}')
        count += 1
    (target or OUT / 'webp_mutants.txt').write_text('\n'.join(lines) + '\n')
    ok = sum(1 for l in lines if ' ok ' in l)
    print(f'{len(lines)} mutants, {ok} decoded by dwebp')


# lossy images ---------------------------------------------------------------

_ENCODER = None


def encoder():
    """webp_encode, built from webp_encode.c once."""
    global _ENCODER
    if _ENCODER is None:
        _ENCODER = TMP / 'webp_encode'
        run('gcc', '-O2', '-o', _ENCODER, Path(__file__).with_name('webp_encode.c'),
            '-lwebp')
    return _ENCODER


def encode(img, out, *opts):
    """Writes `img` (a Pillow image) to `out` as a lossy WebP; `opts` are
    key=value pairs of webp_encode.c."""
    rgba = TMP / 'in.rgba'
    rgba.write_bytes(img.convert('RGBA').tobytes())
    run(encoder(), rgba, img.width, img.height, out, *opts)


def write_lossy(name, img, *opts):
    out = OUT / f'webp_lossy_{name}.webp'
    encode(img, out, *opts)
    w, h, rgba = dwebp_pam(out)
    (OUT / f'webp_lossy_{name}.rgba').write_bytes(rgba)
    return out


def edges(w, h, seed=11):
    """Sharp edges and flat areas: all the prediction modes, a loop filter
    with something to do."""
    rnd = random.Random(seed)
    img = Image.new('RGB', (w, h))
    px = []
    for y in range(h):
        for x in range(w):
            if (x // 7 + y // 5) % 3 == 0:
                c = (200, 30, 40)
            elif (x + 2 * y) % 23 < 4:
                c = (20, 220, 90)
            else:
                c = (int(100 + 90 * math.sin(x / 6)), int(120 + 60 * math.cos(y / 5)), 160)
            n = rnd.randrange(-4, 5)
            px.append(tuple(max(0, min(255, v + n)) for v in c))
    img.putdata(px)
    return img


def lossy_stills():
    photo_img = photo(61, 37)
    write_lossy('photo', photo_img)
    write_lossy('q5', photo_img, 'quality=5')
    write_lossy('q30', photo_img, 'quality=30', 'segments=1')
    write_lossy('q100', photo_img, 'quality=100', 'method=6')
    write_lossy('m0', photo_img, 'method=0')
    write_lossy('simple', edges(53, 41), 'simple=1')
    write_lossy('simple_s5', edges(53, 41), 'simple=1', 'strength=90', 'sharpness=5')
    write_lossy('nofilter', edges(53, 41), 'strength=0')
    write_lossy('strong_sharp7', edges(53, 41), 'strength=100', 'sharpness=7')
    write_lossy('strong_sharp3', edges(53, 41), 'strength=40', 'sharpness=3', 'quality=40')
    write_lossy('segments2', edges(70, 50), 'segments=2', 'sns=100')
    write_lossy('segments3', edges(70, 50), 'segments=3', 'sns=100')
    write_lossy('edges', edges(70, 50), 'quality=60')
    write_lossy('edges_m6', edges(70, 50), 'quality=60', 'method=6', 'pass=6')
    write_lossy('noise', noise(40, 33), 'quality=95')
    write_lossy('noise_q100', noise(33, 20, seed=8), 'quality=100')
    for n in range(4):
        # 1, 2, 4 and 8 token partitions, rows enough to fill them
        write_lossy(f'parts{1 << n}', edges(48, 150, seed=n), f'partitions={n}',
                    'quality=50')
    for w, h in [(1, 1), (2, 1), (1, 2), (15, 1), (1, 17), (16, 16), (17, 17),
                 (31, 3), (3, 31), (33, 32), (130, 66)]:
        write_lossy(f'size_{w}x{h}', edges(w, h, seed=w + h), 'quality=70')
    # a picture with alpha: the ALPH chunk with the lossy image
    alpha_img = photo(46, 31, alpha=True)
    write_lossy('alpha', alpha_img, 'alpha=1')
    write_lossy('alpha_q', alpha_img, 'alpha=1', 'alpha_q=40', 'alpha_filter=2')
    write_lossy('alpha_raw', alpha_img, 'alpha=1', 'alpha_method=0',
                'alpha_filter=1')
    write_lossy('alpha_odd', edges(21, 15), 'alpha=1')
    # the full pixels of the lossy files with ALPH that have their plane
    for name in ['none', 'fast', 'best', 'raw', 'raw_fast', 'reduced']:
        src = OUT / f'webp_alph_{name}.webp'
        w, h, rgba = dwebp_pam(src)
        (OUT / f'webp_alph_{name}.rgba').write_bytes(rgba)


def lossy_animation():
    """An animation of lossy frames, some with alpha, over lossless ones."""
    frames = []
    imgs = [
        (photo(40, 30, seed=1), 60, 0, 0, 0, True, 'quality=60'),
        (photo(24, 16, alpha=True, seed=2), 70, 8, 6, 0, True, 'alpha=1'),
        (edges(20, 22), 50, 4, 2, 1, False, 'quality=30'),
        (photo(16, 12, alpha=True, seed=3), 80, 10, 4, 0, True, 'alpha=1'),
    ]
    args = []
    for i, (img, dur, x, y, dispose, blend, opt) in enumerate(imgs):
        part = TMP / f'lossyanim_{i}.webp'
        encode(img, part, opt)
        args += ['-frame', part, f'+{dur}+{x}+{y}+{dispose}{"+b" if blend else "-b"}']
    out = OUT / 'webp_lossy_anim.webp'
    run('webpmux', *args, '-loop', 3, '-bgcolor', '0,0,0,0', '-o', out)
    write_frames(out, 3, [f[1] for f in imgs])


def lossy_bases():
    bases = []
    for img, opts in [
        (edges(19, 13, seed=1), ['quality=60']),
        (photo(33, 17), ['quality=40', 'partitions=1']),
        (noise(17, 33, seed=4), ['quality=90', 'partitions=3']),
        (edges(24, 40, seed=5), ['simple=1', 'strength=70']),
        (photo(21, 21, alpha=True), ['alpha=1']),
        (edges(16, 16, seed=3), ['segments=1']),
    ]:
        out = TMP / f'lmut_{len(bases)}.webp'
        encode(img, out, *opts)
        bases.append(out.read_bytes())
    return bases


def lossy_mutants(total=400, seed=20231208, target=None):
    """Mutated copies of lossy files, each with what dwebp makes of it (its
    C code, no dithering: the assembly code differs where a coefficient
    overflows 16 bits). The mutations favour the headers, the sizes of the
    partitions and the start of the tokens."""
    rnd = random.Random(seed)
    bases = lossy_bases()
    lines = []
    seen = set()
    attempts = 0
    while len(lines) < total and attempts < total * 20:
        attempts += 1
        data = bytearray(rnd.choice(bases))
        kind = rnd.randrange(8)
        if kind == 0:
            data = data[:rnd.randrange(12, len(data))]
        elif kind == 1:
            for _ in range(rnd.randrange(1, 4)):
                data[rnd.randrange(20, len(data))] ^= 1 << rnd.randrange(8)
        elif kind == 2:
            for _ in range(rnd.randrange(1, 4)):
                data[rnd.randrange(20, len(data))] = rnd.randrange(256)
        elif kind in (3, 4):
            # the frame tag, the sizes, the first partition's headers
            for _ in range(rnd.randrange(1, 3)):
                data[rnd.randrange(20, min(len(data), 48))] ^= 1 << rnd.randrange(8)
        elif kind == 5:
            at = rnd.randrange(20, len(data))
            del data[at:at + rnd.randrange(1, 6)]
        elif kind == 6:
            at = rnd.randrange(20, len(data))
            data[at:at] = bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 5)))
        else:
            # the sizes of the partitions and the start of the tokens
            first = (data[20] | data[21] << 8 | data[22] << 16) >> 5
            at = 30 + first + rnd.randrange(0, 6)
            if at < len(data):
                data[at] = rnd.randrange(256)
        data = bytes(data)
        if len(data) >= 12 and kind != 0:
            data = data[:4] + struct.pack('<I', len(data) - 8) + data[8:]
        if data in seen:
            continue
        seen.add(data)
        path = TMP / 'lmutant.webp'
        path.write_bytes(data)
        result = dwebp_pam(path, '-noasm')
        if result is None:
            lines.append(base64.b64encode(data).decode() + ' err')
        else:
            w, h, rgba = result
            lines.append(f'{base64.b64encode(data).decode()} ok {w} {h} '
                         f'{fnv32(rgba):08x}')
    (target or OUT / 'webp_lossy_mutants.txt').write_text('\n'.join(lines) + '\n')
    ok = sum(1 for l in lines if ' ok ' in l)
    print(f'{len(lines)} lossy mutants, {ok} decoded by dwebp')


if __name__ == '__main__':
    import sys
    if sys.argv[1:2] == ['mutants']:
        # a larger corpus to a file of its own, to look for differences:
        # webp_fixtures.py mutants <count> <seed> <file>
        mutants(int(sys.argv[2]), int(sys.argv[3]), Path(sys.argv[4]))
        sys.exit()
    if sys.argv[1:2] == ['alph_vp8l']:
        alph_before_vp8l()
        sys.exit()
    if sys.argv[1:2] == ['lossy']:
        lossy_stills()
        lossy_animation()
        lossy_mutants()
        sys.exit()
    if sys.argv[1:2] == ['lossy_mutants']:
        lossy_mutants(int(sys.argv[2]), int(sys.argv[3]), Path(sys.argv[4]))
        sys.exit()
    stills()
    exif()
    animations()
    alph_images()
    alph_before_vp8l()
    lossy_stills()
    lossy_animation()
    mutants()
    lossy_mutants()
