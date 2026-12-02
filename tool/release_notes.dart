// Writes the notes of the version in pubspec.yaml as Markdown, from assets/changelog.json:
// the text of the GitHub release, which Danon shows again in its update notice.
//
//   dart tool/release_notes.dart [output file]     (without a file: standard output)
//
// Fails (exit code 1) when the changelog has no entry for that version, so a release
// cannot go out without its notes. Needs no packages: run it from the project folder.

import 'dart:io';

// A relative import on purpose: it makes the script run without `pub get`.
// ignore: avoid_relative_lib_imports
import '../lib/whatsnew/changelog.dart';

void main(List<String> args) {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final version = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(pubspec)?.group(1);
  if (version == null) {
    stderr.writeln('No version in pubspec.yaml.');
    exit(1);
  }
  final releases = parseChangelog(File('assets/changelog.json').readAsStringSync());
  if (releaseOf(releases, version) == null) {
    stderr.writeln('assets/changelog.json has no entry for version $version.');
    exit(1);
  }
  final notes = releaseNotesMarkdown(releases, version);
  if (args.isEmpty) {
    stdout.write(notes);
  } else {
    File(args.first).writeAsStringSync(notes);
  }
}
