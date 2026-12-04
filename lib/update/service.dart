// Danon: updating the program from inside itself, with one click: download the Windows
// package of the new release from GitHub, check its SHA-256, replace the program's files and
// start again. Nothing happens before the click. Only github.com and the addresses it
// redirects downloads to (*.githubusercontent.com) are contacted.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../l10n/danon.dart';
import '../log.dart';
import '../net/proxy.dart';
import '../state.dart';
import '../ui.dart';
import '../updater.dart';
import '../version.dart';
import '../whatsnew/release.dart';
import 'common.dart';
import 'download.dart';
import 'handover.dart';
import 'install.dart';
import 'package.dart';
import 'steps.dart';

enum UpdatePhase { idle, downloading, installing, restarting, failed }

/// Top-level on purpose: a closure made inside the service would drag the whole object into
/// the isolate, which cannot be sent.
Future<InstallReport> _installInBackground(String zip, String workDir, String appDir) =>
    Isolate.run(() => unpackAndInstall(zip: zip, workDir: workDir, appDir: appDir));

class SelfUpdate extends ChangeNotifier {
  SelfUpdate._();
  static final instance = SelfUpdate._();

  UpdatePhase phase = UpdatePhase.idle;

  /// Bytes of the package received, out of [total].
  int received = 0;
  int total = 0;

  /// Why the last attempt failed, in plain words.
  String? error;

  bool _cancelled = false;
  HttpClient? _http;

  bool get busy =>
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.installing ||
      phase == UpdatePhase.restarting;

  /// The folder of the running program.
  static String get appDir => p.dirname(Platform.resolvedExecutable);

  /// Where downloads wait: large and temporary, so not in the roaming profile.
  static String get workDir {
    final local = Platform.environment['LOCALAPPDATA'];
    return Platform.isWindows && local != null && local.isNotEmpty
        ? p.join(local, 'Danon', 'update')
        : p.join(AppState.supportDir(), 'update');
  }

  /// Why this copy cannot update itself, in plain words; null when it can.
  late final String? blocked = _whyBlocked();

  static String? _whyBlocked() {
    if (!Platform.isWindows) return 'Updating from inside the app is available on Windows only.';
    final dir = appDir;
    if (p.basename(Platform.resolvedExecutable).toLowerCase() != 'danon.exe' ||
        !File(p.join(dir, 'data', 'app.so')).existsSync()) {
      return 'This copy of Danon is not a portable Windows build.';
    }
    if (!canWriteInto(dir)) {
      return 'Danon cannot write into its own folder ($dir), so it cannot update itself there.';
    }
    return null;
  }

  /// The package one click would install, or null when [release] has to be downloaded by hand.
  UpdatePackage? packageFor(LatestRelease? release) =>
      release == null ? null : pickWindowsPackage(release, allowLoopback: Updater.testing);

  void cancel() {
    if (phase != UpdatePhase.downloading) return;
    _cancelled = true;
    _http?.close(force: true);
  }

  /// Downloads, checks and installs [release], then restarts Danon.
  Future<void> start(LatestRelease release) async {
    if (busy) return;
    final package = packageFor(release);
    if (package == null || blocked != null) return;
    // Read now: after the swap the program's own file has another name.
    final exe = Platform.resolvedExecutable;
    final app = appDir;
    final work = workDir;
    _cancelled = false;
    error = null;
    received = 0;
    total = package.size;
    _set(UpdatePhase.downloading);
    final proxy = systemProxy();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Danon/$appVersion';
    if (proxy != null) http.findProxy = proxy.findProxy;
    _http = http;
    try {
      AppLog.write('I', 'update: downloading ${package.fileName} (${package.size} bytes)');
      var painted = 0;
      final zip = await fetchPackage(
        http,
        package,
        p.join(work, 'download'),
        onProgress: (done, all) {
          received = done;
          if (done - painted >= (256 << 10) || done == all) {
            painted = done;
            notifyListeners();
          }
        },
        isCancelled: () => _cancelled,
        allowLoopback: Updater.testing,
      );
      if (_cancelled) throw const UpdateCancelled();
      _set(UpdatePhase.installing);
      final report = await _installInBackground(zip, work, app);
      AppLog.write(
        'I',
        'update: ${release.version} installed (${report.replaced} files replaced, '
        '${report.added} added, ${report.unchanged} unchanged)',
      );
      _set(UpdatePhase.restarting);
      await _restart(exe, app, work);
    } on Object catch (e, s) {
      if (_cancelled) {
        AppLog.write('I', 'update: cancelled');
        _set(UpdatePhase.idle);
      } else if (e is UpdateException) {
        _fail(e.message);
      } else {
        AppLog.write('W', 'update: $e\n$s');
        _fail('The update failed: $e');
      }
    } finally {
      _http = null;
      http.close(force: true);
    }
  }

  Future<void> _restart(String exe, String app, String work) async {
    final lock = handoverPathIn(work);
    try {
      holdHandoverLock(lock);
      await Process.start(
        exe,
        ['$afterUpdateFlag$lock', '$updatedFromFlag$appVersion'],
        workingDirectory: app,
        mode: ProcessStartMode.detached,
      );
    } on Object catch (e) {
      releaseHandoverLock();
      AppLog.write('W', 'update: could not restart: $e');
      _fail('Danon was updated, but could not restart by itself. Quit it and open it again.');
      return;
    }
    // Quit the usual way, so settings and analyses are saved first. If something holds the
    // quit up, leave anyway: the new copy is waiting.
    Timer(const Duration(seconds: 15), () => exit(0));
    await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
  }

  /// Called once at every start. After an update, says so; and removes the replaced files,
  /// only once this version has been running for a moment (if it did not start, they are
  /// still there).
  void finishStartup(AfterUpdate? after) {
    if (!Platform.isWindows) return;
    if (after != null) {
      AppLog.write('I', 'update: restarted as $appVersion (was ${after.from})');
      Timer(const Duration(seconds: 2), () => showToast(tr('Danon was updated to {0}', [appVersion])));
    }
    Timer(const Duration(seconds: 20), () {
      try {
        final left = cleanUpAfterUpdate(journalPathIn(workDir));
        if (left > 0) AppLog.write('I', 'update: $left replaced files will be removed later');
        final retired = removeRetiredFiles(appDir);
        if (retired > 0) AppLog.write('I', 'update: removed $retired files Danon no longer uses');
      } on Object catch (e) {
        AppLog.write('W', 'update: cleanup: $e');
      }
    });
  }

  void _set(UpdatePhase next) {
    phase = next;
    notifyListeners();
  }

  void _fail(String why) {
    AppLog.write('W', 'update: $why');
    error = why;
    _set(UpdatePhase.failed);
  }
}
