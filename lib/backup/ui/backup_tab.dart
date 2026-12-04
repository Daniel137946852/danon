// Danon: backup, restore and relink of the library, the "Backup" tab of Settings.
//
// Three blocks: make a backup, restore one, and find the files that were moved (their
// analyses, likes and places in playlists follow them).

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show AppExitType;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../l10n/danon.dart';
import '../../local_lists/store.dart';
import '../../music/local/local_source.dart' show audioTypes;
import '../../quality/service.dart';
import '../../quality/ui/quality_visuals.dart';
import '../../quality/verdict.dart';
import '../../state.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../../version.dart';
import '../common.dart';
import '../create.dart';
import '../jobs.dart';
import '../relink.dart';
import '../restore.dart';

XTypeGroup get _zipGroup => XTypeGroup(label: tr('Danon backup'), extensions: const ['zip']);

String _size(num bytes) {
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return trNumber('${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}');
}

String _when(int ms) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

// The background work lives in top-level functions on purpose: a closure given to
// Isolate.run inside a State method can drag the whole State (and its widgets) along when
// another closure of that method uses `this`, which fails ("object is unsendable").
Future<List<String>> _foldersNotFound(List<String> folders) =>
    Isolate.run(() => _filterNotFound(folders));

List<String> _filterNotFound(List<String> folders) => [
  for (final f in folders)
    if (!Directory(f).existsSync()) f,
];

/// Files that have an analysis, a like or a place in a playlist, and are gone.
Future<List<KnownFile>> _findMissing(Map<String, int> listed) async {
  final analysed = await QualityService.instance.missingFiles();
  final seen = {for (final k in analysed) k.path};
  return [
    ...analysed,
    ...await findMissingInBackground([
      for (final MapEntry(:key, :value) in listed.entries)
        if (!seen.contains(key)) KnownFile(key, value),
    ]),
  ];
}

Future<BackupInfo> _inspect(String path) => Isolate.run(() => inspectBackup(path));

Future<int> _sizeOf(List<String> paths) =>
    Isolate.run(() => sizeOfDirs([for (final d in paths) Directory(d)]));

Future<int> _deletePreviousIn(String support) =>
    Isolate.run(() => deletePreviousData(support));

class BackupTab extends StatefulWidget {
  const BackupTab({super.key});

  @override
  State<BackupTab> createState() => _BackupTabState();
}

class _BackupTabState extends State<BackupTab> {
  bool _withMusic = false;
  bool _withPlugins = false;

  // A running job.
  JobHandle<Object>? _job;
  StreamSubscription<BackupStep>? _sub;
  String _jobTitle = '';
  BackupStep? _step;
  Timer? _tick;

  // What the person was last told.
  String? _note;
  bool _noteBad = false;

  // Restores.
  PendingRestore? _pending;
  RestoreOutcome? _last;
  int _previousCount = 0;
  int _previousBytes = 0;

  // Moved files.
  List<KnownFile>? _missing;
  List<String> _missingFolders = const [];
  bool _checking = false;

  String get _support => AppState.supportDir();

  @override
  void initState() {
    super.initState();
    _refreshRestoreState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_checkMissing());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _say(String text, {bool bad = false}) {
    if (!mounted) return;
    setState(() {
      _note = text;
      _noteBad = bad;
    });
  }

  void _refreshRestoreState() {
    _pending = readPendingRestore(_support);
    _last = readLastRestore(_support);
    final dirs = previousDataDirs(_support);
    _previousCount = dirs.length;
    if (dirs.isEmpty) {
      _previousBytes = 0;
    } else {
      unawaited(
        _sizeOf([for (final d in dirs) d.path]).then((b) {
          if (mounted) setState(() => _previousBytes = b);
        }),
      );
    }
  }

  Future<void> _checkMissing() async {
    if (_checking) return;
    setState(() => _checking = true);
    final folders = List<String>.of(context.appRead.musicFolders);
    try {
      final missing = await _findMissing(context.appRead.localLists.knownFiles());
      final gone = await _foldersNotFound(folders);
      if (!mounted) return;
      setState(() {
        _missing = missing;
        _missingFolders = gone;
      });
    } on Object {
      // Not important: the block just says nothing.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// Runs [job] with its progress shown; returns its result, or null after telling the
  /// person what went wrong.
  Future<T?> _run<T extends Object>(String title, JobHandle<T> job) async {
    setState(() {
      _job = job;
      _jobTitle = title;
      _step = null;
      _note = null;
    });
    _sub = job.progress.listen((s) {
      _step = s;
      _tick ??= Timer(const Duration(milliseconds: 120), () {
        _tick = null;
        if (mounted) setState(() {});
      });
    });
    try {
      return await job.result;
    } on BackupCancelled {
      _say(tr('Cancelled.'));
    } on BackupException catch (e) {
      _say(trMessage(e.message), bad: true);
    } on Object catch (e) {
      _say(tr('Something went wrong: {0}', [e]), bad: true);
    } finally {
      unawaited(_sub?.cancel());
      _sub = null;
      if (mounted) {
        setState(() {
          _job = null;
          _step = null;
        });
      }
    }
    return null;
  }

  /// One line per plugin of a backup: what it asks to reach and to start.
  static String _pluginList(List<BackupPlugin> plugins) {
    String some(List<String> what, String any) => what.contains('*')
        ? any
        : what.length > 4
        ? tr('{0} and {1} more', [what.take(4).join(', '), what.length - 4])
        : what.join(', ');
    return [
      for (final x in plugins.take(8))
        '• ${x.name}: ${[
          if (x.programs.isNotEmpty)
            tr('asks to start {0}', [some(x.programs, tr('any program'))]),
          if (x.network.isNotEmpty) tr('connects to {0}', [some(x.network, tr('any site'))]),
          if (x.programs.isEmpty && x.network.isEmpty) tr('no network, no programs'),
        ].join('; ')}',
      if (plugins.length > 8) tr('• and {0} more', [plugins.length - 8]),
    ].join('\n');
  }

  Future<bool> _confirm({
    required String title,
    required String text,
    required String ok,
    String? cancel,
    bool danger = false,
  }) {
    final done = Completer<bool>();
    showDialogCard(
      context,
      title: title,
      width: 540,
      onClose: () {
        if (!done.isCompleted) done.complete(false);
      },
      body: (close) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: tx(text, 14, w: w500, c: P.muted, lines: null, h: 1.5),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Btn(label: cancel ?? tr('Cancel'), onTap: close),
              const SizedBox(width: 10),
              Btn(
                label: ok,
                kind: danger ? BtnKind.danger : BtnKind.primary,
                onTap: () {
                  if (!done.isCompleted) done.complete(true);
                  close();
                },
              ),
            ],
          ),
        ],
      ),
    );
    return done.future;
  }

  // ───────── making a backup ─────────

  Future<void> _backup() async {
    final app = context.appRead;
    final where = await getSaveLocation(
      acceptedTypeGroups: [_zipGroup],
      suggestedName: 'Danon-backup-${dayOf(DateTime.now())}.zip',
      confirmButtonText: tr('Save backup'),
    );
    if (where == null || !mounted) return;
    var out = where.path;
    if (!out.toLowerCase().endsWith('.zip')) out = '$out.zip';
    // What the app keeps in memory for a few seconds goes to disk first.
    await QualityService.instance.flush();
    final res = await _run(
      tr('Making the backup'),
      startBackup(
        BackupOptions(
          supportDir: _support,
          outPath: out,
          musicFolders: List.of(app.musicFolders),
          audioExtensions: audioTypes.keys.toList(),
          withMusic: _withMusic,
          withPlugins: _withPlugins,
          appVersion: appVersion,
        ),
      ),
    );
    if (res == null) return;
    final r = res;
    final parts = [
      tr('Backup saved ({0}): {1}', [_size(r.bytes), r.path]),
      if (r.musicFiles > 0)
        trN(r.musicFiles, '{0} music file included.', '{0} music files included.'),
      if (r.missingFolders.isNotEmpty)
        tr('Not found, so left out: {0}.', [r.missingFolders.join(', ')]),
    ];
    _say(parts.join(' '));
  }

  // ───────── restoring ─────────

  Future<void> _restore() async {
    final file = await openFile(
      acceptedTypeGroups: [_zipGroup],
      confirmButtonText: tr('Open backup'),
    );
    if (file == null || !mounted) return;
    final path = file.path;
    final BackupInfo info;
    try {
      info = await _inspect(path);
    } on BackupException catch (e) {
      _say(trMessage(e.message), bad: true);
      return;
    }
    if (!mounted) return;
    final m = info.manifest;
    final has = [
      if (info.items.contains('prefs.json')) tr('settings'),
      if (info.items.contains('quality'))
        trN(m.analyses, '{0} analysis', '{0} analyses'),
      if (info.items.contains('search_history.json')) tr('search history'),
      if (info.items.contains(localListsFileName)) tr('likes and playlists'),
      if (info.items.contains('plugins')) tr('plugins'),
      if (info.items.contains('plugin-data')) tr('plugin data'),
      if (m.files.isNotEmpty)
        trN(m.files.length, 'music ({0} file, {1})', 'music ({0} files, {1})', [
          _size(m.musicBytes),
        ]),
    ];
    final ok = await _confirm(
      title: tr('Restore this backup?'),
      text: [
        m.appVersion.isEmpty
            ? tr('Made on {0}.', [_when(m.createdAtMs)])
            : tr('Made on {0} with Danon {1}.', [_when(m.createdAtMs), m.appVersion]),
        tr('It contains: {0}.', [has.join(', ')]),
        '',
        tr(
          'The restore is finished the next time Danon starts. What it contains then replaces '
          'what you have now, which is kept in a "before-restore" folder in case you want it back.',
        ),
      ].join('\n'),
      ok: tr('Continue'),
    );
    if (!ok || !mounted) return;
    // Plugins are programs: they come only with a yes of their own.
    var withPlugins = false;
    if (info.plugins.isNotEmpty) {
      withPlugins = await _confirm(
        title: tr('Restore its plugins too?'),
        text: [
          tr(
            'Plugins are programs made by other people, and they run as soon as Danon starts. '
            'Say yes only if this backup is yours, or if you trust whoever made it.',
          ),
          _pluginList(info.plugins),
          tr(
            'They replace the plugins you have now. The right to start programs and to update by '
            'themselves stays off until you turn it on again in Settings → Plugins.',
          ),
        ].join('\n\n'),
        ok: tr('Restore plugins'),
        cancel: tr('Leave them out'),
      );
      if (!mounted) return;
    }
    String? dest;
    if (m.files.isNotEmpty) {
      dest = await getDirectoryPath(confirmButtonText: tr('Put the music here'));
      if (dest == null || !mounted) return;
    }
    final res = await _run(
      tr('Restoring'),
      startRestore(
        RestoreOptions(
          zipPath: path,
          supportDir: _support,
          musicDestination: dest,
          withPlugins: withPlugins,
        ),
      ),
    );
    if (res == null) return;
    final r = res;
    setState(_refreshRestoreState);
    _say(
      [
        tr('Ready.'),
        if (r.musicFiles > 0 && r.musicReused > 0)
          trN(
            r.musicFiles,
            '{0} music file put in place ({1} already there).',
            '{0} music files put in place ({1} already there).',
            [r.musicReused],
          )
        else if (r.musicFiles > 0)
          trN(
            r.musicFiles,
            '{0} music file put in place.',
            '{0} music files put in place.',
          ),
        tr('Quit Danon and open it again to finish.'),
      ].join(' '),
    );
  }

  void _cancelRestore() {
    cancelPendingRestore(_support);
    setState(_refreshRestoreState);
    _say(tr('The waiting restore was cancelled. Nothing was changed.'));
  }

  void _quit() {
    unawaited(ServicesBinding.instance.exitApplication(AppExitType.cancelable));
  }

  Future<void> _deletePrevious() async {
    final ok = await _confirm(
      title: tr('Delete the kept data?'),
      text: tr(
        'This deletes the data that earlier restores replaced ({0}). It cannot be recovered.',
        [_size(_previousBytes)],
      ),
      ok: tr('Delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final n = await _deletePreviousIn(_support);
    if (!mounted) return;
    setState(_refreshRestoreState);
    _say(trN(n, 'Deleted {0} folder of old data.', 'Deleted {0} folders of old data.'));
  }

  // ───────── moved files ─────────

  Future<void> _relink() async {
    final missing = _missing;
    if (missing == null || missing.isEmpty) return;
    final app = context.appRead;
    final dir = await getDirectoryPath(confirmButtonText: tr('Look here'));
    if (dir == null || !mounted) return;
    final plan = await _run(
      tr('Looking for your files'),
      startRelinkPlan(
        RelinkRequest(
          missing: missing,
          root: dir,
          extensions: audioTypes.keys.toList(),
        ),
      ),
    );
    if (plan == null || !mounted) return;
    final found = plan;
    if (found.matches.isEmpty) {
      _say(
        trN(
          found.scanned,
          'No file of that folder matches a missing track ({0} audio file looked at). '
          'A file is recognised by its name and size.',
          'No file of that folder matches a missing track ({0} audio files looked at). '
          'A file is recognised by its name and size.',
        ),
      );
      return;
    }
    // The analyses and lists move first, so the scan that follows finds them up to date.
    await QualityService.instance.relink(found.matches);
    try {
      app.localLists.relink({for (final m in found.matches) m.oldPath: m.newPath});
    } on ListsException catch (e) {
      _say(trMessage(e.message), bad: true);
      return;
    }
    app.reloadLocalLists();
    final root = p.normalize(dir);
    final covered = app.musicFolders.any((f) => f == root || p.isWithin(f, root));
    if (covered) {
      await app.loadLibrary();
    } else {
      await app.addMusicFolder(root);
    }
    if (!mounted) return;
    final rest = found.ambiguous.length;
    _say(
      [
        trN(
          found.matches.length,
          '{0} track found again; analyses, likes and playlists follow.',
          '{0} tracks found again; analyses, likes and playlists follow.',
        ),
        if (!covered) tr('The folder was added to your music.'),
        if (rest > 0)
          trN(
            rest,
            '{0} file skipped: several files fit and Danon does not guess.',
            '{0} files skipped: several files fit and Danon does not guess.',
          ),
      ].join(' '),
    );
    unawaited(_checkMissing());
  }

  Future<void> _forget() async {
    final missing = _missing;
    if (missing == null || missing.isEmpty) return;
    final app = context.appRead;
    final ok = await _confirm(
      title: trN(
        missing.length,
        'Forget {0} missing track?',
        'Forget {0} missing tracks?',
      ),
      text: tr(
        'Their analyses are deleted, and they leave your liked songs and playlists. '
        'If the files come back later, they are analysed again.',
      ),
      ok: tr('Forget'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final paths = [for (final k in missing) k.path];
    await QualityService.instance.forget(paths);
    try {
      app.localLists.forget(paths);
    } on ListsException catch (e) {
      _say(trMessage(e.message), bad: true);
      return;
    }
    app.reloadLocalLists();
    if (!mounted) return;
    _say(trN(paths.length, 'Forgot {0} missing track.', 'Forgot {0} missing tracks.'));
    unawaited(_checkMissing());
  }

  // ───────── building ─────────

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    Localizations.maybeLocaleOf(context); // built again when the language changes
    final entries = app.local?.entries ?? const [];
    final libraryBytes = entries.fold<int>(0, (s, e) => s + e.size);
    final busy = _job != null;
    final warn = qualityColor(VerdictLevel.warn);
    final missing = _missing;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1048),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _section(
            tr('Back up your library'),
            Column(
              children: [
                _settingRow(
                  tr('Include my music files'),
                  Toggle(value: _withMusic, onChanged: busy ? (_) {} : (v) => setState(() => _withMusic = v)),
                  hint: entries.isEmpty
                      ? tr('Copies your music folders into the backup, with lyrics and covers.')
                      : trN(
                          entries.length,
                          'Copies your music folders into the backup, with lyrics and covers: '
                          '{0} track, about {1}. '
                          'Off, the backup is small: settings, analyses, likes and playlists.',
                          'Copies your music folders into the backup, with lyrics and covers: '
                          '{0} tracks, about {1}. '
                          'Off, the backup is small: settings, analyses, likes and playlists.',
                          [_size(libraryBytes)],
                        ),
                ),
                Container(height: 1, color: P.line),
                _settingRow(
                  tr('Include plugins and their data'),
                  Toggle(value: _withPlugins, onChanged: busy ? (_) {} : (v) => setState(() => _withPlugins = v)),
                  hint: tr(
                    'Plugins can store sign-in details. Keep the file private if you turn this on.',
                  ),
                ),
                Container(height: 1, color: P.line),
                SizedBox(
                  height: 72,
                  child: Row(
                    children: [
                      Btn(
                        label: tr('Create backup…'),
                        kind: BtnKind.primary,
                        icon: 'download',
                        enabled: !busy,
                        onTap: _backup,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: tx(
                          tr(
                            'Your settings are copied as they are, including an MCP token if you set one.',
                          ),
                          12,
                          w: w500,
                          c: P.faint,
                          lines: null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (busy || _note != null) ...[
            const SizedBox(height: 16),
            _status(warn),
          ],
          const SizedBox(height: 28),
          _section(
            tr('Restore'),
            Column(
              children: [
                if (_pending != null) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              tx(tr('A restore is waiting for Danon to restart'), 15, w: w700),
                              const SizedBox(height: 4),
                              tx(
                                tr(
                                  'From {0}, prepared {1}. '
                                  'It is applied when Danon starts again: use Quit Danon here (closing the window can leave it running in the tray).',
                                  [_pending!.source, _when(_pending!.createdAtMs)],
                                ),
                                12,
                                w: w500,
                                c: P.faint,
                                lines: null,
                                h: 1.4,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Btn(label: tr('Cancel it'), enabled: !busy, onTap: _cancelRestore),
                        const SizedBox(width: 10),
                        Btn(label: tr('Quit Danon'), kind: BtnKind.primary, onTap: _quit),
                      ],
                    ),
                  ),
                  Container(height: 1, color: P.line),
                ],
                SizedBox(
                  height: 72,
                  child: Row(
                    children: [
                      Btn(
                        label: tr('Restore from backup…'),
                        icon: 'folder',
                        enabled: !busy,
                        onTap: _restore,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: tx(
                          tr('The backup is read completely before anything is replaced.'),
                          12,
                          w: w500,
                          c: P.faint,
                          lines: null,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_last != null) ...[
                  Container(height: 1, color: P.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: tx(
                        _last!.ok
                            ? [
                                tr('Last restore: {0}, applied.', [_when(_last!.atMs)]),
                                if (_last!.beforeDir != null)
                                  tr('Your previous data is in {0}.', [_last!.beforeDir]),
                              ].join(' ')
                            : tr('Last restore: {0}, not applied. {1}', [
                                _when(_last!.atMs),
                                trMessage(_last!.error ?? ''),
                              ]),
                        12,
                        w: w500,
                        c: _last!.ok ? P.muted : warn,
                        lines: null,
                        h: 1.4,
                      ),
                    ),
                  ),
                ],
                if (_previousCount > 0) ...[
                  Container(height: 1, color: P.line),
                  SizedBox(
                    height: 72,
                    child: Row(
                      children: [
                        Expanded(
                          child: tx(
                            tr('Data replaced by earlier restores is kept: {0}.', [
                              _size(_previousBytes),
                            ]),
                            13,
                            w: w600,
                            c: P.muted,
                            lines: null,
                          ),
                        ),
                        Btn(label: tr('Delete it'), enabled: !busy, onTap: _deletePrevious),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 28),
          _section(
            tr('Moved or missing files'),
            Column(
              children: [
                _settingRow(
                  missing == null
                      ? (_checking ? tr('Checking…') : tr('Not checked yet'))
                      : missing.isEmpty
                      ? tr('Every file Danon remembers is where it was')
                      : trN(
                          missing.length,
                          '{0} track can no longer be found',
                          '{0} tracks can no longer be found',
                        ),
                  Btn(label: tr('Check again'), enabled: !busy && !_checking, onTap: _checkMissing),
                  hint: tr(
                    'After moving your music to another drive or computer, point Danon at its new place: '
                    'files are recognised by name and size, and their analyses, likes and places in playlists follow them.',
                  ),
                ),
                if (_missingFolders.isNotEmpty) ...[
                  Container(height: 1, color: P.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: tx(
                        tr(
                          'Music folders not found: {0}. '
                          'Remove them from your music folders (Settings → Plugins → Local music) once you have relinked.',
                          [_missingFolders.join(', ')],
                        ),
                        12,
                        w: w500,
                        c: warn,
                        lines: null,
                        h: 1.4,
                      ),
                    ),
                  ),
                ],
                Container(height: 1, color: P.line),
                SizedBox(
                  height: 72,
                  child: Row(
                    children: [
                      Btn(
                        label: tr('Find them in a folder…'),
                        icon: 'folder',
                        enabled: !busy && missing != null && missing.isNotEmpty,
                        onTap: _relink,
                      ),
                      const SizedBox(width: 10),
                      Btn(
                        label: tr('Forget them'),
                        enabled: !busy && missing != null && missing.isNotEmpty,
                        onTap: _forget,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _status(Color warn) {
    final job = _job;
    final s = _step;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      decoration: squircle(24, color: P.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (job != null) ...[
            Row(
              children: [
                Expanded(
                  child: tx(
                    s == null || s.phase.isEmpty ? _jobTitle : tr(s.phase),
                    14,
                    w: w700,
                  ),
                ),
                Btn(label: tr('Cancel'), size: BtnSize.s, onTap: job.cancel),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 4,
              decoration: squircle(2, color: P.raised),
              alignment: Alignment.centerLeft,
              child: s != null && s.total > 0
                  ? FractionallySizedBox(
                      widthFactor: (s.done / s.total).clamp(0.0, 1.0),
                      child: Container(decoration: squircle(2, color: accent)),
                    )
                  : null,
            ),
            if (s != null && s.item.isNotEmpty) ...[
              const SizedBox(height: 8),
              tx(
                s.total > 0
                    ? tr('{0} of {1} · {2}', [_size(s.done), _size(s.total), s.item])
                    : s.item,
                12,
                w: w500,
                c: P.faint,
                tnum: true,
              ),
            ],
          ] else if (_note != null)
            tx(_note!, 13, w: w600, c: _noteBad ? warn : P.muted, lines: null, h: 1.45),
        ],
      ),
    );
  }

  Widget _section(String title, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      tx(title, 20, w: w700, f: F.semi),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: squircle(24, color: P.surface),
        child: child,
      ),
    ],
  );

  Widget _settingRow(String label, Widget right, {String hint = ''}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tx(label, 15, w: w700),
              if (hint.isNotEmpty) ...[
                const SizedBox(height: 4),
                tx(hint, 12, w: w500, c: P.faint, lines: null, h: 1.4),
              ],
            ],
          ),
        ),
        const SizedBox(width: 16),
        right,
      ],
    ),
  );
}
