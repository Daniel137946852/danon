// Runs the checks of danon_l10n_checks.dart under `flutter test`.

import 'package:flutter_test/flutter_test.dart';

import 'danon_l10n_checks.dart';

void main() {
  test('every text Danon adds has its French', () => expect(checkEveryText(), isEmpty));
  test('so do the reasons of a verdict', () => expect(checkVerdicts(), isEmpty));
  test('numbers, plurals and messages', () => expect(checkRules(), isEmpty));
}
