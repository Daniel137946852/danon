// Danon: "What's New" and update notices. Pure Dart (no Flutter imports), so the release
// script and the checks run on the plain Dart VM.
//
// The notes of every version are shipped inside the program (`assets/changelog.json`), so
// they show right after an update, offline. Each version has a date, a summary and lists
// "New", "Changed" and "Fixed" (a title, a text and an optional "jump to" link to a page of
// the app), and optionally an "action" the person has to do after updating. A "fr" object next
// to the English texts holds the French ones.

import 'dart:convert';

import '../l10n/danon.dart';
import '../version.dart';
import 'release.dart';

class ChangelogItem {
  const ChangelogItem({
    required this.title,
    this.text = '',
    this.jumpLabel,
    this.jumpPath,
  });

  final String title;
  final String text;

  /// A page the item can take the person to: a label and a path (`/settings/backup`,
  /// `/library/albums`...). Both or none.
  final String? jumpLabel;
  final String? jumpPath;
}

class ChangelogRelease {
  const ChangelogRelease({
    required this.version,
    required this.date,
    required this.summary,
    this.action,
    this.added = const [],
    this.changed = const [],
    this.fixed = const [],
  });

  final String version;

  /// `2026-12-02`, as written in the file.
  final String date;
  final String summary;

  /// Something to do after updating (re-run a step, check a setting).
  final String? action;
  final List<ChangelogItem> added;
  final List<ChangelogItem> changed;
  final List<ChangelogItem> fixed;

  /// Every item of the release, in reading order.
  Iterable<ChangelogItem> get items => [...added, ...changed, ...fixed];
}

String _str(Object? v) => v is String ? v.trim() : '';

/// The text [key] of [entry] in [language], or the English one.
String _text(Map<Object?, Object?> entry, String key, String language) {
  final own = entry[language];
  final text = own is Map ? _str(own[key]) : '';
  return text.isEmpty ? _str(entry[key]) : text;
}

List<ChangelogItem> _items(Object? raw, String language) {
  if (raw is! List) return const [];
  final out = <ChangelogItem>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final title = _text(e, 'title', language);
    if (title.isEmpty) continue;
    final jump = e['jump'];
    final label = jump is Map ? _str(jump['label']) : '';
    final path = jump is Map ? _str(jump['path']) : '';
    out.add(
      ChangelogItem(
        title: title,
        text: _text(e, 'text', language),
        jumpLabel: label.isNotEmpty && path.isNotEmpty ? label : null,
        jumpPath: label.isNotEmpty && path.isNotEmpty ? path : null,
      ),
    );
  }
  return out;
}

/// Reads a changelog. One damaged entry (no version, no summary) is skipped and never costs
/// the others. Throws [FormatException] when [json] is not a list at all. Newest first.
List<ChangelogRelease> parseChangelog(String json, {String language = 'en'}) {
  final Object? j = jsonDecode(json);
  if (j is! List) throw const FormatException('The changelog is not a list.');
  final out = <ChangelogRelease>[];
  for (final e in j) {
    if (e is! Map) continue;
    final version = _str(e['version']);
    final summary = _text(e, 'summary', language);
    if (version.isEmpty || summary.isEmpty) continue;
    final action = _text(e, 'action', language);
    out.add(
      ChangelogRelease(
        version: version,
        date: _str(e['date']),
        summary: summary,
        action: action.isEmpty ? null : action,
        added: _items(e['new'], language),
        changed: _items(e['changed'], language),
        fixed: _items(e['fixed'], language),
      ),
    );
  }
  // Numeric order (3.10.0 after 3.9.0); equal versions keep their file order.
  final indexed = [for (var i = 0; i < out.length; i++) (i, out[i])];
  indexed.sort((a, b) {
    final c = compareVersions(b.$2.version, a.$2.version);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final (_, r) in indexed) r];
}

/// The release of [version] in [releases], or null.
ChangelogRelease? releaseOf(List<ChangelogRelease> releases, String version) {
  for (final r in releases) {
    if (compareVersions(r.version, version) == 0 && r.version.trim() == version.trim()) {
      return r;
    }
  }
  for (final r in releases) {
    if (compareVersions(r.version, version) == 0) return r;
  }
  return null;
}

/// The text of the GitHub release of [version], which Danon shows again in its update notice:
/// one part per language of [noteLanguages] (see [notesIn]).
String releaseText(String changelog, String version) => [
  for (final MapEntry(key: language, value: name) in noteLanguages.entries)
    '## $name\n\n${releaseNotesMarkdown(parseChangelog(changelog, language: language), version, language: language)}',
].join('\n');

/// The notes of [version] as Markdown. [releases] without that version gives a plain default.
String releaseNotesMarkdown(
  List<ChangelogRelease> releases,
  String version, {
  String language = 'en',
}) {
  final r = releaseOf(releases, version);
  final b = StringBuffer();
  if (r == null) {
    b.writeln('Danon $version');
    return b.toString();
  }
  b.writeln(r.summary);
  if (r.action != null) {
    b
      ..writeln()
      ..writeln('> **${trIn(language, 'Action required')}** -- ${r.action}');
  }
  for (final (title, list) in [('New', r.added), ('Changed', r.changed), ('Fixed', r.fixed)]) {
    if (list.isEmpty) continue;
    b
      ..writeln()
      ..writeln('### ${trIn(language, title)}');
    for (final it in list) {
      b.writeln('- **${it.title}**${it.text.isEmpty ? '' : ' -- ${it.text}'}');
    }
  }
  return b.toString();
}
