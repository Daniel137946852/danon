// Checks lib/windows_thumbnail.dart (the small picture copies behind cover colours) with
// pictures made here. Windows only; plain Dart:
//   dart --packages=.dart_tool\package_config.json tool\thumbnail_check.dart
import 'dart:io';
import 'dart:typed_data';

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

  stdout.writeln(_failures == 0 ? 'All checks passed.' : '$_failures check(s) failed.');
  exitCode = _failures == 0 ? 0 : 1;
}
