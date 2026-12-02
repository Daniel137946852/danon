// Runs the online lyrics checks of lyrics_checks.dart under `flutter test`, plus how the local
// source uses them.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/local/local_source.dart';
import 'package:yesplaymusic/music/models.dart';

import '../music/local_source_test.dart' show wav;
import 'lyrics_checks.dart';

void main() {
  test('the LRCLIB answers are read strictly (a wrong song is worse than none)', () {
    expect(checkProtocol(), isEmpty);
  });

  test('the lyrics cache keeps what it should and survives damage', () {
    expect(checkCache(), isEmpty);
  });

  test('the finder is polite and never caches a network failure', () async {
    expect(await checkFinder(), isEmpty);
  });

  group('the local source asks online only for tracks without lyrics', () {
    late Directory dir;
    late LocalSource src;
    final asked = <LocalEntry>[];

    setUp(() async {
      asked.clear();
      dir = Directory.systemTemp.createTempSync('danon_ol_');
      wav(
        p.join(dir.path, 'bare.wav'),
        ms: 3000,
        info: {'INAM': 'Bare Song', 'IART': 'Some Artist', 'IPRD': 'Some Album'},
      );
      final withLrc = wav(
        p.join(dir.path, 'own.wav'),
        ms: 3000,
        info: {'INAM': 'Own Song', 'IART': 'Some Artist', 'IPRD': 'Some Album'},
      );
      File(p.setExtension(withLrc.path, '.lrc')).writeAsStringSync('[00:01.00]From the file\n');
      src = LocalSource(folders: [dir.path], cacheDir: p.join(dir.path, '.cache'));
      await src.scan();
    });

    tearDown(() {
      LocalSource.onlineLyrics = null;
      dir.deleteSync(recursive: true);
    });

    String idOf(String title) => src.entries.firstWhere((e) => e.title == title).path;

    test('nothing wired: nothing changes', () async {
      LocalSource.onlineLyrics = null;
      expect((await src.lyrics(idOf('Bare Song'))).isEmpty, isTrue);
      expect((await src.lyrics(idOf('Own Song'))).lrc, contains('From the file'));
    });

    test('a track with no lyrics is looked up, with its tags', () async {
      LocalSource.onlineLyrics = (e) async {
        asked.add(e);
        return const Lyrics(lrc: '[00:02.00]From the web\n');
      };
      final l = await src.lyrics(idOf('Bare Song'));
      expect(l.lrc, contains('From the web'));
      expect(asked, hasLength(1));
      final e = asked.single;
      expect(e.title, 'Bare Song');
      expect(e.artists, ['Some Artist']);
      expect(e.album, 'Some Album');
      expect(e.durationMs, closeTo(3000, 200));
    });

    test('a track with its own lyrics is never looked up', () async {
      LocalSource.onlineLyrics = (e) async {
        asked.add(e);
        return const Lyrics(lrc: '[00:02.00]From the web\n');
      };
      final l = await src.lyrics(idOf('Own Song'));
      expect(l.lrc, contains('From the file'));
      expect(asked, isEmpty);
    });

    test('no answer, or a failing lookup, leaves the track without lyrics', () async {
      LocalSource.onlineLyrics = (e) async => null;
      expect((await src.lyrics(idOf('Bare Song'))).isEmpty, isTrue);
      LocalSource.onlineLyrics = (e) async => throw StateError('network is down');
      expect((await src.lyrics(idOf('Bare Song'))).isEmpty, isTrue);
    });
  });
}
