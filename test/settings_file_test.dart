import 'package:flutter_test/flutter_test.dart';

import 'settings_file_checks.dart';

void main() {
  test('settings survive cut-off, damaged and locked files', () {
    expect(checkSettingsFile(), isEmpty);
  });
}
