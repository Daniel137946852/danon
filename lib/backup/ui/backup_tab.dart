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

const _zipGroup = XTypeGroup(label: 'Danon backup', extensions: ['zip']);

String _size(num bytes) {
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}';
}

String _when(int ms) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String _plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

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
      _say('Cancelled.');
    } on BackupException catch (e) {
      _say(e.message, bad: true);
    } on Object catch (e) {
      _say('Something went wrong: $e', bad: true);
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
        : '${what.take(4).join(', ')}${what.length > 4 ? ' and ${what.length - 4} more' : ''}';
    return [
      for (final x in plugins.take(8))
        '• ${x.name}: ${[
          if (x.programs.isNotEmpty) 'asks to start ${some(x.programs, 'any program')}',
          if (x.network.isNotEmpty) 'connects to ${some(x.network, 'any site')}',
          if (x.programs.isEmpty && x.network.isEmpty) 'no network, no programs',
        ].join('; ')}',
      if (plugins.length > 8) '• and ${plugins.length - 8} more',
    ].join('\n');
  }

  Future<bool> _confirm({
    required String title,
    required String text,
    required String ok,
    String cancel = 'Cancel',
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
              Btn(label: cancel, onTap: close),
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
      acceptedTypeGroups: const [_zipGroup],
      suggestedName: 'Danon-backup-${dayOf(DateTime.now())}.zip',
      confirmButtonText: 'Save backup',
    );
    if (where == null || !mounted) return;
    var out = where.path;
    if (!out.toLowerCase().endsWith('.zip')) out = '$out.zip';
    // What the app keeps in memory for a few seconds goes to disk first.
    await QualityService.instance.flush();
    final res = await _run(
      'Making the backup',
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
      'Backup saved (${_size(r.bytes)}): ${r.path}',
      if (r.musicFiles > 0) '${_plural(r.musicFiles, 'music file')} included.',
      if (r.missingFolders.isNotEmpty)
        'Not found, so left out: ${r.missingFolders.join(', ')}.',
    ];
    _say(parts.join(' '));
  }

  // ───────── restoring ─────────

  Future<void> _restore() async {
    final file = await openFile(
      acceptedTypeGroups: const [_zipGroup],
      confirmButtonText: 'Open backup',
    );
    if (file == null || !mounted) return;
    final path = file.path;
    final BackupInfo info;
    try {
      info = await _inspect(path);
    } on BackupException catch (e) {
      _say(e.message, bad: true);
      return;
    }
    if (!mounted) return;
    final m = info.manifest;
    final has = [
      if (info.items.contains('prefs.json')) 'settings',
      if (info.items.contains('quality')) _plural(m.analyses, 'analysis', 'analyses'),
      if (info.items.contains('search_history.json')) 'search history',
      if (info.items.contains(localListsFileName)) 'likes and playlists',
      if (info.items.contains('plugins')) 'plugins',
      if (info.items.contains('plugin-data')) 'plugin data',
      if (m.files.isNotEmpty)
        'music (${_plural(m.files.length, 'file')}, ${_size(m.musicBytes)})',
    ];
    final ok = await _confirm(
      title: 'Restore this backup?',
      text:
          'Made on ${_when(m.createdAtMs)}${m.appVersion.isEmpty ? '' : ' with Danon ${m.appVersion}'}.\n'
          'It contains: ${has.join(', ')}.\n\n'
          'The restore is finished the next time Danon starts. What it contains then replaces '
          'what you have now, which is kept in a "before-restore" folder in case you want it back.',
      ok: 'Continue',
    );
    if (!ok || !mounted) return;
    // Plugins are programs: they come only with a yes of their own.
    var withPlugins = false;
    if (info.plugins.isNotEmpty) {
      withPlugins = await _confirm(
        title: 'Restore its plugins too?',
        text:
            'Plugins are programs made by other people, and they run as soon as Danon starts. '
            'Say yes only if this backup is yours, or if you trust whoever made it.\n\n'
            '${_pluginList(info.plugins)}\n\n'
            'They replace the plugins you have now. The right to start programs and to update by '
            'themselves stays off until you turn it on again in Settings > Plugins.',
        ok: 'Restore plugins',
        cancel: 'Leave them out',
      );
      if (!mounted) return;
    }
    String? dest;
    if (m.files.isNotEmpty) {
      dest = await getDirectoryPath(confirmButtonText: 'Put the music here');
      if (dest == null || !mounted) return;
    }
    final res = await _run(
      'Restoring',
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
      'Ready. ${r.musicFiles > 0 ? '${_plural(r.musicFiles, 'music file')} put in place'
              '${r.musicReused > 0 ? ' (${r.musicReused} already there)' : ''}. ' : ''}'
      'Quit Danon and open it again to finish.',
    );
  }

  void _cancelRestore() {
    cancelPendingRestore(_support);
    setState(_refreshRestoreState);
    _say('The waiting restore was cancelled. Nothing was changed.');
  }

  void _quit() {
    unawaited(ServicesBinding.instance.exitApplication(AppExitType.cancelable));
  }

  Future<void> _deletePrevious() async {
    final ok = await _confirm(
      title: 'Delete the kept data?',
      text:
          'This deletes the data that earlier restores replaced '
          '(${_size(_previousBytes)}). It cannot be recovered.',
      ok: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    final n = await _deletePreviousIn(_support);
    if (!mounted) return;
    setState(_refreshRestoreState);
    _say('Deleted ${_plural(n, 'folder')} of old data.');
  }

  // ───────── moved files ─────────

  Future<void> _relink() async {
    final missing = _missing;
    if (missing == null || missing.isEmpty) return;
    final app = context.appRead;
    final dir = await getDirectoryPath(confirmButtonText: 'Look here');
    if (dir == null || !mounted) return;
    final plan = await _run(
      'Looking for your files',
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
        'No file of that folder matches a missing track (${_plural(found.scanned, 'audio file')} looked at). '
        'A file is recognised by its name and size.',
      );
      return;
    }
    // The analyses and lists move first, so the scan that follows finds them up to date.
    await QualityService.instance.relink(found.matches);
    try {
      app.localLists.relink({for (final m in found.matches) m.oldPath: m.newPath});
    } on ListsException catch (e) {
      _say(e.message, bad: true);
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
      '${_plural(found.matches.length, 'track')} found again; analyses, likes and playlists follow.'
      '${covered ? '' : ' The folder was added to your music.'}'
      '${rest > 0 ? ' ${_plural(rest, 'file')} skipped: several files fit and Danon does not guess.' : ''}',
    );
    unawaited(_checkMissing());
  }

  Future<void> _forget() async {
    final missing = _missing;
    if (missing == null || missing.isEmpty) return;
    final app = context.appRead;
    final ok = await _confirm(
      title: 'Forget ${_plural(missing.length, 'missing track')}?',
      text:
          'Their analyses are deleted, and they leave your liked songs and playlists. '
          'If the files come back later, they are analysed again.',
      ok: 'Forget',
      danger: true,
    );
    if (!ok || !mounted) return;
    final paths = [for (final k in missing) k.path];
    await QualityService.instance.forget(paths);
    try {
      app.localLists.forget(paths);
    } on ListsException catch (e) {
      _say(e.message, bad: true);
      return;
    }
    app.reloadLocalLists();
    if (!mounted) return;
    _say('Forgot ${_plural(paths.length, 'missing track')}.');
    unawaited(_checkMissing());
  }

  // ───────── building ─────────

  @override
  Widget build(BuildContext context) {
    final app = context.app;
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
            'Back up your library',
            Column(
              children: [
                _settingRow(
                  'Include my music files',
                  Toggle(value: _withMusic, onChanged: busy ? (_) {} : (v) => setState(() => _withMusic = v)),
                  hint: entries.isEmpty
                      ? 'Copies your music folders into the backup, with lyrics and covers.'
                      : 'Copies your music folders into the backup, with lyrics and covers: '
                            '${_plural(entries.length, 'track')}, about ${_size(libraryBytes)}. '
                            'Off, the backup is small: settings, analyses, likes and playlists.',
                ),
                Container(height: 1, color: P.line),
                _settingRow(
                  'Include plugins and their data',
                  Toggle(value: _withPlugins, onChanged: busy ? (_) {} : (v) => setState(() => _withPlugins = v)),
                  hint:
                      'Plugins can store sign-in details. Keep the file private if you turn this on.',
                ),
                Container(height: 1, color: P.line),
                SizedBox(
                  height: 72,
                  child: Row(
                    children: [
                      Btn(
                        label: 'Create backup…',
                        kind: BtnKind.primary,
                        icon: 'download',
                        enabled: !busy,
                        onTap: _backup,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: tx(
                          'Your settings are copied as they are, including an MCP token if you set one.',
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
            'Restore',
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
                              tx('A restore is waiting for Danon to restart', 15, w: w700),
                              const SizedBox(height: 4),
                              tx(
                                'From ${_pending!.source}, prepared ${_when(_pending!.createdAtMs)}. '
                                'It is applied when Danon starts again: use Quit Danon here (closing the window can leave it running in the tray).',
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
                        Btn(label: 'Cancel it', enabled: !busy, onTap: _cancelRestore),
                        const SizedBox(width: 10),
                        Btn(label: 'Quit Danon', kind: BtnKind.primary, onTap: _quit),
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
                        label: 'Restore from backup…',
                        icon: 'folder',
                        enabled: !busy,
                        onTap: _restore,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: tx(
                          'The backup is read completely before anything is replaced.',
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
                            ? 'Last restore: ${_when(_last!.atMs)}, applied.'
                                  '${_last!.beforeDir == null ? '' : ' Your previous data is in ${_last!.beforeDir}.'}'
                            : 'Last restore: ${_when(_last!.atMs)}, not applied. ${_last!.error ?? ''}',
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
                            'Data replaced by earlier restores is kept: ${_size(_previousBytes)}.',
                            13,
                            w: w600,
                            c: P.muted,
                            lines: null,
                          ),
                        ),
                        Btn(label: 'Delete it', enabled: !busy, onTap: _deletePrevious),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 28),
          _section(
            'Moved or missing files',
            Column(
              children: [
                _settingRow(
                  missing == null
                      ? (_checking ? 'Checking…' : 'Not checked yet')
                      : missing.isEmpty
                      ? 'Every file Danon remembers is where it was'
                      : '${_plural(missing.length, 'track')} can no longer be found',
                  Btn(label: 'Check again', enabled: !busy && !_checking, onTap: _checkMissing),
                  hint:
                      'After moving your music to another drive or computer, point Danon at its new place: '
                      'files are recognised by name and size, and their analyses, likes and places in playlists follow them.',
                ),
                if (_missingFolders.isNotEmpty) ...[
                  Container(height: 1, color: P.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: tx(
                        'Music folders not found: ${_missingFolders.join(', ')}. '
                        'Remove them from your music folders (Settings → General → Local music) once you have relinked.',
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
                        label: 'Find them in a folder…',
                        icon: 'folder',
                        enabled: !busy && missing != null && missing.isNotEmpty,
                        onTap: _relink,
                      ),
                      const SizedBox(width: 10),
                      Btn(
                        label: 'Forget them',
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
                    s == null || s.phase.isEmpty ? _jobTitle : s.phase,
                    14,
                    w: w700,
                  ),
                ),
                Btn(label: 'Cancel', size: BtnSize.s, onTap: job.cancel),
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
                s.total > 0 ? '${_size(s.done)} of ${_size(s.total)} · ${s.item}' : s.item,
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
