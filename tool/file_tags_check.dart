// Runs the checks of the tag reader on the plain Dart VM (no Flutter needed):
//
//   dart --packages=.dart_tool/package_config.json tool/file_tags_check.dart [folder]
//
// With a folder, also prints what is read from every file in it (read only).

import 'dart:convert';
import 'dart:io';

import 'package:yesplaymusic/music/local/file_tags.dart';

import '../test/local_tags/file_tags_checks.dart';

void main(List<String> args) {
  final errors = checkFileTags();
  stdout.writeln(errors.isEmpty ? 'ok    tags' : 'FAIL  tags:');
  stdout.add(utf8.encode(errors.map((e) => '  $e\n').join()));
  if (args.isNotEmpty) {
    for (final f in Directory(args.first).listSync().whereType<File>()) {
      final t = readFileTags(f);
      final name = f.path.split(Platform.pathSeparator).last;
      stdout.add(
        utf8.encode(
          '$name: ${t?.title} | ${t?.artist} | ${t?.album} | ${t?.duration} | year ${t?.year} '
          'disc ${t?.disc} number ${t?.number} | cover ${t?.cover?.length} | '
          '${t?.lyrics?.split('\n').first}\n',
        ),
      );
    }
  }
  exit(errors.isEmpty ? 0 : 1);
}
