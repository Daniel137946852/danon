// Checks of lib/settings_file.dart, shared by `flutter test` and tool/settings_check.dart.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yesplaymusic/settings_file.dart';

List<String> checkSettingsFile() {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  final dir = Directory.systemTemp.createTempSync('danon_settings_');
  try {
    final path = p.join(dir.path, 'new', 'folder', 'prefs.json');
    final f = File(path);
    String text() => f.readAsStringSync();

    expect(loadSettings(path).isEmpty, 'no file: no settings');
    saveSettings(path, {'musicFolders': ['C:/Music'], 'lang': 'fr'});
    saveSettings(path, {'volume': 0.5});
    expect(loadSettings(path).length == 3, 'a change keeps the others (${loadSettings(path)})');
    expect(!File('$path.tmp').existsSync(), 'no temporary file is left');

    // Cut short in the middle of a write by an older version, or by a failing disk.
    for (final broken in [text().substring(0, text().length ~/ 2), '', '[]', 'null', '\u0000\u0000\u0000']) {
      final good = text();
      f.writeAsStringSync(broken);
      expect(loadSettings(path)['lang'] == 'fr', 'damaged (${jsonEncode(broken)}): the last good settings are read');
      saveSettings(path, {'volume': 0.7});
      final now = loadSettings(path);
      expect('${now['musicFolders']}' == '[C:/Music]' && now['lang'] == 'fr' && now['volume'] == 0.7, 'damaged (${jsonEncode(broken)}): a change keeps the others ($now)');
      f.writeAsStringSync(good);
    }
    f.writeAsBytesSync([0x7b, 0xff, 0xfe, 0x7d]);
    expect(loadSettings(path)['lang'] == 'fr', 'not text at all: the last good settings are read');
    saveSettings(path, {'volume': 0.7});
    expect(loadSettings(path)['lang'] == 'fr', 'not text at all: a change keeps the others');

    // Deleting the file is how one starts over.
    f.deleteSync();
    expect(loadSettings(path).isEmpty, 'deleted: the copy does not bring the settings back');
    saveSettings(path, {'volume': 0.1});
    expect(loadSettings(path).length == 1, 'deleted: nor does the next change (${loadSettings(path)})');

    // Held by another program: the change is refused, nothing is lost.
    saveSettings(path, {'lang': 'fr'});
    if (Platform.isWindows) {
      final before = text();
      final held = f.openSync(mode: FileMode.append)..lockSync(FileLock.blockingExclusive);
      var refused = false;
      try {
        saveSettings(path, {'volume': 0.9});
      } on FileSystemException {
        refused = true;
      }
      held
        ..unlockSync()
        ..closeSync();
      expect(refused && text() == before, 'held by another program: refused, and the file is as it was');
      expect(!File('$path.tmp').existsSync(), 'held by another program: no temporary file is left');
    }

    final w = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      saveSettings(path, {'volume': i / 50});
    }
    expect(w.elapsedMilliseconds < 50 * 200, 'saving is quick (${w.elapsedMilliseconds ~/ 50} ms each)');
    settingsSaveMs = w.elapsedMicroseconds / 50000;
  } finally {
    dir.deleteSync(recursive: true);
  }
  return errors;
}

/// How long one save took in the last run.
double settingsSaveMs = 0;
