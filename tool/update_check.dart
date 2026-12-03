// Runs the one-click update checks on the plain Dart VM (no Flutter, no C compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/update_check.dart
//
// The same checks run under `flutter test` (test/update/update_test.dart). This runner adds
// one that needs two processes: the restarted copy waiting for the old one to end.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yesplaymusic/update/handover.dart';

import '../test/update/update_checks.dart';

Future<List<String>> _checkHandoverBetweenProcesses() async {
  final dir = Directory.systemTemp.createTempSync('danon-handover-');
  final errors = <String>[];
  try {
    final lock = p.join(dir.path, 'handover.lock');
    final child = await Process.start(Platform.resolvedExecutable, [
      '--packages=.dart_tool/package_config.json',
      'tool/update_check.dart',
      '--hold',
      lock,
    ]);
    final lines = child.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
    await lines.firstWhere((l) => l == 'held').timeout(const Duration(seconds: 60));
    // While the other process lives, a short wait gives up.
    if (await waitForHandover(lock, timeout: const Duration(milliseconds: 500))) {
      errors.add('did not wait for a process that holds the lock');
    }
    final sw = Stopwatch()..start();
    child.stdin.writeln('quit soon');
    await child.stdin.flush();
    if (!await waitForHandover(lock, timeout: const Duration(seconds: 20))) {
      errors.add('still waiting after the other process ended');
    }
    if (sw.elapsedMilliseconds < 900) errors.add('came back before the other process ended (${sw.elapsedMilliseconds} ms)');
    await child.exitCode;
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Temporary.
    }
  }
  return errors;
}

Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--hold') {
    // The "old copy": takes the lock, says so, and ends 1.2 s after being told to.
    holdHandoverLock(args[1]);
    stdout.writeln('held');
    await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    exit(0);
  }
  var failed = 0;
  Future<void> run(String name, Future<List<String>> Function() body) async {
    final sw = Stopwatch()..start();
    List<String> errors;
    try {
      errors = await body();
    } on Object catch (e, st) {
      errors = ['crashed: $e\n$st'];
    }
    if (errors.isEmpty) {
      stdout.writeln('ok    $name (${sw.elapsedMilliseconds} ms)');
    } else {
      failed++;
      stdout.writeln('FAIL  $name: ${errors.length} problems');
      for (final e in errors.take(20)) {
        stdout.writeln('        $e');
      }
    }
  }

  await run('package choice', checkPackageChoice);
  await run('download', checkDownload);
  await run('unpack', checkUnpack);
  await run('install, rollback, cleanup', checkInstall);
  await run('command line', checkHandoverArguments);
  await run('handover between two processes', _checkHandoverBetweenProcesses);
  exit(failed == 0 ? 0 : 1);
}
