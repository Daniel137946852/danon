// Update checks.
//
// Official macOS / Windows releases (built with --dart-define=YPM_SPARKLE=true) use
// Sparkle / WinSparkle: periodic background checks, with download, signature verification, install and relaunch in system dialogs.
// Otherwise (Linux, self-built versions) check the latest Release on GitHub, and when there's a new version
// show it in Settings → About; clicking opens the download page.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'l10n/l10n.dart';
import 'net/proxy.dart';
import 'state.dart';
import 'system.dart';
import 'update/common.dart';
import 'version.dart';
import 'whatsnew/release.dart';

// FORK CHANGE: upstream uses 'qier222/YesPlayMusic'. Pointing at the original project
// would offer its releases (without this fork's additions) as "updates".
const _repo = updateRepo;

// FORK CHANGE: for tests only, DANON_UPDATE_API gives the full address of a "latest
// release" answer from a fake server on this computer. Any other address is ignored.
Uri? get _testApi {
  final u = Uri.tryParse(Platform.environment['DANON_UPDATE_API'] ?? '');
  return u != null && isLoopbackUrl(u) ? u : null;
}

Uri get _latestApi => _testApi ?? Uri.parse('https://api.github.com/repos/$_repo/releases/latest');
const _sparkle = bool.fromEnvironment('YPM_SPARKLE');

/// Intel and Windows ARM64 use separate feeds; Apple Silicon and Windows x64
/// keep the existing feed URLs for compatibility with already installed apps.
String appcastFileName(Abi abi) => switch (abi) {
  Abi.macosX64 => 'appcast-macos-x64.xml',
  Abi.macosArm64 => 'appcast-macos.xml',
  Abi.windowsArm64 => 'appcast-windows-arm64.xml',
  _ => 'appcast-windows.xml',
};

class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  static const repoPage = 'https://github.com/$_repo';
  static const releasesPage = 'https://github.com/$_repo/releases';

  /// Auto-update with Sparkle / WinSparkle.
  bool get native => _sparkle && (Platform.isMacOS || Platform.isWindows);

  /// Automatically check for updates (can be turned off in Settings).
  bool autoCheck = true;

  /// The newer version found and its download page; null when there's no update.
  String? latest;
  String? latestPage;

  /// FORK CHANGE: the text and date of that release, shown in "What's New". Plain text.
  String latestNotes = '';
  String latestPublished = '';

  /// FORK CHANGE: the whole answer for that release, for the one-click update.
  LatestRelease? latestRelease;

  /// FORK CHANGE: true when the tests' fake release server on this computer is used.
  static bool get testing => _testApi != null;
  bool checking = false;

  /// Result of the last manual check, shown on the settings page.
  String _statusKind = '';
  String _statusVer = '';

  String statusText(AppLocalizations l) => switch (_statusKind) {
    'checking' => l.aboutChecking,
    'new' => l.updaterNewVersion(_statusVer),
    'upToDate' => l.updaterUpToDate,
    'failed' => l.updaterCheckFailed,
    _ => '',
  };

  Timer? _timer;

  static String get _file => p.join(AppState.supportDir(), 'updater.json');

  Future<void> start() async {
    try {
      final j = jsonDecode(await File(_file).readAsString());
      if (j is Map && j['autoCheck'] is bool) {
        autoCheck = j['autoCheck'] as bool;
      }
    } catch (_) {}
    if (native) {
      await autoUpdater.setFeedURL(
        'https://github.com/$_repo/releases/latest/download/${appcastFileName(Abi.current())}',
      );
      await autoUpdater.setScheduledCheckInterval(autoCheck ? 86400 : 0);
      if (autoCheck) await autoUpdater.checkForUpdates(inBackground: true);
      return;
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!autoCheck) return;
    // Check once shortly after launch, then once a day
    _timer = Timer(const Duration(seconds: 30), () {
      check();
      _timer = Timer.periodic(const Duration(days: 1), (_) => check());
    });
  }

  Future<void> setAutoCheck(bool on) async {
    autoCheck = on;
    notifyListeners();
    try {
      await File(_file).writeAsString(jsonEncode({'autoCheck': on}));
    } catch (_) {}
    if (native) {
      await autoUpdater.setScheduledCheckInterval(on ? 86400 : 0);
    } else {
      _schedule();
    }
  }

  /// Checks for updates. [manual] means the user clicked "Check for updates": Sparkle shows a result dialog.
  Future<void> check({bool manual = false}) async {
    if (native) {
      await autoUpdater.checkForUpdates(inBackground: !manual);
      return;
    }
    if (checking) return;
    checking = true;
    if (manual) _statusKind = 'checking';
    notifyListeners();
    try {
      final r = await _latestRelease();
      if (r != null && compareVersions(r.version, appVersion) > 0) {
        latest = r.version;
        latestPage = r.page;
        latestNotes = r.notes;
        latestPublished = r.published;
        latestRelease = r;
        _statusKind = 'new';
        _statusVer = r.version;
      } else {
        latest = latestPage = null;
        latestRelease = null;
        latestNotes = latestPublished = '';
        _statusKind = 'upToDate';
      }
    } catch (e) {
      _statusKind = 'failed';
      debugPrint('updater: $e');
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Opens the download page for the new version (or all versions).
  void openDownload() => openExternal(latestPage ?? releasesPage);

  /// The latest stable release on GitHub.
  static Future<LatestRelease?> _latestRelease() async {
    final proxy = systemProxy();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'Danon/$appVersion';
    if (proxy != null) http.findProxy = proxy.findProxy;
    try {
      final req = await http.getUrl(_latestApi);
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 404) return null; // never released yet
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final j = jsonDecode(
        await res
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 30)),
      ) as Map;
      // FORK CHANGE: the page to open must be on github.com (the answer is untrusted
      // text), and the release notes are kept for "What's New".
      return parseLatestRelease(
        j,
        fallbackPage: releasesPage,
        allowAnyHost: testing,
      );
    } finally {
      http.close(force: true);
    }
  }
}
