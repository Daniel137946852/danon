// Runs the checks of Danon's own words on the plain Dart VM (no Flutter, no C compiler):
//
//   dart --packages=.dart_tool/package_config.json tool/l10n_check.dart
//
// The same checks run under `flutter test` (test/l10n/danon_l10n_test.dart).

import 'dart:io';

import '../test/l10n/danon_l10n_checks.dart';

void main() {
  var failed = 0;
  for (final (name, check) in [
    ('every text has its French', checkEveryText),
    ('verdicts', checkVerdicts),
    ('rules', checkRules),
  ]) {
    final errors = check();
    stdout.writeln('${errors.isEmpty ? 'ok   ' : 'FAIL '} $name');
    errors.forEach(stdout.writeln);
    if (errors.isNotEmpty) failed++;
  }
  exit(failed == 0 ? 0 : 1);
}
