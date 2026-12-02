// Danon: "What's New" and update notices. Pure Dart.
//
// What the update check reads from GitHub's "latest release" answer. The text and the link
// come from the network, so they are treated as untrusted: the notes are plain text only,
// capped in length, and the page to open must be on github.com over https.

/// The newest published release of the project.
class LatestRelease {
  const LatestRelease({
    required this.version,
    required this.page,
    this.notes = '',
    this.published = '',
  });

  /// `3.3.0` (without a leading `v`).
  final String version;

  /// The release page, always https and on github.com.
  final String page;

  /// The release text (Markdown source, shown as plain text).
  final String notes;

  /// ISO date of the publication, as sent.
  final String published;
}

/// Longest release text kept.
const int maxReleaseNotes = 4000;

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
  );
}

/// `2026-12-02` from an ISO date or date-time, or '' when it does not look like one.
String isoDay(String iso) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  return m == null ? '' : '${m.group(1)}-${m.group(2)}-${m.group(3)}';
}
