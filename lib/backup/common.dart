// Danon: backup, restore and relink of the library. Pure Dart (no Flutter imports), so it
// runs in a background isolate and is tested on the plain Dart VM.
//
// Shared pieces: the error types, the progress report, and the checks that keep a hostile
// or damaged archive from writing outside the folder it is extracted into.

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Version of the archive format. Raised when an older Danon could not read a newer backup.
const int backupFormat = 1;

/// Written in every manifest; a zip without it is not one of ours.
const String backupAppId = 'danon';

/// A problem the person can be told about in plain words (a damaged file, a wrong zip, a
/// destination that cannot be written). Anything else that goes wrong is a bug.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Thrown inside a job when the person cancelled it.
class BackupCancelled implements Exception {
  const BackupCancelled();

  @override
  String toString() => 'Cancelled';
}

/// A progress report: what is going on, how far, and the file being handled.
class BackupStep {
  const BackupStep(this.phase, this.done, this.total, [this.item = '']);
  final String phase;

  /// [done] out of [total], in bytes (or 0 / 0 when there is nothing to measure).
  final int done;
  final int total;
  final String item;
}

typedef StepCallback = void Function(BackupStep step);
typedef CancelCheck = bool Function();

/// Checks a name read from an archive, before anything is written. Names are zip names:
/// `/` separated, relative, with no `..`, drive letters, backslashes or empty parts.
/// Throws [BackupException] for a name that could lead outside the target folder.
String checkEntryName(String name) {
  final bad = BackupException('The backup contains an unsafe file name: "$name".');
  if (name.isEmpty ||
      name.startsWith('/') ||
      name.contains('\\') ||
      name.contains(':') ||
      name.contains('\x00')) {
    throw bad;
  }
  final trimmed = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
  for (final part in trimmed.split('/')) {
    if (part.isEmpty || part == '.' || part == '..') throw bad;
  }
  return name;
}

/// The path of archive entry [name] inside [root]. Throws if it would not stay inside.
String safeJoin(String root, String name) {
  checkEntryName(name);
  final out = p.normalize(p.join(root, name));
  if (!p.isWithin(root, out)) {
    throw BackupException('The backup contains an unsafe file name: "$name".');
  }
  return out;
}

/// A file or folder name made safe to use as one part of an archive name.
String zipSegment(String s) {
  final cleaned = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
  return cleaned.isEmpty ? '_' : cleaned;
}

/// Short hash used to tell two folders with the same name apart.
String shortHash(String s) =>
    sha1.convert(utf8.encode(s)).toString().substring(0, 4);

String _two(int n) => n.toString().padLeft(2, '0');

/// `20261202-101530`: sorts like the date, safe in a file name.
String stampOf(DateTime d) =>
    '${d.year}${_two(d.month)}${_two(d.day)}-${_two(d.hour)}${_two(d.minute)}${_two(d.second)}';

/// `2026-12-02`, for the suggested backup file name.
String dayOf(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// The name of the folder that holds [folder]'s music inside the archive.
String archiveFolderName(String folder) {
  final base = p.basename(folder);
  return '${zipSegment(base.isEmpty ? 'music' : base)}-${shortHash(folder)}';
}
