// FORK CHANGE (Danon): the song restored from last time, paused, has its lyrics right after
// an ordinary start (library unchanged), without pressing Play.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/state.dart';

import '../music/local_source_test.dart' show wav;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory music;
  const names = ['prefs.json', 'local_index.json', 'player.json', 'player-position.json'];

  void clear() {
    for (final name in names) {
      final f = File(p.join(AppState.supportDir(), name));
      if (f.existsSync()) f.deleteSync();
    }
  }

  setUp(() {
    clear();
    music = Directory.systemTemp.createTempSync('danon_restored_lyrics_');
  });

  tearDown(() {
    clear();
    if (music.existsSync()) music.deleteSync(recursive: true);
  });

  test('the restored song has its lyrics after an ordinary start', () async {
    final song = wav(
      p.join(music.path, 'A', '01.wav'),
      ms: 3000,
      info: {'INAM': 'Song', 'IART': 'Artist', 'IPRD': 'Album'},
    );
    File(p.join(music.path, 'A', '01.lrc'))
        .writeAsStringSync('[00:00.50]First line\n[00:01.50]Second line\n');
    final support = Directory(AppState.supportDir())..createSync(recursive: true);
    File(p.join(support.path, 'prefs.json')).writeAsStringSync(
      jsonEncode({
        'source': 'local',
        'musicFolders': [music.path],
      }),
    );

    // Earlier launch: the library index is written.
    final seed = AppState();
    await seed.initLocalLibrary();
    seed.dispose();

    // The song was left in the queue, paused.
    File(p.join(support.path, 'player.json')).writeAsStringSync(
      jsonEncode({
        'tracks': [
          {'id': song.path, 'source': 'local', 'name': 'Song', 'artists': <Object>[], 'album': <String, Object>{}},
        ],
        'index': 0,
      }),
    );

    final app = AppState();
    addTearDown(app.dispose);
    await app.initLocalLibrary();
    expect(app.local!.lastScanParsedCount, 0); // nothing changed on disk
    expect(app.playing, isFalse);
    final until = DateTime.now().add(const Duration(seconds: 10));
    while (app.lyricsLoading && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.lyricLines.map((l) => l.text), ['First line', 'Second line']);
  });
}
