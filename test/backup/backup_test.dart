// Runs the backup, restore and relink checks of backup_checks.dart under `flutter test`.

import 'package:flutter_test/flutter_test.dart';

import 'backup_checks.dart';

void main() {
  test('archive names are checked and built safely', () {
    expect(checkNames(), isEmpty);
  });

  test('a backup restores to the same library, also on another computer', () async {
    expect(await checkBackupRoundTrip(), isEmpty);
  });

  test('a backup gives no rights to plugins or programs', () async {
    expect(await checkRestoredRights(), isEmpty);
  });

  test('damaged, hostile and cancelled backups never touch the current data', () async {
    expect(await checkBackupSafety(), isEmpty);
  });

  test('applying a restore is all or nothing', () async {
    expect(await checkApplyRollback(), isEmpty);
  });

  test('moved files are found again, and never guessed', () async {
    expect(await checkRelink(), isEmpty);
  });

  test('the background jobs report progress, errors and cancels', () async {
    expect(await checkJobs(), isEmpty);
  });
}
