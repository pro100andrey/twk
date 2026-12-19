/// The emulator alone: the VT emulator, its lines of cells, its events and
/// modes, and the encoders of keys, mouse and paste into the bytes a
/// program reads.
///
/// It imports nothing of the pseudo-terminal, the view or `package:twk`, so a
/// program that imports only this library compiles for the browser with
/// dart2wasm without `dart:io` or `dart:ffi`. A host that draws the screen
/// itself, as `twk_web`'s widget does, reads it from here.
library;

export 'src/emulator/answers.dart' show AnswersPolicy, ColorQueries;
export 'src/emulator/buffer.dart' show TerminalLine;
export 'src/emulator/emulator.dart' show TerminalEmulator;
export 'src/emulator/events.dart';
export 'src/emulator/image_store.dart'
    show ImagePlacement, ImageStore, KeptImage, imageSize;
export 'src/emulator/images/command_decoder.dart'
    show CommandImageDecoder, FileDecoder, Inflater, decodeKittyRaw;
export 'src/emulator/images/decoded_image.dart'
    show DecodedGraphic, ImageDecoder, RgbaImage;
export 'src/emulator/images/image_strings.dart'
    show ITerm2File, KittyGraphics, base64Bytes;
export 'src/emulator/images/sixel_decoder.dart'
    show decodeSixel, defaultMaxImagePixels;
export 'src/emulator/input.dart'
    show keySequence, kittyKeySequence, mouseSequence, pasteSequence;
export 'src/emulator/modes.dart';
export 'src/emulator/unsupported.dart';
