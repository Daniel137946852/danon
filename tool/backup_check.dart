// Runs the backup / restore / relink checks on the plain Dart VM (no Flutter, no C compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/backup_check.dart
//
// The same checks run under `flutter test` (test/backup/backup_test.dart).

import 'dart:async';
import 'dart:io';

import '../test/backup/backup_checks.dart';

Future<void> main() async {
  var failed = 0;
  Future<void> run(String name, FutureOr<List<String>> Function() body) async {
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

  await run('names', checkNames);
  await run('round trips', checkBackupRoundTrip);
  await run('rights', checkRestoredRights);
  await run('safety', checkBackupSafety);
  await run('apply and rollback', checkApplyRollback);
  await run('relink', checkRelink);
  await run('background jobs', checkJobs);
  exit(failed == 0 ? 0 : 1);
}
