// Runs the checks of local likes and playlists on the plain Dart VM (no Flutter, no C
// compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/local_lists_check.dart
//
// The same checks run under `flutter test` (test/local_lists/local_lists_test.dart).

import 'dart:io';

import '../test/local_lists/local_lists_checks.dart';

Future<void> main() async {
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

  await run('likes and playlists are kept', checkListsKept);
  await run('moved and vanished files', checkListsMoved);
  await run('damaged and unwritable files', checkListsSafety);
  await run('backup and restore', checkListsBackup);
  exit(failed == 0 ? 0 : 1);
}
