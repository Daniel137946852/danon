// Danon: audio quality analysis of the local library, in the background.
//
// Watches the local library; every file without a fresh result (never analysed, changed
// since, or analysed by an older version of the analysis) goes in a queue and is
// analysed by [analyzeInIsolate], a few at a time. Results are kept by [QualityStore].
// The interface listens to this object: badges, the detail dialog, the Lab page.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../backup/relink.dart';
import '../log.dart';
import '../music/local/local_source.dart';
import '../power_saving.dart';
import '../settings_file.dart';
import '../state.dart';
import 'analysis.dart';
import 'store.dart';
import 'verdict.dart';
import 'worker.dart';

/// Counts for the Lab page.
class QualitySummary {
  const QualitySummary({
    required this.total,
    required this.analysed,
    required this.authentic,
    required this.lossy,
    required this.fake,
    required this.unsure,
    required this.failed,
    required this.waiting,
  });

  /// Tracks of the local library.
  final int total;

  /// Tracks with a verdict.
  final int analysed;
  final int authentic;
  final int lossy;
  final int fake;

  /// Analysed but inconclusive (too short or too quiet).
  final int unsure;
  final int failed;

  /// Not analysed yet (queued, running or waiting for a turn).
  final int waiting;
}

class QualityService extends ChangeNotifier {
  QualityService._();
  static final instance = QualityService._();

  /// Analyse the library in the background (can be turned off).
  bool enabled = true;

  /// FORK CHANGE: whether analyses run now: [enabled], and power saving mode off (it lets what
  /// is under way finish and starts nothing new).
  bool get active => enabled && !PowerSaving.on;

  AppState? _app;
  QualityStore? _store;
  Map<String, QualityRecord> _records = {};
  Map<String, LocalEntry> _entries = const {};
  List<LocalEntry>? _lastEntries;

  final _queue = Queue<String>();
  final _queued = <String>{};
  final _running = <String>{};
  int _workers = 0;
  Timer? _saveTimer;
  Timer? _notifyTimer;
  bool _started = false;

  /// Jobs finished and total jobs since the queue was last empty (for a progress bar).
  int _doneRun = 0;
  int _totalRun = 0;
  int get progressDone => _doneRun;
  int get progressTotal => _totalRun;

  /// A line about something the user should know (an index restored from its backup).
  String? issue;

  /// Grows at every change, so lists can tell when to recompute.
  int version = 0;

  @override
  void notifyListeners() {
    version++;
    super.notifyListeners();
  }

  int get concurrency =>
      math.max(1, math.min(3, Platform.numberOfProcessors ~/ 4));

  bool get busy => _queue.isNotEmpty || _running.isNotEmpty;

  /// Tracks of the local library, for the Lab page.
  Iterable<LocalEntry> get libraryEntries => _entries.values;

  QualityRecord? recordOf(String path) => _records[path];
  bool isWaiting(String path) => _queued.contains(path) || _running.contains(path);

  String get _dir => '${AppState.supportDir()}${Platform.pathSeparator}quality';
  File get _settingsFile => File('$_dir${Platform.pathSeparator}settings.json');

  /// Loads the saved results and the setting, then follows the library of [app].
  Future<void> attach(AppState app) async {
    if (_started) return;
    _started = true;
    _app = app;
    try {
      final j = jsonDecode(await _settingsFile.readAsString());
      if (j is Map && j['enabled'] is bool) enabled = j['enabled'] as bool;
    } on Object {
      // First run, or an unreadable settings file: the default stays.
    }
    final store = _store = QualityStore(_dir);
    try {
      final loaded = await store.load();
      // A copy: the loaded map can be a const empty one.
      _records = Map.of(loaded.records);
      if (loaded.fromBackup) {
        issue = 'The quality index could not be read; the backup was used.';
        AppLog.write('W', 'quality: index restored from backup (${loaded.setAside})');
      } else if (loaded.setAside != null) {
        issue = 'The quality index could not be read; it was set aside and analysis restarts.';
        AppLog.write('W', 'quality: index set aside as ${loaded.setAside}');
      }
    } on Object catch (e) {
      AppLog.write('W', 'quality: could not load the index: $e');
    }
    unawaited(_cleanTempFiles());
    app.addListener(_onApp);
    PowerSaving.instance.addListener(_onPowerSaving);
    _onApp();
    notifyListeners();
  }

  /// Power saving mode turned off: what waited is analysed now.
  void _onPowerSaving() {
    if (!PowerSaving.on && enabled) _enqueueMissing();
    notifyListeners();
  }

  /// Temp folders (with a decoded WAV) left by an interrupted analysis. A temp folder can
  /// hold thousands of entries: read without holding up the start.
  Future<void> _cleanTempFiles() async {
    try {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 2));
      await for (final f in Directory.systemTemp.list(followLinks: false)) {
        final name = f.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (f is Directory &&
            name.startsWith('danon_q_') &&
            (await f.stat()).modified.isBefore(cutoff)) {
          await f.delete(recursive: true);
        }
      }
    } on Object {
      // Not important.
    }
  }

  void _onApp() {
    final entries = _app?.local?.entries;
    if (entries == null || identical(entries, _lastEntries)) return;
    _lastEntries = entries;
    _entries = {for (final e in entries) e.path: e};
    if (enabled) _enqueueMissing();
    _scheduleNotify();
  }

  bool _fresh(QualityRecord? r, LocalEntry e, {bool retryFailed = false}) {
    if (r == null) return false;
    if (r.size != e.size || r.modifiedMs != e.modified.millisecondsSinceEpoch) {
      return false;
    }
    if (r.status == QualityStatus.error) {
      // FORK CHANGE: AIFF and APE files were refused before their headers could be read, and
      // 8-bit WAVs before 3.2.7 ("Decoded audio is not readable: WAV depth 8 is not
      // supported"). They are tried again once: a new failure has another message.
      if (r.error == 'Unrecognized format' && _newlyKnown.hasMatch(r.path)) return false;
      if (r.error?.startsWith('Decoded audio is not readable: WAV depth ') ?? false) return false;
      // Long PCM WAVs were refused as too long before 3.2.7 (that message is not used any more).
      if (r.error == 'Track too long or too high-resolution to analyze (not enough memory).') {
        return false;
      }
      return !retryFailed;
    }
    // FORK CHANGE: before 3.2.7 a WAV compressed with loss (μ-law, A-law...) was judged as
    // lossless. Such a result is measured again once (it is refused now).
    if (r.info?.codec?.startsWith('WAV (format') ?? false) return false;
    return r.analysis?.version == qualityAnalysisVersion;
  }

  static final _newlyKnown = RegExp(r'\.(aif|aiff|aifc|ape)$', caseSensitive: false);

  void _enqueueMissing({bool retryFailed = false}) {
    for (final e in _entries.values) {
      if (_fresh(_records[e.path], e, retryFailed: retryFailed)) continue;
      _enqueue(e.path);
    }
    _pump();
  }

  void _enqueue(String path) {
    if (_queued.contains(path) || _running.contains(path)) return;
    _queue.add(path);
    _queued.add(path);
    _totalRun++;
  }

  void _pump() {
    if (!active) return;
    while (_workers < concurrency && _queue.isNotEmpty) {
      _workers++;
      unawaited(_work());
    }
  }

  Future<void> _work() async {
    try {
      while (active && _queue.isNotEmpty) {
        final path = _queue.removeFirst();
        _queued.remove(path);
        _running.add(path);
        _scheduleNotify();
        try {
          await _analyse(path);
        } finally {
          _running.remove(path);
          _doneRun++;
        }
        _scheduleSave();
        _scheduleNotify();
      }
    } finally {
      _workers--;
      if (_queue.isEmpty && _running.isEmpty) {
        // The last results of a run are written at once.
        if (_doneRun > 0) unawaited(flush());
        _doneRun = 0;
        _totalRun = 0;
        _scheduleNotify();
      }
    }
  }

  Future<void> _analyse(String path) async {
    final entry = _entries[path];
    if (entry == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    QualityRecord rec;
    try {
      final out = await analyzeInIsolate(path);
      final info = TrackInfo.fromJson(out.info);
      final analysis = QualityAnalysis.fromJson(out.analysis);
      rec = QualityRecord(
        path: path,
        size: entry.size,
        modifiedMs: entry.modified.millisecondsSinceEpoch,
        status: QualityStatus.done,
        info: info,
        analysis: analysis,
        analyzedAtMs: now,
      );
      await _store?.saveSpectro(
        path,
        SpectroData(
          frames: out.spectroFrames,
          rows: out.spectroRows,
          data: out.spectro,
          avg: out.avg,
          dbMin: analysis.dbMin,
          dbMax: analysis.dbMax,
          sampleRate: analysis.sampleRate,
        ),
      );
    } on AnalysisException catch (e) {
      rec = _failure(path, entry, e.message, e.decode, now);
    } on Object catch (e) {
      AppLog.write('W', 'quality: $path: $e');
      rec = _failure(path, entry, 'Unexpected error: $e', false, now);
    }
    // FORK CHANGE: a file that fails now leaves no picture of an earlier analysis behind.
    if (rec.status == QualityStatus.error) await _store?.deleteSpectro(path);
    _records[path] = rec;
  }

  QualityRecord _failure(
    String path,
    LocalEntry entry,
    String message,
    bool decode,
    int now,
  ) => QualityRecord(
    path: path,
    size: entry.size,
    modifiedMs: entry.modified.millisecondsSinceEpoch,
    status: QualityStatus.error,
    error: message,
    decodeError: decode,
    analyzedAtMs: now,
  );

  // ───────── saving and notifying ─────────

  void _scheduleSave() {
    _saveTimer ??= Timer(QualityStore.saveDelay(_records.length), () {
      _saveTimer = null;
      unawaited(flush());
    });
  }

  /// Writes the results now (also called when the app exits).
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final store = _store;
    if (store == null) return;
    try {
      await store.save(_records.values);
    } on Object catch (e) {
      AppLog.write('W', 'quality: could not save the index: $e');
    }
  }

  void _scheduleNotify() {
    _notifyTimer ??= Timer(const Duration(milliseconds: 300), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  // ───────── what the interface asks ─────────

  QualitySummary summary() {
    var analysed = 0, authentic = 0, lossy = 0, fake = 0, unsure = 0, failed = 0;
    var waiting = 0;
    for (final e in _entries.values) {
      final r = _records[e.path];
      if (r == null || !_fresh(r, e, retryFailed: false)) {
        waiting++;
        continue;
      }
      if (r.status == QualityStatus.error) {
        failed++;
        continue;
      }
      analysed++;
      switch (r.verdict?.category) {
        case VerdictCategory.authentic:
          authentic++;
        case VerdictCategory.lossy:
          lossy++;
        case VerdictCategory.fake:
          fake++;
        default:
          unsure++;
      }
    }
    return QualitySummary(
      total: _entries.length,
      analysed: analysed,
      authentic: authentic,
      lossy: lossy,
      fake: fake,
      unsure: unsure,
      failed: failed,
      waiting: waiting,
    );
  }

  /// The spectrogram of an analysed file, or null.
  Future<SpectroData?> spectroOf(String path) =>
      _store?.loadSpectro(path) ?? Future.value(null);

  Future<void> setEnabled(bool on) async {
    enabled = on;
    try {
      writeWhole(_settingsFile.path, jsonEncode({'enabled': on}));
    } on Object catch (e) {
      AppLog.write('W', 'quality: could not save the setting: $e');
    }
    if (on) {
      _enqueueMissing();
    }
    notifyListeners();
  }

  /// Analyses these files again (after the user asks).
  void analyzeAgain(Iterable<String> paths) {
    // FORK CHANGE: not in power saving mode, where the old result would go and no new one come
    // (the buttons say why).
    if (PowerSaving.on) return;
    for (final p in paths) {
      if (_entries.containsKey(p)) {
        _records.remove(p);
        _enqueue(p);
      }
    }
    _pump();
    notifyListeners();
  }

  /// Analyses the files that failed again.
  void retryFailed() {
    if (PowerSaving.on) return; // FORK CHANGE: waits for power saving mode to be off
    _enqueueMissing(retryFailed: true);
    notifyListeners();
  }

  /// The analysed files that are not at their path any more. Checked in the background:
  /// a disconnected network drive can make a file check slow.
  Future<List<KnownFile>> missingFiles() => findMissingInBackground([
    for (final r in _records.values) KnownFile(r.path, r.size),
  ]);

  /// Moves analyses to the new places of their files (see backup/relink.dart), so nothing
  /// is measured again. Do this before the new folder is scanned. Returns how many moved.
  Future<int> relink(List<RelinkMatch> matches) async {
    var moved = 0;
    for (final m in matches) {
      final rec = _records.remove(m.oldPath);
      if (rec == null) continue;
      if (_queued.remove(m.oldPath)) _queue.remove(m.oldPath);
      if (_records.containsKey(m.newPath)) {
        // Already analysed at its new place: that one stays.
        await _store?.deleteSpectro(m.oldPath);
        continue;
      }
      _records[m.newPath] = QualityRecord(
        path: m.newPath,
        size: rec.size,
        modifiedMs: m.mtimeMs,
        status: rec.status,
        info: rec.info,
        analysis: rec.analysis,
        error: rec.error,
        decodeError: rec.decodeError,
        analyzedAtMs: rec.analyzedAtMs,
      );
      await _store?.moveSpectro(m.oldPath, m.newPath);
      moved++;
    }
    await flush();
    notifyListeners();
    return moved;
  }

  /// Drops the analyses of files that are gone for good.
  Future<int> forget(Iterable<String> paths) async {
    var n = 0;
    for (final path in paths) {
      if (_records.remove(path) != null) {
        n++;
        await _store?.deleteSpectro(path);
      }
    }
    await flush();
    notifyListeners();
    return n;
  }

  /// Analyses the whole library again.
  Future<void> analyzeEverything() async {
    // FORK CHANGE: not in power saving mode (every result would go and none come back).
    if (PowerSaving.on) return;
    _records = {};
    await _store?.clearSpectrograms();
    _enqueueMissing();
    notifyListeners();
  }
}
