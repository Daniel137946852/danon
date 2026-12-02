// Danon: backup, restore and relink of the library. Pure Dart.
//
// Relinking: after music was moved (a new drive letter, a reorganised folder, a new
// computer), the analyses still point at the old paths. Instead of measuring everything
// again, find each file in its new place and move its analysis along.
//
// A file is recognised by its name and its size. When several files fit, the one whose
// parent folder has the same name as before wins; if that does not settle it, the file is
// left alone (a wrong match would show the wrong verdict on a track).

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'common.dart';

/// A file an analysis exists for.
class KnownFile {
  const KnownFile(this.path, this.size);
  final String path;
  final int size;
}

/// Those of [known] that are not at their path any more.
List<KnownFile> findMissing(Iterable<KnownFile> known) => [
  for (final k in known)
    if (!File(k.path).existsSync()) k,
];

/// [findMissing] in a background isolate (a disconnected network drive makes file checks
/// slow). A top-level function on purpose: see the note in backup/ui/backup_tab.dart.
Future<List<KnownFile>> findMissingInBackground(List<KnownFile> known) =>
    Isolate.run(() => findMissing(known));

class RelinkMatch {
  const RelinkMatch({
    required this.oldPath,
    required this.newPath,
    required this.size,
    required this.mtimeMs,
  });

  final String oldPath;
  final String newPath;
  final int size;

  /// Modification time of the file in its new place.
  final int mtimeMs;
}

class RelinkPlan {
  const RelinkPlan({
    required this.matches,
    required this.ambiguous,
    required this.notFound,
    required this.scanned,
  });

  final List<RelinkMatch> matches;

  /// Several files fit and nothing told them apart.
  final List<String> ambiguous;
  final List<String> notFound;

  /// Audio files looked at under the folder.
  final int scanned;
}

class _Found {
  const _Found(this.path, this.mtimeMs);
  final String path;
  final int mtimeMs;
}

/// Looks for [missing] files under [root]. [extensions] are the audio extensions with the
/// dot, lowercase. Meant to run in an isolate (it reads a lot of folders); it lets the
/// isolate hear a cancel between two folders.
Future<RelinkPlan> planRelink(
  List<KnownFile> missing,
  String root,
  List<String> extensions, {
  CancelCheck? cancelled,
}) async {
  final exts = extensions.toSet();
  final wantedSizes = {for (final m in missing) m.size};
  final wantedNames = {for (final m in missing) p.basename(m.path).toLowerCase()};
  final byKey = <String, List<_Found>>{};
  var scanned = 0;
  final stack = <Directory>[Directory(root)];
  while (stack.isNotEmpty) {
    if (cancelled?.call() ?? false) throw const BackupCancelled();
    final d = stack.removeLast();
    final List<FileSystemEntity> list;
    try {
      list = d.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    await Future<void>.delayed(Duration.zero);
    for (final e in list) {
      final name = p.basename(e.path);
      if (e is Directory) {
        if (!name.startsWith('.')) stack.add(e);
      } else if (e is File &&
          !name.startsWith('._') &&
          exts.contains(p.extension(name).toLowerCase())) {
        scanned++;
        if (!wantedNames.contains(name.toLowerCase())) continue;
        final FileStat st;
        try {
          st = e.statSync();
        } on FileSystemException {
          continue;
        }
        if (!wantedSizes.contains(st.size)) continue;
        (byKey['${name.toLowerCase()}\x00${st.size}'] ??= []).add(
          _Found(p.normalize(e.path), st.modified.millisecondsSinceEpoch),
        );
      }
    }
  }

  final matches = <RelinkMatch>[];
  final ambiguous = <String>[];
  final notFound = <String>[];
  final taken = <String>{};
  final ordered = [...missing]..sort((a, b) => a.path.compareTo(b.path));
  for (final m in ordered) {
    final key = '${p.basename(m.path).toLowerCase()}\x00${m.size}';
    final candidates = (byKey[key] ?? const <_Found>[])
        .where((c) => !taken.contains(c.path))
        .toList();
    if (candidates.isEmpty) {
      (byKey.containsKey(key) ? ambiguous : notFound).add(m.path);
      continue;
    }
    _Found? pick;
    if (candidates.length == 1) {
      pick = candidates.single;
    } else {
      final folder = p.basename(p.dirname(m.path)).toLowerCase();
      final same = [
        for (final c in candidates)
          if (p.basename(p.dirname(c.path)).toLowerCase() == folder) c,
      ];
      if (same.length == 1) pick = same.single;
    }
    if (pick == null) {
      ambiguous.add(m.path);
      continue;
    }
    taken.add(pick.path);
    matches.add(
      RelinkMatch(oldPath: m.path, newPath: pick.path, size: m.size, mtimeMs: pick.mtimeMs),
    );
  }
  return RelinkPlan(
    matches: matches,
    ambiguous: ambiguous,
    notFound: notFound,
    scanned: scanned,
  );
}
