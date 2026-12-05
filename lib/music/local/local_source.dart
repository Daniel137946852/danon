// Local music source: scans folders the user picked and reads tags, covers and .lrc lyrics.
//
// ID conventions (meaningful only within this source):
//   song   = absolute file path
//   album  = 'al:' + album artist + '\x01' + album name (both case-folded)
//   artist = 'ar:' + artist name (folded)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart' as tags;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../l10n/danon.dart';
import '../../l10n/l10n.dart';
import '../../local_lists/store.dart';
import '../../plain_text.dart';
import '../../sort_order.dart';
import '../lrc.dart';
import '../models.dart';
import '../source.dart';
import 'file_tags.dart';
import 'mp3_info.dart';
import 'wav_tags.dart';

/// Extensions the local source can play → Stream.type.
const audioTypes = {
  '.mp3': 'mp3',
  '.flac': 'flac',
  '.m4a': 'm4a',
  '.mp4': 'm4a',
  '.aac': 'aac',
  '.ogg': 'ogg',
  '.opus': 'opus',
  '.wav': 'wav',
  '.aif': 'aiff',
  '.aiff': 'aiff',
  '.aifc': 'aiff',
  '.ape': 'ape',
};

/// Images in a folder treated as the album cover (case-insensitive).
const _coverNames = ['cover', 'folder', 'front', 'album', 'albumart'];
const _coverExts = ['.jpg', '.jpeg', '.png', '.webp'];

/// Folding for search and grouping: lowercase, trim, collapse whitespace.
/// FORK CHANGE: the pattern is only used on the few texts that need it, ten times faster: a search
/// goes through every song.
String fold(String s) {
  final t = s.toLowerCase().trim();
  for (var i = 0, last = 0; i < t.length; i++) {
    final c = t.codeUnitAt(i);
    if (c < 0x20 || c == 0x20 && last == 0x20 || c >= 0x80 && _spaces.hasMatch(t[i])) {
      return t.replaceAll(_spaces, ' ');
    }
    last = c;
  }
  return t;
}

final _spaces = RegExp(r'\s+');

/// A song in the scan results. Only primitive types, so it can cross isolates.
class LocalEntry {
  LocalEntry({
    required this.path,
    required this.title,
    required this.artists,
    required this.album,
    required this.albumArtist,
    required this.year,
    required this.disc,
    required this.number,
    required this.durationMs,
    required this.cover,
    required this.modified,
    this.size = 0,
    String? tagAlbumArtist,
    this.readAgain = false,
  }) : tagAlbumArtist = tagAlbumArtist ?? albumArtist;

  final String path, title, album, cover;

  /// Raw album artist from the file's tags (empty when absent). Kept separate from
  /// [albumArtist] so [_fillAlbumArtists] can recompute fallbacks after incremental scans.
  final String tagAlbumArtist;

  /// Filled in by [_fillAlbumArtists] after the scan when the tags don't have it.
  String albumArtist;
  final List<String> artists;
  final int year, disc, number, durationMs, size;
  final DateTime modified;

  /// FORK CHANGE: an earlier version may have missed its tags (local_index.dart).
  final bool readAgain;
}

class LocalSource extends Source {
  /// [folders]: folders to scan; [cacheDir]: where covers extracted from tags are stored.
  /// FORK CHANGE: [lists] keeps likes and playlists of local files.
  LocalSource({required this.folders, required this.cacheDir, this.lists});

  final List<String> folders;
  final String cacheDir;

  /// FORK CHANGE: likes and playlists of local files (see lib/local_lists/). Without it the
  /// source offers neither, as upstream.
  final LocalLists? lists;

  /// The id of the playlist that shows the liked songs.
  static const likedPlaylistId = 'liked';

  @override
  SourceInfo get info => SourceInfo(
    id: 'local',
    name: L.sourceLocal,
    navigation: [NavItem(builtin: 'home', title: L.sourceLocal, icon: 'note')],
  );

  @override
  late final Set<String> ops = {
    Op.home,
    Op.search,
    Op.library,
    Op.album,
    Op.artist,
    Op.lyrics,
    Op.stream,
    // FORK CHANGE
    if (lists != null) ...const [
      Op.liked,
      Op.isLiked,
      Op.like,
      Op.playlists,
      Op.playlist,
      Op.createPlaylist,
      Op.renamePlaylist,
      Op.deletePlaylist,
      Op.addToPlaylist,
      Op.removeFromPlaylist,
      Op.movePlaylistTrack,
    ],
  };

  @override
  Set<SearchKind> get searchKinds => const {
    SearchKind.tracks,
    SearchKind.albums,
    SearchKind.artists,
  };

  List<LocalEntry> _entries = const [];
  Map<String, LocalEntry> _byPath = const {};
  Map<String, List<LocalEntry>> _byAlbum = const {};
  Map<String, List<LocalEntry>> _byArtist = const {};
  Map<String, List<LocalEntry>> _byAlbumArtist = const {};

  /// When the album was added: the modification time of its newest file.
  Map<String, String> _albumAdded = const {};

  List<LocalEntry> get entries => _entries;
  int get trackCount => _entries.length;

  /// How long a folder may go without progress before its scan is abandoned. Calls like listing a
  /// directory or reading a file are synchronous, so on a stuck network drive they can block forever.
  static const stallTimeout = Duration(seconds: 30);

  final _cancel = Completer<void>();

  /// Folders skipped by the last [scan] because they couldn't be read or stopped making progress.
  List<String> unreadable = const [];

  /// Number of files whose audio tags were parsed by the last [scan] (cache misses).
  int lastScanParsedCount = 0;

  /// Stops a running [scan]: it throws [ScanCancelled] and the index stays as it was.
  void cancelScan() {
    if (!_cancel.isCompleted) _cancel.complete();
  }

  /// Populates the in-memory index from persisted entries belonging to [folders] without touching disk.
  void hydrate(Iterable<LocalEntry> entries) {
    final roots = {for (final f in folders) p.normalize(f)};
    final seen = <String>{};
    final list = <LocalEntry>[];
    for (final e in entries) {
      final path = p.normalize(e.path);
      if (!roots.any((r) => path == r || p.isWithin(r, path))) continue;
      if (!seen.add(path)) continue;
      list.add(_cloneEntry(e, path: path));
    }
    _fillAlbumArtists(list);
    _index(list);
  }

  /// Synchronous album list sorted by name, for fast shelf hydration.
  List<Album> get albums => sortedByPinyin(_albums(_entries), (a) => a.name);

  /// Synchronous track list for an album id.
  List<Track> tracksOfAlbum(String id) => [
    for (final e in _byAlbum[id] ?? const <LocalEntry>[]) track(e),
  ];

  /// Rescans all folders. Reading tags is synchronous IO, so each folder runs in its own
  /// background isolate. A folder that fails or stalls for [stall] is skipped and listed in
  /// [unreadable]; if [cached] has entries for that folder they are retained.
  /// When [forceFull] is false, files whose path, mtime, size and cover are unchanged reuse [cached].
  /// [onProgress] gets the number of files processed so far.
  Future<void> scan({
    void Function(int files)? onProgress,
    Duration stall = stallTimeout,
    Iterable<LocalEntry> cached = const [],
    bool forceFull = false,
  }) async {
    final folders = {for (final f in this.folders) p.normalize(f)};
    final cachedList = cached.toList();
    final folderCaches = <String, Map<String, LocalEntry>>{
      for (final folder in folders)
        folder: {
          for (final e in cachedList)
            if (p.normalize(e.path) == folder ||
                p.isWithin(folder, p.normalize(e.path)))
              p.normalize(e.path): _cloneEntry(e, path: p.normalize(e.path)),
        },
    };
    var done = 0;
    final results = await Future.wait([
      for (final folder in folders)
        _scanFolder(
          folder,
          cacheDir,
          forceFull ? const {} : folderCaches[folder]!,
          stall,
          _cancel.future,
          () {
            onProgress?.call(++done);
          },
        ),
    ]);
    if (_cancel.isCompleted) throw ScanCancelled();
    final failed = <String>[];
    final seen = <String>{};
    final list = <LocalEntry>[];
    var parsed = 0;
    for (final (i, folder) in folders.indexed) {
      final r = results[i];
      if (r == null) {
        failed.add(folder);
        // Keep cached entries for temporarily unreadable folders (e.g. disconnected drive).
        final retained = folderCaches[folder]!.values.toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final e in retained) {
          if (seen.add(e.path)) list.add(_cloneEntry(e));
        }
        continue;
      }
      parsed += r.parsedCount;
      for (final e in r.entries) {
        if (seen.add(e.path)) list.add(e);
      }
    }
    _fillAlbumArtists(list);
    unreadable = failed;
    lastScanParsedCount = parsed;
    _index(list);
  }

  void _index(List<LocalEntry> list) {
    _entries = list;
    _byPath = {for (final e in list) e.path: e};
    final byAlbum = <String, List<LocalEntry>>{};
    final byArtist = <String, List<LocalEntry>>{};
    final byAlbumArtist = <String, List<LocalEntry>>{};
    for (final e in list) {
      if (e.album.isNotEmpty) {
        (byAlbum[albumId(e)] ??= []).add(e);
        if (e.albumArtist.isNotEmpty) {
          (byAlbumArtist[artistId(e.albumArtist)] ??= []).add(e);
        }
      }
      for (final a in e.artists) {
        (byArtist[artistId(a)] ??= []).add(e);
      }
    }
    for (final ts in byAlbum.values) {
      ts.sort((a, b) {
        final c = a.disc.compareTo(b.disc);
        if (c != 0) return c;
        final n = a.number.compareTo(b.number);
        return n != 0 ? n : a.path.compareTo(b.path);
      });
    }
    _byAlbum = byAlbum;
    _byArtist = byArtist;
    _byAlbumArtist = byAlbumArtist;
    _albumAdded = {
      for (final MapEntry(:key, :value) in byAlbum.entries)
        key: value
            .map((e) => e.modified)
            .reduce((a, b) => a.isAfter(b) ? a : b)
            .toIso8601String(),
    };
  }

  static String albumId(LocalEntry e) =>
      'al:${fold(e.albumArtist)}\x01${fold(e.album)}';
  static String artistId(String name) => 'ar:${fold(name)}';

  String _uri(String path) => path.isEmpty ? '' : Uri.file(path).toString();

  String _albumCover(LocalEntry e) {
    if (e.cover.isNotEmpty) return e.cover;
    for (final track in _byAlbum[albumId(e)] ?? const <LocalEntry>[]) {
      if (track.cover.isNotEmpty) return track.cover;
    }
    return '';
  }

  Album _album(LocalEntry e, {bool withAlbumCover = false}) => e.album.isEmpty
      ? const Album(id: '', name: '')
      : Album(
          id: albumId(e),
          name: e.album,
          imageUrl: _uri(withAlbumCover ? _albumCover(e) : e.cover),
          artists: e.albumArtist.isEmpty
              ? const []
              : [Artist(id: artistId(e.albumArtist), name: e.albumArtist)],
          released: e.year > 0 ? '${e.year}' : '',
          added: _albumAdded[albumId(e)] ?? '',
        );

  Track track(LocalEntry e) => Track(
    id: e.path,
    source: id,
    name: e.title,
    artists: [for (final a in e.artists) Artist(id: artistId(a), name: a)],
    album: _album(e),
    duration: e.durationMs,
    added: e.modified.toIso8601String(),
  );

  List<Album> _albums(Iterable<LocalEntry> es) {
    final seen = <String>{};
    return [
      for (final e in es)
        if (e.album.isNotEmpty && seen.add(albumId(e)))
          _album(e, withAlbumCover: true),
    ];
  }

  List<Artist> _artists() {
    final names = <String, String>{};
    for (final e in _entries) {
      for (final a in e.artists) {
        names.putIfAbsent(artistId(a), () => a);
      }
    }
    final list = [
      for (final m in names.entries) Artist(id: m.key, name: m.value),
    ];
    sortByPinyin(list, (a) => a.name);
    return list;
  }

  @override
  Future<Browse> home() async {
    final recent = List.of(_entries)
      ..sort((a, b) => b.modified.compareTo(a.modified));
    final albums = _albums(_entries);
    sortByPinyin(albums, (a) => a.name);
    return Browse(
      title: L.sourceLocal,
      subtitle: L.countSongs(trackCount),
      sections: [
        Section(
          title: L.localRecentlyAdded,
          tracks: [for (final e in recent.take(30)) track(e)],
          empty: L.localEmptyHint,
        ),
        Section(title: L.tabAlbums, albums: albums),
        Section(title: L.tabArtists, artists: _artists()),
      ],
    );
  }

  static const pageSize = 50;

  @override
  Future<SearchResult> search(
    String query,
    SearchKind kind, {
    int offset = 0,
  }) async {
    // FORK CHANGE: accents and styled letters do not matter (plain_text.dart).
    final q = plainText(fold(query));
    if (q.isEmpty) return const SearchResult();
    bool hit(String s) => plainText(fold(s)).contains(q);

    List<T> page<T>(List<T> all) => all.skip(offset).take(pageSize).toList();
    bool more(int n) => offset + pageSize < n;

    switch (kind) {
      case SearchKind.tracks:
        final all = [
          for (final e in _entries)
            if (hit(e.title) || e.artists.any(hit) || hit(e.album)) e,
        ];
        // FORK CHANGE: then the songs that have every word somewhere ("the artist the title").
        final words = plainWords(q);
        if (words.length > 1) {
          final found = all.toSet();
          all.addAll([
            for (final e in _entries)
              if (!found.contains(e) && _hasWords(e, words)) e,
          ]);
        }
        return SearchResult(
          tracks: page(all).map(track).toList(),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.albums:
        final all = _albums(
          _entries.where((e) => hit(e.album) || hit(e.albumArtist)),
        );
        return SearchResult(
          albums: page(all),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.artists:
        final all = _artists().where((a) => hit(a.name)).toList();
        return SearchResult(
          artists: page(all),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.playlists:
      case SearchKind.shows:
        return const SearchResult();
    }
  }

  static bool _hasWords(LocalEntry e, List<String> words) {
    final own = plainWords(plainText([e.title, ...e.artists, e.album].join(' ')));
    return words.every((w) => own.any((o) => o.startsWith(w)));
  }

  /// The whole local library is returned at once.
  @override
  Future<SearchResult> library(SearchKind kind, {int offset = 0}) async {
    if (offset > 0) return const SearchResult();
    return switch (kind) {
      SearchKind.tracks => SearchResult(tracks: _entries.map(track).toList()),
      SearchKind.albums => SearchResult(albums: _albums(_entries)),
      SearchKind.artists => SearchResult(artists: _artists()),
      _ => const SearchResult(),
    };
  }

  @override
  Future<AlbumPage> album(String id) async {
    final es = _byAlbum[id];
    if (es == null) throw SourceError(SourceErrorKind.failed, L.albumNotFound);
    return AlbumPage(
      album: _album(es.first, withAlbumCover: true),
      tracks: es.map(track).toList(),
    );
  }

  @override
  Future<ArtistPage> artist(String id) async {
    final es = _byArtist[id] ?? const [];
    final albumEs = _byAlbumArtist[id] ?? const [];
    if (es.isEmpty && albumEs.isEmpty) {
      throw SourceError(SourceErrorKind.failed, L.localArtistNotFound);
    }
    final name = es.isNotEmpty
        ? es.first.artists.firstWhere((a) => artistId(a) == id)
        : albumEs.first.albumArtist;
    final albums = _albums([...es, ...albumEs])
      ..sort((a, b) => b.released.compareTo(a.released));
    return ArtistPage(
      artist: Artist(id: id, name: name),
      tracks: es.map(track).toList(),
      albums: albums,
    );
  }

  // ───── FORK CHANGE: liked songs and playlists ─────
  // Files that are not in the library right now (deleted, moved, a folder taken out of it) stay
  // in the lists, shown as songs that cannot be played, and come back with it.

  LocalLists get _lists =>
      lists ?? (throw const SourceError(SourceErrorKind.unsupported));

  /// Runs a change of the lists, turning its failure into words for the person.
  T _saved<T>(T Function(LocalLists lists) change) {
    final l = _lists;
    try {
      return change(l);
    } on ListsException catch (e) {
      throw SourceError(SourceErrorKind.failed, trMessage(e.message));
    }
  }

  ListedTrack _listed(String path) => ListedTrack(path, size: _byPath[path]?.size ?? 0);

  /// The songs of [list]; "added" is when they joined it.
  List<Track> _listTracks(List<ListedTrack> list) => [
    for (final t in list)
      _addedAt(
        switch (_byPath[t.path]) {
          final e? => track(e),
          null => _away(t.path),
        },
        t.addedMs,
      ),
  ];

  /// A song whose file is not in the library: only its name is known.
  Track _away(String path) {
    final (artist, title) = _fromFilename(p.basenameWithoutExtension(path));
    return Track(
      id: path,
      source: id,
      name: title,
      artists: [if (artist.isNotEmpty) Artist(id: '', name: artist)],
      unavailable: true,
    );
  }

  Track _addedAt(Track t, int ms) => ms <= 0
      ? t
      : Track(
          id: t.id,
          source: t.source,
          name: t.name,
          artists: t.artists,
          album: t.album,
          duration: t.duration,
          unavailable: t.unavailable,
          added: DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String(),
        );

  Playlist _playlistOf(
    String id,
    String name,
    List<ListedTrack> list, {
    bool fixed = false,
    bool withTracks = false,
  }) {
    var cover = '';
    for (final t in list) {
      if (_byPath[t.path] case final e?) cover = _albumCover(e);
      if (cover.isNotEmpty) break;
    }
    return Playlist(
      id: id,
      name: name,
      imageUrl: _uri(cover),
      trackCount: list.length,
      mine: true,
      fixed: fixed,
      tracks: withTracks ? _listTracks(list) : const [],
    );
  }

  static String get _likedName => tr('Liked Songs');

  @override
  Future<TrackPage> liked({int offset = 0}) async =>
      offset > 0 ? const TrackPage() : TrackPage(tracks: _listTracks(_lists.liked));

  @override
  Future<Map<String, bool>> isLiked(List<String> ids) async {
    final all = {for (final t in _lists.liked) t.path};
    return {for (final id in ids) id: all.contains(id)};
  }

  @override
  Future<void> like(String id, bool on) async =>
      _saved((l) => l.setLiked(id, on, size: _byPath[id]?.size ?? 0));

  @override
  Future<List<Playlist>> playlists() async {
    final l = _lists;
    return [
      if (l.liked.isNotEmpty)
        _playlistOf(likedPlaylistId, _likedName, l.liked, fixed: true),
      for (final p in l.playlists) _playlistOf(p.id, p.name, p.tracks),
    ];
  }

  @override
  Future<Playlist> playlist(String id) async {
    final l = _lists;
    if (id == likedPlaylistId) {
      return _playlistOf(id, _likedName, l.liked, fixed: true, withTracks: true);
    }
    final p = l.playlist(id);
    if (p == null) {
      throw SourceError(SourceErrorKind.failed, tr('This playlist no longer exists.'));
    }
    return _playlistOf(p.id, p.name, p.tracks, withTracks: true);
  }

  @override
  Future<Playlist> createPlaylist(String name) async => _saved((l) {
    final p = l.create(name);
    return _playlistOf(p.id, p.name, p.tracks);
  });

  @override
  Future<void> renamePlaylist(String id, String name) async =>
      _saved((l) => l.rename(id, name));

  @override
  Future<void> deletePlaylist(String id) async => _saved((l) => l.delete(id));

  @override
  Future<void> addToPlaylist(String id, List<String> trackIds) async =>
      _saved((l) => l.add(id, trackIds.map(_listed)));

  @override
  Future<void> removeFromPlaylist(String id, List<String> trackIds) async =>
      _saved((l) => l.remove(id, trackIds));

  @override
  Future<void> movePlaylistTrack(String id, int from, int to) async =>
      _saved((l) => l.move(id, from, to));

  /// Files that were not there when they were needed.
  final gone = <String>{};

  @override
  Future<AudioStream> stream(String id, {String quality = 'high'}) async {
    final e = _byPath[id];
    // FORK CHANGE: not existsSync, which freezes the window when a network drive is gone.
    final there = e != null && await File(id).exists();
    there ? gone.remove(id) : gone.add(id);
    if (!there) {
      throw SourceError(SourceErrorKind.unavailable, L.localFileMovedOrDeleted);
    }
    return AudioStream(
      url: Uri.file(id).toString(),
      type: audioTypes[p.extension(id).toLowerCase()] ?? '',
      quality: 'lossless',
      size: File(id).lengthSync(),
    );
  }

  // FORK CHANGE: asked for tracks that have no lyrics of their own, when the person turned on
  // online lyrics (see lib/lyrics/). Null in upstream's tests and when nothing is wired.
  static Future<Lyrics?> Function(LocalEntry entry)? onlineLyrics;

  /// Looks for a .lrc with the same name (and a .trans.lrc translation) first, then lyrics embedded in the tags.
  /// FORK CHANGE: then, if still none and online lyrics are on, LRCLIB.
  @override
  Future<Lyrics> lyrics(String id) async {
    final own = await _ownLyrics(id);
    if (own.lines.isNotEmpty || parseLrc(own.lrc).isNotEmpty) return own;
    final ask = onlineLyrics;
    final entry = _byPath[id];
    if (ask == null || entry == null) return own;
    try {
      return await ask(entry) ?? own;
    } catch (_) {
      return own;
    }
  }

  // Not a closure of this object: see the note in lib/backup/ui/backup_tab.dart.
  static Future<Lyrics> _ownLyrics(String id) => Isolate.run(() => _readOwnLyrics(id));

  static Lyrics _readOwnLyrics(String id) {
    final base = p.withoutExtension(id);
    final lrc = _readSidecar(base, '.lrc');
    if (lrc != null) {
      return Lyrics(
        lrc: lrc,
        translation: _readSidecar(base, '.trans.lrc') ?? '',
      );
    }
    String embedded;
    try {
      embedded = tags.readMetadata(File(id)).lyrics ?? '';
    } catch (_) {
      embedded = '';
    }
    // FORK CHANGE: the tags the library does not read (file_tags.dart).
    if (parseLrc(embedded).isEmpty) {
      embedded = readFileTags(File(id), cover: false)?.lyrics ?? '';
    }
    // Embedded lyrics may be plain text (no timestamps); then treat it as having no line-by-line lyrics.
    if (parseLrc(embedded).isEmpty) return const Lyrics();
    return Lyrics(lrc: embedded);
  }

  static String? _readSidecar(String base, String extension) {
    final exactPath = '$base$extension';
    final exact = _readText(exactPath);
    if (exact != null) return exact;

    final stem = p.basename(base);
    try {
      for (final entry in Directory(
        p.dirname(base),
      ).listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        if (name == '$stem$extension' || !name.startsWith(stem)) continue;
        if (name.substring(stem.length).toLowerCase() != extension) continue;
        final text = _readText(entry.path);
        if (text != null) return text;
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  static String? _readText(String path) {
    final f = File(path);
    var bytes = Uint8List(0);
    try {
      if (!f.existsSync()) return null;
      bytes = f.readAsBytesSync();
      if (bytes.length >= 2) {
        final data = ByteData.sublistView(bytes);
        final endian = switch (data.getUint16(0)) {
          0xfffe => Endian.little,
          0xfeff => Endian.big,
          _ => null,
        };
        if (endian != null) {
          final text = String.fromCharCodes([
            for (var i = 2; i + 1 < bytes.length; i += 2)
              data.getUint16(i, endian),
            if (bytes.length.isOdd) 0xfffd,
          ]);
          return String.fromCharCodes(
            text.runes.map((r) => r >= 0xd800 && r <= 0xdfff ? 0xfffd : r),
          );
        }
      }
      final hasUtf8Bom =
          bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf;
      return utf8.decode(bytes, allowMalformed: hasUtf8Bom);
    } on FileSystemException {
      return null;
    } on FormatException {
      // FORK CHANGE: French (and other Western) lyrics saved by old programs.
      return looksWestern(bytes) ? westernText(bytes) : null;
      // other non-UTF-8 LRC (e.g. GBK) isn't supported yet
    }
  }
}

// ───────────── Scanning (runs in background isolates) ─────────────

/// Thrown by [LocalSource.scan] after [LocalSource.cancelScan].
class ScanCancelled implements Exception {}

/// Worker → main isolate: the finished folder.
class _Done {
  const _Done(this.entries, this.parsedCount);
  final List<LocalEntry> entries;
  final int parsedCount;
}

/// Scans one folder in its own isolate. Returns null when it fails or makes no progress for [stall];
/// the isolate is killed then, since a call blocked on IO can't be interrupted any other way.
Future<_Done?> _scanFolder(
  String folder,
  String cacheDir,
  Map<String, LocalEntry> cached,
  Duration stall,
  Future<void> cancel,
  void Function() onFile,
) async {
  final port = ReceivePort();
  final result = Completer<_Done?>();
  Isolate? iso;
  Timer? watchdog;
  void finish(_Done? r) {
    if (result.isCompleted) return;
    watchdog?.cancel();
    port.close();
    iso?.kill(priority: Isolate.immediate);
    result.complete(r);
  }

  void arm() {
    watchdog?.cancel();
    watchdog = Timer(stall, () => finish(null));
  }

  unawaited(cancel.then((_) => finish(null)));
  arm();
  port.listen((msg) {
    switch (msg) {
      case final _Done done:
        finish(done);
      case 1:
        onFile();
        arm();
      case 0:
        arm();
      default:
        finish(null); // uncaught error (a [message, stack] list) or exit without a result (null)
    }
  });
  try {
    iso = await Isolate.spawn(
      _folderWorker,
      (port.sendPort, folder, cacheDir, cached),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    if (result.isCompleted) iso.kill(priority: Isolate.immediate);
  } catch (_) {
    finish(null);
  }
  return result.future;
}

/// Runs in the worker isolate. Sends 0 for each directory listed and 1 for each file processed
/// (both reset the watchdog), then [_Done] with every recognised audio file. Files whose tags
/// can't be read are included too, falling back to the file name.
void _folderWorker((SendPort, String, String, Map<String, LocalEntry>) args) {
  final (out, folder, cacheDir, cached) = args;
  final root = Directory(folder);
  // A missing folder (e.g. a default that doesn't exist) is just empty.
  if (!root.existsSync()) {
    // FORK CHANGE: but a whole drive that is gone was unplugged: its folder can't be read, and
    // its songs are kept. Upstream forgot them, then read all their tags again.
    if (!Directory(p.rootPrefix(folder)).existsSync()) {
      throw FileSystemException('The drive is not there', folder);
    }
    return out.send(const _Done([], 0));
  }
  final files = <File>[];
  _walk(root, files, () => out.send(0), isRoot: true);
  files.sort((a, b) => a.path.compareTo(b.path));
  final folderCovers = <String, String>{};
  final tagCovers = <String, String>{}; // album key → extracted cover
  final entries = <LocalEntry>[];
  var parsedCount = 0;
  for (final f in files) {
    final path = p.normalize(f.absolute.path);
    // FORK CHANGE: a file gone since the folder was listed is left out, and a file that makes a
    // reader fail keeps its name and is read again next time. Upstream lost the whole folder for
    // one such file (this isolate died: no new songs, an empty library at the first scan), and
    // saved a gone file with a size of -1, which made the next start throw the whole index away.
    final stat = f.statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      out.send(1);
      continue;
    }
    (LocalEntry, bool) done;
    try {
      done = _entry(f, stat, path, cacheDir, folderCovers, tagCovers, cached[path]);
    } catch (_) {
      final (artist, title) = _fromFilename(p.basenameWithoutExtension(path));
      done = (
        LocalEntry(
          path: path,
          title: title,
          artists: [if (artist.isNotEmpty) artist],
          album: '',
          albumArtist: '',
          year: 0,
          disc: 0,
          number: 0,
          durationMs: 0,
          cover: '',
          modified: stat.modified,
          size: stat.size,
          readAgain: true,
        ),
        true,
      );
    }
    final (entry, parsed) = done;
    if (parsed) parsedCount++;
    entries.add(entry);
    out.send(1);
  }
  out.send(_Done(entries, parsedCount));
}

/// Collects audio files under [dir]. Hidden subdirectories and unreadable subfolders are skipped;
/// an unreadable root throws.
void _walk(
  Directory dir,
  List<File> out,
  void Function() onDir, {
  bool isRoot = false,
}) {
  final List<FileSystemEntity> items;
  try {
    items = dir.listSync(followLinks: false);
  } on FileSystemException {
    if (isRoot) rethrow;
    return;
  }
  onDir();
  for (final e in items) {
    if (e is Directory) {
      if (!p.basename(e.path).startsWith('.')) {
        _walk(e, out, onDir);
      }
    } else if (e is File &&
        audioTypes.containsKey(p.extension(e.path).toLowerCase()) &&
        // macOS resource fork files
        !p.basename(e.path).startsWith('._')) {
      out.add(e);
    }
  }
}

final _discFolder = RegExp(r'^(?:cd|disc|disk)\s*(\d+)$', caseSensitive: false);

({String folder, int? disc}) _albumLocation(String dir) {
  final number = _discFolder.firstMatch(p.basename(dir))?.group(1);
  return number == null
      ? (folder: dir, disc: null)
      : (folder: p.dirname(dir), disc: int.tryParse(number));
}

LocalEntry _cloneEntry(LocalEntry e, {String? path, String? cover}) =>
    LocalEntry(
      path: path ?? e.path,
      title: e.title,
      artists: List.of(e.artists),
      album: e.album,
      albumArtist: e.tagAlbumArtist,
      tagAlbumArtist: e.tagAlbumArtist,
      year: e.year,
      disc: e.disc,
      number: e.number,
      durationMs: e.durationMs,
      cover: cover ?? e.cover,
      modified: e.modified,
      size: e.size,
      readAgain: e.readAgain,
    );

/// The folder an album lives in. Per-disc subfolders like CD1 or Disc 2 count as the parent,
/// so multi-disc albums aren't split.
String albumDir(String path) => _albumLocation(p.dirname(path)).folder;

/// Fill missing album artists from an unambiguous tag in the same folder and album.
/// Otherwise, use the most frequent track artist among the untagged tracks so compilations stay together.
void _fillAlbumArtists(List<LocalEntry> entries) {
  final groups = <(String, String), List<LocalEntry>>{};
  for (final e in entries) {
    e.albumArtist = e.tagAlbumArtist;
    if (e.album.isEmpty) continue;
    (groups[(albumDir(e.path), fold(e.album))] ??= []).add(e);
  }
  for (final g in groups.values) {
    final tagged = <String, String>{};
    final untagged = <LocalEntry>[];
    final counts = <String, int>{};
    for (final e in g) {
      if (e.albumArtist.isNotEmpty) {
        tagged.putIfAbsent(fold(e.albumArtist), () => e.albumArtist);
      } else {
        untagged.add(e);
        if (e.artists.isNotEmpty) {
          counts[e.artists.first] = (counts[e.artists.first] ?? 0) + 1;
        }
      }
    }
    final artist = tagged.length == 1
        ? tagged.values.single
        : counts.isEmpty
        ? ''
        : counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    for (final e in untagged) {
      e.albumArtist = artist;
    }
  }
}

tags.AudioMetadata _readScanMetadata(File file) {
  // The generic MP3 mapping treats TPE2 as the track artist. The public
  // format-specific metadata keeps TPE1 and TPE2 separate.
  final mp3 = p.extension(file.path).toLowerCase() == '.mp3'
      ? tags.readAllMetadata(file, getImage: true)
      : null;
  if (mp3 is tags.Mp3Metadata) {
    return tags.AudioMetadata(
        file: file,
        title: mp3.songName,
        artist: _clean(mp3.leadPerformer) ?? mp3.originalArtist,
        album: mp3.album,
        albumArtist: mp3.bandOrOrchestra,
        year: DateTime(mp3.originalReleaseYear ?? mp3.year ?? 0),
        discNumber: mp3.discNumber,
        trackNumber: mp3.trackNumber,
        duration: mp3.duration,
      )
      ..pictures = mp3.pictures
      ..performers.addAll(mp3.customMetadata['GUEST ARTIST']?.split('/') ?? []);
  }
  return tags.readMetadata(file, getImage: true);
}

(LocalEntry, bool) _entry(
  File f,
  FileStat stat,
  String path,
  String cacheDir,
  Map<String, String> folderCovers,
  Map<String, String> tagCovers,
  LocalEntry? cached,
) {
  final dir = p.dirname(path);
  final (folder: albumFolder, disc: folderDisc) = _albumLocation(dir);
  String coverIn(String folder) =>
      folderCovers.putIfAbsent(folder, () => _folderCover(folder));
  var folderCover = coverIn(dir);
  if (folderCover.isEmpty && albumFolder != dir) {
    folderCover = coverIn(albumFolder);
  }

  final isWav = p.extension(path).toLowerCase() == '.wav';
  final isAiff = audioTypes[p.extension(path).toLowerCase()] == 'aiff';
  if (cached != null &&
      cached.modified.millisecondsSinceEpoch ==
          stat.modified.millisecondsSinceEpoch &&
      cached.size == stat.size &&
      // FORK CHANGE: what an earlier version read wrongly is read again.
      !cached.readAgain &&
      !((isWav || isAiff) && _readWrongly(cached))) {
    if (folderCover.isNotEmpty) {
      // Folder covers always take precedence over embedded art, so tags don't need re-reading.
      return (_cloneEntry(cached, path: path, cover: folderCover), false);
    }
    if (cached.cover.isEmpty ||
        (p.isWithin(cacheDir, cached.cover) &&
            File(cached.cover).existsSync())) {
      return (_cloneEntry(cached, path: path), false);
    }
  }

  tags.AudioMetadata? m;
  try {
    m = _readScanMetadata(f);
  } catch (_) {
    m = null;
  }

  // FORK CHANGE: the text of WAV and AIFF files and the length of WAV files, which the
  // library gets wrong (wav_tags.dart). A readable value from an ID3 tag still comes first.
  final wav = isWav ? readWavTags(f) : (isAiff ? readAiffTags(f) : null);
  String? text(String? ofFile, String? ofLibrary) {
    final library = _clean(ofLibrary);
    if (ofFile == null || wav == null) return library;
    return wav.hasId3 && library != null && !looksGarbled(library) ? library : _clean(ofFile);
  }

  // FORK CHANGE: the files whose tags the library cannot read (file_tags.dart).
  final isFlac = p.extension(path).toLowerCase() == '.flac';
  final own = _misread(m, path) || isFlac && startsWithId3(f) ? readFileTags(f) : null;

  final (fileArtist, fileTitle) = _fromFilename(
    p.basenameWithoutExtension(path),
  );
  final title = own?.title ?? text(wav?.title, m?.title) ?? fileTitle;
  var artists = splitArtists(own?.artist ?? text(wav?.artist, m?.artist) ?? '');
  if (artists.isEmpty && m != null) {
    artists = [for (final s in m.performers) ...splitArtists(s)];
  }
  if (artists.isEmpty && fileArtist.isNotEmpty) artists = [fileArtist];
  final album = own?.album ?? text(wav?.album, m?.album) ?? '';
  final albumArtist = own?.albumArtist ?? _clean(m?.albumArtist) ?? '';

  final isMp3 = p.extension(path).toLowerCase() == '.mp3';
  var duration =
      (isMp3 ? infoHeaderDuration(f) : null) ??
      (isFlac || m == null ? own?.duration : null) ??
      m?.duration;
  if (duration == null || duration == Duration.zero) duration = wav?.duration;

  var cover = folderCover;
  final pictures = m != null && m.pictures.isNotEmpty
      ? m.pictures
      : [if (own?.cover case final c?) tags.Picture(c, _pictureType(c), tags.PictureType.coverFront)];
  if (cover.isEmpty && pictures.isNotEmpty) {
    // The album artist may not be settled yet, so deduplicate by folder + album name.
    final key = album.isEmpty ? path : '$albumFolder\x01${fold(album)}';
    cover = tagCovers[key] ??= _saveCover(pictures, key, cacheDir);
  }

  final rawAlbumArtist = album.isEmpty ? '' : albumArtist;
  return (
    LocalEntry(
      path: path,
      title: title,
      artists: artists,
      album: album,
      albumArtist: rawAlbumArtist,
      tagAlbumArtist: rawAlbumArtist,
      year: _known(own?.year) ?? m?.year?.year ?? 0,
      disc: _known(own?.disc) ?? m?.discNumber ?? folderDisc ?? 0,
      number: _known(own?.number) ?? m?.trackNumber ?? 0,
      durationMs: duration?.inMilliseconds ?? 0,
      cover: cover,
      modified: stat.modified,
      size: stat.size,
    ),
    true,
  );
}

/// FORK CHANGE: whether the tag library could not read the file at [path], found nothing in it, or
/// not what was written.
bool _misread(tags.AudioMetadata? m, String path) {
  if (const ['wav', 'aiff', 'ape'].contains(audioTypes[p.extension(path).toLowerCase()])) return false;
  final texts = [m?.title, m?.artist, m?.album, m?.albumArtist].nonNulls;
  return texts.isEmpty || texts.any(looksMisread);
}

int? _known(int? n) => n == 0 ? null : n;

String _pictureType(Uint8List b) => switch (b[0]) {
  0x89 => 'image/png',
  0x52 => 'image/webp',
  _ => 'image/jpeg',
};

/// FORK CHANGE: no length, or text that looks like UTF-8 read as Latin-1.
bool _readWrongly(LocalEntry e) =>
    e.durationMs == 0 || [e.title, e.album, ...e.artists].any(looksGarbled);

String? _clean(String? s) {
  final t = s?.replaceAll('\x00', '').trim();
  return t == null || t.isEmpty ? null : t;
}

/// Guesses from the file name when there are no tags: "01. Artist - Title" → (artist, title).
(String, String) _fromFilename(String name) {
  final n = name.replaceFirst(RegExp(r'^\d{1,3}[\s.\-_]+'), '');
  final i = n.indexOf(' - ');
  if (i <= 0) return ('', n.trim());
  return (n.substring(0, i).trim(), n.substring(i + 3).trim());
}

/// Splits multiple artists. A slash only separates names when surrounded by whitespace.
List<String> splitArtists(String s) => [
  for (final part in s.split(RegExp(r'[;、\x00]|(?<=\s)/(?=\s)')))
    if (part.trim().isNotEmpty) part.trim(),
];

String _folderCover(String dir) {
  try {
    for (final f in Directory(dir).listSync().whereType<File>()) {
      final ext = p.extension(f.path).toLowerCase();
      final base = p.basenameWithoutExtension(f.path).toLowerCase();
      if (_coverExts.contains(ext) && _coverNames.contains(base)) return f.path;
    }
  } on FileSystemException {
    // No permission or similar: treat as no cover
  }
  return '';
}

/// Writes the cover from the tags to the cache directory, once per album. Prefers images of the "cover" type.
String _saveCover(List<tags.Picture> pics, String key, String cacheDir) {
  final pic = pics.firstWhere(
    (x) => x.pictureType == tags.PictureType.coverFront,
    orElse: () => pics.first,
  );
  final ext = switch (pic.mimetype.toLowerCase()) {
    'image/png' => '.png',
    'image/webp' => '.webp',
    _ => '.jpg',
  };
  final digest = sha256.convert(pic.bytes);
  final file = File(p.join(cacheDir, 'covers', '${fnv1a(key)}-$digest$ext'));
  try {
    if (!file.existsSync() || file.lengthSync() != pic.bytes.length) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(pic.bytes, flush: true);
    }
    return file.path;
  } on FileSystemException {
    return '';
  }
}

/// 64-bit FNV-1a, used to give cache files stable names.
String fnv1a(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in s.codeUnits) {
    h ^= c;
    h *= 0x100000001b3; // wraps at 64 bits
  }
  // Dart ints are signed; output high and low 32 bits separately to avoid a minus sign.
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return hex((h >>> 32) & 0xFFFFFFFF) + hex(h & 0xFFFFFFFF);
}
