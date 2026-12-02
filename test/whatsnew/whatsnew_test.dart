// Runs the "What's New" checks of whatsnew_checks.dart under `flutter test`, plus the
// parts that need Flutter: the service and the tab names.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/pages/settings.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/version.dart';
import 'package:yesplaymusic/whatsnew/service.dart';

import 'whatsnew_checks.dart';

class _OneFileBundle extends CachingAssetBundle {
  _OneFileBundle(this.text);
  final String text;

  @override
  Future<ByteData> load(String key) async {
    final bytes = Uint8List.fromList(text.codeUnits);
    return ByteData.sublistView(bytes);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async => text;
}

void main() {
  test('the changelog is read safely', () {
    expect(checkChangelogParsing(), isEmpty);
  });

  test('the shipped changelog is complete and matches the app version', () {
    expect(
      checkShippedChangelog({for (final t in SettingsTab.values) t.name}),
      isEmpty,
    );
  });

  test('the update answer from GitHub is treated as untrusted', () {
    expect(checkLatestRelease(), isEmpty);
  });

  test('the "read" mark survives and is never an error', () {
    expect(checkSeenStore(), isEmpty);
  });

  test('the notes of the installed version are unread until opened', () async {
    final s = WhatsNewService.instance;
    final real = File('assets/changelog.json').readAsStringSync();
    expect(s.unread, isFalse, reason: 'nothing is unread before the notes are loaded');
    await s.load(bundle: _OneFileBundle(real));
    expect(s.loaded, isTrue);
    expect(s.current?.version, appVersion);
    expect(s.unread, isTrue);
    final file = File(p.join(AppState.supportDir(), 'whats-new.json'));
    expect(file.existsSync(), isFalse);
    s.markRead();
    expect(s.unread, isFalse);
    expect(file.readAsStringSync(), contains(appVersion));
  });
}
