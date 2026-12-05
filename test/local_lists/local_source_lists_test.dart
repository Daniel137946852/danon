// The local music source and the app with likes and playlists of local files.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/local_lists/store.dart';
import 'package:yesplaymusic/music/local/local_source.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';

import '../music/local_source_test.dart' show wav;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late LocalLists lists;
  late LocalSource src;
  late List<m.Track> songs;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('danon_lists_src_');
    final music = p.join(tmp.path, 'Music');
    for (final name in ['A', 'B', 'C']) {
      wav(p.join(music, '$name.wav'), info: {'INAM': name, 'IART': 'X'});
    }
    lists = LocalLists(p.join(tmp.path, localListsFileName));
    src = LocalSource(folders: [music], cacheDir: p.join(tmp.path, 'cache'), lists: lists);
    await src.scan();
    songs = (await src.library(m.SearchKind.tracks)).tracks.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  List<String> names(Iterable<m.Track> ts) => [for (final t in ts) t.name];

  test('with lists the local source offers likes and playlists', () {
    for (final op in [Op.like, Op.isLiked, Op.liked, Op.playlists, Op.addToPlaylist, Op.movePlaylistTrack]) {
      expect(src.can(op), isTrue, reason: op);
    }
    expect(LocalSource(folders: const [], cacheDir: tmp.path).can(Op.like), isFalse);
  });

  test('liked songs show up as a fixed playlist', () async {
    expect(await src.playlists(), isEmpty);
    await src.like(songs[1].id, true);
    await src.like(songs[0].id, true);
    expect(await src.isLiked([songs[0].id, songs[2].id]), {songs[0].id: true, songs[2].id: false});
    expect(names((await src.liked()).tracks), ['A', 'B']);
    final card = (await src.playlists()).single;
    expect((card.id, card.fixed, card.mine, card.trackCount), (LocalSource.likedPlaylistId, true, true, 2));
    expect(names((await src.playlist(card.id)).tracks), ['A', 'B']);
    await src.like(songs[0].id, false);
    await src.like(songs[1].id, false);
    expect(await src.playlists(), isEmpty);
  });

  test('playlists: create, fill, reorder, rename, remove, delete', () async {
    final made = await src.createPlaylist('Soir');
    await src.addToPlaylist(made.id, [for (final s in songs) s.id]);
    await src.movePlaylistTrack(made.id, 2, 0);
    await src.renamePlaylist(made.id, 'Nuit');
    var page = await src.playlist(made.id);
    expect((page.name, page.mine, page.fixed), ('Nuit', true, false));
    expect(names(page.tracks), ['C', 'A', 'B']);
    expect(page.tracks.first.added, isNotEmpty);
    await src.removeFromPlaylist(made.id, [songs[0].id]);
    expect(names((await src.playlist(made.id)).tracks), ['C', 'B']);
    await src.deletePlaylist(made.id);
    await expectLater(src.playlist(made.id), throwsA(isA<SourceError>()));
    await expectLater(src.renamePlaylist(made.id, 'x'), throwsA(isA<SourceError>()));
  });

  test('a file that is away keeps its place and cannot be played', () async {
    final made = await src.createPlaylist('P');
    await src.addToPlaylist(made.id, [songs[0].id]);
    lists.add(made.id, const [ListedTrack('x/Some One - Gone.wav', size: 1)]);
    await src.addToPlaylist(made.id, [songs[1].id]);
    final page = await src.playlist(made.id);
    expect(page.trackCount, 3);
    expect(names(page.tracks), ['A', 'Gone', 'B']);
    expect([for (final t in page.tracks) t.unavailable], [false, true, false]);
    expect(page.tracks[1].artistNames, 'Some One');
    await src.movePlaylistTrack(made.id, 1, 0);
    expect(names((await src.playlist(made.id)).tracks), ['Gone', 'A', 'B']);
    await src.removeFromPlaylist(made.id, [page.tracks[1].id]);
    expect(names((await src.playlist(made.id)).tracks), ['A', 'B']);
  });

  test('a file deleted while the app runs is known to be missing once it was needed', () async {
    final app = AppState()..local = src;
    expect(app.isMissing(songs[0]), isFalse);
    File(songs[0].id).deleteSync();
    await expectLater(src.stream(songs[0].id), throwsA(isA<SourceError>()));
    expect((app.isMissing(songs[0]), app.isMissing(songs[1])), (true, false));
    // a whole drive: known from the scan
    app.unreadableFolders = [p.dirname(songs[1].id)];
    expect(app.isMissing(songs[1]), isTrue);
    app.dispose();
  });

  test('a saved local album is still saved in the next app', () async {
    final app = AppState();
    const al = Album(id: 'al:x\x01kept', title: 'Kept', artist: 'X', cover: '', year: 0, spine: 42);
    await app.toggleSaveAlbum(al);
    app.dispose();
    final next = AppState();
    expect(next.savedAlbums, contains(al.id));
    await next.toggleSaveAlbum(al);
    next.dispose();
    final after = AppState();
    expect(after.savedAlbums, isNot(contains(al.id)));
    after.dispose();
  });

  test('a like on a local file is still there in the next app', () async {
    final app = AppState();
    final local = LocalSource(folders: const [], cacheDir: tmp.path, lists: app.localLists);
    app.sources.add(local);
    final t = Track.of(const m.Track(id: 'somewhere/like me.flac', name: 'S', source: 'local', duration: 1000));
    app.toggleLike(t);
    await pumpEventQueue();
    expect(app.liked, contains(t.key));
    app.dispose();

    final next = AppState();
    expect(next.liked, contains(t.key));
    next.sources.add(LocalSource(folders: const [], cacheDir: tmp.path, lists: next.localLists));
    next.toggleLike(t);
    await pumpEventQueue();
    next.dispose();
    final after = AppState();
    expect(after.liked, isNot(contains(t.key)));
    after.dispose();
  });
}
