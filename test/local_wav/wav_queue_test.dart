// A queue saved by an earlier version, with a WAV title read wrongly and no length, takes
// what the library says once it has been scanned.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/state.dart';

import 'wav_tags_checks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory music;
  const names = ['prefs.json', 'local_index.json', 'player.json'];

  void clear() {
    for (final name in names) {
      final f = File(p.join(AppState.supportDir(), name));
      if (f.existsSync()) f.deleteSync();
    }
  }

  setUp(() {
    clear();
    music = Directory.systemTemp.createTempSync('danon_wavqueue_');
  });

  tearDown(() {
    clear();
    if (music.existsSync()) music.deleteSync(recursive: true);
  });

  test('the saved queue is put right after the scan', () async {
    const title = 'المجد (𝐒𝐋𝐎𝐖𝐄𝐃)';
    final file = File(p.join(music.path, 'a.wav'))
      ..writeAsBytesSync(wavBytes(info: {'INAM': utf8.encode(title)}, ms: 3000, announced: 0xFFFFFFFF));
    final support = Directory(AppState.supportDir())..createSync(recursive: true);
    File(p.join(support.path, 'prefs.json')).writeAsStringSync(
      jsonEncode({'source': 'local', 'musicFolders': [music.path]}),
    );
    final garbled = latin1.decode(utf8.encode(title));
    File(p.join(support.path, 'player.json')).writeAsStringSync(
      jsonEncode({
        'tracks': [
          {'id': file.path, 'source': 'local', 'name': garbled, 'artists': <Object>[], 'album': <String, Object>{}},
        ],
        'index': 0,
      }),
    );

    final app = AppState();
    addTearDown(app.dispose);
    expect(app.queue.single.title, garbled);
    await app.initLocalLibrary();
    expect((app.queue.single.title, app.queue.single.seconds), (title, 3));
    expect(app.queue.single.ref?.id, file.path);
  });
}
