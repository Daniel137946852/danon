// The WAV tag reader, and the local source using it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/local/local_source.dart';
import 'package:yesplaymusic/music/models.dart' as m;

import 'wav_tags_checks.dart';

void main() {
  test('WAV titles written as UTF-8, and WAVs written to a pipe', () {
    expect(checkWavTags(), isEmpty);
  });

  test('the local source shows them right, and reads again what was read wrongly', () async {
    final tmp = Directory.systemTemp.createTempSync('danon_wavsrc_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const title = 'المجد لك (𝐒𝐋𝐎𝐖𝐄𝐃)';
    final file = File(p.join(tmp.path, 'Music', 'a.wav'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(
        wavBytes(
          info: {'INAM': utf8.encode(title), 'IART': utf8.encode('Zoé')},
          ms: 2000,
          announced: 0xFFFFFFFF,
        ),
      );

    LocalSource source() => LocalSource(folders: [file.parent.path], cacheDir: p.join(tmp.path, 'cache'));
    final src = source();
    await src.scan();
    final song = (await src.library(m.SearchKind.tracks)).tracks.single;
    expect((song.name, song.artistNames, song.duration), (title, 'Zoé', 2000));

    // What an earlier version kept for the same file: garbled text and no length.
    final good = src.entries.single;
    final wrong = LocalEntry(
      path: good.path,
      title: latin1.decode(utf8.encode(title)),
      artists: [latin1.decode(utf8.encode('Zoé'))],
      album: '',
      albumArtist: '',
      year: 0,
      disc: 0,
      number: 0,
      durationMs: 0,
      cover: '',
      modified: good.modified,
      size: good.size,
    );
    final again = source();
    await again.scan(cached: [wrong]);
    expect(again.lastScanParsedCount, 1);
    expect((again.entries.single.title, again.entries.single.durationMs), (title, 2000));

    // A right entry is kept without reading the file again.
    final third = source();
    await third.scan(cached: again.entries);
    expect(third.lastScanParsedCount, 0);
  });

  test('AIFF names written as UTF-8 are put right', () async {
    final tmp = Directory.systemTemp.createTempSync('danon_aiffsrc_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const title = 'Étoile المجد à';
    List<int> be32(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];
    List<int> chunk(String id, List<int> data) => [...id.codeUnits, ...be32(data.length), ...data, if (data.length.isOdd) 0];
    final body = [
      ...'AIFF'.codeUnits,
      ...chunk('COMM', [0, 1, ...be32(8000), 0, 16, 0x40, 0x0B, 0xFA, 0, 0, 0, 0, 0, 0, 0]),
      ...chunk('NAME', utf8.encode(title)),
      ...chunk('AUTH', utf8.encode('Zoé')),
      ...chunk('SSND', [...be32(0), ...be32(0), ...List.filled(16000, 0)]),
    ];
    File(p.join(tmp.path, 'Music', 'a.aiff'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([...'FORM'.codeUnits, ...be32(body.length), ...body]);
    final src = LocalSource(folders: [p.join(tmp.path, 'Music')], cacheDir: p.join(tmp.path, 'cache'));
    await src.scan();
    final song = (await src.library(m.SearchKind.tracks)).tracks.single;
    expect((song.name, song.artistNames), (title, 'Zoé'));
  });
}
