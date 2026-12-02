// Runs the online lyrics checks on the plain Dart VM (no Flutter, no C compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/lyrics_check.dart [--real]
//
// With --real it also asks the real lrclib.net (a famous song: no data of yours is sent).
// The same checks run under `flutter test` (test/lyrics/lyrics_test.dart), without --real.

import 'dart:async';
import 'dart:io';

import '../test/lyrics/lyrics_checks.dart';

Future<void> main(List<String> args) async {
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

  await run('protocol', checkProtocol);
  await run('cache', checkCache);
  await run('finder against a fake LRCLIB', checkFinder);
  if (args.contains('--real')) await run('real lrclib.net', checkRealLrclib);
  exit(failed == 0 ? 0 : 1);
}
