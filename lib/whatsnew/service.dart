// Danon: "What's New" and update notices: what the interface listens to.
//
// Holds the notes shipped with the program and whether the person has read those of the
// installed version. The update notice itself comes from the Updater (lib/updater.dart).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../log.dart';
import '../state.dart';
import '../version.dart';
import 'changelog.dart';
import 'seen_store.dart';

class WhatsNewService extends ChangeNotifier {
  WhatsNewService._();
  static final instance = WhatsNewService._();

  /// The notes of every version, newest first (empty until [load] is done).
  List<ChangelogRelease> releases = const [];
  bool loaded = false;
  String? _seen;
  Future<void>? _loading;

  SeenStore get _store => SeenStore(p.join(AppState.supportDir(), 'whats-new.json'));

  /// The notes of the installed version, if the changelog has them.
  ChangelogRelease? get current => releaseOf(releases, appVersion);

  /// The installed version has notes the person has not opened yet.
  bool get unread => loaded && current != null && _seen != appVersion;

  /// Loads the changelog and the "read" mark. Safe to call again: it runs once.
  Future<void> load({AssetBundle? bundle}) => _loading ??= _load(bundle ?? rootBundle);

  Future<void> _load(AssetBundle bundle) async {
    try {
      releases = parseChangelog(await bundle.loadString('assets/changelog.json'));
    } on Object catch (e) {
      AppLog.write('W', 'whats-new: could not read the changelog: $e');
    }
    _seen = _store.read();
    loaded = true;
    notifyListeners();
  }

  /// The person opened the notes of the installed version.
  void markRead() {
    if (_seen == appVersion) return;
    _seen = appVersion;
    _store.write(appVersion);
    notifyListeners();
  }
}
