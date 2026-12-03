// Danon: updating the program from inside itself. Pure Dart.
//
// Unpacks a verified package into an empty folder. Every name is checked before anything is
// written, so a damaged or hostile archive cannot reach outside that folder.

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'common.dart';

const int maxPackageEntries = 20000;
const int maxUnpackedBytes = 1 << 30;

/// Files a package must have to be a Windows build of Danon.
const List<String> requiredFiles = ['Danon.exe', 'flutter_windows.dll', 'data/app.so'];

/// Suffixes the installer uses next to the program's files: a package cannot carry them.
const String oldSuffix = '.danon-old';
const String newSuffix = '.danon-new';

/// Checks a zip name: `/` separated, relative, with no `..`, drive letters, backslashes,
/// empty parts, or names Windows would change behind our back (trailing dot or space).
void checkPackageName(String name) {
  final bad = UpdateException('The package contains an unsafe file name: "$name".');
  if (name.isEmpty || name.startsWith('/') || RegExp(r'[\\:*?"<>|\x00-\x1f]').hasMatch(name)) {
    throw bad;
  }
  final trimmed = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
  for (final part in trimmed.split('/')) {
    if (part.isEmpty || part == '.' || part == '..' || part.endsWith('.') || part.endsWith(' ')) {
      throw bad;
    }
    if (part.contains(oldSuffix) || part.endsWith(newSuffix)) throw bad;
  }
}

/// Unpacks [zip] into [dir] (emptied first). Returns the files written, as `/` separated
/// names relative to [dir].
List<String> unpackPackage(String zip, String dir) {
  const damaged = UpdateException('The package is damaged. Nothing was installed.');
  final InputFileStream input;
  try {
    input = InputFileStream(zip);
  } on FileSystemException catch (e) {
    throw UpdateException('Could not open the package: ${e.osError?.message ?? e.message}.');
  }
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input, verify: true);
    } on Object {
      throw damaged;
    }
    if (archive.length > maxPackageEntries) throw damaged;
    final seen = <String>{};
    final files = <ArchiveFile>[];
    var total = 0;
    for (final e in archive) {
      checkPackageName(e.name);
      if (e.isSymbolicLink) throw UpdateException('The package contains a link: "${e.name}".');
      if (!e.isFile) continue;
      if (!seen.add(e.name.toLowerCase())) throw damaged;
      total += e.size;
      if (total > maxUnpackedBytes) throw damaged;
      files.add(e);
    }
    for (final needed in requiredFiles) {
      if (!seen.contains(needed.toLowerCase())) {
        throw UpdateException('The package is not a Windows build of Danon ($needed is missing).');
      }
    }
    try {
      final out = Directory(dir);
      if (out.existsSync()) out.deleteSync(recursive: true);
      out.createSync(recursive: true);
      for (final e in files) {
        final path = p.normalize(p.join(dir, e.name));
        if (!p.isWithin(dir, path)) throw UpdateException('The package contains an unsafe file name: "${e.name}".');
        Directory(p.dirname(path)).createSync(recursive: true);
        final sink = OutputFileStream(path);
        try {
          e.writeContent(sink);
        } finally {
          sink.closeSync();
        }
        if (File(path).lengthSync() != e.size) throw damaged;
      }
    } on FileSystemException catch (e) {
      throw UpdateException('Could not unpack the package: ${e.osError?.message ?? e.message}.');
    } on UpdateException {
      rethrow;
    } on Object {
      throw damaged;
    }
    return [for (final e in files) e.name];
  } finally {
    input.closeSync();
  }
}
