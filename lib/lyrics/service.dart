// Danon: online lyrics for local tracks (LRCLIB, opt-in): what the app calls.
//
// Does nothing unless the person turned "Search online for missing lyrics" on (Settings >
// General > Lyrics). The local source asks it only for tracks that have no lyrics of their
// own (no .lrc next to the file, none in its tags).

import 'dart:io';

import 'package:path/path.dart' as p;

import '../log.dart';
import '../music/local/local_source.dart';
import '../music/models.dart' as m;
import '../power_saving.dart';
import '../state.dart';
import '../version.dart';
import 'lrclib.dart';
import 'online_lyrics.dart';

class OnlineLyricsService {
  OnlineLyricsService._();
  static final instance = OnlineLyricsService._();

  /// Whether the person allowed the lookups (set by the app from its settings).
  bool Function() enabled = () => false;

  OnlineLyricsFinder? _finder;

  // FORK CHANGE note: DANON_LRCLIB_API (tests only) replaces https://lrclib.net by a local
  // fake server.
  OnlineLyricsFinder get _f => _finder ??= OnlineLyricsFinder(
    cache: OnlineLyricsCache(p.join(AppState.supportDir(), 'lyrics-online')),
    client: LrclibClient(
      baseUrl: Platform.environment['DANON_LRCLIB_API'] ?? 'https://lrclib.net',
      userAgent: 'Danon/$appVersion',
    ),
    // Asked before every request: turning the setting off, or power saving mode on, stops a
    // lookup under way. Lyrics found before are still read from the disk in power saving mode.
    allowed: () => enabled() && !PowerSaving.on,
  );

  /// The synced lyrics of [e] from LRCLIB, or null.
  Future<m.Lyrics?> forEntry(LocalEntry e) async {
    if (!enabled()) return null;
    try {
      final lrc = await _f.find(
        LrclibQuery(
          artist: e.artists.isEmpty ? '' : e.artists.first,
          title: e.title,
          album: e.album,
          durationSec: (e.durationMs / 1000).round(),
        ),
      );
      return lrc == null ? null : m.Lyrics(lrc: lrc);
    } on Object catch (err) {
      AppLog.write('W', 'online lyrics: $err');
      return null;
    }
  }
}
