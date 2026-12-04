// Danon: likes, saved albums and playlists of local files. Pure Dart (no Flutter imports).
//
// YesPlayMusic has the screens for liked songs and playlists, but only streaming plugins can
// keep them: for local files nothing was saved. They live in `<support dir>/local-library.json`.
// A track is remembered by its path and its size, so that it can be found again after the
// music was moved (see backup/relink.dart). The file is written atomically, with a `.bak`
// copy refreshed at most every six hours; a file that cannot be read is set aside as
// `.corrupt-<date>` and never overwritten.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

const int localListsVersion = 1;
const String localListsFileName = 'local-library.json';

/// One track of the liked songs or of a playlist.
class ListedTrack {
  const ListedTrack(this.path, {this.size = 0, this.addedMs = 0});

  final String path;

  /// Size in bytes when it was added; 0 when unknown.
  final int size;

  /// When it was liked or added to the playlist.
  final int addedMs;

  ListedTrack movedTo(String newPath) => ListedTrack(newPath, size: size, addedMs: addedMs);

  Map<String, Object?> toJson() => {'p': path, 's': size, 't': addedMs};

  static ListedTrack? fromJson(Object? j) {
    if (j is! Map) return null;
    final path = j['p'];
    if (path is! String || path.isEmpty) return null;
    final size = j['s'];
    final at = j['t'];
    return ListedTrack(
      path,
      size: size is num ? size.toInt() : 0,
      addedMs: at is num ? at.toInt() : 0,
    );
  }
}

class LocalPlaylist {
  LocalPlaylist({
    required this.id,
    required this.name,
    required this.createdMs,
    List<ListedTrack>? tracks,
  }) : tracks = tracks ?? <ListedTrack>[];

  final String id;
  String name;
  final int createdMs;
  final List<ListedTrack> tracks;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdMs': createdMs,
    'tracks': [for (final t in tracks) t.toJson()],
  };

  static LocalPlaylist? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    final name = j['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    final created = j['createdMs'];
    return LocalPlaylist(
      id: id,
      name: name,
      createdMs: created is num ? created.toInt() : 0,
      tracks: _tracks(j['tracks']),
    );
  }
}

/// The valid entries of [list], each path once: one damaged entry must not cost the others.
List<ListedTrack> _tracks(Object? list) {
  final seen = <String>{};
  final out = <ListedTrack>[];
  if (list is List) {
    for (final x in list) {
      final t = ListedTrack.fromJson(x);
      if (t != null && seen.add(t.path)) out.add(t);
    }
  }
  return out;
}

/// The content of the file.
class LocalListsData {
  LocalListsData({List<ListedTrack>? liked, List<LocalPlaylist>? playlists, List<String>? albums})
    : liked = liked ?? <ListedTrack>[],
      playlists = playlists ?? <LocalPlaylist>[],
      albums = albums ?? <String>[];

  /// Newest first.
  final List<ListedTrack> liked;

  /// Newest first.
  final List<LocalPlaylist> playlists;

  /// Ids of the saved albums. They are made from the tags, so moving files keeps them.
  final List<String> albums;

  /// Throws [FormatException] when [text] is not a list file this version understands.
  static LocalListsData decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['version'] != localListsVersion || j['liked'] is! List || j['playlists'] is! List) {
      throw const FormatException('Unknown likes and playlists format');
    }
    final ids = <String>{};
    final saved = j['albums'];
    return LocalListsData(
      liked: _tracks(j['liked']),
      playlists: [
        for (final x in j['playlists'] as List)
          if (LocalPlaylist.fromJson(x) case final p? when ids.add(p.id)) p,
      ],
      albums: <String>{
        if (saved is List)
          for (final x in saved)
            if (x is String && x.isNotEmpty) x,
      }.toList(),
    );
  }

  String encode() => jsonEncode({
    'version': localListsVersion,
    'liked': [for (final t in liked) t.toJson()],
    'playlists': [for (final p in playlists) p.toJson()],
    'albums': albums,
  });

  /// Every file mentioned, with its size (0 when unknown).
  Map<String, int> knownFiles() {
    final out = <String, int>{};
    for (final list in [liked, for (final p in playlists) p.tracks]) {
      for (final t in list) {
        if ((out[t.path] ?? 0) == 0) out[t.path] = t.size;
      }
    }
    return out;
  }

  /// Follows files to their new places ([moved]: old path to new path). Returns how many
  /// entries changed.
  int relink(Map<String, String> moved) {
    var n = 0;
    void apply(List<ListedTrack> list) {
      final out = <ListedTrack>[];
      final seen = <String>{
        for (final t in list)
          if (!moved.containsKey(t.path)) t.path,
      };
      for (final t in list) {
        final to = moved[t.path];
        if (to == null) {
          out.add(t);
          continue;
        }
        n++;
        // Already listed at its new place: that entry stays, this one goes.
        if (seen.add(to)) out.add(t.movedTo(to));
      }
      list
        ..clear()
        ..addAll(out);
    }

    apply(liked);
    for (final p in playlists) {
      apply(p.tracks);
    }
    return n;
  }

  /// Removes every mention of [paths]. Returns how many entries went.
  int forget(Set<String> paths) {
    var n = 0;
    void apply(List<ListedTrack> list) {
      final before = list.length;
      list.removeWhere((t) => paths.contains(t.path));
      n += before - list.length;
    }

    apply(liked);
    for (final p in playlists) {
      apply(p.tracks);
    }
    return n;
  }
}

/// A change that could not be made or saved, in words for the person.
class ListsException implements Exception {
  const ListsException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The likes and playlists kept in the file at [path]. Reads it on first use. Every change
/// is on disk when the call returns; when saving fails nothing changes.
class LocalLists {
  LocalLists(this.path, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final String path;
  final DateTime Function() _clock;

  /// How often the `.bak` copy is refreshed.
  static const backupEvery = Duration(hours: 6);

  LocalListsData? _data;

  /// The unreadable file could not be set aside: nothing may be written over it.
  bool _blocked = false;

  /// Where a file that could not be read was moved, if that happened.
  String? setAside;

  /// The `.bak` copy was used in place of an unreadable file.
  bool fromBackup = false;

  File get _file => File(path);
  File get _backup => File('$path.bak');

  LocalListsData? _tryRead(File f) {
    try {
      return LocalListsData.decode(f.readAsStringSync());
    } on Object {
      return null;
    }
  }

  LocalListsData _load() {
    final loaded = _data;
    if (loaded != null) return loaded;
    if (!_file.existsSync()) return _data = LocalListsData();
    final ok = _tryRead(_file);
    if (ok != null) return _data = ok;
    final aside = '$path.corrupt-${_clock().microsecondsSinceEpoch}';
    try {
      _file.renameSync(aside);
      setAside = aside;
    } on FileSystemException {
      _blocked = true;
    }
    final bak = _tryRead(_backup);
    if (bak != null) fromBackup = true;
    return _data = bak ?? LocalListsData();
  }

  /// Reads the file again at the next use (something else replaced it).
  void reload() {
    _data = null;
    _blocked = false;
  }

  void _save(LocalListsData data) {
    if (_blocked) {
      throw const ListsException('The file of your likes and playlists cannot be read, so it is not overwritten.');
    }
    try {
      _file.parent.createSync(recursive: true);
      final tmp = File('$path.tmp')..writeAsStringSync(data.encode(), flush: true);
      try {
        if (_file.existsSync() &&
            (!_backup.existsSync() || _clock().difference(_backup.lastModifiedSync()) > backupEvery)) {
          _file.copySync(_backup.path);
        }
      } on FileSystemException {
        // A locked backup must not stop the save.
      }
      tmp.renameSync(path);
    } on FileSystemException catch (e) {
      throw ListsException('Could not save your likes and playlists: ${e.osError?.message ?? e.message}');
    }
  }

  /// Applies [change] to a copy, and keeps the copy only once it is saved.
  T _edit<T>(T Function(LocalListsData data) change) {
    final current = _load();
    final before = current.encode();
    final next = LocalListsData.decode(before);
    final result = change(next);
    if (next.encode() != before) {
      _save(next);
      _data = next;
    }
    return result;
  }

  // ───── liked songs ─────

  /// Newest first.
  List<ListedTrack> get liked => List.unmodifiable(_load().liked);

  bool isLiked(String trackPath) => _load().liked.any((t) => t.path == trackPath);

  void setLiked(String trackPath, bool on, {int size = 0}) => _edit((d) {
    final i = d.liked.indexWhere((t) => t.path == trackPath);
    if (on && i < 0) {
      d.liked.insert(0, ListedTrack(trackPath, size: size, addedMs: _clock().millisecondsSinceEpoch));
    } else if (!on && i >= 0) {
      d.liked.removeAt(i);
    }
  });

  // ───── saved albums ─────

  List<String> get savedAlbums => List.unmodifiable(_load().albums);

  void setAlbumSaved(String id, bool on) => _edit((d) {
    final has = d.albums.contains(id);
    if (on && !has) {
      d.albums.add(id);
    } else if (!on && has) {
      d.albums.remove(id);
    }
  });

  // ───── playlists ─────

  /// Newest first. Read only: change them with the methods below, which save.
  List<LocalPlaylist> get playlists => List.unmodifiable(_load().playlists);

  LocalPlaylist? playlist(String id) => _load().playlists.where((p) => p.id == id).firstOrNull;

  static LocalPlaylist _find(LocalListsData d, String id) =>
      d.playlists.where((p) => p.id == id).firstOrNull ??
      (throw const ListsException('This playlist no longer exists.'));

  static String _cleanName(String name) {
    final clean = name.trim();
    if (clean.isEmpty) throw const ListsException('A playlist needs a name.');
    return clean;
  }

  LocalPlaylist create(String name) {
    final clean = _cleanName(name);
    final now = _clock().millisecondsSinceEpoch;
    final id = 'pl-${now.toRadixString(36)}-${Random().nextInt(1 << 30).toRadixString(36)}';
    _edit((d) => d.playlists.insert(0, LocalPlaylist(id: id, name: clean, createdMs: now)));
    return playlist(id)!;
  }

  void rename(String id, String name) {
    final clean = _cleanName(name);
    _edit((d) => _find(d, id).name = clean);
  }

  void delete(String id) => _edit((d) {
    _find(d, id);
    d.playlists.removeWhere((p) => p.id == id);
  });

  /// Adds [tracks] at the end; those already in the playlist are left where they are.
  /// Returns how many were added.
  int add(String id, Iterable<ListedTrack> tracks) => _edit((d) {
    final list = _find(d, id).tracks;
    final have = {for (final t in list) t.path};
    final now = _clock().millisecondsSinceEpoch;
    var n = 0;
    for (final t in tracks) {
      if (!have.add(t.path)) continue;
      list.add(ListedTrack(t.path, size: t.size, addedMs: t.addedMs == 0 ? now : t.addedMs));
      n++;
    }
    return n;
  });

  void remove(String id, Iterable<String> paths) {
    final gone = paths.toSet();
    _edit((d) => _find(d, id).tracks.removeWhere((t) => gone.contains(t.path)));
  }

  /// Moves the track at [from] to [to] (positions in the stored playlist).
  void move(String id, int from, int to) => _edit((d) {
    final list = _find(d, id).tracks;
    if (from < 0 || from >= list.length || to < 0 || to >= list.length) {
      throw const ListsException('The playlist changed meanwhile. Try again.');
    }
    list.insert(to, list.removeAt(from));
  });

  // ───── moved and vanished files ─────

  Map<String, int> knownFiles() => _load().knownFiles();

  int relink(Map<String, String> moved) => _edit((d) => d.relink(moved));

  int forget(Iterable<String> paths) {
    final gone = paths.toSet();
    return _edit((d) => d.forget(gone));
  }
}
