// Danon: backup, restore and relink of the library. Pure Dart.
//
// `manifest.json` is the first thing read from a backup: what it holds and, for the music
// it carries, where each file came from (so analyses can follow the files to their new
// place when the backup is restored somewhere else).

import 'dart:convert';

import 'common.dart';

/// A file of the music folders that went into the archive.
class ManifestFile {
  const ManifestFile({
    required this.path,
    required this.name,
    required this.size,
    required this.mtimeMs,
  });

  /// Where it was on the computer the backup was made on.
  final String path;

  /// Its name inside the archive (`music/<folder>/<relative path>`).
  final String name;
  final int size;
  final int mtimeMs;

  Map<String, Object?> toJson() => {'p': path, 'z': name, 's': size, 'm': mtimeMs};

  static ManifestFile fromJson(Object? j) {
    if (j is! Map ||
        j['p'] is! String ||
        j['z'] is! String ||
        j['s'] is! num ||
        j['m'] is! num) {
      throw const BackupException('The backup list of files is damaged.');
    }
    return ManifestFile(
      path: j['p'] as String,
      name: j['z'] as String,
      size: (j['s'] as num).toInt(),
      mtimeMs: (j['m'] as num).toInt(),
    );
  }
}

/// A music folder of the library.
class ManifestFolder {
  const ManifestFolder({required this.name, required this.orig});

  /// Its folder name inside `music/` in the archive.
  final String name;

  /// Where it was.
  final String orig;

  Map<String, Object?> toJson() => {'name': name, 'orig': orig};

  static ManifestFolder fromJson(Object? j) {
    if (j is! Map || j['name'] is! String || j['orig'] is! String) {
      throw const BackupException('The backup list of folders is damaged.');
    }
    return ManifestFolder(name: j['name'] as String, orig: j['orig'] as String);
  }
}

class BackupManifest {
  const BackupManifest({
    required this.createdAtMs,
    required this.appVersion,
    required this.withMusic,
    required this.withPlugins,
    required this.analyses,
    this.folders = const [],
    this.files = const [],
    this.format = backupFormat,
  });

  final int format;
  final int createdAtMs;
  final String appVersion;
  final bool withMusic;
  final bool withPlugins;

  /// How many analysed tracks the backup carries.
  final int analyses;
  final List<ManifestFolder> folders;
  final List<ManifestFile> files;

  int get musicBytes => files.fold(0, (sum, f) => sum + f.size);

  String encode() => const JsonEncoder.withIndent(' ').convert({
    'app': backupAppId,
    'format': format,
    'createdAtMs': createdAtMs,
    'appVersion': appVersion,
    'withMusic': withMusic,
    'withPlugins': withPlugins,
    'analyses': analyses,
    'folders': [for (final f in folders) f.toJson()],
    'files': [for (final f in files) f.toJson()],
  });

  /// Reads a manifest. Throws [BackupException] when the text is not one of ours or is from
  /// a newer Danon.
  static BackupManifest decode(String text) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } on FormatException {
      throw const BackupException('This file is not a Danon backup.');
    }
    if (j is! Map || j['app'] != backupAppId || j['format'] is! num) {
      throw const BackupException('This file is not a Danon backup.');
    }
    final format = (j['format'] as num).toInt();
    if (format > backupFormat) {
      throw BackupException(
        'This backup was made by a newer version of Danon (format $format). Update Danon to restore it.',
      );
    }
    final folders = j['folders'];
    final files = j['files'];
    return BackupManifest(
      format: format,
      createdAtMs: (j['createdAtMs'] as num?)?.toInt() ?? 0,
      appVersion: j['appVersion'] as String? ?? '',
      withMusic: j['withMusic'] == true,
      withPlugins: j['withPlugins'] == true,
      analyses: (j['analyses'] as num?)?.toInt() ?? 0,
      folders: [
        if (folders is List) for (final f in folders) ManifestFolder.fromJson(f),
      ],
      files: [
        if (files is List) for (final f in files) ManifestFile.fromJson(f),
      ],
    );
  }
}
