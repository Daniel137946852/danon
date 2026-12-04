// Checks of the likes and playlists of local files. Pure Dart: run by `flutter test`
// (local_lists_test.dart) and on the plain Dart VM (tool/local_lists_check.dart).

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/backup/common.dart';
import 'package:yesplaymusic/backup/create.dart';
import 'package:yesplaymusic/backup/restore.dart';
import 'package:yesplaymusic/local_lists/store.dart';

class _Report {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  void refused(void Function() body, String what) {
    try {
      body();
      errors.add('$what: was accepted');
    } on ListsException {
      // Expected.
    }
  }
}

Future<List<String>> _inTemp(Future<void> Function(Directory tmp, _Report r) body) async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_lists_');
  try {
    await body(tmp, r);
  } finally {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Left in the temp folder.
    }
  }
  return r.errors;
}

List<String> _paths(Iterable<ListedTrack> l) => [for (final t in l) t.path];

bool _same(List<String> a, List<String> b) => a.join('|') == b.join('|');

/// Liking, playlists, and that all of it is still there the next time.
Future<List<String>> checkListsKept() => _inTemp((tmp, r) async {
  final file = p.join(tmp.path, 'deeper', localListsFileName);
  var now = DateTime(2026, 12, 3, 12);
  final a = LocalLists(file, clock: () => now);
  r.expect(a.liked.isEmpty && a.playlists.isEmpty, 'nothing at first');
  r.expect(!File(file).existsSync(), 'reading creates nothing');

  a.setLiked(r'C:\m\one.flac', true, size: 11);
  a.setLiked(r'C:\m\two.flac', true, size: 22);
  a.setLiked(r'C:\m\one.flac', true, size: 11);
  r.expect(_same(_paths(a.liked), [r'C:\m\two.flac', r'C:\m\one.flac']), 'newest like first, once each');
  r.expect(a.isLiked(r'C:\m\one.flac') && !a.isLiked(r'C:\m\three.flac'), 'isLiked');

  final pl = a.create('  Soir  ');
  now = now.add(const Duration(minutes: 1));
  final other = a.create('Autre é ☂');
  r.expect(pl.name == 'Soir' && pl.id != other.id, 'names are trimmed, ids differ');
  r.expect(a.playlists.first.id == other.id, 'newest playlist first');
  final added = a.add(pl.id, const [ListedTrack('a', size: 1), ListedTrack('b', size: 2), ListedTrack('a', size: 1)]);
  r.expect(added == 2, 'a track is added once ($added)');
  r.expect(a.add(pl.id, const [ListedTrack('c', size: 3), ListedTrack('b')]) == 1, 'already there: left alone');
  a.move(pl.id, 2, 0);
  r.expect(_same(_paths(a.playlist(pl.id)!.tracks), ['c', 'a', 'b']), 'move to the front');
  a.move(pl.id, 0, 2);
  r.expect(_same(_paths(a.playlist(pl.id)!.tracks), ['a', 'b', 'c']), 'move to the end');
  a.remove(pl.id, ['b', 'zzz']);
  a.rename(pl.id, 'Nuit');

  final b = LocalLists(file);
  r.expect(_same(_paths(b.liked), [r'C:\m\two.flac', r'C:\m\one.flac']), 'likes are still there');
  final kept = b.playlist(pl.id);
  r.expect(kept?.name == 'Nuit' && _same(_paths(kept!.tracks), ['a', 'c']), 'playlist is still there');
  r.expect(kept?.tracks.first.size == 1 && (kept?.tracks.first.addedMs ?? 0) > 0, 'size and time are kept');
  r.expect(b.playlist(other.id)?.name == 'Autre é ☂', 'accents survive');

  b.setLiked(r'C:\m\one.flac', false);
  b.delete(other.id);
  final c = LocalLists(file);
  r.expect(c.liked.length == 1 && c.playlists.length == 1, 'unlike and delete are saved');

  c.setAlbumSaved('al:x\x01first', true);
  c.setAlbumSaved('al:x\x01second', true);
  c.setAlbumSaved('al:x\x01first', true);
  c.setAlbumSaved('al:x\x01second', false);
  r.expect(LocalLists(file).savedAlbums.join('|') == 'al:x\x01first', 'saved albums are kept, once each');
  // a file written before albums were kept still opens
  final older = p.join(tmp.path, 'older.json');
  File(older).writeAsStringSync('{"version":1,"liked":[{"p":"a"}],"playlists":[]}');
  final o = LocalLists(older);
  r.expect(o.savedAlbums.isEmpty && o.isLiked('a') && o.setAside == null, 'no album list is fine');

  r.refused(() => c.create('   '), 'an empty name');
  r.refused(() => c.rename(pl.id, ''), 'renaming to nothing');
  r.refused(() => c.add('nope', const [ListedTrack('a')]), 'adding to an unknown playlist');
  r.refused(() => c.delete('nope'), 'deleting an unknown playlist');
  r.refused(() => c.move(pl.id, 0, 9), 'a position outside the playlist');
  r.expect(LocalLists(file).playlist(pl.id)?.name == 'Nuit', 'refused changes change nothing');
});

/// Following moved files, and dropping vanished ones.
Future<List<String>> checkListsMoved() => _inTemp((tmp, r) async {
  final l = LocalLists(p.join(tmp.path, localListsFileName));
  l.setLiked('old/x', true, size: 5);
  l.setLiked('new/y', true, size: 6);
  l.setLiked('old/y', true, size: 6);
  final pl = l.create('P');
  l.add(pl.id, const [ListedTrack('old/x', size: 5), ListedTrack('stays', size: 7), ListedTrack('old/z')]);
  r.expect(l.knownFiles()['old/x'] == 5 && l.knownFiles()['stays'] == 7, 'known files carry their sizes');

  final n = l.relink({'old/x': 'new/x', 'old/y': 'new/y', 'unrelated': 'q'});
  r.expect(n == 3, 'three entries moved ($n)');
  r.expect(_same(_paths(l.liked), ['new/y', 'new/x']), 'likes follow; one already there stays once (${_paths(l.liked)})');
  r.expect(_same(_paths(l.playlist(pl.id)!.tracks), ['new/x', 'stays', 'old/z']), 'playlists follow, order kept');

  final gone = l.forget(['new/x', 'old/z']);
  r.expect(gone == 3, 'forgotten from likes and playlists ($gone)');
  final again = LocalLists(l.path);
  r.expect(_same(_paths(again.liked), ['new/y']) && _same(_paths(again.playlist(pl.id)!.tracks), ['stays']), 'and saved');
});

/// A damaged or unwritable file never costs the lists silently.
Future<List<String>> checkListsSafety() => _inTemp((tmp, r) async {
  final file = p.join(tmp.path, localListsFileName);
  var now = DateTime(2026, 12, 3, 12);
  final a = LocalLists(file, clock: () => now);
  a.setLiked('first', true);
  a.setLiked('second', true); // the backup now holds the first state
  r.expect(File('$file.bak').existsSync() && !File('$file.tmp').existsSync(), 'a backup, no temporary file');

  File(file).writeAsStringSync('{"version": 1, "liked": [');
  final b = LocalLists(file);
  r.expect(_same(_paths(b.liked), ['first']) && b.fromBackup, 'a damaged file: the backup is used (${_paths(b.liked)})');
  r.expect(b.setAside != null && File(b.setAside!).existsSync(), 'the damaged file is kept aside');

  File(file).writeAsStringSync('{"version": 2, "liked": [], "playlists": []}');
  File('$file.bak').deleteSync();
  final c = LocalLists(file);
  r.expect(c.liked.isEmpty && c.setAside != null && !c.fromBackup, 'a format from the future is set aside, not overwritten');

  File(file).writeAsStringSync(
    jsonEncode({
      'version': 1,
      'liked': [
        {'p': 'good', 's': 1},
        {'p': ''},
        5,
        {'s': 2},
      ],
      'playlists': [
        {'id': 'k', 'name': 'ok', 'tracks': 'nope'},
        {'name': 'no id'},
      ],
    }),
  );
  final d = LocalLists(file);
  r.expect(_same(_paths(d.liked), ['good']) && d.playlists.length == 1, 'damaged entries are skipped, the rest kept');

  // The temporary file cannot be written: the change is refused and nothing changes.
  Directory('$file.tmp').createSync();
  r.refused(() => d.setLiked('more', true), 'saving when the disk refuses');
  r.expect(!d.isLiked('more') && !LocalLists(file).isLiked('more'), 'nothing changed in memory or on disk');
  Directory('$file.tmp').deleteSync();
  d.setLiked('more', true);
  r.expect(LocalLists(file).isLiked('more'), 'and it works again');
});

/// Likes and playlists travel in a backup, follow restored music, and damage is refused.
Future<List<String>> checkListsBackup() => _inTemp((tmp, r) async {
  final support = p.join(tmp.path, 'support');
  final music = p.join(tmp.path, 'Music');
  final song = File(p.join(music, 'Album', 'song é.flac'))..createSync(recursive: true);
  song.writeAsBytesSync(List.filled(300, 7));
  File(p.join(support, 'prefs.json'))
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode({'musicFolders': [music]}));
  final lists = LocalLists(p.join(support, localListsFileName));
  lists.setLiked(song.path, true, size: 300);
  final pl = lists.create('Voyage');
  lists.add(pl.id, [ListedTrack(song.path, size: 300), const ListedTrack('elsewhere', size: 1)]);

  final zip = p.join(tmp.path, 'full.zip');
  await createBackup(
    BackupOptions(supportDir: support, outPath: zip, musicFolders: [music], audioExtensions: const ['.flac'], withMusic: true),
  );
  r.expect(inspectBackup(zip).items.contains(localListsFileName), 'the backup carries the lists');

  final other = p.join(tmp.path, 'other-support');
  final dest = p.join(tmp.path, 'restored-music');
  await stageRestore(RestoreOptions(zipPath: zip, supportDir: other, musicDestination: dest));
  r.expect(!File(p.join(other, localListsFileName)).existsSync(), 'staged only: nothing replaced yet');
  final outcome = applyPendingRestore(other);
  r.expect(outcome?.ok == true && outcome!.items.contains(localListsFileName), 'applied');
  final restored = LocalLists(p.join(other, localListsFileName));
  final liked = restored.liked.isEmpty ? '' : restored.liked.single.path;
  r.expect(p.isWithin(dest, liked) && File(liked).existsSync(), 'the like points at the restored file ($liked)');
  final tracks = restored.playlist(pl.id)?.tracks ?? const <ListedTrack>[];
  r.expect(tracks.length == 2 && tracks.first.path == liked && tracks.last.path == 'elsewhere', 'so does the playlist');

  // A backup made before the lists existed leaves the present ones alone.
  File(p.join(support, localListsFileName)).deleteSync();
  final old = p.join(tmp.path, 'old.zip');
  await createBackup(BackupOptions(supportDir: support, outPath: old, musicFolders: [music], audioExtensions: const ['.flac']));
  r.expect(!inspectBackup(old).items.contains(localListsFileName), 'no lists, none in the backup');
  await stageRestore(RestoreOptions(zipPath: old, supportDir: other));
  applyPendingRestore(other);
  r.expect(LocalLists(p.join(other, localListsFileName)).liked.length == 1, 'the lists that were there stay');

  // Damaged lists inside a backup stop the restore.
  final bad = p.join(tmp.path, 'bad.zip');
  final encoder = ZipFileEncoder()..create(bad);
  encoder.addArchiveFile(
    ArchiveFile.string(
      'manifest.json',
      utf8.decode(ZipDecoder().decodeBytes(File(old).readAsBytesSync()).findFile('manifest.json')!.readBytes()!),
    ),
  );
  encoder.addArchiveFile(ArchiveFile.string('data/$localListsFileName', 'not json'));
  await encoder.close();
  final untouched = p.join(tmp.path, 'untouched-support');
  try {
    await stageRestore(RestoreOptions(zipPath: bad, supportDir: untouched));
    r.errors.add('damaged lists were accepted');
  } on BackupException {
    // Expected.
  }
  r.expect(readPendingRestore(untouched) == null, 'and nothing is left waiting');
});
