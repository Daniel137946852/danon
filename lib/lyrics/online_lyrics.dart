// Danon: online lyrics for local tracks (LRCLIB, opt-in). Pure Dart.
//
// The part that talks: a small HTTP client, a cache on disk so a track is asked about once,
// and the finder that puts them together politely (one request at a time, a pause after
// failures, nothing cached when the network is down).
//
// What leaves the computer: the artist, title, album and length of one track per request,
// to the address given (https://lrclib.net), with a User-Agent that names the app. No
// cookie, no identifier, nothing else.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'lrclib.dart';

/// The network could not answer (offline, a timeout, a server error, an unreadable answer).
/// Not the same as "no lyrics": nothing is remembered about the track.
class LrclibUnavailable implements Exception {
  const LrclibUnavailable(this.why);
  final String why;

  @override
  String toString() => 'LRCLIB unavailable: $why';
}

class LrclibClient {
  LrclibClient({
    required this.baseUrl,
    required this.userAgent,
    this.timeout = const Duration(seconds: 8),
    HttpClient Function()? httpClient,
  }) : _httpClient = httpClient ?? HttpClient.new;

  /// `https://lrclib.net` (no trailing slash).
  final String baseUrl;
  final String userAgent;
  final Duration timeout;
  final HttpClient Function() _httpClient;

  /// Longest answer read (a search answer is a few dozen KB).
  static const maxBytes = 2 * 1024 * 1024;

  /// The JSON answer of [uri], or null for "404: nothing there". Throws [LrclibUnavailable]
  /// for anything else that is not a good answer.
  Future<Object?> getJson(Uri uri) async {
    final http = _httpClient()
      ..connectionTimeout = timeout
      ..userAgent = userAgent;
    try {
      final req = await http.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(timeout);
      if (res.statusCode == 404) {
        await res.drain<void>();
        return null;
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw LrclibUnavailable('HTTP ${res.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in res.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) throw const LrclibUnavailable('answer too big');
      }
      return jsonDecode(utf8.decode(bytes));
    } on LrclibUnavailable {
      rethrow;
    } on Object catch (e) {
      // SocketException, TimeoutException, TlsException, a bad answer...
      throw LrclibUnavailable(e.runtimeType.toString());
    } finally {
      http.close(force: true);
    }
  }
}

/// What the cache knows about a track.
class CachedLyrics {
  const CachedLyrics({required this.found, required this.lrc, required this.atMs});
  final bool found;

  /// LRC text when [found].
  final String lrc;

  /// When it was asked.
  final int atMs;
}

/// One small file per track in [dir]. A damaged or unreadable file counts as nothing.
class OnlineLyricsCache {
  OnlineLyricsCache(this.dir);

  final String dir;

  File _file(String key) => File(p.join(dir, '$key.json'));

  CachedLyrics? read(String key) {
    try {
      final j = jsonDecode(_file(key).readAsStringSync());
      if (j is! Map || j['v'] != 1 || j['found'] is! bool || j['t'] is! num) return null;
      final found = j['found'] as bool;
      final lrc = j['lrc'] is String ? j['lrc'] as String : '';
      if (found && !hasTimestamps(lrc)) return null;
      return CachedLyrics(found: found, lrc: lrc, atMs: (j['t'] as num).toInt());
    } on Object {
      return null;
    }
  }

  void write(String key, CachedLyrics c) {
    try {
      Directory(dir).createSync(recursive: true);
      final f = _file(key);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(
          jsonEncode({'v': 1, 'found': c.found, 't': c.atMs, if (c.found) 'lrc': c.lrc}),
          flush: true,
        );
      tmp.renameSync(f.path);
    } on FileSystemException {
      // Not remembered: the track is asked about again next time.
    }
  }
}

/// The person turned online lyrics off while a lookup was under way.
class _Stopped implements Exception {
  const _Stopped();
}

class OnlineLyricsFinder {
  OnlineLyricsFinder({
    required this.cache,
    required this.client,
    DateTime Function()? now,
    bool Function()? allowed,
    this.negativeTtl = const Duration(days: 14),
    this.maxFailures = 2,
    this.cooldown = const Duration(minutes: 5),
    this.minGap = const Duration(milliseconds: 250),
  }) : _now = now ?? DateTime.now,
       _allowed = allowed ?? _always;

  static bool _always() => true;

  final OnlineLyricsCache cache;
  final LrclibClient client;
  final DateTime Function() _now;

  /// Whether lookups are still allowed (the setting). Asked before every request, so turning
  /// online lyrics off stops a lookup under way: at most the request already sent finishes,
  /// and what it brings is neither kept nor shown.
  final bool Function() _allowed;

  /// How long "nothing found" is believed before asking again.
  final Duration negativeTtl;

  /// After this many failures in a row the finder stops asking for [cooldown] (an offline
  /// computer should not make every track wait for a timeout).
  final int maxFailures;
  final Duration cooldown;

  /// Pause between two requests.
  final Duration minGap;

  int _failures = 0;
  DateTime? _pausedUntil;
  Future<void> _tail = Future.value();
  final _inflight = <String, Future<String?>>{};

  /// How many requests were sent (for the tests and the log).
  int requests = 0;

  /// The LRC text for [q], or null when there are none (or the network is not available).
  Future<String?> find(LrclibQuery q) {
    final key = q.key;
    final cached = cache.read(key);
    if (cached != null) {
      if (cached.found) return Future.value(cached.lrc);
      final age = _now().millisecondsSinceEpoch - cached.atMs;
      if (age >= 0 && age < negativeTtl.inMilliseconds) return Future.value(null);
    }
    // Not allowed to ask (power saving mode): what is cached is all there is.
    if (!_allowed()) return Future.value(null);
    // The same track asked twice at once (the current one and the prefetch) is one lookup.
    // (A block body: `whenComplete` would wait for a Future returned by `remove`, which here
    // is the very future being completed.)
    return _inflight[key] ??= _queued(() => _lookup(q, key)).whenComplete(() {
      _inflight.remove(key);
    });
  }

  Future<T> _queued<T>(Future<T> Function() job) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await job());
      } on Object catch (e, st) {
        done.completeError(e, st);
      }
      if (minGap > Duration.zero) await Future<void>.delayed(minGap);
    });
    return done.future;
  }

  Future<String?> _lookup(LrclibQuery q, String key) async {
    // A lookup that waited its turn while the setting was turned off does not start.
    if (!_allowed()) return null;
    final paused = _pausedUntil;
    if (paused != null) {
      if (_now().isBefore(paused)) return null;
      _pausedUntil = null;
      _failures = 0;
    }
    try {
      final hit = await _search(q);
      _failures = 0;
      // Turned off while the last answer was on its way: nothing is kept or shown.
      if (!_allowed()) return null;
      cache.write(
        key,
        CachedLyrics(found: hit != null, lrc: hit?.synced ?? '', atMs: _now().millisecondsSinceEpoch),
      );
      return hit?.synced;
    } on _Stopped {
      return null;
    } on LrclibUnavailable {
      if (++_failures >= maxFailures) _pausedUntil = _now().add(cooldown);
      return null;
    }
  }

  Future<Object?> _ask(Uri uri) {
    if (!_allowed()) throw const _Stopped();
    requests++;
    return client.getJson(uri);
  }

  Future<LrclibHit?> _search(LrclibQuery q) async {
    final base = client.baseUrl;
    // 1. the exact match (needs the album and the length)
    if (q.album.isNotEmpty && q.durationSec > 0) {
      final hit = parseGet(await _ask(getUri(base, q)));
      if (hit != null) return hit;
    }
    // 2. a search by title and artist, then the same with the title cleaned of "(Remastered)"
    var hit = pickBest(parseSearch(await _ask(searchUri(base, q.title, q.artist))), q);
    if (hit != null) return hit;
    final clean = cleanTitle(q.title);
    if (clean != q.title) {
      hit = pickBest(parseSearch(await _ask(searchUri(base, clean, q.artist))), q);
    }
    return hit;
  }
}
