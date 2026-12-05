// The tag reader for what the tag library cannot read, and the local source using it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/local/local_index.dart';
import 'package:yesplaymusic/music/local/local_source.dart';
import 'package:yesplaymusic/music/models.dart' as m;

import 'file_tags_checks.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('danon_tagsrc_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File music(String name, List<int> bytes) => File(p.join(tmp.path, 'Music', name))
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  LocalSource source() =>
      LocalSource(folders: [p.join(tmp.path, 'Music')], cacheDir: p.join(tmp.path, 'cache'));

  test('tags the library gives up on', () => expect(checkFileTags(), isEmpty));

  test('one odd field no longer costs a song its title, artist, album and length', () async {
    music(
      'a.flac',
      flacBytes([
        for (final t in ['TRACKNUMBER=', 'TITLE=Été', 'ARTIST=Zoé', 'ALBUM=Là', 'LYRICS=[00:01.00]Ça'])
          utf8.encode(t),
      ]),
    );
    final src = source();
    await src.scan();
    final song = (await src.library(m.SearchKind.tracks)).tracks.single;
    expect((song.name, song.artistNames, song.album.name, song.duration), ('Été', 'Zoé', 'Là', 2000));
    expect((await src.lyrics(song.id)).lrc, '[00:01.00]Ça');
  });

  test('songs whose tags an earlier version missed are read again, once', () async {
    final file = music('b.flac', flacBytes([utf8.encode('TRACKNUMBER='), utf8.encode('TITLE=Été')]));
    final index = File(p.join(tmp.path, 'local_index.json'));
    final stat = file.statSync();
    index.writeAsStringSync(
      jsonEncode({
        'version': localIndexVersion,
        'entries': [
          {
            'path': file.path,
            'mtimeMs': stat.modified.millisecondsSinceEpoch,
            'size': stat.size,
            'title': 'b',
            'artists': <String>[],
            'album': '',
            'albumArtist': '',
            'year': 0,
            'disc': 0,
            'number': 0,
            'durationMs': 0,
            'cover': '',
          },
        ],
      }),
    );
    final src = source();
    await src.scan(cached: loadLocalIndex(index.path));
    expect((src.lastScanParsedCount, src.entries.single.title), (1, 'Été'));

    // It has no album either way, and is not read at every start for that.
    saveLocalIndex(index.path, src.entries);
    final again = source();
    await again.scan(cached: loadLocalIndex(index.path));
    expect((again.lastScanParsedCount, again.entries.single.title), (0, 'Été'));
  });

  test('French .lrc files saved as Western text', () async {
    final file = music('c.flac', flacBytes([utf8.encode('TITLE=c')]));
    File(p.setExtension(file.path, '.lrc')).writeAsBytesSync(latin1.encode('[00:01.00]Déjà l\'été'));
    final src = source();
    await src.scan();
    expect((await src.lyrics(src.entries.single.path)).lrc, '[00:01.00]Déjà l\'été');
  });
}
