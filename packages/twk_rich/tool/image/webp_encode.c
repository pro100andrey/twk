/* A lossy WebP encoder with the knobs cwebp does not give (the number of
 * token partitions), for tool/image/webp_fixtures.py:
 *
 *   webp_encode in.rgba width height out.webp key=value...
 *
 * `in.rgba` is 8-bit RGBA, row by row. Keys: quality (0..100), method
 * (0..6), partitions (0..3, as the power of two), segments (1..4), simple
 * (1: the simple loop filter), strength (0..100), sharpness (0..7), sns
 * (0..100), alpha (1: keep the alpha), alpha_q, alpha_filter (0..2),
 * alpha_method (0..1), pass.
 *
 *   gcc -O2 -o webp_encode webp_encode.c -lwebp
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <webp/encode.h>

static int write_out(const uint8_t* data, size_t size,
                     const WebPPicture* pic) {
  FILE* f = (FILE*)pic->custom_ptr;
  return fwrite(data, size, 1, f) == 1;
}

int main(int argc, char** argv) {
  if (argc < 5) return 2;
  int w = atoi(argv[2]), h = atoi(argv[3]);
  FILE* in = fopen(argv[1], "rb");
  uint8_t* rgba = malloc((size_t)w * h * 4);
  if (!in || fread(rgba, 4, (size_t)w * h, in) != (size_t)w * h) return 3;
  fclose(in);
  WebPConfig config;
  WebPPicture pic;
  if (!WebPConfigInit(&config) || !WebPPictureInit(&pic)) return 4;
  int keep_alpha = 0;
  for (int i = 5; i < argc; i++) {
    char* eq = strchr(argv[i], '=');
    if (!eq) return 5;
    *eq = 0;
    const char* k = argv[i];
    float v = (float)atof(eq + 1);
    if (!strcmp(k, "quality")) config.quality = v;
    else if (!strcmp(k, "method")) config.method = (int)v;
    else if (!strcmp(k, "partitions")) config.partitions = (int)v;
    else if (!strcmp(k, "segments")) config.segments = (int)v;
    else if (!strcmp(k, "simple")) config.filter_type = (int)v ? 0 : 1;
    else if (!strcmp(k, "strength")) config.filter_strength = (int)v;
    else if (!strcmp(k, "sharpness")) config.filter_sharpness = (int)v;
    else if (!strcmp(k, "sns")) config.sns_strength = (int)v;
    else if (!strcmp(k, "alpha")) keep_alpha = (int)v;
    else if (!strcmp(k, "alpha_q")) config.alpha_quality = (int)v;
    else if (!strcmp(k, "alpha_filter")) config.alpha_filtering = (int)v;
    else if (!strcmp(k, "alpha_method")) config.alpha_compression = (int)v;
    else if (!strcmp(k, "pass")) config.pass = (int)v;
    else return 6;
  }
  if (!WebPValidateConfig(&config)) return 7;
  pic.use_argb = 0;
  pic.width = w;
  pic.height = h;
  if (!keep_alpha) {
    for (size_t i = 0; i < (size_t)w * h; i++) rgba[i * 4 + 3] = 255;
  }
  if (!WebPPictureImportRGBA(&pic, rgba, w * 4)) return 8;
  FILE* out = fopen(argv[4], "wb");
  pic.writer = write_out;
  pic.custom_ptr = out;
  int ok = WebPEncode(&config, &pic);
  fclose(out);
  WebPPictureFree(&pic);
  free(rgba);
  return ok ? 0 : 9;
}
