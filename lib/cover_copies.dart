// FORK CHANGE (new file): small copies of big covers. Pure Dart.
//
// Covers taken out of music files are often 3000 pixels wide and several megabytes, and were
// decoded whole to show a thumbnail: about half a second of processor at every start, and
// again when a page of covers opened. A copy is made once, in the background, and used
// wherever the cover is shown small; big pictures still come from the original.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'windows_thumbnail.dart';

class CoverCopies {
  CoverCopies({this.delay = const Duration(seconds: 20)});

  static final instance = CoverCopies();

  /// Covers shown at most this wide (in pixels of the screen) use the copy.
  static const shown = 512;

  /// The shorter side of a copy: more than is shown, so that nothing looks softer.
  static const side = 768;

  /// Smaller files are decoded as fast as a copy would be.
  static const bigBytes = 250 * 1024;

  /// Copies wait until the program has started and the pages are drawn.
  final Duration delay;

  // What each cover is shown from. Settled once a session, so that a picture on screen never
  // changes under the eyes.
  final _picked = <String, String>{};
  final _wanted = <String>{};
  Timer? _timer;
  bool _copying = false;

  /// Names of the covers LocalSource takes out of music files: they say what is in the file,
  /// which never changes.
  static final _name = RegExp(r'^[0-9a-f]{16}-[0-9a-f]{64}\.(jpg|png)$');

  /// Where the copy of the cover at [path] is; null for a picture that is not one of ours.
  static String? copyOf(String path) {
    final dir = p.dirname(path);
    if (p.basename(dir) != 'covers' || !_name.hasMatch(p.basename(path))) return null;
    return p.join(p.dirname(dir), 'covers-small', '${p.basenameWithoutExtension(path)}.jpg');
  }

  /// What to show the cover [id] (a path or a file:// address) from, [width] pixels wide.
  String pick(String id, int width) {
    if (width > shown || !Platform.isWindows) return id;
    return _picked[id] ??= _find(id);
  }

  String _find(String id) {
    if (id.startsWith('http')) return id;
    final path = id.startsWith('file://') ? Uri.parse(id).toFilePath() : id;
    final copy = copyOf(path);
    if (copy == null) return id;
    if (File(copy).existsSync()) return copy;
    _wanted.add(path);
    _timer ??= Timer(delay, _copy);
    return id;
  }

  Future<void> _copy() async {
    _timer = null;
    if (_copying) return;
    _copying = true;
    try {
      final paths = _wanted.toList();
      _wanted.clear();
      await Isolate.run(() => makeCopies(paths));
    } on Object {
      // They are only there to go faster: the originals are shown.
    } finally {
      _copying = false;
      if (_wanted.isNotEmpty) _timer ??= Timer(delay, _copy);
    }
  }
}

/// Makes the copies of the covers at [paths] that deserve one, with pauses: nobody is waiting.
/// Blocking. Returns how many were made.
int makeCopies(List<String> paths, {Duration pause = const Duration(milliseconds: 60)}) {
  var made = 0;
  for (final path in paths) {
    try {
      final copy = File(CoverCopies.copyOf(path)!);
      final cover = File(path);
      if (cover.lengthSync() < CoverCopies.bigBytes || copy.existsSync()) continue;
      final bytes = cover.readAsBytesSync();
      final colours = coloursOf(bytes);
      final small = colours == null
          ? null
          : windowsSmallJpeg(bytes, CoverCopies.side, profile: colours == Colours.profile);
      if (small != null && small.length < bytes.length) {
        copy.parent.createSync(recursive: true);
        File('${copy.path}.tmp')
          ..writeAsBytesSync(small)
          ..renameSync(copy.path);
        made++;
      }
      sleep(pause);
    } on FileSystemException {
      // Gone, or no room: shown from the original.
    }
  }
  return made;
}

/// A JPEG of [picture], its shorter side at most [side], made in the background for what Windows
/// shows itself (media controls, notifications). Null when Windows cannot read it. The engine's
/// own way reads the picture back from the graphics card, which now and then crashed the
/// program at start and on track changes (`rx::PackPixels`), and costs more.
Future<Uint8List?> smallPictureInBackground(Uint8List picture, int side) =>
    Isolate.run(() => _smallPicture(picture, side));

Uint8List? _smallPicture(Uint8List picture, int side) =>
    (coloursOf(picture) == Colours.profile
        ? windowsSmallJpeg(picture, side, profile: true, always: true)
        : null) ??
    windowsSmallJpeg(picture, side, always: true);

enum Colours {
  /// The usual ones (sRGB).
  usual,

  /// Those of a profile in the file.
  profile,
}

/// How to copy [picture] into a JPEG that looks the same. Null when that is not possible:
/// transparency, a rotation written beside the pixels, the colours of printing, or a PNG that
/// says more about its colours.
Colours? coloursOf(Uint8List picture) {
  final b = ByteData.sublistView(picture);
  String text(int from, int to) => String.fromCharCodes(picture, from, to);
  try {
    if (b.getUint32(0) == 0x89504e47) {
      if (picture[25] != 2) return null; // colour without transparency
      for (var i = 8; i + 8 < picture.length; i += 12 + b.getUint32(i)) {
        final type = text(i + 4, i + 8);
        if (type == 'IDAT') return Colours.usual;
        if (const ['iCCP', 'gAMA', 'cHRM', 'cICP', 'tRNS', 'eXIf'].contains(type)) return null;
      }
      return null;
    }
    if (b.getUint16(0) != 0xffd8) return null;
    final profile = StringBuffer();
    for (var i = 2; picture[i] == 0xff; i += 2 + b.getUint16(i + 2)) {
      final marker = picture[i + 1], end = i + 2 + b.getUint16(i + 2);
      if (marker == 0xda) {
        final name = profile.toString().replaceAll('\x00', '');
        return name.isEmpty || name.contains('sRGB') ? Colours.usual : Colours.profile;
      }
      // Four components: the colours of printing.
      if ((marker == 0xc0 || marker == 0xc1 || marker == 0xc2) && picture[i + 9] > 3) return null;
      if (marker == 0xe2 && text(i + 4, i + 15) == 'ICC_PROFILE') profile.write(text(i + 18, end));
      if (marker == 0xe1 && text(i + 4, i + 8) == 'Exif' && _rotated(b, i + 10, end)) return null;
    }
  } on RangeError {
    // Cut off.
  }
  return null;
}

/// Whether the Exif block between [tiff] and [end] says the picture is turned.
bool _rotated(ByteData b, int tiff, int end) {
  final order = b.getUint16(tiff) == 0x4949 ? Endian.little : Endian.big;
  final table = tiff + b.getUint32(tiff + 4, order);
  for (var i = 0; i < b.getUint16(table, order); i++) {
    final entry = table + 2 + i * 12;
    if (entry + 12 > end) return true;
    if (b.getUint16(entry, order) == 0x112) return b.getUint16(entry + 8, order) > 1;
  }
  return false;
}
