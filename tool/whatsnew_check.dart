// Runs the "What's New" checks on the plain Dart VM (no Flutter, no C compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/whatsnew_check.dart
//
// The same checks run under `flutter test` (test/whatsnew/whatsnew_test.dart).

import 'dart:io';

import '../test/whatsnew/whatsnew_checks.dart';

/// Keep in step with `SettingsTab` (lib/pages/settings.dart); the Flutter test compares them.
const settingsTabs = {
  'general',
  'quality',
  'backup',
  'shortcuts',
  'plugins',
  'mcp',
  'whatsNew',
  'about',
};

void main() {
  var failed = 0;
  void run(String name, List<String> Function() body) {
    final sw = Stopwatch()..start();
    List<String> errors;
    try {
      errors = body();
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

  run('changelog parsing', checkChangelogParsing);
  run('shipped changelog', () => checkShippedChangelog(settingsTabs));
  run('latest release answer', checkLatestRelease);
  run('read mark', checkSeenStore);
  exit(failed == 0 ? 0 : 1);
}
