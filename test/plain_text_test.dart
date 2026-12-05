// Searches that do not depend on accents or styled letters.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/local/local_source.dart';
import 'package:yesplaymusic/music/models.dart';
import 'package:yesplaymusic/plain_text.dart';

import 'local_tags/file_tags_checks.dart';

void main() {
  for (final (text, plain) in [
    ('Kill Bill', 'kill bill'),
    ('Été À LA Plage', 'ete a la plage'),
    ('Øneheart & reidenshi', 'oneheart & reidenshi'),
    ('𝐌𝐄𝐒𝐒𝐀𝐆𝐄 - 𝐊𝐋𝐄𝐌', 'message - klem'),
    ('𝙩𝙞𝙠𝙩𝙤𝙠 𝙢𝙖𝙨𝙝𝙪𝙥 𝐒𝟑', 'tiktok mashup s3'),
    ('ᴍᴀʜᴅɪ', 'mahdi'),
    ('ＷＩＤＥ Œuvre', 'wide oeuvre'),
    ('L’été', "l'ete"),
    ('été', 'ete'),
    ('晚風 المجد', '晚風 المجد'),
  ]) {
    test(text, () => expect(plainText(text), plain));
  }

  test('the local library is searched that way', () async {
    final tmp = Directory.systemTemp.createTempSync('danon_search_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    void song(String title, String artist) =>
        File(p.join(tmp.path, 'Music', '${title.length}$artist.flac'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(
            flacBytes([utf8.encode('TITLE=$title'), utf8.encode('ARTIST=$artist')]),
          );
    song('𝐌𝐄𝐒𝐒𝐀𝐆𝐄', '𝐙𝐀𝐑𝐈𝐄𝐋');
    song('Étoile', 'Zoé');
    song('Étoile filante', 'Zariel');
    final src = LocalSource(
      folders: [p.join(tmp.path, 'Music')],
      cacheDir: p.join(tmp.path, 'cache'),
    );
    await src.scan();
    Future<Set<String>> find(String query) async => {
      for (final t in (await src.search(query, SearchKind.tracks)).tracks) t.name,
    };
    expect(await find('etoile'), {'Étoile', 'Étoile filante'});
    expect(await find('ZARIEL'), {'𝐌𝐄𝐒𝐒𝐀𝐆𝐄', 'Étoile filante'});
    expect(await find('zoe étoile'), {'Étoile'}); // the artist then the title
    expect(await find('zoe message'), isEmpty);
    expect((await src.search('zoe', SearchKind.artists)).artists.single.name, 'Zoé');
  });
}
