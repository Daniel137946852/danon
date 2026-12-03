// Danon: updating the program from inside itself. Pure Dart.
//
// Which file of a release is the Windows program, and how the download will be checked. A
// release that offers no safe address or no checksum is never installed from inside the app:
// the person is sent to its page instead.

import '../whatsnew/release.dart';
import 'common.dart';

/// Largest package accepted (the real one is about 25 MB).
const int maxPackageBytes = 500 << 20;

/// The package of one release.
class UpdatePackage {
  const UpdatePackage({
    required this.version,
    required this.fileName,
    required this.url,
    required this.size,
    this.sha256,
    this.checksumUrl,
  });

  final String version;
  final String fileName;
  final Uri url;
  final int size;

  /// Checksum published by GitHub for the file.
  final String? sha256;

  /// The `.sha256` file published next to it by the build.
  final Uri? checksumUrl;
}

/// The name the build workflow gives the Windows package of [version].
String windowsPackageName(String version) => 'Danon-$version-windows-x64-portable.zip';

/// The Windows package of [release], or null when it cannot be installed from inside the app.
UpdatePackage? pickWindowsPackage(LatestRelease release, {bool allowLoopback = false}) {
  // The version ends up in file names, so nothing but a plain version number is accepted.
  if (!RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(release.version)) return null;
  final name = windowsPackageName(release.version);

  Uri? addressOf(ReleaseAsset a) {
    final u = Uri.tryParse(a.url);
    return u != null && isReleaseDownloadUrl(u, allowLoopback: allowLoopback) ? u : null;
  }

  ReleaseAsset? zip;
  ReleaseAsset? sum;
  for (final a in release.assets) {
    if (a.name == name) zip = a;
    if (a.name == '$name.sha256') sum = a;
  }
  if (zip == null || zip.size <= 0 || zip.size > maxPackageBytes) return null;
  final url = addressOf(zip);
  if (url == null) return null;
  final checksumUrl = sum == null ? null : addressOf(sum);
  if (zip.sha256 == null && checksumUrl == null) return null;
  return UpdatePackage(
    version: release.version,
    fileName: name,
    url: url,
    size: zip.size,
    sha256: zip.sha256,
    checksumUrl: checksumUrl,
  );
}

/// The checksum for [fileName] in the text of a `.sha256` file (`<hex>  <name>`), or null.
String? parseChecksumFile(String text, String fileName) {
  for (final line in text.split('\n')) {
    final m = RegExp(r'^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$').firstMatch(line);
    if (m != null && m.group(2) == fileName) return m.group(1)!.toLowerCase();
  }
  return null;
}
