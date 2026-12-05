// Danon: "What's New" and update notices. Pure Dart.
//
// What the update check reads from GitHub's "latest release" answer. The text and the link
// come from the network, so they are treated as untrusted: the notes are plain text only,
// capped in length, and the page to open must be on github.com over https.

/// A file attached to a release.
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    this.sha256,
  });

  final String name;

  /// The download address, as sent: checked before use.
  final String url;
  final int size;

  /// The checksum GitHub publishes for the file (64 hex digits, lower case), when it does.
  final String? sha256;
}

/// The newest published release of the project.
class LatestRelease {
  const LatestRelease({
    required this.version,
    required this.page,
    this.notes = '',
    this.published = '',
    this.assets = const [],
  });

  final List<ReleaseAsset> assets;

  /// `3.3.0` (without a leading `v`).
  final String version;

  /// The release page, always https and on github.com.
  final String page;

  /// The release text (Markdown source, shown as plain text).
  final String notes;

  /// ISO date of the publication, as sent.
  final String published;
}

/// Longest release text kept (all its languages).
const int maxReleaseNotes = 12000;

/// The languages a release text is written in, each under a `## <name>` heading. The first
/// one is French: Danon 3.2.1 and older show the start of the whole text.
const Map<String, String> noteLanguages = {'fr': 'Français', 'en': 'English'};

/// The part of the release text [notes] written in [language], in English when it has none,
/// and all of it when it is not divided by language.
String notesIn(String language, String notes) {
  final parts = <String, List<String>>{};
  List<String>? part;
  for (final line in notes.split('\n')) {
    for (final MapEntry(:key, :value) in noteLanguages.entries) {
      if (line.trim() == '## $value') part = parts[key] = [];
    }
    part?.add(line);
  }
  final own = parts[language] ?? parts['en'];
  return own == null ? notes : own.skip(1).join('\n').trim();
}

/// Reads GitHub's answer for `releases/latest`. Returns null when it holds no usable release
/// (no tag, a draft or a pre-release). [fallbackPage] is used when the answer has no safe
/// link; [allowAnyHost] lets tests point the check at a local server.
LatestRelease? parseLatestRelease(
  Map<Object?, Object?> j, {
  required String fallbackPage,
  bool allowAnyHost = false,
}) {
  if (j['draft'] == true || j['prerelease'] == true) return null;
  final tag = '${j['tag_name'] ?? ''}'.trim();
  if (tag.isEmpty) return null;
  final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
  if (version.isEmpty) return null;

  var page = fallbackPage;
  final uri = Uri.tryParse('${j['html_url'] ?? ''}');
  if (uri != null &&
      uri.scheme == 'https' &&
      (uri.host == 'github.com' || allowAnyHost)) {
    page = uri.toString();
  } else if (uri != null && allowAnyHost && uri.scheme == 'http') {
    page = uri.toString();
  }

  var notes = '${j['body'] ?? ''}'.replaceAll('\r\n', '\n').trim();
  if (notes.length > maxReleaseNotes) {
    notes = '${notes.substring(0, maxReleaseNotes)}…';
  }
  return LatestRelease(
    version: version,
    page: page,
    notes: notes,
    published: '${j['published_at'] ?? ''}',
    assets: _assets(j['assets']),
  );
}

List<ReleaseAsset> _assets(Object? list) {
  if (list is! List) return const [];
  final digest = RegExp(r'^sha256:([0-9a-fA-F]{64})$');
  return [
    for (final a in list)
      if (a is Map && a['name'] is String && a['browser_download_url'] is String && a['size'] is int)
        ReleaseAsset(
          name: a['name'] as String,
          url: a['browser_download_url'] as String,
          size: a['size'] as int,
          sha256: digest.firstMatch('${a['digest'] ?? ''}')?.group(1)?.toLowerCase(),
        ),
  ];
}

/// The release text made readable without a Markdown renderer: heading, quote, bold, code and
/// link marks are removed, list items get a bullet, `--` after a title becomes a colon, and
/// lines that were only wrapped in the source are joined again. In French the colon has a space
/// before it, as in Danon's other French texts.
String plainNotes(String markdown, {String language = 'en'}) {
  final heading = RegExp(r'^#{1,6}\s+');
  final bullet = RegExp(r'^[-*+]\s+');
  final quote = RegExp(r'^>\s?');
  final out = <String>[];
  var open = false; // the next source line may continue the last one
  for (final raw in markdown.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty) {
      if (out.isNotEmpty && out.last.isNotEmpty) out.add('');
      open = false;
      continue;
    }
    var starts = true;
    final isHeading = heading.hasMatch(line);
    if (isHeading) {
      line = line.replaceFirst(heading, '');
    } else if (bullet.hasMatch(line)) {
      line = '• ${line.replaceFirst(bullet, '')}';
    } else if (quote.hasMatch(line)) {
      line = line.replaceFirst(quote, '');
    } else {
      starts = false;
    }
    if (open && !starts) {
      out.last = '${out.last} $line';
    } else {
      out.add(line);
    }
    open = !isHeading;
  }
  return out
      .join('\n')
      .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'\[([^\]\n]+)\]\([^)\s]+\)'), (m) => m[1]!)
      .replaceAll(' -- ', language == 'fr' ? ' : ' : ': ')
      .trim();
}

/// `2026-12-02` from an ISO date or date-time, or '' when it does not look like one.
String isoDay(String iso) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  return m == null ? '' : '${m.group(1)}-${m.group(2)}-${m.group(3)}';
}
