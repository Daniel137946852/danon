// Runs the results store checks of store_checks.dart under `flutter test`.

import 'package:flutter_test/flutter_test.dart';

import 'store_checks.dart';

void main() {
  test('the quality results store keeps data safe', () async {
    final errors = await checkStore();
    expect(errors, isEmpty);
  });
}
