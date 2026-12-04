// Danon: updating the program from inside itself. Pure Dart.
//
// Replaces the files of the program with those of an unpacked package while it runs: Windows
// lets a loaded program or library be renamed, not overwritten.
//
//  1. Every file that differs is copied next to its destination (`<name>.danon-new`).
//     Nothing of the program has changed yet.
//  2. One rename after another, the old file becomes `<name>.danon-old` and the new one
//     takes its name. If one of them fails, everything is renamed back.
//  3. The `.danon-old` files are removed once the new version has started
//     ([cleanUpAfterUpdate]). Their list is kept in a small journal.
//
// Only files that are in the package are touched: anything else in the folder stays.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'common.dart';
import 'unpack.dart';

class InstallReport {
  const InstallReport({required this.replaced, required this.added, required this.unchanged});
  final int replaced;
  final int added;
  final int unchanged;
}

/// Whether files can be created in [dir] (false under Program Files without rights, on a
/// read-only drive, and so on).
bool canWriteInto(String dir) {
  try {
    final probe = File(p.join(dir, 'write-test$newSuffix'));
    probe.writeAsStringSync('');
    probe.deleteSync();
    return true;
  } on FileSystemException {
    return false;
  }
}

bool _sameContent(File a, File b) {
  if (a.lengthSync() != b.lengthSync()) return false;
  final x = a.readAsBytesSync();
  final y = b.readAsBytesSync();
  if (x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

void _tryDelete(String path) {
  try {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  } on FileSystemException {
    // Still in use: removed at a later start.
  }
}

/// The names an old copy of [path] can have.
Iterable<String> _oldNames(String path) sync* {
  yield '$path$oldSuffix';
  for (var i = 1; i < 10; i++) {
    yield '$path$oldSuffix.$i';
  }
}

/// A free name for the old copy of [path]. A previous one that is still in use is left.
String _freeOldName(String path) {
  for (final name in _oldNames(path)) {
    _tryDelete(name);
    if (!File(name).existsSync()) return name;
  }
  throw const UpdateException('Too many old copies are still in use. Restart Windows and try again.');
}

List<String> _journalFiles(String journalPath, String appDir) {
  try {
    final j = jsonDecode(File(journalPath).readAsStringSync());
    if (j is Map && j['appDir'] is String && p.equals(j['appDir'] as String, appDir) && j['files'] is List) {
      return [for (final f in j['files'] as List) if (f is String) f];
    }
  } on Object {
    // No journal, or an unreadable one.
  }
  return const [];
}

class _Move {
  const _Move(this.target, this.old);
  final String target;

  /// Where the previous file went, or null when there was none.
  final String? old;
}

/// Puts the [files] unpacked in [from] into [appDir]. Throws [UpdateException] with the
/// program left as it was. [beforeSwap] lets tests make a rename fail.
InstallReport installFiles({
  required String from,
  required List<String> files,
  required String appDir,
  required String journalPath,
  void Function(String name)? beforeSwap,
}) {
  if (!File(p.join(appDir, requiredFiles.first)).existsSync()) {
    throw const UpdateException('This folder does not hold Danon. Nothing was installed.');
  }
  final changed = <String>[];
  var unchanged = 0;
  String targetOf(String name) {
    checkPackageName(name);
    return p.normalize(p.join(appDir, name));
  }

  try {
    for (final name in files) {
      final target = File(targetOf(name));
      if (target.existsSync() && _sameContent(File(p.join(from, name)), target)) {
        unchanged++;
      } else {
        changed.add(name);
      }
    }
    // The journal is written first, so leftovers are known even if the machine stops here.
    final listed = {..._journalFiles(journalPath, appDir), ...changed}.toList();
    File(journalPath)
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'appDir': appDir, 'files': listed}), flush: true);
    for (final name in changed) {
      final target = targetOf(name);
      Directory(p.dirname(target)).createSync(recursive: true);
      File(p.join(from, name)).copySync('$target$newSuffix');
    }
  } on FileSystemException catch (e) {
    for (final name in changed) {
      _tryDelete('${targetOf(name)}$newSuffix');
    }
    throw UpdateException(
      'Could not write into the Danon folder (${e.osError?.message ?? e.message}). Nothing was changed.',
    );
  }

  final moves = <_Move>[];
  var added = 0;
  try {
    for (final name in changed) {
      final target = targetOf(name);
      beforeSwap?.call(name);
      if (File(target).existsSync()) {
        final old = _freeOldName(target);
        File(target).renameSync(old);
        moves.add(_Move(target, old));
      } else {
        moves.add(_Move(target, null));
        added++;
      }
      File('$target$newSuffix').renameSync(target);
    }
  } on Object catch (e) {
    var restored = true;
    for (final m in moves.reversed) {
      try {
        final now = File(m.target);
        if (now.existsSync()) now.renameSync('${m.target}$newSuffix');
        if (m.old case final old?) File(old).renameSync(m.target);
      } on FileSystemException {
        restored = false;
      }
    }
    for (final name in changed) {
      _tryDelete('${targetOf(name)}$newSuffix');
    }
    final why = e is FileSystemException ? (e.osError?.message ?? e.message) : '$e';
    throw UpdateException(
      restored
          ? 'A file of Danon could not be replaced ($why). Nothing was changed.'
          : 'A file of Danon could not be replaced ($why), and not everything could be put back. '
                'Download Danon again and unzip it over this folder.',
    );
  }
  return InstallReport(replaced: moves.length - added, added: added, unchanged: unchanged);
}

/// Files an earlier Danon shipped that no version uses any more: upstream's WinSparkle
/// updater, which Danon never switched on. An update only touches the files of the new
/// package, so without [removeRetiredFiles] they would stay in the folder.
const List<String> retiredFiles = ['auto_updater_windows_plugin.dll', 'WinSparkle.dll'];

/// Deletes [retiredFiles] from the program's folder [appDir], and returns how many went.
/// Nothing is deleted in a folder that does not hold Danon, nor where YesPlayMusic is
/// installed too (Danon unzipped over it): that program still needs them.
int removeRetiredFiles(String appDir) {
  if (!File(p.join(appDir, 'Danon.exe')).existsSync() ||
      File(p.join(appDir, 'YesPlayMusic.exe')).existsSync()) {
    return 0;
  }
  var removed = 0;
  for (final name in retiredFiles) {
    final file = File(p.join(appDir, name));
    if (!file.existsSync()) continue;
    _tryDelete(file.path);
    if (!file.existsSync()) removed++;
  }
  return removed;
}

/// Removes what an update left in the program's folder: the replaced files. Returns how many
/// could not be removed yet (the journal is kept until there are none).
int cleanUpAfterUpdate(String journalPath) {
  final String appDir;
  final List<String> files;
  try {
    final j = jsonDecode(File(journalPath).readAsStringSync()) as Map;
    appDir = j['appDir'] as String;
    files = [for (final f in j['files'] as List) f as String];
  } on Object {
    return 0;
  }
  var left = 0;
  for (final name in files) {
    final String target;
    try {
      checkPackageName(name);
      target = p.normalize(p.join(appDir, name));
    } on UpdateException {
      continue;
    }
    // Only names with the installer's own suffixes are ever deleted.
    for (final leftover in ['$target$newSuffix', ..._oldNames(target)]) {
      _tryDelete(leftover);
      if (File(leftover).existsSync()) left++;
    }
  }
  if (left == 0) _tryDelete(journalPath);
  return left;
}
