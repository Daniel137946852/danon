// Danon: "What's New" and update notices. Pure Dart.
//
// Remembers which version's notes the person has read, in `whats-new.json` of the data
// folder: the dot on the What's New button stays until they have.

import 'dart:convert';
import 'dart:io';

class SeenStore {
  SeenStore(this.path);

  final String path;

  /// The version whose notes were read, or null (first run, or an unreadable file).
  String? read() {
    try {
      final j = jsonDecode(File(path).readAsStringSync());
      if (j is Map && j['seen'] is String && (j['seen'] as String).isNotEmpty) {
        return j['seen'] as String;
      }
    } on Object {
      // Nothing read yet, or damaged: the notes count as unread, which is harmless.
    }
    return null;
  }

  /// Writes [version] as read (through a temporary file, so a crash cannot damage it).
  void write(String version) {
    try {
      final f = File(path);
      f.parent.createSync(recursive: true);
      final tmp = File('$path.tmp')..writeAsStringSync(jsonEncode({'seen': version}), flush: true);
      tmp.renameSync(path);
    } on FileSystemException {
      // Not saved: the dot comes back next time. Not worth an error.
    }
  }
}
