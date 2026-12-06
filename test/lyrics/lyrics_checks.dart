// Checks of the online lyrics (lib/lyrics): the protocol, the cache, and the finder against
// a fake LRCLIB server. No test framework: each function returns the list of problems, so
// they run under `flutter test` (lyrics_test.dart) and on the plain Dart VM
// (tool/lyrics_check.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yesplaymusic/lyrics/lrclib.dart';
import 'package:yesplaymusic/lyrics/online_lyrics.dart';

class _Report {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }
}

const _lrc = '[00:01.00]First line\n[00:05.50]Second line\n';

Map<String, Object?> _rec({
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  num duration = 200,
  Object? synced = _lrc,
  Object? plain = 'First line\nSecond line',
  bool instrumental = false,
}) => {
  'id': 1,
  'trackName': title,
  'artistName': artist,
  'albumName': album,
  'duration': duration,
  'instrumental': instrumental,
  'plainLyrics': plain,
  'syncedLyrics': synced,
};

// ─────────────────────────── protocol ───────────────────────────

List<String> checkProtocol() {
  final r = _Report();

  // cleaning titles
  for (final (raw, clean) in [
    ('Song (Remastered 2011)', 'Song'),
    ('Song - Radio Edit', 'Song'),
    ('Song - 2011 Remaster', 'Song'),
    ('Song [Live]', 'Song'),
    ('Song feat. Someone', 'Song'),
    ('Song (feat. X) - Remastered', 'Song'),
    ('Plain Title', 'Plain Title'),
    ('(Only Brackets)', '(Only Brackets)'),
    ('Song - Part 2', 'Song - Part 2'),
    ("Don't Stop Believin'", "Don't Stop Believin'"),
    ('  Spaced   Out  ', 'Spaced Out'),
  ]) {
    r.expect(cleanTitle(raw) == clean, 'cleanTitle("$raw") = "${cleanTitle(raw)}", wanted "$clean"');
  }

  // the cache key
  const q = LrclibQuery(artist: 'Rick Astley', title: 'Never Gonna', album: 'WYNS', durationSec: 213);
  r.expect(q.key.length == 40, 'the key is a sha1');
  r.expect(
    q.key == const LrclibQuery(artist: ' rick  ASTLEY ', title: 'never gonna', album: 'wyns', durationSec: 213).key,
    'the key ignores case and spacing',
  );
  r.expect(
    q.key != const LrclibQuery(artist: 'Rick Astley', title: 'Never Gonna', album: 'WYNS', durationSec: 214).key &&
        q.key != const LrclibQuery(artist: 'Rick Astley', title: 'Never Gonna Give', album: 'WYNS', durationSec: 213).key,
    'the key tells tracks apart',
  );

  // addresses
  final g = getUri('https://lrclib.net', const LrclibQuery(artist: 'AC/DC', title: 'T & T', album: 'Hi Fi', durationSec: 10));
  r.expect(
    g.path == '/api/get' &&
        g.queryParameters['artist_name'] == 'AC/DC' &&
        g.queryParameters['track_name'] == 'T & T' &&
        g.queryParameters['album_name'] == 'Hi Fi' &&
        g.queryParameters['duration'] == '10',
    'the exact-match address carries the four fields ($g)',
  );
  r.expect(g.toString().startsWith('https://lrclib.net/api/get?') && !g.toString().contains(' '), 'the address is encoded');
  final s = searchUri('https://lrclib.net', 'Title', '');
  r.expect(s.path == '/api/search' && s.queryParameters.length == 1 && s.queryParameters['track_name'] == 'Title', 'search without an artist');
  r.expect(searchUri('http://x', 'T', 'A').queryParameters['artist_name'] == 'A', 'search with an artist');

  // reading answers
  r.expect(parseGet(_rec())?.synced == _lrc.trim(), 'a good answer is read');
  r.expect(parseGet(_rec(synced: '[00:01.00]a\r\n[00:02.00]b'))?.synced == '[00:01.00]a\n[00:02.00]b', 'line ends are normalised');
  r.expect(parseGet(_rec(synced: null)) == null, 'no synced lyrics: nothing');
  r.expect(parseGet(_rec(synced: '')) == null, 'empty synced lyrics: nothing');
  r.expect(parseGet(_rec(synced: 'Plain text without any timestamp')) == null, 'text without timestamps is not synced lyrics');
  r.expect(parseGet(_rec(instrumental: true)) == null, 'an instrumental has no lyrics');
  r.expect(parseGet('nope') == null && parseGet(null) == null && parseGet([1]) == null, 'not an object: nothing');
  r.expect(
    parseSearch([_rec(), _rec(synced: null), 'x', _rec(title: 'Other'), null]).map((h) => h.title).join(',') == 'Song,Other',
    'a search keeps only candidates with synced lyrics, in order',
  );
  r.expect(parseSearch({'a': 1}).isEmpty && parseSearch(null).isEmpty, 'a search answer that is not a list is empty');

  // choosing
  const want = LrclibQuery(artist: 'Artist', title: 'Song', album: 'Album', durationSec: 200);
  LrclibHit? pick(List<Map<String, Object?>> l, [LrclibQuery qq = want]) => pickBest(parseSearch(l), qq);
  r.expect(pick([_rec()]) != null, 'the same song is accepted');
  r.expect(pick([_rec(duration: 202.5)]) != null && pick([_rec(duration: 197)]) != null, 'a length within 3 s is accepted');
  r.expect(pick([_rec(duration: 205)]) == null && pick([_rec(duration: 150)]) == null, 'another length is another recording');
  r.expect(pick([_rec(artist: 'Someone Else')]) == null, 'another artist is another song');
  r.expect(pick([_rec(title: 'Song 2')]) == null && pick([_rec(title: 'Sing')]) == null, 'another title is another song');
  r.expect(pick([_rec(artist: 'Artist, Artist')]) != null && pick([_rec(artist: 'ARTIST')]) != null, 'artist names match loosely (case, doubled)');
  r.expect(pick([_rec(title: 'Song (Remastered 2011)')]) != null, 'a remaster mention in the result does not matter');
  r.expect(pick([_rec(title: 'Song')], const LrclibQuery(artist: 'Artist', title: 'Song - Radio Edit', durationSec: 200)) != null, 'nor in the tag');
  final two = pick([_rec(album: 'Greatest Hits', duration: 201), _rec(album: 'Album', duration: 203)]);
  r.expect(two?.album == 'Album', 'the same album wins (${two?.album})');
  final near = pick([_rec(album: 'X', duration: 203), _rec(album: 'Y', duration: 200.5)]);
  r.expect(near?.duration == 200.5, 'then the closest length');
  r.expect(pick([_rec(duration: 0)]) == null, 'a candidate without a length is refused when the length is known');
  const noLen = LrclibQuery(artist: 'Artist', title: 'Song');
  r.expect(pick([_rec(duration: 999)], noLen) != null, 'without a known length the title and artist decide');
  r.expect(pick([_rec(artist: 'Other')], noLen) == null, '... and they still must match');
  r.expect(pick([_rec()], const LrclibQuery(artist: '', title: 'Song', durationSec: 200)) != null, 'an unknown artist does not block a match on title and length');
  r.expect(pickBest(const [], want) == null, 'no candidate, no answer');
  r.expect(hasTimestamps('[00:01.00]x') && hasTimestamps('[1:02]x') && !hasTimestamps('x [ti:Title]') && !hasTimestamps(''), 'hasTimestamps');
  return r.errors;
}

// ─────────────────────────── cache ───────────────────────────

List<String> checkCache() {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_lc_');
  try {
    final dir = p.join(tmp.path, 'deep', 'cache');
    final c = OnlineLyricsCache(dir);
    r.expect(c.read('k') == null, 'nothing at first');
    c.write('k', const CachedLyrics(found: true, lrc: _lrc, atMs: 42));
    final got = c.read('k');
    r.expect(got != null && got.found && got.lrc == _lrc && got.atMs == 42, 'a found entry round-trips (and its folder is created)');
    r.expect(!File(p.join(dir, 'k.json.tmp')).existsSync(), 'no temporary file is left');
    c.write('n', const CachedLyrics(found: false, lrc: '', atMs: 7));
    r.expect(c.read('n') != null && !c.read('n')!.found && c.read('n')!.atMs == 7, 'a "nothing found" entry round-trips');
    c.write('u', const CachedLyrics(found: true, lrc: '[00:01.00]日本語のうた 🎵 ünï\n', atMs: 1));
    r.expect(c.read('u')?.lrc == '[00:01.00]日本語のうた 🎵 ünï\n', 'unicode survives');
    for (final junk in ['{"v":1,"found":tru', '[]', '{"v":2,"found":false,"t":1}', '{"v":1,"found":"yes","t":1}', '{"v":1,"found":false}', '', '{"v":1,"found":true,"t":1,"lrc":"no timestamps"}']) {
      File(p.join(dir, 'bad.json')).writeAsStringSync(junk);
      r.expect(c.read('bad') == null, 'a damaged entry counts as nothing: ${jsonEncode(junk)}');
    }
    final blocker = p.join(tmp.path, 'blocker')..let((f) => File(f).writeAsStringSync('x'));
    OnlineLyricsCache(p.join(blocker, 'sub')).write('k', const CachedLyrics(found: false, lrc: '', atMs: 1));
    r.expect(true, 'an unwritable cache is not an error');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

// ─────────────────────────── finder, against a fake LRCLIB ───────────────────────────

class _Fake {
  late final HttpServer server;
  final paths = <String>[];
  final queries = <Map<String, String>>[];
  final agents = <String>[];
  Future<void> Function(HttpRequest req) handler = (req) async {
    req.response.statusCode = 404;
    await req.response.close();
  };

  static Future<_Fake> start() async {
    final f = _Fake();
    f.server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    f.server.listen((req) async {
      f.paths.add(req.uri.path);
      f.queries.add(req.uri.queryParameters);
      f.agents.add(req.headers.value('user-agent') ?? '');
      try {
        await f.handler(req);
      } on Object {
        // The test closed the server while a request was open.
      }
    });
    return f;
  }

  String get base => 'http://127.0.0.1:${server.port}';
  Future<void> stop() => server.close(force: true);

  static Future<void> json(HttpRequest req, Object? body, [int status = 200]) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await req.response.close();
  }
}

Future<List<String>> checkFinder() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_lf_');
  final fake = await _Fake.start();
  // LYRICS_TRACE=1 prints the step reached (to find a stuck one).
  void trace(String s) {
    if (Platform.environment['LYRICS_TRACE'] != null) stdout.writeln('  .. $s');
  }

  try {
    var clock = DateTime(2026, 12, 2, 12);
    var n = 0;
    OnlineLyricsFinder make({Duration timeout = const Duration(seconds: 3), String? base}) => OnlineLyricsFinder(
      cache: OnlineLyricsCache(p.join(tmp.path, 'c${n++}')),
      client: LrclibClient(baseUrl: base ?? fake.base, userAgent: 'Danon/test', timeout: timeout),
      now: () => clock,
      minGap: Duration.zero,
    );
    void reset() {
      fake.paths.clear();
      fake.queries.clear();
      fake.agents.clear();
    }

    const q = LrclibQuery(artist: 'Artist', title: 'Song', album: 'Album', durationSec: 200);

    trace('step 1');

    // 1. an exact match, then the cache
    var f = make();
    fake.handler = (req) => _Fake.json(req, _rec());
    var got = await f.find(q);
    r.expect(got == _lrc.trim(), 'exact match: lyrics returned ($got)');
    r.expect(f.requests == 1 && fake.paths.join() == '/api/get', 'exact match: one request to /api/get (${fake.paths})');
    r.expect(
      fake.queries.first['artist_name'] == 'Artist' && fake.queries.first['track_name'] == 'Song' && fake.queries.first['album_name'] == 'Album' && fake.queries.first['duration'] == '200',
      'exact match: the four fields were sent (${fake.queries.first})',
    );
    r.expect(fake.agents.single == 'Danon/test', 'the user agent names the app (${fake.agents})');
    got = await f.find(q);
    r.expect(got == _lrc.trim() && f.requests == 1, 'the second time comes from the cache, with no request');
    final other = OnlineLyricsFinder(
      cache: OnlineLyricsCache(p.join(tmp.path, 'c0')),
      client: LrclibClient(baseUrl: 'http://127.0.0.1:1', userAgent: 'x'),
      minGap: Duration.zero,
    );
    r.expect(await other.find(q) == _lrc.trim() && other.requests == 0, 'a new session reads the cache on disk (no network needed)');

    trace('step 2');

    // 2. no exact match, a search with a wrong song first
    reset();
    f = make();
    fake.handler = (req) => req.uri.path == '/api/get'
        ? _Fake.json(req, {'code': 404, 'name': 'TrackNotFound'}, 404)
        : _Fake.json(req, [_rec(artist: 'Someone Else', synced: '[00:01.00]WRONG'), _rec(synced: '[00:02.00]RIGHT')]);
    got = await f.find(q);
    r.expect(got == '[00:02.00]RIGHT', 'search: the right candidate is picked, not the first ($got)');
    r.expect(fake.paths.join(',') == '/api/get,/api/search' && f.requests == 2, 'search: exact first, then search (${fake.paths})');
    r.expect(fake.queries[1]['track_name'] == 'Song' && fake.queries[1]['artist_name'] == 'Artist', 'search: title and artist sent');

    trace('step 3');

    // 3. nothing anywhere: remembered for a while, then asked again
    reset();
    f = make();
    const remaster = LrclibQuery(artist: 'Artist', title: 'Song (Remastered)', album: 'Album', durationSec: 200);
    fake.handler = (req) => _Fake.json(req, req.uri.path == '/api/get' ? {'code': 404} : <Object?>[], req.uri.path == '/api/get' ? 404 : 200);
    r.expect(await f.find(remaster) == null, 'nothing: null');
    r.expect(f.requests == 3, 'nothing: exact, search, then search with the cleaned title (${f.requests}: ${fake.paths})');
    r.expect(fake.queries.last['track_name'] == 'Song', 'the last search uses the cleaned title');
    r.expect(await f.find(remaster) == null && f.requests == 3, 'nothing is remembered: no new request');
    clock = clock.add(const Duration(days: 13));
    await f.find(remaster);
    r.expect(f.requests == 3, 'still remembered after 13 days');
    clock = clock.add(const Duration(days: 2));
    await f.find(remaster);
    r.expect(f.requests == 6, 'asked again after 15 days (${f.requests})');

    trace('step 4');

    // 4. only the wrong song exists
    reset();
    f = make();
    fake.handler = (req) => req.uri.path == '/api/get'
        ? _Fake.json(req, {'code': 404}, 404)
        : _Fake.json(req, [_rec(title: 'Another Song'), _rec(duration: 260), _rec(artist: 'Nobody')]);
    r.expect(await f.find(q) == null, 'wrong songs are refused');

    trace('step 5');

    // 5. no album and no length: straight to the search
    reset();
    f = make();
    fake.handler = (req) => _Fake.json(req, [_rec(duration: 999)]);
    got = await f.find(const LrclibQuery(artist: 'Artist', title: 'Song'));
    r.expect(got != null && fake.paths.join() == '/api/search', 'no album, no length: only a search, and the title and artist decide (${fake.paths})');

    trace('step 6');

    // 6. server errors: nothing remembered, a pause after two failures, then it tries again
    reset();
    f = make();
    var broken = true;
    fake.handler = (req) => broken ? _Fake.json(req, {'error': 'boom'}, 500) : _Fake.json(req, _rec());
    const q2 = LrclibQuery(artist: 'Artist', title: 'Song 2', album: 'Album', durationSec: 100);
    const q3 = LrclibQuery(artist: 'Artist', title: 'Song 3', album: 'Album', durationSec: 100);
    r.expect(await f.find(q) == null && await f.find(q2) == null, 'errors: no lyrics, no exception');
    r.expect(f.requests == 2, 'errors: one request each (${f.requests})');
    r.expect(await f.find(q3) == null && f.requests == 2, 'errors: after two failures it stops asking');
    r.expect(f.cache.read(q.key) == null, 'errors: nothing is remembered');
    clock = clock.add(const Duration(minutes: 6));
    broken = false;
    r.expect(await f.find(q3) != null && f.requests == 3, 'errors: it asks again after the pause (${f.requests})');
    r.expect(await f.find(q) != null, 'errors: and the track that failed is looked up normally later');

    trace('step 7');

    // 7. offline (nothing listens)
    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadBase = 'http://127.0.0.1:${dead.port}';
    await dead.close(force: true);
    f = make(base: deadBase);
    r.expect(await f.find(q) == null, 'offline: null, no exception');
    r.expect(f.cache.read(q.key) == null, 'offline: nothing is remembered');

    trace('step 8');

    // 8. an answer that never comes
    reset();
    f = make(timeout: const Duration(milliseconds: 400));
    fake.handler = (req) => Completer<void>().future; // never answers
    final sw = Stopwatch()..start();
    r.expect(await f.find(q) == null, 'a silent server: null');
    r.expect(sw.elapsedMilliseconds < 2500, 'a silent server: the timeout holds (${sw.elapsedMilliseconds} ms)');
    r.expect(f.cache.read(q.key) == null, 'a silent server: nothing is remembered');

    trace('step 9');

    // 9. garbage and huge answers
    f = make();
    fake.handler = (req) async {
      req.response
        ..headers.contentType = ContentType.html
        ..write('<html>Bad gateway</html>');
      await req.response.close();
    };
    r.expect(await f.find(q) == null && f.cache.read(q.key) == null, 'an HTML answer is not lyrics and not remembered');
    f = make();
    fake.handler = (req) async {
      req.response.add(List.filled(3 * 1024 * 1024, 0x20));
      await req.response.close();
    };
    r.expect(await f.find(q) == null && f.cache.read(q.key) == null, 'an answer over 2 MB is refused');

    trace('step 10');

    // 10. the same track asked three times at once is one lookup
    reset();
    f = make();
    fake.handler = (req) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await _Fake.json(req, _rec());
    };
    final all = await Future.wait([f.find(q), f.find(q), f.find(q)]);
    r.expect(all.every((e) => e == _lrc.trim()) && f.requests == 1, 'concurrent asks share one lookup (${f.requests} requests)');

    trace('step 11');

    // 11. two different tracks are asked one after the other, never together
    reset();
    f = make();
    var active = 0, maxActive = 0;
    fake.handler = (req) async {
      active++;
      if (active > maxActive) maxActive = active;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      active--;
      await _Fake.json(req, _rec(title: req.uri.queryParameters['track_name'] ?? ''));
    };
    await Future.wait([for (var i = 0; i < 4; i++) f.find(LrclibQuery(artist: 'Artist', title: 'T$i', album: 'Album', durationSec: 200))]);
    r.expect(maxActive == 1, 'requests are sent one at a time (at most $maxActive at once)');

    trace('step 12');

    // 12. unicode through the network and the cache
    f = make();
    const jp = '[00:01.00]日本語のうた 🎵 ünï\n[00:03.00]ça va';
    fake.handler = (req) => _Fake.json(req, _rec(title: 'うた', artist: 'アーティスト', synced: jp));
    const qjp = LrclibQuery(artist: 'アーティスト', title: 'うた', album: 'Album', durationSec: 200);
    r.expect(await f.find(qjp) == jp, 'unicode lyrics come back intact');
    r.expect(f.cache.read(qjp.key)?.lrc == jp, 'and are cached intact');

    trace('step 13');

    // 13. turned off during a lookup: no further request, nothing kept or shown, and a lookup
    // waiting its turn does not start. (Until 3.2.8 the lookup under way went through its
    // remaining tries: up to 2 more requests after the setting was off.)
    reset();
    var on = true;
    final stopper = OnlineLyricsFinder(
      cache: OnlineLyricsCache(p.join(tmp.path, 'c${n++}')),
      client: LrclibClient(baseUrl: fake.base, userAgent: 'Danon/test', timeout: const Duration(seconds: 3)),
      now: () => clock,
      allowed: () => on,
      minGap: Duration.zero,
    );
    final arrived = Completer<void>();
    fake.handler = (req) async {
      if (!arrived.isCompleted) arrived.complete();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // The exact match would succeed: it must not be shown once the setting is off.
      await _Fake.json(req, req.uri.path == '/api/get' ? _rec() : <Object?>[]);
    };
    const qa = LrclibQuery(artist: 'Artist', title: 'Song', album: 'Album', durationSec: 200);
    const qb = LrclibQuery(artist: 'Artist', title: 'Next Song', album: 'Album', durationSec: 200);
    final first = stopper.find(qa);
    final waiting = stopper.find(qb); // queued behind the first one
    await arrived.future;
    on = false;
    final results = await Future.wait([first, waiting]);
    r.expect(results.every((e) => e == null), 'turned off: nothing is returned (${results.map((e) => e == null ? 'null' : 'lyrics')})');
    r.expect(stopper.requests == 1 && fake.paths.length == 1, 'turned off: only the request already sent went out (${fake.paths})');
    r.expect(stopper.cache.read(qa.key) == null && stopper.cache.read(qb.key) == null, 'turned off: nothing is remembered');
    on = true;
    fake.handler = (req) => _Fake.json(req, _rec(title: req.uri.queryParameters['track_name'] ?? ''));
    r.expect(await stopper.find(qa) != null, 'turned on again: the track is looked up normally');

    trace('step 14');

    // 14. not allowed from the start (power saving mode): what is on the disk is still given,
    // nothing is asked, nothing waits in the queue.
    reset();
    on = false;
    final requestsBefore = stopper.requests;
    r.expect(await stopper.find(qa) != null, 'not allowed: lyrics found before still come from the disk');
    const qc = LrclibQuery(artist: 'Artist', title: 'Never Asked', album: 'Album', durationSec: 200);
    final sw2 = Stopwatch()..start();
    r.expect(await stopper.find(qc) == null, 'not allowed: a track never looked up gives nothing');
    r.expect(sw2.elapsedMilliseconds < 200, 'not allowed: answered at once (${sw2.elapsedMilliseconds} ms)');
    r.expect(stopper.requests == requestsBefore && fake.paths.isEmpty, 'not allowed: no request (${fake.paths})');
    r.expect(stopper.cache.read(qc.key) == null, 'not allowed: nothing is remembered about it');
  } finally {
    await fake.stop();
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

extension _Let<T> on T {
  void let(void Function(T) f) => f(this);
}

/// Against the real lrclib.net (needs the internet; used by hand, not by the test suite):
/// a famous song must come back with synced lyrics.
Future<List<String>> checkRealLrclib() async {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_lr_');
  try {
    final f = OnlineLyricsFinder(
      cache: OnlineLyricsCache(p.join(tmp.path, 'c')),
      client: LrclibClient(baseUrl: 'https://lrclib.net', userAgent: 'Danon/dev-check', timeout: const Duration(seconds: 20)),
      minGap: const Duration(milliseconds: 300),
    );
    final good = await f.find(const LrclibQuery(artist: 'Rick Astley', title: 'Never Gonna Give You Up', album: 'Whenever You Need Somebody', durationSec: 213));
    r.expect(good != null && hasTimestamps(good) && good.contains("We're no strangers"), 'real: exact match returns synced lyrics');
    final viaSearch = await f.find(const LrclibQuery(artist: 'Rick Astley', title: 'Never Gonna Give You Up (Remastered 2022)', album: 'Some Other Album', durationSec: 213));
    r.expect(viaSearch != null && hasTimestamps(viaSearch), 'real: a search finds it when the album tag differs and the title carries a remaster mention');
    final none = await f.find(const LrclibQuery(artist: 'Zzzz Nobody Qqqq', title: 'Nothing Here Xxxx', album: 'Void', durationSec: 123));
    r.expect(none == null, 'real: an unknown track gives nothing');
    r.expect(f.requests >= 3, 'real: ${f.requests} requests were made');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}
