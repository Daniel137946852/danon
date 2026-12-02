// Danon: "What's New" and update notices. Pure Dart (no Flutter imports), so the release
// script and the checks run on the plain Dart VM.
//
// The notes of every version are shipped inside the program (`assets/changelog.json`), so
// they show right after an update, offline. Each version has a date, a summary and lists
// "New", "Changed" and "Fixed" (a title, a text and an optional "jump to" link to a page of
// the app), and optionally an "action" the person has to do after updating.

import 'dart:convert';

import '../version.dart';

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

List<ChangelogItem> _items(Object? raw) {
  if (raw is! List) return const [];
  final out = <ChangelogItem>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final title = _str(e['title']);
    if (title.isEmpty) continue;
    final jump = e['jump'];
    final label = jump is Map ? _str(jump['label']) : '';
    final path = jump is Map ? _str(jump['path']) : '';
    out.add(
      ChangelogItem(
        title: title,
        text: _str(e['text']),
        jumpLabel: label.isNotEmpty && path.isNotEmpty ? label : null,
        jumpPath: label.isNotEmpty && path.isNotEmpty ? path : null,
      ),
    );
  }
  return out;
}

/// Reads a changelog. One damaged entry (no version, no summary) is skipped and never costs
/// the others. Throws [FormatException] when [json] is not a list at all. Newest first.
List<ChangelogRelease> parseChangelog(String json) {
  final Object? j = jsonDecode(json);
  if (j is! List) throw const FormatException('The changelog is not a list.');
  final out = <ChangelogRelease>[];
  for (final e in j) {
    if (e is! Map) continue;
    final version = _str(e['version']);
    final summary = _str(e['summary']);
    if (version.isEmpty || summary.isEmpty) continue;
    final action = _str(e['action']);
    out.add(
      ChangelogRelease(
        version: version,
        date: _str(e['date']),
        summary: summary,
        action: action.isEmpty ? null : action,
        added: _items(e['new']),
        changed: _items(e['changed']),
        fixed: _items(e['fixed']),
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

/// The notes of [version] as Markdown: the text of the GitHub release, which Danon shows
/// again in its update notice. [releases] without that version gives a plain default.
String releaseNotesMarkdown(List<ChangelogRelease> releases, String version) {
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
      ..writeln('> **Action required** -- ${r.action}');
  }
  for (final (title, list) in [('New', r.added), ('Changed', r.changed), ('Fixed', r.fixed)]) {
    if (list.isEmpty) continue;
    b
      ..writeln()
      ..writeln('### $title');
    for (final it in list) {
      b.writeln('- **${it.title}**${it.text.isEmpty ? '' : ' -- ${it.text}'}');
    }
  }
  return b.toString();
}
