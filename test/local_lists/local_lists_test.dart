// Runs the checks of local likes and playlists (local_lists_checks.dart) under `flutter test`.

import 'package:flutter_test/flutter_test.dart';

import 'local_lists_checks.dart';

void main() {
  test('likes and playlists are kept', () async {
    expect(await checkListsKept(), isEmpty);
  });

  test('they follow moved files and drop vanished ones', () async {
    expect(await checkListsMoved(), isEmpty);
  });

  test('a damaged or unwritable file never costs them silently', () async {
    expect(await checkListsSafety(), isEmpty);
  });

  test('they travel in a backup', () async {
    expect(await checkListsBackup(), isEmpty);
  });
}
