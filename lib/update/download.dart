// Danon: updating the program from inside itself. Pure Dart.
//
// Downloads a release file and checks it: every redirect must stay on GitHub, the size must
// be the one announced, and the SHA-256 must be the published one.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'common.dart';
import 'package.dart';

const Duration _silence = Duration(seconds: 60);

/// Follows [url] through GitHub's redirects to the final answer. Redirects are followed by
/// hand so each one can be checked before anything is asked of it.
Future<HttpClientResponse> _open(HttpClient http, Uri url, bool allowLoopback) async {
  var at = url;
  for (var hop = 0; hop < 6; hop++) {
    final req = await http.getUrl(at);
    req.followRedirects = false;
    final res = await req.close().timeout(_silence);
    if (const {301, 302, 303, 307, 308}.contains(res.statusCode)) {
      final to = res.headers.value(HttpHeaders.locationHeader);
      await res.drain<void>().timeout(_silence);
      if (to == null) throw const UpdateException('The download server sent a broken redirect.');
      at = at.resolve(to);
      if (!isDownloadRedirectUrl(at, allowLoopback: allowLoopback)) {
        throw UpdateException('The download was redirected somewhere unexpected (${at.host}).');
      }
      continue;
    }
    if (res.statusCode != 200) {
      await res.drain<void>().timeout(_silence);
      throw UpdateException('The download failed (the server answered ${res.statusCode}).');
    }
    return res;
  }
  throw const UpdateException('The download was redirected too many times.');
}

/// Runs [body], turning network and disk failures into words for the person.
Future<T> _explained<T>(Future<T> Function() body) async {
  try {
    return await body();
  } on UpdateException {
    rethrow;
  } on UpdateCancelled {
    rethrow;
  } on TimeoutException {
    throw const UpdateException('The download stopped answering. Check your connection and try again.');
  } on SocketException {
    throw const UpdateException('Could not reach GitHub. Check your connection and try again.');
  } on HandshakeException {
    throw const UpdateException('Could not make a secure connection to GitHub.');
  } on HttpException catch (e) {
    throw UpdateException('The download failed: ${e.message}.');
  } on FileSystemException catch (e) {
    throw UpdateException('Could not save the download: ${e.osError?.message ?? e.message}.');
  }
}

/// The small text file at [url], at most 4 KB.
Future<String> downloadText(HttpClient http, Uri url, {bool allowLoopback = false}) =>
    _explained(() async {
      final res = await _open(http, url, allowLoopback);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(_silence)) {
        bytes.add(chunk);
        if (bytes.length > 4096) throw const UpdateException('The checksum file is not what was expected.');
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    });

/// Downloads [url] into [out], expecting exactly [size] bytes. Returns the SHA-256 of what
/// was received.
Future<String> downloadFile(
  HttpClient http,
  Uri url,
  File out, {
  required int size,
  void Function(int done)? onProgress,
  bool Function()? isCancelled,
  bool allowLoopback = false,
}) => _explained(() async {
  final res = await _open(http, url, allowLoopback);
  final digest = _DigestSink();
  final hash = sha256.startChunkedConversion(digest);
  final file = out.openSync(mode: FileMode.write);
  var done = 0;
  try {
    await for (final chunk in res.timeout(_silence)) {
      if (isCancelled?.call() ?? false) throw const UpdateCancelled();
      done += chunk.length;
      if (done > size) throw const UpdateException('The download is larger than announced.');
      file.writeFromSync(chunk);
      hash.add(chunk);
      onProgress?.call(done);
    }
  } finally {
    file.closeSync();
  }
  if (done != size) throw const UpdateException('The download is incomplete. Try again.');
  hash.close();
  return digest.value!.toString();
});

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Downloads [package] into [dir] and checks it against every published checksum. Returns
/// the path of the verified zip; a file that fails the check is deleted.
Future<String> fetchPackage(
  HttpClient http,
  UpdatePackage package,
  String dir, {
  void Function(int done, int total)? onProgress,
  bool Function()? isCancelled,
  bool allowLoopback = false,
}) async {
  final expected = <String>{?package.sha256};
  if (package.checksumUrl case final url?) {
    final text = await downloadText(http, url, allowLoopback: allowLoopback);
    final sum = parseChecksumFile(text, package.fileName);
    if (sum == null) throw const UpdateException('The checksum file does not mention the package.');
    expected.add(sum);
  }
  if (expected.length != 1) {
    throw const UpdateException('The published checksums do not agree with each other. Nothing was installed.');
  }
  final File part;
  final String out = p.join(dir, package.fileName);
  try {
    Directory(dir).createSync(recursive: true);
    part = File('$out.part');
  } on FileSystemException catch (e) {
    throw UpdateException('Could not prepare the download folder: ${e.osError?.message ?? e.message}.');
  }
  try {
    final got = await downloadFile(
      http,
      package.url,
      part,
      size: package.size,
      onProgress: onProgress == null ? null : (d) => onProgress(d, package.size),
      isCancelled: isCancelled,
      allowLoopback: allowLoopback,
    );
    if (got != expected.single) {
      throw const UpdateException(
        'The download does not match its published checksum (SHA-256). Nothing was installed.',
      );
    }
    part.renameSync(out);
    return out;
  } finally {
    try {
      if (part.existsSync()) part.deleteSync();
    } on FileSystemException {
      // A leftover is removed by the next attempt.
    }
  }
}
