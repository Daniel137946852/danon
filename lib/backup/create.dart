// Danon: backup, restore and relink of the library. Pure Dart.
//
// Making a backup: one `.zip` with
//   manifest.json            what is inside, and where the music came from
//   data/prefs.json          settings (music folders, shortcuts, equalizer...)
//   data/search_history.json
//   data/local-library.json  liked songs and playlists of local files
//   data/quality/...         audio quality analyses and their spectrograms
//   data/plugins/...         installed plugins                      (optional)
//   data/plugin-data/...     what plugins store (may hold sign-ins) (optional)
//   music/<folder>/...       the music, lyrics and covers           (optional)
//
// The archive is written next to its destination as `<name>.part`, checked, then renamed:
// a crash or a full disk never leaves something that looks like a finished backup.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../local_lists/store.dart';
import 'common.dart';
import 'manifest.dart';

const _coverNames = {'cover', 'folder', 'front', 'album', 'albumart'};
const _coverExts = {'.jpg', '.jpeg', '.png', '.webp'};

class BackupOptions {
  const BackupOptions({
    required this.supportDir,
    required this.outPath,
    required this.musicFolders,
    required this.audioExtensions,
    this.withMusic = false,
    this.withPlugins = false,
    this.appVersion = '',
  });

  /// The app data folder (`%APPDATA%\Danon`).
  final String supportDir;

  /// Where the zip goes.
  final String outPath;

  /// The music folders of the library.
  final List<String> musicFolders;

  /// Extensions (with the dot, lowercase) of the files that count as music.
  final List<String> audioExtensions;
  final bool withMusic;
  final bool withPlugins;
  final String appVersion;
}

class BackupResult {
  const BackupResult({
    required this.path,
    required this.bytes,
    required this.musicFiles,
    required this.musicBytes,
    required this.analyses,
    required this.missingFolders,
  });

  final String path;

  /// Size of the zip.
  final int bytes;
  final int musicFiles;
  final int musicBytes;
  final int analyses;

  /// Music folders that could not be read (their music is not in the backup).
  final List<String> missingFolders;
}

class _Item {
  const _Item(this.name, this.file, this.size, {this.store = false});
  final String name;
  final File file;
  final int size;

  /// Written without compression: audio, and files that are compressed already.
  final bool store;
}

bool _skipName(String name) =>
    name.endsWith('.tmp') || name.endsWith('.part') || name.contains('.corrupt-');

/// Every file under [dir], as archive items named `<prefix>/<relative path>`.
void _addTree(List<_Item> out, Directory dir, String prefix) {
  if (!dir.existsSync()) return;
  final stack = <Directory>[dir];
  while (stack.isNotEmpty) {
    final d = stack.removeLast();
    final List<FileSystemEntity> list;
    try {
      list = d.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final e in list) {
      if (e is Directory) {
        stack.add(e);
      } else if (e is File && !_skipName(p.basename(e.path))) {
        final rel = p.split(p.relative(e.path, from: dir.path)).map(zipSegment);
        try {
          out.add(_Item('$prefix/${rel.join('/')}', e, e.lengthSync()));
        } on FileSystemException {
          // Vanished while we looked: not part of the backup.
        }
      }
    }
  }
}

/// The settings, parsed. The app rewrites this file without a temporary copy, so a read
/// that lands in the middle of a write is retried.
Map<String, Object?> _readPrefs(String support) {
  final f = File(p.join(support, 'prefs.json'));
  if (!f.existsSync()) return {};
  for (var attempt = 0; attempt < 4; attempt++) {
    try {
      final v = jsonDecode(f.readAsStringSync());
      if (v is Map) return v.cast<String, Object?>();
    } on FormatException {
      // Half written: try again in a moment.
    } on FileSystemException {
      // Locked for an instant.
    }
    sleep(const Duration(milliseconds: 150));
  }
  throw const BackupException(
    'The settings file could not be read, so no backup was made. Try again in a moment.',
  );
}

int _countAnalyses(File index) {
  try {
    final j = jsonDecode(index.readAsStringSync());
    if (j is Map && j['records'] is List) return (j['records'] as List).length;
  } on Object {
    // Unreadable: the file goes in the backup as it is, and counts for nothing.
  }
  return 0;
}

class _Music {
  const _Music(this.path, this.name, this.size, this.mtimeMs);
  final String path;
  final String name;
  final int size;
  final int mtimeMs;
}

/// Data files up to this size are read whole; bigger ones are streamed into the archive.
const _inOneGo = 4 * 1024 * 1024;

ArchiveFile _readEntry(_Item it) {
  final bytes = it.file.readAsBytesSync();
  final entry = it.store
      ? ArchiveFile.noCompress(it.name, bytes.length, bytes)
      : ArchiveFile(it.name, bytes.length, bytes);
  entry.lastModTime = it.file.lastModifiedSync().millisecondsSinceEpoch ~/ 1000;
  return entry;
}

/// Music, lyrics and folder covers of [folders], with their names in the archive.
Future<({List<_Music> files, List<ManifestFolder> folders, List<String> missing})>
_collectMusic(BackupOptions o, CancelCheck? cancelled) async {
  final exts = o.audioExtensions.toSet();
  bool wanted(String name) {
    final ext = p.extension(name).toLowerCase();
    if (exts.contains(ext) || ext == '.lrc') return true;
    return _coverExts.contains(ext) &&
        _coverNames.contains(p.basenameWithoutExtension(name).toLowerCase());
  }

  final files = <_Music>[];
  final folders = <ManifestFolder>[];
  final missing = <String>[];
  final seenPaths = <String>{};
  final usedNames = <String>{};
  for (final raw in o.musicFolders) {
    final folder = p.normalize(raw);
    final root = Directory(folder);
    if (!root.existsSync()) {
      missing.add(folder);
      continue;
    }
    final folderName = archiveFolderName(folder);
    folders.add(ManifestFolder(name: folderName, orig: folder));
    final stack = <Directory>[root];
    var readable = false;
    while (stack.isNotEmpty) {
      if (cancelled?.call() ?? false) throw const BackupCancelled();
      final d = stack.removeLast();
      final List<FileSystemEntity> list;
      try {
        list = d.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      if (d.path == root.path) readable = true;
      for (final e in list) {
        final base = p.basename(e.path);
        if (e is Directory) {
          if (!base.startsWith('.')) stack.add(e);
        } else if (e is File && !base.startsWith('._') && wanted(base)) {
          final path = p.normalize(e.path);
          if (!seenPaths.add(path)) continue;
          final FileStat st;
          try {
            st = e.statSync();
          } on FileSystemException {
            continue;
          }
          final rel = p.split(p.relative(path, from: folder)).map(zipSegment).toList();
          var name = 'music/$folderName/${rel.join('/')}';
          for (var n = 2; !usedNames.add(name.toLowerCase()); n++) {
            final ext = p.extension(rel.last);
            rel[rel.length - 1] = '${p.basenameWithoutExtension(rel.last)} ($n)$ext';
            name = 'music/$folderName/${rel.join('/')}';
          }
          files.add(_Music(path, name, st.size, st.modified.millisecondsSinceEpoch));
        }
      }
      await Future<void>.delayed(Duration.zero);
    }
    if (!readable) {
      folders.removeLast();
      missing.add(folder);
    }
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return (files: files, folders: folders, missing: missing);
}

/// Makes the backup described by [o]. Throws [BackupException] for problems the person can
/// act on and [BackupCancelled] if [cancelled] turns true (the half-written file is removed).
Future<BackupResult> createBackup(
  BackupOptions o, {
  StepCallback? onStep,
  CancelCheck? cancelled,
}) async {
  void report(BackupStep s) => onStep?.call(s);
  void check() {
    if (cancelled?.call() ?? false) throw const BackupCancelled();
  }

  final support = o.supportDir;
  report(const BackupStep('Reading your data', 0, 0));
  final prefs = _readPrefs(support);

  final items = <_Item>[];
  final history = File(p.join(support, 'search_history.json'));
  if (history.existsSync()) {
    items.add(_Item('data/search_history.json', history, history.lengthSync()));
  }
  final lists = File(p.join(support, localListsFileName));
  if (lists.existsSync()) {
    items.add(_Item('data/$localListsFileName', lists, lists.lengthSync()));
  }
  final qualityDir = Directory(p.join(support, 'quality'));
  final index = File(p.join(qualityDir.path, 'index.json'));
  var analyses = 0;
  if (index.existsSync()) {
    analyses = _countAnalyses(index);
    items.add(_Item('data/quality/index.json', index, index.lengthSync()));
  }
  final qsettings = File(p.join(qualityDir.path, 'settings.json'));
  if (qsettings.existsSync()) {
    items.add(_Item('data/quality/settings.json', qsettings, qsettings.lengthSync()));
  }
  final spectroDir = Directory(p.join(qualityDir.path, 'spectro'));
  if (spectroDir.existsSync()) {
    for (final e in spectroDir.listSync(followLinks: false)) {
      if (e is File && e.path.endsWith('.bin')) {
        items.add(
          _Item('data/quality/spectro/${p.basename(e.path)}', e, e.lengthSync(), store: true),
        );
      }
    }
  }
  if (o.withPlugins) {
    _addTree(items, Directory(p.join(support, 'plugins')), 'data/plugins');
    _addTree(items, Directory(p.join(support, 'plugin-data')), 'data/plugin-data');
  }

  var music = (
    files: const <_Music>[],
    folders: const <ManifestFolder>[],
    missing: const <String>[],
  );
  if (o.withMusic) {
    report(const BackupStep('Listing your music', 0, 0));
    music = await _collectMusic(o, cancelled);
    // The folders the restore will put back, whatever the settings said (they may rely on
    // the default folders).
    prefs['musicFolders'] = [for (final f in music.folders) f.orig];
  }
  check();

  final manifest = BackupManifest(
    createdAtMs: DateTime.now().millisecondsSinceEpoch,
    appVersion: o.appVersion,
    withMusic: o.withMusic,
    withPlugins: o.withPlugins,
    analyses: analyses,
    folders: music.folders,
    files: [
      for (final f in music.files)
        ManifestFile(path: f.path, name: f.name, size: f.size, mtimeMs: f.mtimeMs),
    ],
  );

  final total =
      items.fold<int>(0, (s, i) => s + i.size) + music.files.fold<int>(0, (s, f) => s + f.size);
  var done = 0;
  final tmp = '${o.outPath}.part';
  final encoder = ZipFileEncoder();
  var open = false;
  try {
    File(tmp).parent.createSync(recursive: true);
    encoder.create(tmp);
    open = true;
    encoder.addArchiveFile(ArchiveFile.string('manifest.json', manifest.encode()));
    encoder.addArchiveFile(ArchiveFile.string('data/prefs.json', jsonEncode(prefs)));

    for (final (i, it) in items.indexed) {
      check();
      report(BackupStep('Saving your data', done, total, p.basename(it.file.path)));
      try {
        if (it.size <= _inOneGo) {
          // A big library has thousands of small analysis files: read in one call each,
          // they are saved many times faster than through the asynchronous file calls.
          encoder.addArchiveFile(_readEntry(it));
        } else {
          await encoder.addFile(it.file, it.name, it.store ? ZipFileEncoder.store : null);
        }
      } on FileSystemException catch (e) {
        throw BackupException('Could not read ${it.file.path}: ${e.osError?.message ?? e.message}');
      }
      done += it.size;
      // Lets a "cancel" come in.
      if (i % 20 == 19) await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    for (final f in music.files) {
      check();
      report(BackupStep('Copying music', done, total, p.basename(f.path)));
      try {
        await encoder.addFile(File(f.path), f.name, ZipFileEncoder.store);
      } on FileSystemException catch (e) {
        throw BackupException('Could not read ${f.path}: ${e.osError?.message ?? e.message}');
      }
      done += f.size;
      await Future<void>.delayed(Duration.zero);
    }
    report(BackupStep('Finishing', total, total));
    await encoder.close();
    open = false;

    // Read the archive back: the list of files must be all there and the manifest readable.
    final expected = items.length + music.files.length + 2;
    final input = InputFileStream(tmp);
    try {
      final a = ZipDecoder().decodeStream(input, verify: true);
      if (a.length != expected || a.findFile('manifest.json') == null) {
        throw const BackupException(
          'The backup was not written completely (not enough disk space?). It was removed.',
        );
      }
    } on ArchiveException {
      throw const BackupException(
        'The backup could not be read back after it was written. It was removed.',
      );
    } finally {
      await input.close();
    }
    File(o.outPath).parent.createSync(recursive: true);
    File(tmp).renameSync(o.outPath);
  } on Object catch (e) {
    if (open) {
      try {
        await encoder.close();
      } on Object {
        // Already broken.
      }
    }
    if (e is FileSystemException) {
      throw BackupException(
        'Could not write the backup: ${e.osError?.message ?? e.message}${e.path == null ? '' : ' (${e.path})'}',
      );
    }
    rethrow;
  } finally {
    final leftover = File(tmp);
    try {
      if (leftover.existsSync()) leftover.deleteSync();
    } on FileSystemException {
      // Left for the next backup to overwrite.
    }
  }

  return BackupResult(
    path: o.outPath,
    bytes: File(o.outPath).lengthSync(),
    musicFiles: music.files.length,
    musicBytes: music.files.fold(0, (s, f) => s + f.size),
    analyses: analyses,
    missingFolders: music.missing,
  );
}
