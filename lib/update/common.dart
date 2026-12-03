// Danon: updating the program from inside itself. Pure Dart (no Flutter imports), so it is
// tested on the plain Dart VM.
//
// Shared pieces: the errors, and which addresses a download may come from.

/// Where Danon's releases are published.
const String updateRepo = 'Daniel137946852/danon';

/// A problem the person can be told about in plain words. Anything else that goes wrong is a
/// bug.
class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Thrown when the person cancelled the download.
class UpdateCancelled implements Exception {
  const UpdateCancelled();

  @override
  String toString() => 'Cancelled';
}

/// An address on this very computer, as used by the tests' fake release server.
bool isLoopbackUrl(Uri u) =>
    (u.scheme == 'http' || u.scheme == 'https') &&
    (u.host == '127.0.0.1' || u.host == 'localhost' || u.host == '::1');

/// A file of one of Danon's own releases: the only address a download may start from.
/// [allowLoopback] lets tests use a server on this computer.
bool isReleaseDownloadUrl(Uri u, {bool allowLoopback = false}) =>
    (u.scheme == 'https' &&
        u.host == 'github.com' &&
        u.path.startsWith('/$updateRepo/releases/download/') &&
        !u.pathSegments.contains('..')) ||
    (allowLoopback && isLoopbackUrl(u));

/// Where GitHub may redirect a download to.
bool isDownloadRedirectUrl(Uri u, {bool allowLoopback = false}) =>
    (u.scheme == 'https' && (u.host == 'github.com' || u.host.endsWith('.githubusercontent.com'))) ||
    (allowLoopback && isLoopbackUrl(u));
