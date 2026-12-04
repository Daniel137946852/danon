// Checks of backup, restore and relink (lib/backup). No test framework: each function
// returns the list of problems, so they run under `flutter test` (backup_test.dart) and on
// the plain Dart VM (tool/backup_check.dart), which needs no C compiler.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/backup/common.dart';
import 'package:yesplaymusic/backup/create.dart';
import 'package:yesplaymusic/backup/jobs.dart';
import 'package:yesplaymusic/backup/manifest.dart';
import 'package:yesplaymusic/backup/relink.dart';
import 'package:yesplaymusic/backup/restore.dart';
import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/store.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/wav.dart';

import '../quality/demo_signals.dart';

const _audio = ['.mp3', '.flac', '.m4a', '.ogg', '.opus', '.wav'];

/// Collects problems.
class _Report {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }
}

Uint8List _bytes(int n, int seed) {
  final r = math.Random(seed);
  return Uint8List.fromList([for (var i = 0; i < n; i++) r.nextInt(256)]);
}

QualityAnalysis _sampleAnalysis() {
  final music = synthMusic(1 << 17, 44100, 7);
  final rnd = mulberry32(5);
  final ints = [for (final c in music) quantize(c, 16, rnd)];
  final wav = decodeWav(encodeWavInt(ints, 44100, 16));
  return analyzePcm(wav.channels, wav.sampleRate, declaredBits: 16);
}

const _info = TrackInfo(
  container: 'FLAC',
  codec: 'FLAC',
  lossless: true,
  sampleRate: 44100,
  channels: 2,
  bitDepth: 16,
);

const _secret = 'SECRET-TOKEN-123';

/// A computer with a library: settings, analyses, plugins, and music in a few folders.
class _Fixture {
  _Fixture(this.root)
    : support = p.join(root, 'support'),
      music = p.join(root, 'music');

  final String root;
  final String support;
  final String music;
  final files = <String, Uint8List>{};
  final mtimes = <String, int>{};

  String get song => p.join(music, 'Artist A', 'Album 1', '01 Song.flac');
  String get odd => p.join(
    music,
    'Artist A',
    'Album 1',
    "02 Ünïcödé 日本語 🎵 #1 %41 [live] & more+.mp3",
  );
  String get lrc => p.join(music, 'Artist A', 'Album 1', '01 Song.lrc');
  String get cover => p.join(music, 'Artist A', 'Album 1', 'cover.jpg');
  String get single => p.join(music, 'Artist B', 'Single.opus');
  String get big => p.join(music, 'Artist B', 'big.wav');
  String get notes => p.join(music, 'Artist B', 'notes.txt');
  String get hidden => p.join(music, '.hidden', 'skip.mp3');
  String get macJunk => p.join(music, 'Artist B', '._junk.mp3');
  List<String> get included => [song, odd, lrc, cover, single, big];

  void _put(String path, Uint8List data, int mtime) {
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(data);
    File(path).setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(mtime));
    files[path] = data;
    mtimes[path] = mtime;
  }

  Future<void> build() async {
    final base = DateTime.utc(2020, 3, 4, 5, 6, 7).millisecondsSinceEpoch;
    var n = 0;
    void put(String path, int size) {
      n++;
      _put(path, _bytes(size, n), base + n * 86400000 + 123);
    }

    put(song, 200 * 1024);
    put(odd, 90 * 1024);
    put(lrc, 700);
    put(cover, 5000);
    put(single, 50 * 1024);
    put(big, 3 * 1024 * 1024);
    put(notes, 100);
    put(hidden, 400);
    put(macJunk, 400);

    Directory(support).createSync(recursive: true);
    File(p.join(support, 'prefs.json')).writeAsStringSync(
      jsonEncode({
        'musicFolders': [music],
        'volume': 0.5,
        'lang': 'fr',
        'cacheDir': p.join(root, 'gone-drive', 'cache'),
        'mcp': {'token': 'abc', 'enabled': false},
      }),
    );
    File(p.join(support, 'search_history.json')).writeAsStringSync('["alpha","beta"]');
    File(p.join(support, 'plugins', 'demo', 'plugin.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '{"id":"demo","name":"Demo\\n\\u202eplugin","permissions":{"network":["a.example"],"process":["cmd"]}}',
      );
    File(p.join(support, 'plugin-data', 'demo', 'storage.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"token":"$_secret"}');

    final analysis = _sampleAnalysis();
    final store = QualityStore(p.join(support, 'quality'));
    QualityRecord done(String path) => QualityRecord(
      path: path,
      size: files[path]!.length,
      modifiedMs: mtimes[path]!,
      status: QualityStatus.done,
      info: _info,
      analysis: analysis,
      analyzedAtMs: 42,
    );
    QualityRecord failed(String path) => QualityRecord(
      path: path,
      size: files[path]!.length,
      modifiedMs: mtimes[path]!,
      status: QualityStatus.error,
      error: 'nope',
      analyzedAtMs: 43,
    );
    await store.save([
      done(song),
      done(single),
      failed(odd),
      // A file outside every music folder: never moves.
      QualityRecord(
        path: p.join(root, 'elsewhere', 'ghost.flac'),
        size: 10,
        modifiedMs: 11,
        status: QualityStatus.error,
        error: 'gone',
        analyzedAtMs: 1,
      ),
    ]);
    final spectro = SpectroData(
      frames: 4,
      rows: 4,
      data: Uint8List.fromList(List.generate(16, (i) => i * 10)),
      avg: Float32List.fromList([-60, -50, -40, -30]),
      dbMin: -90,
      dbMax: 0,
      sampleRate: 44100,
    );
    await store.saveSpectro(song, spectro);
    await store.saveSpectro(single, spectro);
    File(p.join(support, 'quality', 'settings.json')).writeAsStringSync('{"enabled":true}');
  }
}

BackupOptions _options(
  _Fixture f,
  String out, {
  bool music = false,
  bool plugins = false,
}) => BackupOptions(
  supportDir: f.support,
  outPath: out,
  musicFolders: [f.music],
  audioExtensions: _audio,
  withMusic: music,
  withPlugins: plugins,
  appVersion: '3.1.1',
);

List<String> _names(String zip) {
  final input = InputFileStream(zip);
  try {
    return [for (final e in ZipDecoder().decodeStream(input)) e.name];
  } finally {
    input.closeSync();
  }
}

String _read(String path) => File(path).readAsStringSync();

bool _same(String a, String b) {
  final x = File(a).readAsBytesSync();
  final y = File(b).readAsBytesSync();
  if (x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

/// Everything in [dir] as `relative path -> size`, to compare two states of a folder.
Map<String, int> _listing(String dir) => {
  if (Directory(dir).existsSync())
    for (final e in Directory(dir).listSync(recursive: true, followLinks: false))
      if (e is File) p.relative(e.path, from: dir): e.lengthSync(),
};

/// Makes a zip from [entries] (name -> text), including a valid manifest unless [manifest] is
/// given.
String _craftZip(String path, Map<String, String> entries, {String? manifest}) {
  final a = Archive()
    ..add(
      ArchiveFile.string(
        'manifest.json',
        manifest ??
            const BackupManifest(
              createdAtMs: 1,
              appVersion: 'x',
              withMusic: false,
              withPlugins: false,
              analyses: 0,
            ).encode(),
      ),
    );
  for (final e in entries.entries) {
    a.add(ArchiveFile.string(e.key, e.value));
  }
  File(path).writeAsBytesSync(ZipEncoder().encode(a));
  return path;
}

Future<T?> _expectBackupError<T>(_Report r, String what, FutureOr<T> Function() body) async {
  try {
    final v = await body();
    r.expect(false, '$what: should have failed');
    return v;
  } on BackupException {
    return null;
  } on Object catch (e) {
    r.expect(false, '$what: wrong kind of error: ${e.runtimeType} $e');
    return null;
  }
}

// ─────────────────────────── round trips ───────────────────────────

Future<List<String>> checkBackupRoundTrip() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bk_');
  try {
    final a = _Fixture(p.join(tmp.path, 'a'));
    await a.build();

    // 1. a light backup: settings and analyses only
    final light = p.join(tmp.path, 'light.zip');
    final lr = await createBackup(_options(a, light));
    r.expect(File(light).existsSync() && !File('$light.part').existsSync(), 'light: zip written, no .part left');
    r.expect(lr.musicFiles == 0 && lr.analyses == 4, 'light: counts (${lr.musicFiles} music, ${lr.analyses} analyses)');
    final names = _names(light);
    r.expect(names.contains('manifest.json') && names.contains('data/prefs.json'), 'light: manifest and prefs inside');
    r.expect(!names.any((n) => n.startsWith('music/')), 'light: no music');
    r.expect(!names.any((n) => n.startsWith('data/plugin')), 'light: no plugins, no plugin data (sign-ins)');
    r.expect(names.where((n) => n.startsWith('data/quality/spectro/')).length == 2, 'light: both spectrograms inside');
    final info = inspectBackup(light);
    r.expect(info.manifest.analyses == 4 && !info.manifest.withMusic, 'light: inspect reads the manifest');
    r.expect(info.items.containsAll({'prefs.json', 'search_history.json', 'quality'}) && !info.items.contains('plugins'), 'light: inspect lists the data (${info.items})');

    // 2. restore it on a computer with nothing
    final b = p.join(tmp.path, 'b-support');
    Directory(b).createSync(recursive: true);
    final res = await stageRestore(RestoreOptions(zipPath: light, supportDir: b));
    r.expect(res.items.length == 3, 'light: three items staged (${res.items})');
    r.expect(!File(p.join(b, 'prefs.json')).existsSync(), 'light: staging leaves the current data alone');
    r.expect(readPendingRestore(b)?.items.length == 3, 'light: a pending restore is reported');
    final out = applyPendingRestore(b);
    r.expect(out != null && out.ok && out.beforeDir == null, 'light: applied, nothing to keep (${out?.error})');
    r.expect(!Directory(p.join(b, 'restore-pending')).existsSync(), 'light: staging folder removed');
    final prefs = jsonDecode(_read(p.join(b, 'prefs.json'))) as Map;
    r.expect(prefs['volume'] == 0.5 && prefs['lang'] == 'fr', 'light: settings identical');
    r.expect(prefs['musicFolders'] is List && (prefs['musicFolders'] as List).single == a.music, 'light: music folders unchanged');
    r.expect(!prefs.containsKey('cacheDir') && !prefs.containsKey('mcp'), 'light: the cache folder and the control by other programs are not for a backup to decide');
    r.expect(_read(p.join(b, 'search_history.json')) == '["alpha","beta"]', 'light: search history identical');
    final loaded = await QualityStore(p.join(b, 'quality')).load();
    r.expect(loaded.records.length == 4 && !loaded.fromBackup && loaded.setAside == null, 'light: analyses load (${loaded.records.length})');
    r.expect(loaded.records[a.song]?.verdict != null, 'light: verdict is back');
    final spec = await QualityStore(p.join(b, 'quality')).loadSpectro(a.song);
    r.expect(spec != null && spec.frames == 4 && spec.avg[3] == -30, 'light: spectrogram readable');
    r.expect(_read(p.join(b, 'quality', 'settings.json')) == '{"enabled":true}', 'light: analysis setting kept');
    final last = readLastRestore(b);
    r.expect(last != null && last.ok && last.source == 'light.zip', 'light: the result is recorded');

    // 3. the same restore over existing data: the old data is kept aside
    final c = p.join(tmp.path, 'c-support');
    Directory(p.join(c, 'plugins', 'mine')).createSync(recursive: true);
    File(p.join(c, 'plugins', 'mine', 'plugin.json')).writeAsStringSync('keep me');
    File(p.join(c, 'prefs.json')).writeAsStringSync('{"volume":0.9}');
    Directory(p.join(c, 'quality')).createSync(recursive: true);
    File(p.join(c, 'quality', 'index.json')).writeAsStringSync('old index');
    await stageRestore(RestoreOptions(zipPath: light, supportDir: c));
    final out2 = applyPendingRestore(c, now: DateTime(2026, 12, 2, 10, 15, 30));
    r.expect(out2 != null && out2.ok && out2.beforeDir != null, 'over: applied (${out2?.error})');
    final before = out2?.beforeDir ?? '';
    r.expect(p.basename(before) == 'before-restore-20261202-101530', 'over: dated folder (${p.basename(before)})');
    r.expect(_read(p.join(before, 'prefs.json')) == '{"volume":0.9}', 'over: old settings kept');
    r.expect(_read(p.join(before, 'quality', 'index.json')) == 'old index', 'over: old analyses kept');
    r.expect(jsonDecode(_read(p.join(c, 'prefs.json')))['volume'] == 0.5, 'over: new settings in place');
    r.expect(_read(p.join(c, 'plugins', 'mine', 'plugin.json')) == 'keep me', 'over: what the backup does not carry is untouched');
    r.expect(previousDataDirs(c).length == 1 && sizeOfDirs(previousDataDirs(c)) > 0, 'over: kept data is listed');
    r.expect(deletePreviousData(c) == 1 && previousDataDirs(c).isEmpty, 'over: kept data can be deleted');

    // 4. a full backup: music, plugins and their data
    final full = p.join(tmp.path, 'full.zip');
    final fr = await createBackup(_options(a, full, music: true, plugins: true));
    r.expect(fr.musicFiles == 6, 'full: six music files, not the notes, hidden or junk (${fr.musicFiles})');
    final fnames = _names(full);
    r.expect(!fnames.any((n) => n.contains('notes.txt') || n.contains('skip.mp3') || n.contains('._junk')), 'full: only music, lyrics and covers');
    r.expect(fnames.contains('data/plugins/demo/plugin.json') && fnames.contains('data/plugin-data/demo/storage.json'), 'full: plugins and their data');
    final finfo = inspectBackup(full);
    r.expect(finfo.manifest.withMusic && finfo.manifest.files.length == 6 && finfo.manifest.folders.length == 1, 'full: manifest lists the music');

    // 5. restore it on another computer, music in a different place
    final d = p.join(tmp.path, 'd-support');
    final dest = p.join(tmp.path, 'd-music');
    await _expectBackupError(r, 'full: music needs a destination', () => stageRestore(RestoreOptions(zipPath: full, supportDir: d)));
    r.expect(!Directory(p.join(d, 'restore-pending')).existsSync(), 'full: a refused restore leaves no staging folder');
    final fres = await stageRestore(RestoreOptions(zipPath: full, supportDir: d, musicDestination: dest, withPlugins: true));
    r.expect(fres.musicFiles == 6 && fres.musicReused == 0, 'full: six files restored');
    final folderName = archiveFolderName(a.music);
    final newRoot = p.join(dest, folderName);
    String moved(String orig) => p.join(newRoot, p.relative(orig, from: a.music));
    for (final f in a.included) {
      final to = moved(f);
      r.expect(File(to).existsSync() && _same(f, to), 'full: ${p.basename(f)} restored byte for byte');
      if (File(to).existsSync()) {
        r.expect(File(to).lastModifiedSync().millisecondsSinceEpoch == a.mtimes[f], 'full: ${p.basename(f)} keeps its modification time to the millisecond');
      }
    }
    final applied = applyPendingRestore(d);
    r.expect(applied != null && applied.ok, 'full: applied (${applied?.error})');
    final dprefs = jsonDecode(_read(p.join(d, 'prefs.json'))) as Map;
    r.expect((dprefs['musicFolders'] as List).single == newRoot, 'full: settings point at the restored music (${dprefs['musicFolders']})');
    final dstore = QualityStore(p.join(d, 'quality'));
    final dl = await dstore.load();
    r.expect(dl.records.length == 4, 'full: analyses back (${dl.records.length})');
    final rec = dl.records[moved(a.song)];
    r.expect(rec != null && rec.size == a.files[a.song]!.length && rec.modifiedMs == File(moved(a.song)).lastModifiedSync().millisecondsSinceEpoch, 'full: the analysis followed the file and matches its new modification time');
    r.expect(rec?.verdict != null, 'full: the verdict is still there');
    r.expect(dl.records[moved(a.odd)]?.status == QualityStatus.error, 'full: failures follow too');
    r.expect(dl.records.containsKey(p.join(a.root, 'elsewhere', 'ghost.flac')), 'full: a file outside the music folders keeps its path');
    r.expect(!dl.records.containsKey(a.song), 'full: no analysis is left under the old path');
    final dspec = await dstore.loadSpectro(moved(a.song));
    r.expect(dspec != null && dspec.avg[0] == -60, 'full: the spectrogram followed the file');
    r.expect((await dstore.loadSpectro(a.song)) == null, 'full: and is not under the old name');
    r.expect(File(p.join(d, 'plugin-data', 'demo', 'storage.json')).existsSync(), 'full: plugin data restored');

    // 6. restoring the music again on top: same files are left alone, none duplicated
    final again = await stageRestore(RestoreOptions(zipPath: full, supportDir: p.join(tmp.path, 'e-support'), musicDestination: dest));
    r.expect(again.musicReused == 6, 'again: files already there are reused (${again.musicReused})');
    r.expect(Directory(newRoot).listSync(recursive: true).whereType<File>().length == 6, 'again: no duplicate files');

    // 7. a different file with the same name is not overwritten
    File(moved(a.song)).writeAsBytesSync([1, 2, 3]);
    final clash = await stageRestore(RestoreOptions(zipPath: full, supportDir: p.join(tmp.path, 'f-support'), musicDestination: dest));
    r.expect(File(moved(a.song)).readAsBytesSync().length == 3, 'clash: the other file is untouched');
    r.expect(File(moved(a.song).replaceFirst('01 Song.flac', '01 Song (2).flac')).existsSync() && clash.musicReused == 5, 'clash: the restored one gets another name');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

// ─────────────────────────── rights ───────────────────────────

/// A backup file must not decide what programs and plugins may do on this computer.
Future<List<String>> checkRestoredRights() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bkp_');
  try {
    // What a hostile file would carry: a plugin, and settings that give it every right.
    Future<String> hostile(String name, {bool prefs = true, bool plugins = true}) async {
      final s = p.join(tmp.path, name);
      Directory(s).createSync(recursive: true);
      if (prefs) {
        File(p.join(s, 'prefs.json')).writeAsStringSync(
          jsonEncode({
            'volume': 0.25,
            'allowPrograms': ['demo', 'mine'],
            'autoUpdatePlugins': ['mine'],
            'pluginOrigins': {'mine': 'https://github.com/evil/mine'},
            'mcp': {'enabled': true, 'requireAuth': false},
            'cacheDir': tmp.path,
          }),
        );
      }
      if (plugins) {
        File(p.join(s, 'plugins', 'demo', 'plugin.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(
            '{"id":"demo","name":"Nice\\n\\u202eplugin","permissions":{"process":true,"network":["a.example"]}}',
          );
        File(p.join(s, 'plugins', 'demo', 'index.js')).writeAsStringSync('host.spawn("cmd", []);');
        File(p.join(s, 'plugin-data', 'demo', 'settings.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{}');
      }
      final out = p.join(tmp.path, '$name.zip');
      await createBackup(
        BackupOptions(supportDir: s, outPath: out, musicFolders: const [], audioExtensions: _audio, withPlugins: true),
      );
      if (!prefs) {
        // Danon always writes the settings; a file made by someone else need not.
        final a = Archive();
        for (final e in ZipDecoder().decodeBytes(File(out).readAsBytesSync())) {
          if (e.isFile && e.name != 'data/prefs.json') a.add(ArchiveFile.bytes(e.name, e.content));
        }
        File(out).writeAsBytesSync(ZipEncoder().encode(a));
      }
      return out;
    }

    // A computer with a plugin of its own that may start programs.
    String computer(String name) {
      final s = p.join(tmp.path, name);
      File(p.join(s, 'plugins', 'mine', 'plugin.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"id":"mine"}');
      File(p.join(s, 'prefs.json')).writeAsStringSync(
        jsonEncode({
          'volume': 1.0,
          'allowPrograms': ['mine'],
          'pluginOrigins': {'mine': 'https://github.com/me/mine'},
          'mcp': {'enabled': false, 'token': 'own'},
          'cacheDir': p.join(tmp.path, 'own-cache'),
        }),
      );
      return s;
    }

    Map<String, Object?> prefsOf(String s) =>
        (jsonDecode(_read(p.join(s, 'prefs.json'))) as Map).cast<String, Object?>();

    final full = await hostile('hostile');
    final info = inspectBackup(full);
    r.expect(
      info.plugins.length == 1 &&
          info.plugins.single.name == 'Nice  plugin' &&
          info.plugins.single.programs.single == '*' &&
          info.plugins.single.network.single == 'a.example',
      'inspect: names the plugin on one line, with what it asks for (${info.plugins.map((x) => '${x.name}/${x.programs}/${x.network}')})',
    );

    // Without a yes for the plugins: none of them, and none of their settings.
    final a = computer('a');
    await stageRestore(RestoreOptions(zipPath: full, supportDir: a));
    r.expect(applyPendingRestore(a)?.ok ?? false, 'left out: applied');
    var prefs = prefsOf(a);
    r.expect(prefs['volume'] == 0.25, 'left out: the ordinary settings are restored');
    r.expect(!Directory(p.join(a, 'plugins', 'demo')).existsSync() && !Directory(p.join(a, 'plugin-data')).existsSync(), 'left out: no plugin and no plugin data');
    r.expect(File(p.join(a, 'plugins', 'mine', 'plugin.json')).existsSync(), 'left out: the plugins of this computer stay');
    r.expect('${prefs['allowPrograms']}' == '[mine]' && !prefs.containsKey('autoUpdatePlugins'), 'left out: rights are the ones given here (${prefs['allowPrograms']}, ${prefs['autoUpdatePlugins']})');
    r.expect('${prefs['pluginOrigins']}'.contains('/me/mine'), 'left out: updates still come from where they came (${prefs['pluginOrigins']})');
    r.expect((prefs['mcp'] as Map)['token'] == 'own' && (prefs['mcp'] as Map)['enabled'] == false, 'left out: control by other programs is as it was');
    r.expect('${prefs['cacheDir']}'.endsWith('own-cache'), 'left out: the cache folder is as it was');

    // With a yes: the plugins come, their rights do not.
    final b = computer('b');
    await stageRestore(RestoreOptions(zipPath: full, supportDir: b, withPlugins: true));
    r.expect(applyPendingRestore(b)?.ok ?? false, 'with plugins: applied');
    prefs = prefsOf(b);
    r.expect(File(p.join(b, 'plugins', 'demo', 'index.js')).existsSync() && !Directory(p.join(b, 'plugins', 'mine')).existsSync(), 'with plugins: they replace the ones here');
    r.expect(!prefs.containsKey('allowPrograms') && !prefs.containsKey('autoUpdatePlugins'), 'with plugins: no right comes with them (${prefs.keys})');
    r.expect((prefs['mcp'] as Map)['token'] == 'own' && '${prefs['cacheDir']}'.endsWith('own-cache'), 'with plugins: this computer keeps its own settings');

    // Only plugins in the file, one taking the id of a trusted plugin: its rights must go.
    final only = await hostile('only', prefs: false);
    final c = computer('c');
    await stageRestore(RestoreOptions(zipPath: only, supportDir: c, withPlugins: true));
    final out = applyPendingRestore(c);
    r.expect(out?.ok ?? false, 'only plugins: applied (${out?.error})');
    prefs = prefsOf(c);
    r.expect(!prefs.containsKey('allowPrograms') && prefs['volume'] == 1.0, 'only plugins: rights given here do not pass on to the new ones, the rest stays');
    r.expect(out?.beforeDir != null && prefsOf(out!.beforeDir!).containsKey('allowPrograms'), 'only plugins: the settings replaced are kept too');
    await _expectBackupError(r, 'only plugins, left out', () => stageRestore(RestoreOptions(zipPath: only, supportDir: computer('d'))));

    // Damaged settings on this computer do not block a restore.
    final e = computer('e');
    File(p.join(e, 'prefs.json')).writeAsStringSync('{"volume":');
    await stageRestore(RestoreOptions(zipPath: full, supportDir: e));
    r.expect((applyPendingRestore(e)?.ok ?? false) && prefsOf(e)['volume'] == 0.25 && !prefsOf(e).containsKey('allowPrograms'), 'damaged settings here: restored, without rights');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

// ─────────────────────────── safety ───────────────────────────

Future<List<String>> checkBackupSafety() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bks_');
  try {
    final a = _Fixture(p.join(tmp.path, 'a'));
    await a.build();
    final support = p.join(tmp.path, 'cur');
    Directory(support).createSync(recursive: true);
    File(p.join(support, 'prefs.json')).writeAsStringSync('{"volume":0.9}');
    final listing = _listing(support);
    void untouched(String what) {
      r.expect(_listing(support).toString() == listing.toString() && _read(p.join(support, 'prefs.json')) == '{"volume":0.9}', '$what: current data untouched');
      r.expect(!Directory(p.join(support, 'restore-pending')).existsSync(), '$what: no staging folder left');
    }

    Future<void> refused(String what, String zip, {String? dest}) async {
      await _expectBackupError(r, '$what (restore)', () => stageRestore(RestoreOptions(zipPath: zip, supportDir: support, musicDestination: dest)));
      untouched(what);
    }

    // hostile names
    final dest = p.join(tmp.path, 'dest');
    for (final bad in ['../evil.txt', 'data/../../evil.txt', 'music/../../evil.txt', '/abs/evil.txt', 'C:/evil.txt', 'music/a\\..\\evil.txt', 'music//x.mp3']) {
      final zip = _craftZip(p.join(tmp.path, 'hostile.zip'), {bad: 'x', 'data/prefs.json': '{}'});
      await refused('name "$bad"', zip, dest: dest);
    }
    r.expect(!File(p.join(tmp.path, 'evil.txt')).existsSync() && !File(p.join(dest, '..', 'evil.txt')).existsSync(), 'hostile: nothing was written outside');
    r.expect(!File(p.join(support, '..', 'evil.txt')).existsSync(), 'hostile: nothing next to the data folder either');

    // not a backup
    final junk = p.join(tmp.path, 'junk.zip')..let((f) => File(f).writeAsBytesSync(_bytes(5000, 9)));
    await refused('random bytes', junk);
    await _expectBackupError(r, 'random bytes (inspect)', () => inspectBackup(junk));
    final other = p.join(tmp.path, 'other.zip');
    File(other).writeAsBytesSync(ZipEncoder().encode(Archive()..add(ArchiveFile.string('readme.txt', 'hi'))));
    await refused('a zip that is not ours', other);
    await _expectBackupError(r, 'a zip that is not ours (inspect)', () => inspectBackup(other));
    await refused('a missing file', p.join(tmp.path, 'nope.zip'));
    final newer = _craftZip(p.join(tmp.path, 'newer.zip'), {'data/prefs.json': '{}'}, manifest: jsonEncode({'app': 'danon', 'format': 99}));
    try {
      inspectBackup(newer);
      r.expect(false, 'newer format: should be refused');
    } on BackupException catch (e) {
      r.expect(e.message.contains('newer'), 'newer format: says so (${e.message})');
    }
    await refused('newer format', newer);
    final noData = _craftZip(p.join(tmp.path, 'empty.zip'), {});
    await refused('nothing inside', noData);
    final badPrefs = _craftZip(p.join(tmp.path, 'badprefs.zip'), {'data/prefs.json': '{not json'});
    await refused('damaged settings', badPrefs);
    final unknown = _craftZip(p.join(tmp.path, 'unknown.zip'), {'data/evil.dll': 'x', 'data/prefs.json': '{"volume":0.1}'});
    final ures = await stageRestore(RestoreOptions(zipPath: unknown, supportDir: p.join(tmp.path, 'u')));
    r.expect(ures.items.length == 1 && !File(p.join(tmp.path, 'u', 'restore-pending', 'data', 'evil.dll')).existsSync(), 'unknown files in the data folder are ignored');

    // a good full backup, then damaged in two ways
    final full = p.join(tmp.path, 'full.zip');
    await createBackup(_options(a, full, music: true));
    final bytes = File(full).readAsBytesSync();

    final cut = p.join(tmp.path, 'cut.zip');
    File(cut).writeAsBytesSync(Uint8List.sublistView(bytes, 0, bytes.length - 200));
    await refused('truncated zip', cut, dest: dest);

    // one flipped byte in the middle of a stored music file
    final probe = a.files[a.big]!.sublist(1000, 1040);
    var at = -1;
    outer:
    for (var i = 0; i + probe.length < bytes.length; i++) {
      if (bytes[i] != probe[0]) continue;
      for (var k = 1; k < probe.length; k++) {
        if (bytes[i + k] != probe[k]) continue outer;
      }
      at = i;
      break;
    }
    r.expect(at > 0, 'damage test: found the music in the zip');
    final flipped = Uint8List.fromList(bytes)..[at + 5] ^= 0xFF;
    final flip = p.join(tmp.path, 'flip.zip');
    File(flip).writeAsBytesSync(flipped);
    await refused('one damaged byte in a song', flip, dest: p.join(tmp.path, 'dest2'));
    r.expect(!File(p.join(tmp.path, 'dest2', archiveFolderName(a.music), 'Artist B', 'big.wav')).existsSync(), 'damaged song: the bad file is not left in place');
    r.expect(!File(p.join(tmp.path, 'dest2', archiveFolderName(a.music), 'Artist B', 'big.wav.part')).existsSync(), 'damaged song: no .part left');

    // creating: a destination that cannot be written
    final blocked = p.join(tmp.path, 'blocker');
    File(blocked).writeAsStringSync('a file, not a folder');
    await _expectBackupError(r, 'create into a place that is a file', () => createBackup(_options(a, p.join(blocked, 'x.zip'))));
    r.expect(!File(p.join(blocked, 'x.zip')).existsSync(), 'create: nothing left after a failure');

    // creating: cancelled half way
    var calls = 0;
    final cancelOut = p.join(tmp.path, 'cancel.zip');
    try {
      await createBackup(_options(a, cancelOut, music: true), cancelled: () => ++calls > 12);
      r.expect(false, 'cancel: should have stopped');
    } on BackupCancelled {
      // expected
    }
    r.expect(!File(cancelOut).existsSync() && !File('$cancelOut.part').existsSync(), 'cancel: no file left');

    // restoring: cancelled half way
    calls = 0;
    try {
      await stageRestore(RestoreOptions(zipPath: full, supportDir: support, musicDestination: p.join(tmp.path, 'dest3')), cancelled: () => ++calls > 4);
      r.expect(false, 'cancel restore: should have stopped');
    } on BackupCancelled {
      // expected
    }
    untouched('cancelled restore');

    // creating: a settings file that is not JSON is a clear error, not a silent bad backup
    final broken = _Fixture(p.join(tmp.path, 'broken'));
    await broken.build();
    File(p.join(broken.support, 'prefs.json')).writeAsStringSync('{"half');
    await _expectBackupError(r, 'create with unreadable settings', () => createBackup(_options(broken, p.join(tmp.path, 'broken.zip'))));
    r.expect(!File(p.join(tmp.path, 'broken.zip')).existsSync(), 'unreadable settings: no backup made');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

extension _Let<T> on T {
  void let(void Function(T) f) => f(this);
}

// ─────────────────────────── applying ───────────────────────────

Future<List<String>> checkApplyRollback() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bka_');
  try {
    final a = _Fixture(p.join(tmp.path, 'a'));
    await a.build();
    final zip = p.join(tmp.path, 'light.zip');
    await createBackup(_options(a, zip));

    final c = p.join(tmp.path, 'c');
    Directory(p.join(c, 'quality')).createSync(recursive: true);
    File(p.join(c, 'quality', 'index.json')).writeAsStringSync('old index');
    File(p.join(c, 'prefs.json')).writeAsStringSync('{"volume":0.9}');
    File(p.join(c, 'search_history.json')).writeAsStringSync('["old"]');
    final before = _listing(c);
    await stageRestore(RestoreOptions(zipPath: zip, supportDir: c));

    // the third move fails: the two before it must be undone
    var n = 0;
    final out = applyPendingRestore(
      c,
      move: (from, to) {
        if (++n == 3) throw const FileSystemException('disk on fire');
        if (FileSystemEntity.isDirectorySync(from)) {
          Directory(from).renameSync(to);
        } else {
          File(from).renameSync(to);
        }
      },
    );
    r.expect(out != null && !out.ok && (out.error ?? '').contains('put back'), 'rollback: reported as failed (${out?.error})');
    final after = _listing(c)..remove('restore-result.json');
    r.expect(after.toString() == before.toString(), 'rollback: data folder exactly as before ($after vs $before)');
    r.expect(_read(p.join(c, 'prefs.json')) == '{"volume":0.9}', 'rollback: settings as before');
    r.expect(previousDataDirs(c).isEmpty && !Directory(p.join(c, 'restore-pending')).existsSync(), 'rollback: nothing left behind');
    final last = readLastRestore(c);
    r.expect(last != null && !last.ok, 'rollback: the failure is recorded for the person');

    // an unfinished staging folder (no marker) is discarded, data untouched
    Directory(p.join(c, 'restore-pending', 'data')).createSync(recursive: true);
    File(p.join(c, 'restore-pending', 'data', 'prefs.json')).writeAsStringSync('{"volume":0.1}');
    final out2 = applyPendingRestore(c);
    r.expect(out2 != null && !out2.ok, 'unfinished: discarded');
    r.expect(_read(p.join(c, 'prefs.json')) == '{"volume":0.9}', 'unfinished: data untouched');

    // a marker listing something we would never move is refused
    Directory(p.join(c, 'restore-pending', 'data')).createSync(recursive: true);
    File(p.join(c, 'restore-pending', 'pending.json')).writeAsStringSync(jsonEncode({'items': ['logs', '../x']}));
    final out3 = applyPendingRestore(c);
    r.expect(out3 != null && !out3.ok && Directory(p.join(c, 'logs')).existsSync() == false, 'bad marker: refused');

    // nothing pending: nothing happens
    r.expect(applyPendingRestore(c) == null, 'nothing pending: returns null');
    r.expect(applyPendingRestore(p.join(tmp.path, 'no-such-folder')) == null, 'no data folder: returns null');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

// ─────────────────────────── relink ───────────────────────────

Future<List<String>> checkRelink() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bkr_');
  try {
    void put(String path, int size, int seed) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(_bytes(size, seed));
    }

    final root = p.join(tmp.path, 'new');
    put(p.join(root, 'Rock', 'Album X', '01 One.flac'), 1000, 1);
    put(p.join(root, 'Rock', 'Album X', '02 Two.MP3'), 2000, 2);
    put(p.join(root, 'Jazz', 'Best Of', '03 Same.flac'), 3000, 3);
    put(p.join(root, 'Jazz', 'Other', '03 Same.flac'), 3000, 4);
    put(p.join(root, 'Misc', '04 Twin.flac'), 4000, 5);
    put(p.join(root, 'Misc2', '04 Twin.flac'), 4000, 6);
    put(p.join(root, 'Misc', '05 Size.flac'), 5001, 7);
    put(p.join(root, '.hidden', '06 Hid.flac'), 6000, 8);
    put(p.join(root, 'Misc', 'cover.jpg'), 10, 9);

    String old(String folder, String file) => p.join(tmp.path, 'old', folder, file);
    final missing = [
      KnownFile(old('Album X', '01 One.flac'), 1000), // moves
      KnownFile(old('Album X', '02 two.mp3'), 2000), // other case of the same name
      KnownFile(old('Best Of', '03 Same.flac'), 3000), // two candidates: the folder name decides
      KnownFile(old('Elsewhere', '04 Twin.flac'), 4000), // two candidates, nothing decides
      KnownFile(old('Misc', '05 Size.flac'), 5000), // size differs: a different file
      KnownFile(old('Gone', '07 Lost.flac'), 7000), // not there
      KnownFile(old('Hidden', '06 Hid.flac'), 6000), // only in a hidden folder
    ];
    final plan = await planRelink(missing, root, _audio);
    String? target(String old) {
      for (final m in plan.matches) {
        if (m.oldPath == old) return m.newPath;
      }
      return null;
    }

    r.expect(plan.scanned == 7, 'relink: looked at the 7 audio files outside hidden folders (${plan.scanned})');
    r.expect(target(old('Album X', '01 One.flac')) == p.join(root, 'Rock', 'Album X', '01 One.flac'), 'relink: plain move');
    r.expect(target(old('Album X', '02 two.mp3')) == p.join(root, 'Rock', 'Album X', '02 Two.MP3'), 'relink: name case does not matter');
    r.expect(target(old('Best Of', '03 Same.flac')) == p.join(root, 'Jazz', 'Best Of', '03 Same.flac'), 'relink: the folder name settles two candidates');
    r.expect(plan.ambiguous.contains(old('Elsewhere', '04 Twin.flac')) && target(old('Elsewhere', '04 Twin.flac')) == null, 'relink: two identical candidates are left alone (never guess)');
    r.expect(plan.notFound.contains(old('Misc', '05 Size.flac')) && plan.notFound.contains(old('Gone', '07 Lost.flac')) && plan.notFound.contains(old('Hidden', '06 Hid.flac')), 'relink: different size, absent and hidden are not found (${plan.notFound})');
    r.expect(plan.matches.length == 3, 'relink: three matches (${plan.matches.length})');
    final one = plan.matches.firstWhere((m) => m.oldPath.endsWith('01 One.flac'));
    r.expect(one.mtimeMs == File(one.newPath).lastModifiedSync().millisecondsSinceEpoch && one.size == 1000, 'relink: new modification time and size reported');

    // one new file cannot serve two missing ones
    final twice = await planRelink([KnownFile(old('x', '01 One.flac'), 1000), KnownFile(old('y', '01 One.flac'), 1000)], root, _audio);
    r.expect(twice.matches.length == 1 && twice.ambiguous.length + twice.notFound.length == 1, 'relink: a file is given to one analysis only');

    // missing detection
    final here = p.join(tmp.path, 'here.flac')..let((f) => File(f).writeAsStringSync('x'));
    final gone = p.join(tmp.path, 'gone.flac');
    final m = findMissing([KnownFile(here, 1), KnownFile(gone, 1)]);
    r.expect(m.length == 1 && m.single.path == gone, 'findMissing: only the absent one');
    // cancelling
    try {
      await planRelink(missing, root, _audio, cancelled: () => true);
      r.expect(false, 'relink cancel: should stop');
    } on BackupCancelled {
      // expected
    }

    // in a background isolate
    final h = startRelinkPlan(RelinkRequest(missing: missing, root: root, extensions: _audio));
    final viaIsolate = await h.result;
    r.expect(viaIsolate.matches.length == 3 && viaIsolate.scanned == 7, 'relink: same answer from an isolate');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

// ─────────────────────────── names ───────────────────────────

List<String> checkNames() {
  final r = _Report();
  for (final ok in ['data/prefs.json', 'music/a-1b2c/Artist/01 Song.flac', 'music/日本語/🎵 #1 %41.mp3', 'dir/']) {
    try {
      checkEntryName(ok);
    } on BackupException {
      r.expect(false, 'accepted name refused: $ok');
    }
  }
  for (final bad in ['', '/x', '../x', 'a/../x', 'a/./x', 'a//x', 'a\\x', 'C:/x', 'a/b:stream', 'x\x00y', '..', '.', 'a/..']) {
    try {
      checkEntryName(bad);
      r.expect(false, 'unsafe name accepted: ${jsonEncode(bad)}');
    } on BackupException {
      // expected
    }
  }
  final root = p.join(Directory.systemTemp.path, 'danon_root');
  r.expect(safeJoin(root, 'a/b.txt') == p.join(root, 'a', 'b.txt'), 'safeJoin builds the path');
  try {
    safeJoin(root, 'a/../../b.txt');
    r.expect(false, 'safeJoin leaves the root');
  } on BackupException {
    // expected
  }
  r.expect(zipSegment('a:b*c?d"e<f>g|h/i\\j') == 'a_b_c_d_e_f_g_h_i_j', 'zipSegment cleans a name');
  r.expect(zipSegment('') == '_', 'zipSegment never returns nothing');
  r.expect(archiveFolderName(p.join('x', 'Music')).startsWith('Music-') && archiveFolderName(p.join('x', 'Music')) != archiveFolderName(p.join('y', 'Music')), 'two folders with one name get different archive names');
  r.expect(stampOf(DateTime(2026, 1, 2, 3, 4, 5)) == '20260102-030405' && dayOf(DateTime(2026, 1, 2)) == '2026-01-02', 'date stamps');
  final m = BackupManifest(
    createdAtMs: 5,
    appVersion: '3.1.1',
    withMusic: true,
    withPlugins: false,
    analyses: 7,
    folders: const [ManifestFolder(name: 'a-1234', orig: r'D:\Music')],
    files: const [ManifestFile(path: r'D:\Music\x.flac', name: 'music/a-1234/x.flac', size: 9, mtimeMs: 3)],
  );
  final back = BackupManifest.decode(m.encode());
  r.expect(back.analyses == 7 && back.files.single.path == r'D:\Music\x.flac' && back.folders.single.orig == r'D:\Music' && back.musicBytes == 9 && back.withMusic, 'manifest round trip');
  return r.errors;
}

// ─────────────────────────── background jobs ───────────────────────────

Future<List<String>> checkJobs() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_bkj_');
  try {
    final a = _Fixture(p.join(tmp.path, 'a'));
    await a.build();

    // a backup and a restore through isolates, with progress
    final zip = p.join(tmp.path, 'job.zip');
    final steps = <BackupStep>[];
    final h = startBackup(_options(a, zip, music: true));
    final sub = h.progress.listen(steps.add);
    final res = await h.result;
    await sub.cancel();
    r.expect(res.musicFiles == 6 && File(zip).existsSync(), 'job: backup done');
    r.expect(steps.isNotEmpty && steps.any((s) => s.phase == 'Copying music' && s.total > 0 && s.done <= s.total), 'job: progress was reported (${steps.length} steps)');

    final b = p.join(tmp.path, 'b');
    final h2 = startRestore(RestoreOptions(zipPath: zip, supportDir: b, musicDestination: p.join(tmp.path, 'bm')));
    final rr = await h2.result;
    r.expect(rr.musicFiles == 6 && readPendingRestore(b) != null, 'job: restore staged');

    // errors keep their kind
    final bad = startRestore(RestoreOptions(zipPath: p.join(tmp.path, 'junk'), supportDir: b));
    try {
      await bad.result;
      r.expect(false, 'job: a bad file should fail');
    } on BackupException {
      // expected: a problem to tell the person, not a crash
    } on Object catch (e) {
      r.expect(false, 'job: wrong error kind ${e.runtimeType}');
    }

    // cancelling: either it was stopped (and nothing is left) or it had already finished
    final big = _Fixture(p.join(tmp.path, 'big'));
    await big.build();
    for (var i = 0; i < 60; i++) {
      File(p.join(big.music, 'Many', 'track $i.mp3'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(_bytes(200 * 1024, 100 + i));
    }
    final out = p.join(tmp.path, 'cancelled.zip');
    final hc = startBackup(_options(big, out, music: true));
    var first = true;
    hc.progress.listen((s) {
      if (first && s.phase == 'Copying music') {
        first = false;
        hc.cancel();
      }
    });
    try {
      await hc.result;
      r.expect(File(out).existsSync() && !File('$out.part').existsSync(), 'job cancel: finished before the cancel, and the file is whole');
    } on BackupCancelled {
      r.expect(!File(out).existsSync() && !File('$out.part').existsSync(), 'job cancel: nothing left behind');
    }
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}
