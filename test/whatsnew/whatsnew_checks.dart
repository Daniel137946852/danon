// Checks of "What's New" and the update notice (lib/whatsnew). No test framework: each
// function returns the list of problems, so they run under `flutter test`
// (whatsnew_test.dart) and on the plain Dart VM (tool/whatsnew_check.dart).

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yesplaymusic/version.dart';
import 'package:yesplaymusic/whatsnew/changelog.dart';
import 'package:yesplaymusic/whatsnew/release.dart';
import 'package:yesplaymusic/whatsnew/seen_store.dart';

class _Report {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }
}

const _sample = '''
[
  {"version": "3.2.0", "date": "2026-12-02", "summary": "  Older.  ",
   "new": [{"title": "A", "text": "a text", "jump": {"label": "Backup", "path": "/settings/backup"}}]},
  {"version": "3.10.0", "date": "2027-01-05", "summary": "Newer by number.",
   "action": "Run the analysis again.",
   "new": [{"title": "B"}], "changed": [{"title": "C", "text": "c"}], "fixed": [{"title": "D", "text": "d"}]},
  {"version": "3.9.0", "summary": "In the middle.", "action": "   "},
  {"version": "", "summary": "no version"},
  {"version": "9.9.9", "summary": ""},
  {"summary": "no version key"},
  "not an object",
  {"version": "3.1.0", "summary": "Bad items.",
   "new": [{"text": "no title"}, {"title": "half a jump", "jump": {"label": "Only label"}}, 7, {"title": "ok"}]}
]
''';

/// Reading a changelog: order, damaged entries, the Markdown for a release.
List<String> checkChangelogParsing() {
  final r = _Report();
  final list = parseChangelog(_sample);
  r.expect(
    list.map((e) => e.version).join(',') == '3.10.0,3.9.0,3.2.0,3.1.0',
    'newest first by number, damaged entries dropped (${list.map((e) => e.version).join(',')})',
  );
  final old = list[2];
  r.expect(old.summary == 'Older.' && old.date == '2026-12-02', 'text is trimmed');
  r.expect(
    old.added.single.jumpLabel == 'Backup' && old.added.single.jumpPath == '/settings/backup',
    'a jump link is read',
  );
  r.expect(list[0].action == 'Run the analysis again.', 'an action is read');
  r.expect(list[1].action == null && list[1].date.isEmpty, 'a blank action and a missing date are nothing');
  r.expect(
    list[0].added.length == 1 && list[0].changed.length == 1 && list[0].fixed.length == 1 && list[0].items.length == 3,
    'three lists',
  );
  final bad = list[3];
  r.expect(
    bad.added.map((e) => e.title).join(',') == 'half a jump,ok' && bad.added.first.jumpPath == null,
    'items without a title or with half a link are repaired (${bad.added.map((e) => e.title)})',
  );

  for (final broken in ['{"a": 1}', '"text"', '42']) {
    try {
      parseChangelog(broken);
      r.expect(false, 'a changelog that is not a list should fail: $broken');
    } on FormatException {
      // expected
    }
  }
  try {
    parseChangelog('[{"version":');
    r.expect(false, 'invalid JSON should fail');
  } on FormatException {
    // expected
  }
  r.expect(parseChangelog('[]').isEmpty, 'an empty list is fine');

  r.expect(releaseOf(list, '3.9.0')?.summary == 'In the middle.', 'releaseOf finds a version');
  r.expect(releaseOf(list, 'v3.9') != null, 'releaseOf ignores a leading v and missing zeros');
  r.expect(releaseOf(list, '4.0.0') == null, 'releaseOf finds nothing for an unknown version');

  final md = releaseNotesMarkdown(list, '3.10.0');
  r.expect(md.startsWith('Newer by number.\n'), 'markdown starts with the summary');
  r.expect(md.contains('> **Action required** -- Run the analysis again.'), 'markdown has the action');
  r.expect(
    md.contains('### New\n- **B**\n') && md.contains('### Changed\n- **C** -- c\n') && md.contains('### Fixed\n- **D** -- d\n'),
    'markdown has the three lists ($md)',
  );
  final mid = releaseNotesMarkdown(list, '3.9.0');
  r.expect(!mid.contains('###') && !mid.contains('Action'), 'markdown leaves out empty lists and a blank action');
  r.expect(releaseNotesMarkdown(list, '8.0.0') == 'Danon 8.0.0\n', 'markdown for an unknown version is a plain line');

  // in French, and in English where there is none
  const both = '''
[{"version": "3.3.0", "summary": "Two things.", "fr": {"summary": "Deux choses."},
  "new": [{"title": "A", "text": "a", "fr": {"title": "Un", "text": "un"}}, {"title": "B", "text": "b", "fr": 7}]}]
''';
  final fr = parseChangelog(both, language: 'fr').single;
  r.expect(
    fr.summary == 'Deux choses.' && fr.added.map((e) => '${e.title}=${e.text}').join(',') == 'Un=un,B=b',
    'the French texts are read (${fr.summary} ${fr.added.map((e) => e.title)})',
  );
  r.expect(parseChangelog(both).single.added.first.title == 'A', 'and the English ones by default');
  final text = releaseText(both, '3.3.0');
  final french = notesIn('fr', text);
  r.expect(french == 'Deux choses.\n\n### Nouveau\n- **Un** -- un\n- **B** -- b', 'the French part of a release ($french)');
  r.expect(notesIn('en', text) == 'Two things.\n\n### New\n- **A** -- a\n- **B** -- b', 'its English part');
  r.expect(notesIn('de', text) == notesIn('en', text), 'English for another language');
  r.expect(notesIn('fr', 'Old notes.\n\n### New') == 'Old notes.\n\n### New', 'notes of an older release stay whole');
  return r.errors;
}

/// The changelog shipped in `assets/changelog.json`. [settingsTabs] are the names of the
/// tabs of Settings a "jump to" link may name.
List<String> checkShippedChangelog(Set<String> settingsTabs, {String path = 'assets/changelog.json'}) {
  final r = _Report();
  final text = File(path).readAsStringSync();
  final List<ChangelogRelease> list;
  try {
    list = parseChangelog(text);
  } on FormatException catch (e) {
    return ['the shipped changelog does not parse: $e'];
  }
  final raw = jsonDecode(text) as List;
  r.expect(list.length == raw.length, 'no entry of the shipped changelog is damaged (${list.length} of ${raw.length})');
  r.expect(list.isNotEmpty && list.first.version == appVersion, 'the newest entry is the app version $appVersion (${list.isEmpty ? 'none' : list.first.version})');
  final current = releaseOf(list, appVersion);
  r.expect(current != null && current.summary.length >= 20, 'the app version has a real summary');
  r.expect(current != null && current.items.isNotEmpty, 'the app version lists at least one change');
  r.expect(list.map((e) => e.version).toSet().length == list.length, 'no version appears twice');
  r.expect(releaseText(text, appVersion).length <= maxReleaseNotes, 'the release text is not cut');
  final french = parseChangelog(text, language: 'fr');
  for (final (i, e) in list.indexed) {
    r.expect(french[i].summary != e.summary, 'version ${e.version} has a French summary');
    for (final (n, it) in e.items.indexed) {
      final fr = french[i].items.elementAt(n);
      r.expect(fr.title != it.title && (it.text.isEmpty || fr.text != it.text), 'version ${e.version}: "${it.title}" is in French');
    }
    r.expect(RegExp(r'^\d+\.\d+\.\d+$').hasMatch(e.version), 'version ${e.version} is x.y.z');
    final d = DateTime.tryParse(e.date);
    r.expect(d != null && isoDay(e.date) == e.date, 'version ${e.version} has a YYYY-MM-DD date (${e.date})');
    for (final it in e.items) {
      final jump = it.jumpPath;
      if (jump == null) continue;
      final ok = jump.startsWith('/settings/')
          ? settingsTabs.contains(jump.substring('/settings/'.length))
          : const ['/library/', '/search'].any(jump.startsWith);
      r.expect(ok, 'version ${e.version}: "${it.title}" jumps to a page that does not exist ($jump)');
    }
  }
  return r.errors;
}

/// What is read from GitHub's "latest release" answer.
List<String> checkLatestRelease() {
  final r = _Report();
  const fallback = 'https://github.com/x/y/releases';
  LatestRelease? parse(Map<String, Object?> j, {bool any = false}) =>
      parseLatestRelease(j, fallbackPage: fallback, allowAnyHost: any);

  final ok = parse({
    'tag_name': 'v3.3.0',
    'html_url': 'https://github.com/x/y/releases/tag/v3.3.0',
    'body': '  Line 1\r\nLine 2  \r\n',
    'published_at': '2026-12-10T08:00:00Z',
  });
  r.expect(ok != null && ok.version == '3.3.0', 'the leading v is dropped');
  r.expect(ok?.page == 'https://github.com/x/y/releases/tag/v3.3.0', 'a github.com page is kept');
  r.expect(ok?.notes == 'Line 1\nLine 2', 'notes are trimmed and use plain newlines (${jsonEncode(ok?.notes)})');
  r.expect(ok?.published == '2026-12-10T08:00:00Z' && isoDay(ok!.published) == '2026-12-10', 'the date is kept');

  for (final bad in [
    'http://github.com/x/y',
    'https://evil.example/github.com',
    'https://github.com.evil.example/x',
    'javascript:alert(1)',
    'file:///C:/Windows/System32/calc.exe',
    '',
    'not a url',
  ]) {
    final res = parse({'tag_name': '3.3.0', 'html_url': bad});
    r.expect(res?.page == fallback, 'an unsafe page falls back to the releases page: ${jsonEncode(bad)} -> ${res?.page}');
  }
  r.expect(parse({'tag_name': '3.3.0'})?.page == fallback, 'no page falls back too');
  r.expect(
    parse({'tag_name': '3.3.0', 'html_url': 'http://127.0.0.1:8123/rel'}, any: true)?.page == 'http://127.0.0.1:8123/rel',
    'a test server is allowed when asked for',
  );
  r.expect(
    parse({'tag_name': '3.3.0', 'html_url': 'javascript:alert(1)'}, any: true)?.page == fallback,
    'even then, a script address is never kept',
  );

  r.expect(parse({'tag_name': '3.3.0', 'draft': true}) == null, 'a draft is ignored');
  r.expect(parse({'tag_name': '3.3.0', 'prerelease': true}) == null, 'a pre-release is ignored');
  r.expect(parse({'tag_name': ''}) == null && parse({'tag_name': 'v'}) == null && parse({}) == null, 'no tag means no release');
  final long = parse({'tag_name': '3.3.0', 'body': 'x' * (maxReleaseNotes + 5000)});
  r.expect(long != null && long.notes.length == maxReleaseNotes + 1 && long.notes.endsWith('…'), 'long notes are cut (${long?.notes.length})');
  r.expect(parse({'tag_name': '3.3.0', 'body': null})?.notes == '', 'no notes is an empty string');
  r.expect(isoDay('2026-12-02T10:00:00Z') == '2026-12-02' && isoDay('') == '' && isoDay('yesterday') == '', 'isoDay');

  // the release text is shown without its Markdown marks
  const source =
      'The summary.\n\n### New\n- **A title** -- what it does.\n- Another, with `%APPDATA%\\Danon`.\n\n'
      '> **Action required** -- read this.\n\nTo update: see [the page](https://github.com/x/y)\nor download it.\n\n'
      '- A wrapped item\n  that goes on.';
  const readable =
      'The summary.\n\nNew\n• A title: what it does.\n• Another, with %APPDATA%\\Danon.\n\n'
      'Action required: read this.\n\nTo update: see the page or download it.\n\n'
      '• A wrapped item that goes on.';
  r.expect(plainNotes(source) == readable, 'markdown marks are removed (${jsonEncode(plainNotes(source))})');
  r.expect(plainNotes('') == '' && plainNotes('\n\n\n') == '', 'empty notes stay empty');
  r.expect(plainNotes('2 * 3 = 6 and snake_case_name') == '2 * 3 = 6 and snake_case_name', 'ordinary text is left alone');
  r.expect(plainNotes('- **Un titre** -- ce qu’il fait.', language: 'fr') == '• Un titre : ce qu’il fait.', 'a French colon has a space before it');
  return r.errors;
}

/// The "read" mark.
List<String> checkSeenStore() {
  final r = _Report();
  final tmp = Directory.systemTemp.createTempSync('danon_wn_');
  try {
    final path = p.join(tmp.path, 'deeper', 'whats-new.json');
    final s = SeenStore(path);
    r.expect(s.read() == null, 'nothing read at first');
    s.write('3.2.0');
    r.expect(s.read() == '3.2.0', 'a version is remembered (and its folder created)');
    r.expect(!File('$path.tmp').existsSync(), 'no temporary file is left');
    s.write('3.3.0');
    r.expect(SeenStore(path).read() == '3.3.0', 'a new version replaces it');
    for (final junk in ['{"seen": ', '[]', '{"seen": 5}', '{"seen": ""}', '']) {
      File(path).writeAsStringSync(junk);
      r.expect(s.read() == null, 'a damaged file counts as unread: ${jsonEncode(junk)}');
    }
    // a path that cannot be written is not an error
    final blocker = p.join(tmp.path, 'blocker')..let((f) => File(f).writeAsStringSync('x'));
    SeenStore(p.join(blocker, 'x.json')).write('1.0.0');
    r.expect(true, 'unwritable path');
  } finally {
    tmp.deleteSync(recursive: true);
  }
  return r.errors;
}

extension _Let<T> on T {
  void let(void Function(T) f) => f(this);
}
