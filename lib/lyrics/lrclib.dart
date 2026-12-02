// Danon: online lyrics for local tracks (LRCLIB, opt-in). Pure Dart (no Flutter imports).
//
// The protocol part: what is asked, how the answers are read, and how a candidate is
// chosen. A wrong song's lyrics are worse than none, so a candidate is accepted only when
// its title, its artist and its length agree with the track.
//
// LRCLIB (https://lrclib.net) is a free public lyrics database. The answer's `syncedLyrics`
// is LRC text, the format Danon already shows line by line.

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The track to find lyrics for.
class LrclibQuery {
  const LrclibQuery({
    required this.artist,
    required this.title,
    this.album = '',
    this.durationSec = 0,
  });

  /// The main artist ('' if unknown).
  final String artist;
  final String title;
  final String album;

  /// Length in seconds (0 if unknown).
  final int durationSec;

  /// A stable name for the cache: the same track gives the same key whatever the case or
  /// the spacing of its tags.
  String get key => sha1
      .convert(
        utf8.encode(
          [normalize(artist), normalize(title), normalize(album), durationSec].join('\x00'),
        ),
      )
      .toString();
}

/// One candidate answer.
class LrclibHit {
  const LrclibHit({
    required this.synced,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.duration = 0,
  });

  /// LRC text with timestamps.
  final String synced;
  final String title;
  final String artist;
  final String album;

  /// Seconds.
  final double duration;
}

/// Lowercase, trimmed, one space between words.
String normalize(String s) => s.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

final _brackets = RegExp(r'\s*[\(\[][^\)\]]*[\)\]]');
final _suffix = RegExp(
  r'\s+-\s+(?:.*\b(?:remaster(?:ed)?|remix|mix|version|edit|live|mono|stereo|bonus|deluxe|radio|single|album|acoustic|demo|instrumental)\b.*|\d{4}.*)$',
  caseSensitive: false,
);
final _feat = RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false);

/// The title without what streaming services and labels add: `(Remastered 2011)`,
/// `[Live]`, `- Radio Edit`, `feat. X`. Never returns an empty text.
String cleanTitle(String title) {
  var t = title.replaceAll(_brackets, '');
  t = t.replaceAll(_suffix, '').replaceAll(_feat, '');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.isEmpty ? title.trim() : t;
}

/// `GET /api/get`: an exact match on artist, title, album and length.
Uri getUri(String base, LrclibQuery q) => Uri.parse('$base/api/get').replace(
  queryParameters: {
    'artist_name': q.artist,
    'track_name': q.title,
    'album_name': q.album,
    'duration': '${q.durationSec}',
  },
);

/// `GET /api/search`: candidates for a title (and artist).
Uri searchUri(String base, String title, String artist) => Uri.parse('$base/api/search').replace(
  queryParameters: {
    'track_name': title,
    if (artist.isNotEmpty) 'artist_name': artist,
  },
);

final _stamp = RegExp(r'\[\d{1,3}:\d{2}');

/// The text is LRC with at least one timestamp.
bool hasTimestamps(String lrc) => _stamp.hasMatch(lrc);

LrclibHit? _hit(Object? j) {
  if (j is! Map) return null;
  if (j['instrumental'] == true) return null;
  final synced = j['syncedLyrics'];
  if (synced is! String || !hasTimestamps(synced)) return null;
  final d = j['duration'];
  return LrclibHit(
    synced: synced.replaceAll('\r\n', '\n').trim(),
    title: j['trackName'] is String ? j['trackName'] as String : '',
    artist: j['artistName'] is String ? j['artistName'] as String : '',
    album: j['albumName'] is String ? j['albumName'] as String : '',
    duration: d is num ? d.toDouble() : 0,
  );
}

/// The answer of `/api/get`, or null when it holds no synced lyrics (none, plain text only,
/// or an instrumental).
LrclibHit? parseGet(Object? json) => _hit(json);

/// The answer of `/api/search`: the candidates that have synced lyrics, in the order sent.
List<LrclibHit> parseSearch(Object? json) => [
  if (json is List)
    for (final e in json) ?_hit(e),
];

bool _artistMatches(String wanted, String got) {
  final a = normalize(wanted), b = normalize(got);
  if (a.isEmpty) return true;
  return a == b || b.contains(a) || a.contains(b);
}

/// The best of [hits] for [q], or null when none is the same song. The title must be the
/// same (once cleaned), the artist must match, and the length must be within [tolerance]
/// seconds; when the length of the track is unknown the title and artist alone decide.
LrclibHit? pickBest(List<LrclibHit> hits, LrclibQuery q, {double tolerance = 3}) {
  final wantTitle = normalize(cleanTitle(q.title));
  LrclibHit? best;
  var bestScore = double.negativeInfinity;
  for (final h in hits) {
    if (normalize(cleanTitle(h.title)) != wantTitle) continue;
    if (!_artistMatches(q.artist, h.artist)) continue;
    var score = 0.0;
    if (q.durationSec > 0) {
      final diff = (h.duration - q.durationSec).abs();
      if (h.duration <= 0 || diff > tolerance) continue;
      score -= diff;
    }
    // The same album outweighs any difference of length within the tolerance.
    if (q.album.isNotEmpty && normalize(q.album) == normalize(h.album)) score += 5;
    if (normalize(q.artist) == normalize(h.artist)) score += 1;
    if (score > bestScore) {
      best = h;
      bestScore = score;
    }
  }
  return best;
}
