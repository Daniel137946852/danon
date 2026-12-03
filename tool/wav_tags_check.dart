// Runs the checks of the WAV tag reader on the plain Dart VM (no Flutter needed):
//
//   dart --packages=.dart_tool/package_config.json tool/wav_tags_check.dart [folder]
//
// With a folder, also prints what is read from every .wav in it (read only).

import 'dart:convert';
import 'dart:io';

import 'package:yesplaymusic/music/local/wav_tags.dart';

import '../test/local_wav/wav_tags_checks.dart';

void main(List<String> args) {
  final errors = checkWavTags();
  stdout.writeln(errors.isEmpty ? 'ok    WAV tags' : 'FAIL  WAV tags:\n  ${errors.join('\n  ')}');
  if (args.isNotEmpty) {
    for (final f in Directory(args.first).listSync().whereType<File>()) {
      if (!f.path.toLowerCase().endsWith('.wav')) continue;
      final t = readWavTags(f);
      stdout.add(utf8.encode('${t?.duration} | ${t?.title} | ${t?.artist} | id3 ${t?.hasId3}\n'));
    }
  }
  exit(errors.isEmpty ? 0 : 1);
}
