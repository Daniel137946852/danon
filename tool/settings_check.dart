// Checks lib/settings_file.dart on the plain Dart VM:
//   dart --packages=.dart_tool/package_config.json tool/settings_check.dart

import 'dart:io';

import '../test/settings_file_checks.dart';

void main() {
  final errors = checkSettingsFile();
  for (final e in errors) {
    stdout.writeln('FAIL  $e');
  }
  if (errors.isEmpty) stdout.writeln('ok    settings files (${settingsSaveMs.toStringAsFixed(1)} ms per save)');
  exitCode = errors.isEmpty ? 0 : 1;
}
