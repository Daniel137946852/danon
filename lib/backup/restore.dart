// Danon: backup, restore and relink of the library. Pure Dart.
//
// Restoring is done in two steps so the current data is never half replaced:
//
//  1. [stageRestore] runs while the app is open. It reads the whole archive (every name
//     is checked first, a damaged file stops it), puts the music at the destination the
//     person chose, and extracts the data into `restore-pending/`. Nothing of the current
//     data is touched. When everything is in place a marker file is written.
//  2. [applyPendingRestore] runs at the next start of the app, before anything has read
//     or opened the data: each current item is moved into `before-restore-<date>/` and
//     the staged one takes its place. If a move fails, the ones already done are undone.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../local_lists/store.dart';
import '../quality/store.dart';
import '../settings_file.dart';
import 'common.dart';
import 'manifest.dart';

/// The pieces of the data folder a backup can carry, as moved in and out of place.
const restorableItems = {
  'prefs.json',
  'search_history.json',
  localListsFileName,
  'quality',
  'plugins',
  'plugin-data',
};

const _pendingName = 'restore-pending';
const _resultName = 'restore-result.json';
const _beforePrefix = 'before-restore-';

/// The parts of a backup that run or steer plugins: left out unless asked for.
const _pluginItems = {'plugins', 'plugin-data'};

/// Settings about this computer that no backup file decides: whether other programs may
/// control Danon, and the folder whose contents "Clear cache" deletes.
const _computerPrefs = {'mcp', 'cacheDir'};

/// What plugins are allowed to do, and where their updates come from. Only a backup that
/// also brings the plugins has a say in these.
const _pluginPrefs = {
  'allowPrograms',
  'autoUpdatePlugins',
  'disabledPlugins',
  'pluginOrigins',
  'pluginLocalSources',
};

/// What a restored plugin has to be given again by hand, even from one's own backup: a file
/// cannot tell whose it is.
const _pluginRights = {'allowPrograms', 'autoUpdatePlugins'};

/// A plugin inside a backup, as its own plugin.json describes it (untrusted text, cleaned).
class BackupPlugin {
  const BackupPlugin({required this.name, this.network = const [], this.programs = const []});
  final String name;

  /// The sites it asks to reach, and the programs it asks to start (`*`: any).
  final List<String> network;
  final List<String> programs;
}

/// What [inspectBackup] tells the person before anything is restored.
class BackupInfo {
  const BackupInfo({
    required this.manifest,
    required this.entries,
    required this.bytes,
    required this.items,
    this.plugins = const [],
  });

  /// The plugins it carries.
  final List<BackupPlugin> plugins;

  final BackupManifest manifest;
  final int entries;

  /// Size of the zip.
  final int bytes;

  /// The data it carries (names of [restorableItems]).
  final Set<String> items;
}

Archive _decode(InputStream input) {
  try {
    return ZipDecoder().decodeStream(input, verify: true);
  } on Object {
    throw const BackupException(
      'This file is not a readable Danon backup (it may be damaged or incomplete).',
    );
  }
}

BackupManifest _readManifest(Archive archive) {
  final f = archive.findFile('manifest.json');
  if (f == null) throw const BackupException('This file is not a Danon backup.');
  final String text;
  try {
    text = utf8.decode(f.readBytes() ?? const []);
  } on Object {
    throw const BackupException('The backup list of contents is damaged.');
  }
  return BackupManifest.decode(text);
}

/// The item of the data folder a `data/...` entry belongs to, or null for a name we do not
/// restore (so a backup cannot put arbitrary files into the data folder).
String? _itemOf(String name) {
  if (!name.startsWith('data/')) return null;
  final rel = name.substring(5);
  switch (rel) {
    case 'prefs.json':
    case 'search_history.json':
    case localListsFileName:
      return rel;
    case 'quality/index.json':
    case 'quality/settings.json':
      return 'quality';
  }
  final parts = rel.split('/');
  if (parts.length == 3 &&
      parts[0] == 'quality' &&
      parts[1] == 'spectro' &&
      parts[2].endsWith('.bin')) {
    return 'quality';
  }
  if (parts.length >= 2 && parts[0] == 'plugins') return 'plugins';
  if (parts.length >= 2 && parts[0] == 'plugin-data') return 'plugin-data';
  return null;
}

/// Text from a backup, fit for a dialog: one line, no control or direction marks, short.
String _clean(Object? v) {
  final s = '$v'.replaceAll(RegExp(r'[\x00-\x1f\x7f\u200e\u200f\u2028-\u202e\u2066-\u2069]'), ' ').trim();
  return s.runes.length <= 60 ? s : '${String.fromCharCodes(s.runes.take(60))}...';
}

List<BackupPlugin> _pluginsIn(Archive archive) {
  // Keyed without case, like the folders on Windows: two spellings are one plugin there.
  final found = <String, (String, Set<String>, Set<String>)>{};
  for (final e in archive) {
    if (!e.isFile || _itemOf(e.name) != 'plugins') continue;
    final parts = e.name.split('/'); // data/plugins/<folder>/...
    if (parts.length < 4) continue;
    final key = parts[2].toLowerCase();
    var (name, network, programs) = found[key] ?? (_clean(parts[2]), <String>{}, <String>{});
    if (parts.length == 4 && parts[3].toLowerCase() == 'plugin.json' && e.size <= 1 << 20) {
      try {
        final j = jsonDecode(utf8.decode(e.readBytes() ?? const []));
        if (j is Map) {
          if (j['name'] is String && _clean(j['name']).isNotEmpty) name = _clean(j['name']);
          final asks = j['permissions'];
          List<String> list(Object? v) =>
              v == true ? const ['*'] : [if (v is List) for (final x in v) _clean(x)];
          if (asks is Map) {
            network.addAll(list(asks['network']));
            programs.addAll(list(asks['process']));
          }
        }
      } on Object {
        // Not readable: it is still named.
      }
    }
    found[key] = (name, network, programs);
  }
  return [
    for (final (name, network, programs) in found.values)
      BackupPlugin(name: name, network: network.toList(), programs: programs.toList()),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Reads what is inside a backup without restoring anything.
BackupInfo inspectBackup(String zipPath) {
  final InputFileStream input;
  final int bytes;
  try {
    bytes = File(zipPath).lengthSync();
    input = InputFileStream(zipPath);
  } on FileSystemException catch (e) {
    throw BackupException('Could not open the file: ${e.osError?.message ?? e.message}');
  }
  try {
    final archive = _decode(input);
    final manifest = _readManifest(archive);
    final items = <String>{};
    for (final e in archive) {
      checkEntryName(e.name);
      final item = e.isFile ? _itemOf(e.name) : null;
      if (item != null) items.add(item);
    }
    return BackupInfo(
      manifest: manifest,
      entries: archive.length,
      bytes: bytes,
      items: items,
      plugins: _pluginsIn(archive),
    );
  } finally {
    input.closeSync();
  }
}

class RestoreOptions {
  const RestoreOptions({
    required this.zipPath,
    required this.supportDir,
    this.musicDestination,
    this.withPlugins = false,
  });

  final String zipPath;
  final String supportDir;

  /// Whether the plugins of the backup (and their data) come too. They are programs: only
  /// with the person's explicit yes.
  final bool withPlugins;

  /// Where to put the music of a backup that carries some (a new folder is made for each
  /// of the original music folders). Required for such a backup.
  final String? musicDestination;
}

class RestoreResult {
  const RestoreResult({
    required this.musicFiles,
    required this.musicReused,
    required this.musicBytes,
    required this.analyses,
    required this.items,
  });

  /// Music, lyrics and covers now in place (including [musicReused]).
  final int musicFiles;

  /// Files that were already there with the same size and were left alone.
  final int musicReused;
  final int musicBytes;
  final int analyses;

  /// The data waiting for the next start.
  final List<String> items;
}

void _deleteQuietly(String path) {
  try {
    final t = FileSystemEntity.typeSync(path, followLinks: false);
    if (t == FileSystemEntityType.directory) {
      Directory(path).deleteSync(recursive: true);
    } else if (t != FileSystemEntityType.notFound) {
      File(path).deleteSync();
    }
  } on FileSystemException {
    // Left behind; harmless.
  }
}

/// Writes archive entry [e] to [target] through a `.part` file.
void _extract(ArchiveFile e, String target) {
  final part = '$target.part';
  try {
    Directory(p.dirname(target)).createSync(recursive: true);
    final out = OutputFileStream(part);
    try {
      e.writeContent(out);
    } finally {
      out.closeSync();
    }
    if (File(part).lengthSync() != e.size) {
      throw FormatException('size', e.name);
    }
    File(part).renameSync(target);
  } on FileSystemException catch (err) {
    _deleteQuietly(part);
    throw BackupException(
      'Could not write $target: ${err.osError?.message ?? err.message}',
    );
  } on Object {
    _deleteQuietly(part);
    throw BackupException('"${e.name}" is damaged inside the backup, so nothing was restored.');
  }
}

/// Writes a data entry into the staging folder. That folder only counts once it is
/// complete (pending.json comes last), so a small file needs no `.part` of its own, which
/// halves the time a big library's thousands of analysis files take.
void _stage(ArchiveFile e, String target) {
  if (e.size > 4 * 1024 * 1024) return _extract(e, target);
  try {
    Directory(p.dirname(target)).createSync(recursive: true);
    final bytes = e.readBytes();
    if (bytes == null || bytes.length != e.size) throw FormatException('size', e.name);
    File(target).writeAsBytesSync(bytes);
  } on FileSystemException catch (err) {
    throw BackupException('Could not write $target: ${err.osError?.message ?? err.message}');
  } on Object {
    throw BackupException('"${e.name}" is damaged inside the backup, so nothing was restored.');
  }
}

/// A name next to [path] that is not taken (`song (2).flac`).
String _unique(String path) {
  final dir = p.dirname(path);
  final base = p.basenameWithoutExtension(path);
  final ext = p.extension(path);
  for (var n = 2;; n++) {
    final c = p.join(dir, '$base ($n)$ext');
    if (!File(c).existsSync()) return c;
  }
}

/// Step 1 of a restore: see the library comment. Throws [BackupException] (a problem the
/// person can act on) or [BackupCancelled]; in both cases the current data is untouched
/// and the staging folder is removed.
Future<RestoreResult> stageRestore(
  RestoreOptions o, {
  StepCallback? onStep,
  CancelCheck? cancelled,
}) async {
  void report(BackupStep s) => onStep?.call(s);
  void check() {
    if (cancelled?.call() ?? false) throw const BackupCancelled();
  }

  final pending = p.join(o.supportDir, _pendingName);
  final stageData = p.join(pending, 'data');
  final InputFileStream input;
  try {
    input = InputFileStream(o.zipPath);
  } on FileSystemException catch (e) {
    throw BackupException('Could not open the file: ${e.osError?.message ?? e.message}');
  }
  try {
    report(const BackupStep('Reading the backup', 0, 0));
    final archive = _decode(input);
    final manifest = _readManifest(archive);

    final music = <ArchiveFile>[];
    final data = <ArchiveFile>[];
    var leftOut = false;
    for (final e in archive) {
      checkEntryName(e.name);
      if (!e.isFile) continue;
      if (e.name.startsWith('music/')) {
        music.add(e);
        continue;
      }
      final item = _itemOf(e.name);
      if (item == null) continue;
      if (_pluginItems.contains(item) && !o.withPlugins) {
        leftOut = true;
      } else {
        data.add(e);
      }
    }
    if (music.isEmpty && data.isEmpty) {
      throw BackupException(
        leftOut
            ? 'This backup only contains plugins, and they were left out. Nothing was restored.'
            : 'There is nothing to restore in this backup.',
      );
    }
    final dest = o.musicDestination;
    if (music.isNotEmpty && (dest == null || dest.trim().isEmpty)) {
      throw const BackupException('Choose a folder for the music of this backup.');
    }

    final total = [...music, ...data].fold<int>(0, (s, e) => s + e.size);
    var done = 0;

    // The music first: it is the part that can fail for lack of space, and it changes
    // nothing of the current data.
    final pathMap = <String, String>{};
    final mtimeOf = <String, int>{};
    final newFolders = <String>[];
    var reused = 0;
    var musicBytes = 0;
    if (music.isNotEmpty) {
      final destRoot = p.normalize(p.absolute(dest!));
      try {
        Directory(destRoot).createSync(recursive: true);
      } on FileSystemException catch (e) {
        throw BackupException(
          'Could not create the music folder: ${e.osError?.message ?? e.message}',
        );
      }
      for (final f in manifest.folders) {
        newFolders.add(p.normalize(p.join(destRoot, f.name)));
      }
      final byName = {for (final f in manifest.files) f.name: f};
      for (final e in music) {
        check();
        report(BackupStep('Restoring music', done, total, p.basename(e.name)));
        var target = safeJoin(destRoot, e.name.substring('music/'.length));
        final f = File(target);
        var reuse = false;
        if (f.existsSync()) {
          if (f.lengthSync() == e.size) {
            reuse = true;
          } else {
            target = _unique(target);
          }
        }
        if (reuse) {
          reused++;
        } else {
          _extract(e, target);
          final mf = byName[e.name];
          final when = mf != null ? mf.mtimeMs : e.lastModTime * 1000;
          try {
            File(target).setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(when));
          } on FileSystemException {
            // The time stays "now": analyses will simply be redone for this file.
          }
        }
        final mf = byName[e.name];
        if (mf != null) {
          pathMap[mf.path] = target;
          mtimeOf[target] = File(target).statSync().modified.millisecondsSinceEpoch;
        }
        musicBytes += e.size;
        done += e.size;
        await Future<void>.delayed(Duration.zero);
      }
    }

    // The data, into the staging folder.
    _deleteQuietly(pending);
    Directory(stageData).createSync(recursive: true);
    final items = <String>{};
    for (final (i, e) in data.indexed) {
      check();
      report(BackupStep('Restoring your data', done, total, p.basename(e.name)));
      _stage(e, safeJoin(stageData, e.name.substring('data/'.length)));
      items.add(_itemOf(e.name)!);
      done += e.size;
      // Lets a "cancel" come in.
      if (i % 20 == 19) await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);

    _rewritePrefs(stageData, manifest, newFolders);
    _rewriteQuality(stageData, pathMap, mtimeOf);
    _rewriteLists(stageData, pathMap);

    File(p.join(pending, 'pending.json')).writeAsStringSync(
      jsonEncode({
        'format': backupFormat,
        'createdAtMs': DateTime.now().millisecondsSinceEpoch,
        'source': p.basename(o.zipPath),
        'items': items.toList()..sort(),
      }),
      flush: true,
    );
    report(BackupStep('Done', total, total));
    return RestoreResult(
      musicFiles: music.length,
      musicReused: reused,
      musicBytes: musicBytes,
      analyses: manifest.analyses,
      items: items.toList()..sort(),
    );
  } on Object {
    _deleteQuietly(pending);
    rethrow;
  } finally {
    input.closeSync();
  }
}

/// Points the settings at the music folders' new places. What the file may not decide at all
/// is taken out when it is put in place: see [_keepOwnSettings].
void _rewritePrefs(String stageData, BackupManifest m, List<String> newFolders) {
  final f = File(p.join(stageData, 'prefs.json'));
  if (!f.existsSync()) return;
  final Map<String, Object?> prefs;
  try {
    final v = jsonDecode(f.readAsStringSync());
    if (v is! Map) throw const FormatException('not a map');
    prefs = v.cast<String, Object?>();
  } on FormatException {
    throw const BackupException('The settings in the backup are damaged, so nothing was restored.');
  }
  if (m.withMusic && newFolders.isNotEmpty) prefs['musicFolders'] = newFolders;
  f.writeAsStringSync(jsonEncode(prefs), flush: true);
}

/// Before the staged data takes its place: the settings keep what only this computer
/// decides, and plugins that come from the backup get no rights with it. Returns the items
/// to put in place (the settings join them when only the plugins were restored, since the
/// rights of the plugins they replace must not pass on to them).
List<String> _keepOwnSettings(String supportDir, String staged, List<String> items) {
  Map<String, Object?>? read(String dir) {
    final f = File(p.join(dir, 'prefs.json'));
    if (!f.existsSync()) return null;
    final v = jsonDecode(f.readAsStringSync());
    if (v is! Map) throw const FormatException('not a map');
    return v.cast<String, Object?>();
  }

  final restored = items.contains('prefs.json') ? read(staged) : null;
  final broughtPlugins = items.any(_pluginItems.contains);
  // What the app itself would read, also when the file is damaged: the last good copy.
  final ownFile = p.join(supportDir, 'prefs.json');
  final own = File(ownFile).existsSync() ? loadSettings(ownFile) : null;
  if (restored == null && (!broughtPlugins || own == null)) return items;

  final next = {...(restored ?? own!)};
  if (restored != null) {
    for (final key in {..._computerPrefs, if (!items.contains('plugins')) ..._pluginPrefs}) {
      final mine = own?[key];
      mine == null ? next.remove(key) : next[key] = mine;
    }
  }
  if (broughtPlugins) _pluginRights.forEach(next.remove);
  File(p.join(staged, 'prefs.json')).writeAsStringSync(jsonEncode(next), flush: true);
  return restored == null ? [...items, 'prefs.json'] : items;
}

/// Follows the music to its new place: the analyses and spectrograms of the restored files
/// are re-keyed to the new paths and given the new modification times, so none of them has
/// to be done again.
void _rewriteQuality(String stageData, Map<String, String> pathMap, Map<String, int> mtimeOf) {
  if (pathMap.isEmpty) return;
  final index = File(p.join(stageData, 'quality', 'index.json'));
  if (!index.existsSync()) return;
  final Object? j;
  try {
    j = jsonDecode(index.readAsStringSync());
  } on FormatException {
    throw const BackupException('The analyses in the backup are damaged, so nothing was restored.');
  }
  if (j is! Map || j['version'] != qualityIndexVersion || j['records'] is! List) return;
  final moved = <(String, String)>[];
  for (final r in j['records'] as List) {
    if (r is! Map || r['p'] is! String) continue;
    final old = r['p'] as String;
    final fresh = pathMap[old];
    if (fresh == null) continue;
    r['p'] = fresh;
    r['m'] = mtimeOf[fresh];
    moved.add((old, fresh));
  }
  index.writeAsStringSync(jsonEncode(j), flush: true);
  final dir = p.join(stageData, 'quality', 'spectro');
  for (final (old, fresh) in moved) {
    final from = File(p.join(dir, '${QualityStore.keyFor(old)}.bin'));
    if (from.existsSync()) from.renameSync(p.join(dir, '${QualityStore.keyFor(fresh)}.bin'));
  }
}

/// Follows the music to its new place in the liked songs and playlists too. A damaged file
/// stops the restore, like damaged settings.
void _rewriteLists(String stageData, Map<String, String> pathMap) {
  final f = File(p.join(stageData, localListsFileName));
  if (!f.existsSync()) return;
  final LocalListsData lists;
  try {
    lists = LocalListsData.decode(f.readAsStringSync());
  } on Object {
    throw const BackupException(
      'The likes and playlists in the backup are damaged, so nothing was restored.',
    );
  }
  if (lists.relink(pathMap) > 0) f.writeAsStringSync(lists.encode(), flush: true);
}

// ───────── step 2: at the next start ─────────

/// What happened when a staged restore was applied.
class RestoreOutcome {
  const RestoreOutcome({
    required this.ok,
    required this.atMs,
    this.error,
    this.beforeDir,
    this.items = const [],
    this.source = '',
  });

  final bool ok;
  final int atMs;
  final String? error;

  /// Where the data that was replaced was kept.
  final String? beforeDir;
  final List<String> items;
  final String source;

  Map<String, Object?> toJson() => {
    'ok': ok,
    'atMs': atMs,
    if (error != null) 'error': error,
    if (beforeDir != null) 'beforeDir': beforeDir,
    'items': items,
    'source': source,
  };

  static RestoreOutcome? fromJson(Object? j) {
    if (j is! Map || j['ok'] is! bool || j['atMs'] is! num) return null;
    return RestoreOutcome(
      ok: j['ok'] as bool,
      atMs: (j['atMs'] as num).toInt(),
      error: j['error'] as String?,
      beforeDir: j['beforeDir'] as String?,
      items: [if (j['items'] is List) for (final x in j['items'] as List) '$x'],
      source: j['source'] as String? ?? '',
    );
  }
}

/// A restore waiting for the next start.
class PendingRestore {
  const PendingRestore({required this.source, required this.createdAtMs, required this.items});
  final String source;
  final int createdAtMs;
  final List<String> items;
}

Map<String, Object?>? _readMarker(String supportDir) {
  try {
    final j = jsonDecode(File(p.join(supportDir, _pendingName, 'pending.json')).readAsStringSync());
    return j is Map ? j.cast<String, Object?>() : null;
  } on Object {
    return null;
  }
}

/// The restore waiting for the next start, if there is a complete one.
PendingRestore? readPendingRestore(String supportDir) {
  final m = _readMarker(supportDir);
  if (m == null || m['items'] is! List) return null;
  return PendingRestore(
    source: m['source'] as String? ?? '',
    createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
    items: [for (final x in m['items'] as List) '$x'],
  );
}

/// Drops a staged restore.
void cancelPendingRestore(String supportDir) =>
    _deleteQuietly(p.join(supportDir, _pendingName));

/// The outcome of the last restore that was applied (or that failed to be).
RestoreOutcome? readLastRestore(String supportDir) {
  try {
    return RestoreOutcome.fromJson(
      jsonDecode(File(p.join(supportDir, _resultName)).readAsStringSync()),
    );
  } on Object {
    return null;
  }
}

void _move(String from, String to) {
  if (FileSystemEntity.typeSync(from, followLinks: false) == FileSystemEntityType.directory) {
    Directory(from).renameSync(to);
  } else {
    File(from).renameSync(to);
  }
}

bool _exists(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound;

/// Step 2 of a restore: swaps the staged data in. Call it first thing at startup, before the
/// data is read. Returns null when nothing was waiting. Never throws: a failure is undone,
/// recorded in `restore-result.json`, and the app starts with its current data.
RestoreOutcome? applyPendingRestore(
  String supportDir, {
  DateTime? now,
  // Replaceable so tests can make a move fail.
  void Function(String from, String to) move = _move,
}) {
  final pending = p.join(supportDir, _pendingName);
  if (!_exists(pending)) return null;
  final at = now ?? DateTime.now();

  RestoreOutcome finish(RestoreOutcome o) {
    _deleteQuietly(pending);
    try {
      File(p.join(supportDir, _resultName)).writeAsStringSync(jsonEncode(o.toJson()), flush: true);
    } on FileSystemException {
      // Nowhere to write: the person just gets no message.
    }
    return o;
  }

  RestoreOutcome failed(String why, {List<String> items = const [], String source = ''}) =>
      finish(
        RestoreOutcome(
          ok: false,
          atMs: at.millisecondsSinceEpoch,
          error: why,
          items: items,
          source: source,
        ),
      );

  final marker = _readMarker(supportDir);
  if (marker == null || marker['items'] is! List) {
    return failed('A restore that was not finished was discarded. Your data is unchanged.');
  }
  final source = marker['source'] as String? ?? '';
  final items = [for (final x in marker['items'] as List) '$x'];
  if (items.any((x) => !restorableItems.contains(x))) {
    return failed('The staged restore was not valid. Your data is unchanged.', source: source);
  }

  var before = p.join(supportDir, '$_beforePrefix${stampOf(at)}');
  for (var n = 2; _exists(before); n++) {
    before = p.join(supportDir, '$_beforePrefix${stampOf(at)}-$n');
  }
  final staged = p.join(pending, 'data');
  final List<String> swaps;
  try {
    swaps = _keepOwnSettings(supportDir, staged, items);
  } on Object catch (e) {
    return failed('The restore could not be applied ($e). Your data is unchanged.', items: items, source: source);
  }
  final done = <(String, bool)>[];
  try {
    Directory(before).createSync(recursive: true);
    for (final item in swaps) {
      final from = p.join(staged, item);
      if (!_exists(from)) continue;
      final cur = p.join(supportDir, item);
      final had = _exists(cur);
      if (had) move(cur, p.join(before, item));
      done.add((item, had));
      move(from, cur);
    }
  } on Object catch (e) {
    for (final (item, had) in done.reversed) {
      final cur = p.join(supportDir, item);
      try {
        _deleteQuietly(cur);
        if (had) _move(p.join(before, item), cur);
      } on Object {
        // Nothing more can be done; the data stays in the before-restore folder.
      }
    }
    _deleteQuietly(before);
    return failed(
      'The restore could not be applied ($e). Your data was put back as it was.',
      items: items,
      source: source,
    );
  }
  // The copy of the settings that were replaced: it would bring their rights back if the new
  // ones were ever damaged.
  if (swaps.contains('prefs.json')) _deleteQuietly(p.join(supportDir, 'prefs.json.bak'));
  var kept = true;
  try {
    kept = Directory(before).listSync().isNotEmpty;
    if (!kept) Directory(before).deleteSync();
  } on FileSystemException {
    // Keep it.
  }
  return finish(
    RestoreOutcome(
      ok: true,
      atMs: at.millisecondsSinceEpoch,
      beforeDir: kept ? before : null,
      items: items,
      source: source,
    ),
  );
}

// ───────── what restores leave behind ─────────

/// The `before-restore-*` folders: the data each restore replaced.
List<Directory> previousDataDirs(String supportDir) {
  final dir = Directory(supportDir);
  if (!dir.existsSync()) return const [];
  return [
    for (final e in dir.listSync(followLinks: false))
      if (e is Directory && p.basename(e.path).startsWith(_beforePrefix)) e,
  ]..sort((a, b) => a.path.compareTo(b.path));
}

/// Size in bytes of everything in [dirs].
int sizeOfDirs(Iterable<Directory> dirs) {
  var total = 0;
  for (final d in dirs) {
    try {
      for (final e in d.listSync(recursive: true, followLinks: false)) {
        if (e is File) total += e.lengthSync();
      }
    } on FileSystemException {
      // Counted as far as it could be read.
    }
  }
  return total;
}

/// Deletes the data kept by earlier restores. Returns how many folders went.
int deletePreviousData(String supportDir) {
  var n = 0;
  for (final d in previousDataDirs(supportDir)) {
    _deleteQuietly(d.path);
    if (!d.existsSync()) n++;
  }
  return n;
}
