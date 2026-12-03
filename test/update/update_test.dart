// Runs the checks of the one-click update (update_checks.dart) under `flutter test`.

import 'package:flutter_test/flutter_test.dart';

import 'update_checks.dart';

void main() {
  test('only a release with a safe, checkable package is installed', () async {
    expect(await checkPackageChoice(), isEmpty);
  });

  test('downloads are checked and stay on the allowed addresses', () async {
    expect(await checkDownload(), isEmpty);
  });

  test('only safe and complete packages are unpacked', () async {
    expect(await checkUnpack(), isEmpty);
  });

  test('files are replaced, or nothing changes at all', () async {
    expect(await checkInstall(), isEmpty);
  });

  test('the restarted copy understands its command line', () async {
    expect(await checkHandoverArguments(), isEmpty);
  });
}
