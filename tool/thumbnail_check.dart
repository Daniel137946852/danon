// Checks lib/windows_thumbnail.dart (the small picture copies behind cover colours) and
// lib/cover_copies.dart with pictures made here. Windows only; plain Dart:
//   dart --packages=.dart_tool\package_config.json tool\thumbnail_check.dart
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:yesplaymusic/cover_copies.dart';
import 'package:yesplaymusic/windows_thumbnail.dart';

int _failures = 0;

void check(String what, bool ok) {
  stdout.writeln('${ok ? 'ok  ' : 'FAIL'} $what');
  if (!ok) _failures++;
}

/// A PNG with 8-bit pixels given by [colour]: RGBA, or RGB when [alpha] is false.
Uint8List png(int width, int height, List<int> Function(int x, int y) colour, {bool alpha = true}) {
  int crc(List<int> bytes) {
    var c = 0xffffffff;
    for (final b in bytes) {
      c ^= b;
      for (var i = 0; i < 8; i++) {
        c = (c & 1) == 1 ? (c >> 1) ^ 0xedb88320 : c >> 1;
      }
    }
    return c ^ 0xffffffff;
  }

  List<int> number(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [...number(data.length), ...body, ...number(crc(body))];
  }

  final rows = BytesBuilder();
  for (var y = 0; y < height; y++) {
    rows.addByte(0); // no filter
    for (var x = 0; x < width; x++) {
      rows.add(colour(x, y));
    }
  }
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10, //
    ...chunk('IHDR', [...number(width), ...number(height), 8, alpha ? 6 : 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(rows.takeBytes())),
    ...chunk('IEND', const []),
  ]);
}

Future<void> main() async {
  if (!Platform.isWindows) {
    stdout.writeln('Windows only.');
    return;
  }
  bool every(Uint8List? p, int side, bool Function(int x, List<int> c) ok) {
    if (p == null || p.length != side * side * 4) return false;
    for (var i = 0; i < side * side; i++) {
      if (!ok(i % side, p.sublist(i * 4, i * 4 + 4))) return false;
    }
    return true;
  }

  bool near(List<int> a, List<int> b) => [0, 1, 2, 3].every((i) => (a[i] - b[i]).abs() <= 1);

  final red = png(300, 200, (x, y) => [250, 10, 20, 255]);
  check('opaque colour, red first (the order of the engine)',
      every(windowsThumbnail(red, 48), 48, (x, c) => near(c, [250, 10, 20, 255])));

  final plain = png(600, 600, (x, y) => [250, 10, 20], alpha: false);
  check('a picture without transparency, red first too',
      every(windowsThumbnail(plain, 48), 48, (x, c) => near(c, [250, 10, 20, 255])));

  final glass = png(96, 96, (x, y) => [200, 100, 50, 128]);
  check('half transparent colour is premultiplied',
      every(windowsThumbnail(glass, 48), 48, (x, c) => near(c, [100, 50, 25, 128])));

  final halves = png(600, 600, (x, y) => x < 300 ? [0, 0, 255, 255] : [0, 255, 0, 255]);
  check(
    'a picture is stretched over the whole square',
    every(windowsThumbnail(halves, 48), 48, (x, c) {
      if (x < 22) return near(c, [0, 0, 255, 255]);
      if (x > 25) return near(c, [0, 255, 0, 255]);
      return true;
    }),
  );

  final tiny = png(3, 3, (x, y) => [9, 90, 180, 255]);
  check('a picture smaller than the square', every(windowsThumbnail(tiny, 48), 48, (x, c) => near(c, [9, 90, 180, 255])));

  check('not a picture: null', windowsThumbnail(Uint8List.fromList(List.filled(300, 7)), 48) == null);
  check('empty: null', windowsThumbnail(Uint8List(0), 48) == null);
  check('cut off in the middle: no crash', () {
    windowsThumbnail(Uint8List.sublistView(red, 0, red.length ~/ 2), 48);
    return true;
  }());

  final watch = Stopwatch()..start();
  var good = 0;
  for (var round = 0; round < 50; round++) {
    final results = await Future.wait([for (var i = 0; i < 6; i++) windowsThumbnailInBackground(i.isEven ? red : halves, 48)]);
    good += results.where((p) => p != null && p.length == 48 * 48 * 4).length;
  }
  check('300 pictures, six at a time in background isolates (${watch.elapsedMilliseconds} ms)', good == 300);

  // The small copies of big covers (lib/cover_copies.dart).
  (int, int) sizeOf(Uint8List jpeg) {
    final b = ByteData.sublistView(jpeg);
    for (var i = 2; ; i += 2 + b.getUint16(i + 2)) {
      if (jpeg[i + 1] == 0xc0) return (b.getUint16(i + 7), b.getUint16(i + 5));
    }
  }

  final wide = png(2400, 1500, (x, y) => [x >> 4, y >> 3, 90], alpha: false);
  final small = windowsSmallJpeg(wide, 768);
  check('a JPEG with its shorter side at 768', small != null && sizeOf(small) == (1229, 768));
  final back = small == null ? null : windowsThumbnail(small, 48);
  check('with the same colours', back != null && (back[0] - 0).abs() < 4 && (back[2] - 90).abs() < 4 && (back[47 * 4] - 149).abs() < 4);
  check('none when there is little to gain', windowsSmallJpeg(png(1000, 1000, (x, y) => [1, 2, 3, 255]), 768) == null);
  final kept = await smallPictureInBackground(png(90, 60, (x, y) => [1, 2, 3, 255]), 512);
  check('for the media controls, always one, never bigger', kept != null && sizeOf(kept) == (90, 60));
  check('none for something else', windowsSmallJpeg(Uint8List.fromList(List.filled(300, 7)), 768) == null);

  check('a plain PNG can be copied', coloursOf(wide) == Colours.usual);
  check('not one with transparency', coloursOf(red) == null);
  check('a plain JPEG can be copied', small != null && coloursOf(small) == Colours.usual);
  // [jpeg] with a block of [type] holding [text] after its first bytes.
  Uint8List with_(int type, List<int> data) =>
      Uint8List.fromList([0xff, 0xd8, 0xff, type, (data.length + 2) >> 8, (data.length + 2) & 255, ...data, ...small!.skip(2)]);
  List<int> icc(String name) => [...'ICC_PROFILE\x00\x01\x01'.codeUnits, ...List.filled(40, 0), ...name.codeUnits, ...List.filled(20, 0)];
  check('the usual profile changes nothing', coloursOf(with_(0xe2, icc('sRGB IEC61966-2.1'))) == Colours.usual);
  check('nor written with two bytes a letter', coloursOf(with_(0xe2, icc('s\x00R\x00G\x00B\x00'))) == Colours.usual);
  check('another one is applied', coloursOf(with_(0xe2, icc('Adobe RGB (1998)'))) == Colours.profile);
  List<int> exif(int turn) => [...'Exif\x00\x00II*\x00'.codeUnits, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, turn, 0, 0, 0, 0, 0, 0, 0];
  check('a picture that is not turned', coloursOf(with_(0xe1, exif(1))) == Colours.usual);
  check('a turned one is left alone', coloursOf(with_(0xe1, exif(6))) == null);
  check('a cut one too', coloursOf(Uint8List.sublistView(small!, 0, 40)) == null);

  final tmp = Directory.systemTemp.createTempSync('danon_covers_');
  try {
    File cover(String name, Uint8List bytes) => File('${tmp.path}\\covers\\$name')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    final noise = Random(5);
    final big = cover('${'0a' * 8}-${'1b' * 32}.png', png(1300, 1300, (x, y) => [x >> 3, y >> 3, noise.nextInt(256)], alpha: false));
    final light = cover('${'0a' * 8}-${'2c' * 32}.png', png(1300, 1300, (x, y) => [1, 2, 3], alpha: false));
    final other = cover('Cover.png', big.readAsBytesSync());
    final copies = CoverCopies(delay: const Duration(milliseconds: 50));
    final id = Uri.file(big.path).toString();
    check('a cover with no copy yet is shown from itself', copies.pick(id, 40) == id);
    check('so is one of the person\'s own files', copies.pick(other.path, 40) == other.path && CoverCopies.copyOf(other.path) == null);
    copies.pick(light.path, 40);
    final copy = File(CoverCopies.copyOf(big.path)!);
    for (var i = 0; i < 100 && !copy.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    check('its copy is made in the background', copy.existsSync() && copy.lengthSync() < big.lengthSync());
    check('a light file needs none', !File(CoverCopies.copyOf(light.path)!).existsSync());
    check('what is on screen does not change', copies.pick(id, 40) == id);
    check('the next time the copy is shown', CoverCopies().pick(id, 40) == copy.path);
    check('but not for a big picture', CoverCopies().pick(id, 900) == id);
  } finally {
    tmp.deleteSync(recursive: true);
  }

  stdout.writeln(_failures == 0 ? 'All checks passed.' : '$_failures check(s) failed.');
  exitCode = _failures == 0 ? 0 : 1;
}
