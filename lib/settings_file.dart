// FORK CHANGE (new file): small settings files that survive a bad moment. Pure Dart.
//
// A settings file used to be emptied and written again in place, and an unreadable one was
// taken for an empty one: a crash or a power cut while it was being written, then any other
// setting saved, and everything else in it was gone. Here the new text is written next to
// the file and takes its place in one move, and the last good version is kept as `.bak`.

import 'dart:convert';
import 'dart:io';

/// Puts [text] in [path] in one go: the file holds either the old text or the new one.
/// Throws [FileSystemException] when it cannot; the file is then as it was.
void writeWhole(String path, String text) {
  final f = File(path);
  f.parent.createSync(recursive: true);
  final tmp = File('$path.tmp');
  try {
    tmp.writeAsStringSync(text, flush: true);
    _patiently(() => tmp.renameSync(path));
  } on FileSystemException {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } on FileSystemException {
      // Written over next time.
    }
    rethrow;
  }
}

/// Another program (antivirus, backup, sync) can hold a file for a moment.
T _patiently<T>(T Function() body) {
  for (var left = 5; ; left--) {
    try {
      return body();
    } on FileSystemException {
      if (left == 0) rethrow;
      sleep(const Duration(milliseconds: 20));
    }
  }
}

/// The settings in [path], null when they are damaged. Throws [FileSystemException] when the
/// file is there and cannot be read.
Map<String, Object?>? _read(String path) {
  final bytes = _patiently(() => File(path).readAsBytesSync());
  try {
    final v = jsonDecode(utf8.decode(bytes));
    return v is Map<String, Object?> ? v : null;
  } on FormatException {
    return null;
  }
}

Map<String, Object?> _lastGood(String path) {
  final bak = '$path.bak';
  return (File(bak).existsSync() ? _read(bak) : null) ?? const {};
}

/// The settings saved in [path]: the last good version when the file is damaged, and none
/// when there is no file (deleting it is how one starts over).
Map<String, Object?> loadSettings(String path) {
  try {
    if (!File(path).existsSync()) return const {};
    return _read(path) ?? _lastGood(path);
  } on FileSystemException {
    try {
      return _lastGood(path);
    } on FileSystemException {
      return const {};
    }
  }
}

/// Changes some of the settings saved in [path] and keeps the others. Throws
/// [FileSystemException], leaving the file alone, when it cannot be read or written: better
/// one change not saved than all the others lost.
void saveSettings(String path, Map<String, Object?> change) {
  final there = File(path).existsSync();
  final now = there ? _read(path) : null;
  final next = jsonEncode({...(now ?? (there ? _lastGood(path) : const {})), ...change});
  if (now != null) {
    try {
      // A plain copy, quick: it is only read when [path] is damaged, and [path] itself is
      // never in the middle of a write.
      File(path).copySync('$path.bak');
    } on FileSystemException {
      // The copy is a safety net: going without it must not stop the saving.
    }
  }
  writeWhole(path, next);
}
