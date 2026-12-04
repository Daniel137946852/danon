// Checks of the one-click update (lib/update). No test framework: each function returns the
// list of problems, so they run under `flutter test` (update_test.dart) and on the plain
// Dart VM (tool/update_check.dart).

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/update/common.dart';
import 'package:yesplaymusic/update/download.dart';
import 'package:yesplaymusic/update/handover.dart';
import 'package:yesplaymusic/update/install.dart';
import 'package:yesplaymusic/update/package.dart';
import 'package:yesplaymusic/update/steps.dart';
import 'package:yesplaymusic/update/unpack.dart';
import 'package:yesplaymusic/whatsnew/release.dart';

class _Report {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  /// [body] must refuse with an [UpdateException] whose message contains [part].
  Future<void> refused(String what, String part, Future<void> Function() body) async {
    try {
      await body();
      errors.add('$what: was accepted');
    } on UpdateException catch (e) {
      expect(e.message.contains(part), '$what: refused with "${e.message}"');
    } on Object catch (e) {
      errors.add('$what: crashed with $e');
    }
  }
}

Directory _temp() => Directory.systemTemp.createTempSync('danon-update-check-');

void _remove(Directory d) {
  try {
    d.deleteSync(recursive: true);
  } on FileSystemException {
    // A temporary folder.
  }
}

void _put(String root, String name, String text) {
  File(p.join(root, name))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
}

String _read(String root, String name) {
  final f = File(p.join(root, name));
  return f.existsSync() ? f.readAsStringSync() : '<missing>';
}

/// Every file below [root], as sorted `/` names.
List<String> _list(String root) => [
  for (final f in Directory(root).listSync(recursive: true))
    if (f is File) p.relative(f.path, from: root).replaceAll('\\', '/'),
]..sort();

List<int> _zip(Map<String, String> files) {
  final a = Archive();
  for (final e in files.entries) {
    final bytes = utf8.encode(e.value);
    a.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(a);
}

const _base = 'https://github.com/$updateRepo/releases/download/v3.3.0';
const _name = 'Danon-3.3.0-windows-x64-portable.zip';
final _hex = 'a' * 64;

Map<String, Object?> _answer({String? digest, String? zipUrl, bool sum = true, String tag = 'v3.3.0'}) => {
  'tag_name': tag,
  'html_url': 'https://github.com/$updateRepo/releases/tag/$tag',
  'body': 'notes',
  'assets': [
    {'name': _name, 'browser_download_url': zipUrl ?? '$_base/$_name', 'size': 1000, 'digest': ?digest},
    if (sum) {'name': '$_name.sha256', 'browser_download_url': '$_base/$_name.sha256', 'size': 100},
    {'name': 'broken'},
    'not an object',
  ],
};

LatestRelease _release(Map<String, Object?> j) => parseLatestRelease(j, fallbackPage: 'https://github.com/x')!;

/// Which file of a release would be installed, and which releases are left alone.
Future<List<String>> checkPackageChoice() async {
  final r = _Report();
  final good = _release(_answer(digest: 'sha256:${_hex.toUpperCase()}'));
  r.expect(good.assets.length == 2, 'two usable assets (${good.assets.length})');
  final pkg = pickWindowsPackage(good);
  r.expect(pkg != null && pkg.fileName == _name && pkg.size == 1000, 'the Windows zip is chosen');
  r.expect(pkg?.sha256 == _hex, 'the digest of GitHub is read');
  r.expect(pkg?.checksumUrl.toString() == '$_base/$_name.sha256', 'the .sha256 file is found');
  r.expect(pickWindowsPackage(_release(_answer()))?.sha256 == null, 'a release without digest still has its .sha256');
  r.expect(pickWindowsPackage(_release(_answer(sum: false))) == null, 'no checksum at all: not installable');
  r.expect(pickWindowsPackage(_release(_answer(digest: 'md5:abc', sum: false))) == null, 'an unknown digest is no checksum');
  for (final bad in [
    'http://github.com/$updateRepo/releases/download/v3.3.0/$_name',
    'https://example.com/$updateRepo/releases/download/v3.3.0/$_name',
    'https://github.com/someone/else/releases/download/v3.3.0/$_name',
    'https://github.com.evil.example/$updateRepo/releases/download/v3.3.0/$_name',
    'http://127.0.0.1:1/$_name',
    'file:///C:/Windows/$_name',
  ]) {
    r.expect(pickWindowsPackage(_release(_answer(zipUrl: bad))) == null, 'address refused: $bad');
  }
  r.expect(
    pickWindowsPackage(_release(_answer(zipUrl: 'http://127.0.0.1:1/$_name', sum: false, digest: 'sha256:$_hex')), allowLoopback: true) != null,
    'tests may use this computer',
  );
  r.expect(pickWindowsPackage(_release(_answer(tag: 'v3.3.0-beta'))) == null, 'only plain version numbers');
  r.expect(pickWindowsPackage(_release(_answer(tag: 'v../../x'))) == null, 'a strange tag is refused');
  r.expect(
    isDownloadRedirectUrl(Uri.parse('https://release-assets.githubusercontent.com/x')) &&
        isDownloadRedirectUrl(Uri.parse('https://objects.githubusercontent.com/x')) &&
        !isDownloadRedirectUrl(Uri.parse('https://githubusercontent.com.evil.example/x')) &&
        !isDownloadRedirectUrl(Uri.parse('http://objects.githubusercontent.com/x')),
    'redirects stay on GitHub',
  );
  r.expect(parseChecksumFile('${_hex.toUpperCase()}  $_name\n', _name) == _hex, 'sha256sum format');
  r.expect(parseChecksumFile('$_hex *$_name\r\n', _name) == _hex, 'binary mode format');
  r.expect(parseChecksumFile('$_hex  other.zip\n', _name) == null, 'a checksum of another file');
  r.expect(parseChecksumFile('nonsense', _name) == null, 'not a checksum');
  return r.errors;
}

/// Downloading from a fake server on this computer.
Future<List<String>> checkDownload() async {
  final r = _Report();
  final dir = _temp();
  final body = List<int>.generate(300000, (i) => (i * 31) % 251);
  final good = sha256.convert(body).toString();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final seen = <String>[];
  server.listen((req) async {
    final res = req.response;
    seen.add(req.uri.path);
    try {
      switch (req.uri.path) {
        case '/zip':
          res.statusCode = 302;
          res.headers.set('location', '/real');
        case '/real':
          res.add(body);
        case '/short':
          res.add(body.sublist(0, 1000));
        case '/away':
          res.statusCode = 302;
          res.headers.set('location', 'https://example.com/x');
        case '/loop':
          res.statusCode = 302;
          res.headers.set('location', '/loop');
        case '/sum':
          res.write('$good  $_name\n');
        case '/badsum':
          res.write('$_hex  $_name\n');
        case '/bigsum':
          res.write('x' * 10000);
        default:
          res.statusCode = 404;
      }
      await res.close();
    } on Object {
      // The client went away.
    }
  });
  final http = HttpClient();
  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
  UpdatePackage pkg(String zip, {String? sha, String? sum, int? size}) => UpdatePackage(
    version: '3.3.0',
    fileName: _name,
    url: at(zip),
    size: size ?? body.length,
    sha256: sha,
    checksumUrl: sum == null ? null : at(sum),
  );
  Future<String> get(UpdatePackage q, {bool Function()? cancel}) =>
      fetchPackage(http, q, p.join(dir.path, 'dl'), allowLoopback: true, isCancelled: cancel);
  try {
    var last = 0;
    final path = await fetchPackage(
      http,
      pkg('/zip', sha: good, sum: '/sum'),
      p.join(dir.path, 'dl'),
      allowLoopback: true,
      onProgress: (d, t) => last = d,
    );
    r.expect(sha256.convert(File(path).readAsBytesSync()).toString() == good, 'the file arrives intact');
    r.expect(last == body.length, 'progress reaches the end ($last)');
    r.expect(seen.join(' ') == '/sum /zip /real', 'the redirect is followed (${seen.join(' ')})');
    File(path).deleteSync();
    r.expect((await get(pkg('/zip', sum: '/sum'))).endsWith(_name), 'the .sha256 file alone is enough');
    File(path).deleteSync();
    await r.refused('wrong checksum', 'does not match', () => get(pkg('/zip', sha: _hex)));
    await r.refused('checksums that disagree', 'do not agree', () => get(pkg('/zip', sha: good, sum: '/badsum')));
    await r.refused('checksum file too big', 'not what was expected', () => get(pkg('/zip', sum: '/bigsum')));
    await r.refused('missing file', '404', () => get(pkg('/nothing', sha: good)));
    await r.refused('truncated', 'incomplete', () => get(pkg('/short', sha: good)));
    await r.refused('too long', 'larger', () => get(pkg('/zip', sha: good, size: 100)));
    await r.refused('redirect elsewhere', 'unexpected', () => get(pkg('/away', sha: good)));
    await r.refused('redirect loop', 'too many', () => get(pkg('/loop', sha: good)));
    await r.refused('loopback not allowed outside tests', 'unexpected', () async {
      await fetchPackage(http, pkg('/zip', sha: good), p.join(dir.path, 'dl'));
    });
    try {
      await get(pkg('/zip', sha: good), cancel: () => true);
      r.errors.add('cancel: the download went on');
    } on UpdateCancelled {
      // Expected.
    }
    final left = Directory(p.join(dir.path, 'dl')).listSync();
    r.expect(left.isEmpty, 'nothing is left after refusals: ${left.map((f) => p.basename(f.path)).join(', ')}');
  } finally {
    http.close(force: true);
    await server.close(force: true);
    _remove(dir);
  }
  return r.errors;
}

const _program = {
  'Danon.exe': 'exe new',
  'flutter_windows.dll': 'engine same',
  'data/app.so': 'code new',
  'data/flutter_assets/added.txt': 'added',
};

/// Unpacking a package: only safe, complete ones.
Future<List<String>> checkUnpack() async {
  final r = _Report();
  final dir = _temp();
  try {
    final zip = p.join(dir.path, 'a.zip');
    File(zip).writeAsBytesSync(_zip(_program));
    final out = p.join(dir.path, 'out');
    _put(out, 'stale.txt', 'from before');
    final files = unpackPackage(zip, out);
    r.expect(files.length == 4 && _list(out).length == 4, 'four files, the folder emptied first (${_list(out)})');
    r.expect(_read(out, 'data/app.so') == 'code new', 'content');

    for (final bad in [
      '../evil.txt',
      'data/../../evil.txt',
      '/evil.txt',
      'C:/evil.txt',
      'data/evil.',
      'data/x.danon-old',
      'data/x.danon-new',
    ]) {
      File(zip).writeAsBytesSync(_zip({..._program, bad: 'x'}));
      await r.refused('name $bad', 'unsafe', () async => unpackPackage(zip, out));
    }
    r.expect(!File(p.join(dir.path, 'evil.txt')).existsSync(), 'nothing escaped');
    // The zip writer used here turns backslashes into slashes, so this one is checked directly.
    await r.refused('backslash name', 'unsafe', () async => checkPackageName(r'..\evil.txt'));
    File(zip).writeAsBytesSync(_zip({'Danon.exe': 'x', 'flutter_windows.dll': 'y'}));
    await r.refused('incomplete program', 'data/app.so', () async => unpackPackage(zip, out));
    File(zip).writeAsBytesSync(_zip({..._program, 'DANON.EXE': 'twice'}));
    await r.refused('two names that differ by case', 'damaged', () async => unpackPackage(zip, out));
    File(zip).writeAsStringSync('this is not a zip at all');
    await r.refused('not a zip', '', () async => unpackPackage(zip, out));
  } finally {
    _remove(dir);
  }
  return r.errors;
}

void _oldProgram(String app) {
  _put(app, 'Danon.exe', 'exe old');
  _put(app, 'flutter_windows.dll', 'engine same');
  _put(app, 'data/app.so', 'code old');
  _put(app, 'my notes.txt', 'mine');
}

/// Replacing the program's files, undoing it when something goes wrong, and cleaning up.
Future<List<String>> checkInstall() async {
  final r = _Report();
  final dir = _temp();
  try {
    final app = p.join(dir.path, 'app');
    final work = p.join(dir.path, 'work');
    final from = p.join(dir.path, 'from');
    _oldProgram(app);
    for (final e in _program.entries) {
      _put(from, e.key, e.value);
    }
    final journal = journalPathIn(work);
    final before = {for (final n in _list(app)) n: _read(app, n)};

    // A rename that fails halfway: everything must come back.
    for (final failAt in ['flutter_windows.dll', 'data/app.so', 'data/flutter_assets/added.txt']) {
      var seen = 0;
      try {
        installFiles(
          from: from,
          files: _program.keys.toList(),
          appDir: app,
          journalPath: journal,
          beforeSwap: (n) {
            seen++;
            if (n == failAt) throw FileSystemException('locked by something', n);
          },
        );
        if (failAt != 'flutter_windows.dll') r.errors.add('failure at $failAt was ignored');
        // The unchanged file is never swapped, so that "failure" does not happen.
        for (final e in before.entries) {
          _put(app, e.key, e.value);
        }
        File(p.join(app, 'data/flutter_assets/added.txt')).deleteSync();
        cleanUpAfterUpdate(journal);
      } on UpdateException catch (e) {
        r.expect(e.message.contains('Nothing was changed'), 'says nothing changed: ${e.message}');
        final after = {for (final n in _list(app)) n: _read(app, n)};
        r.expect(jsonEncode(after) == jsonEncode(before), 'failure at $failAt after $seen: restored ($after)');
        cleanUpAfterUpdate(journal);
      }
    }

    final report = installFiles(from: from, files: _program.keys.toList(), appDir: app, journalPath: journal);
    r.expect(
      report.replaced == 2 && report.added == 1 && report.unchanged == 1,
      'two replaced, one added, one unchanged (${report.replaced}/${report.added}/${report.unchanged})',
    );
    r.expect(_read(app, 'Danon.exe') == 'exe new' && _read(app, 'data/app.so') == 'code new', 'the new files are in place');
    r.expect(_read(app, 'my notes.txt') == 'mine', 'other files are left alone');
    r.expect(_read(app, 'Danon.exe.danon-old') == 'exe old', 'the old program is kept for now');
    r.expect(!File(p.join(app, 'flutter_windows.dll.danon-old')).existsSync(), 'an identical file is not touched');

    // A second update before any cleanup: both leftovers are remembered.
    _put(from, 'Danon.exe', 'exe newer');
    installFiles(from: from, files: _program.keys.toList(), appDir: app, journalPath: journal);
    r.expect(_read(app, 'Danon.exe') == 'exe newer', 'second update');
    r.expect(cleanUpAfterUpdate(journal) == 0, 'everything can be removed');
    r.expect(
      _list(app).join(',') == 'Danon.exe,data/app.so,data/flutter_assets/added.txt,flutter_windows.dll,my notes.txt',
      'clean folder: ${_list(app)}',
    );
    r.expect(!File(journal).existsSync(), 'the journal goes with the leftovers');
    r.expect(cleanUpAfterUpdate(journal) == 0, 'cleaning twice is harmless');

    // A journal cannot make the cleanup delete anything else.
    File(journal).writeAsStringSync(jsonEncode({'appDir': app, 'files': ['../work/x', 'my notes.txt']}));
    cleanUpAfterUpdate(journal);
    r.expect(_read(app, 'my notes.txt') == 'mine', 'cleanup only removes leftovers');

    final other = p.join(dir.path, 'other');
    _put(other, 'readme.txt', 'not Danon');
    await r.refused('not a Danon folder', 'does not hold Danon', () async {
      installFiles(from: from, files: _program.keys.toList(), appDir: other, journalPath: journal);
    });
    r.expect(_list(other).join() == 'readme.txt', 'nothing written there');
    r.expect(canWriteInto(app) && !canWriteInto(p.join(dir.path, 'no such folder')), 'writable test');

    // Files Danon stopped shipping are removed, and only from a folder that is Danon's.
    for (final name in [...retiredFiles, 'libmpv-2.dll']) {
      _put(app, name, 'old library');
      _put(other, name, 'not ours');
    }
    r.expect(removeRetiredFiles(other) == 0 && _list(other).length == 4, 'a folder without Danon keeps everything');
    _put(app, 'YesPlayMusic.exe', 'upstream');
    r.expect(removeRetiredFiles(app) == 0, 'kept where YesPlayMusic lives too');
    File(p.join(app, 'YesPlayMusic.exe')).deleteSync();
    r.expect(removeRetiredFiles(app) == retiredFiles.length, 'the retired files are removed');
    r.expect(
      _list(app).join(',') == 'Danon.exe,data/app.so,data/flutter_assets/added.txt,flutter_windows.dll,libmpv-2.dll,my notes.txt',
      'and nothing else: ${_list(app)}',
    );
    r.expect(removeRetiredFiles(app) == 0, 'a second start finds nothing');

    // From the zip to the installed program.
    final app2 = p.join(dir.path, 'app2');
    _oldProgram(app2);
    final zip = p.join(work, 'download', _name);
    File(zip)
      ..createSync(recursive: true)
      ..writeAsBytesSync(_zip(_program));
    unpackAndInstall(zip: zip, workDir: work, appDir: app2);
    r.expect(_read(app2, 'data/app.so') == 'code new', 'installed from the zip');
    r.expect(!File(zip).existsSync() && !Directory(p.join(work, 'unpacked')).existsSync(), 'the download is removed');
  } finally {
    _remove(dir);
  }
  return r.errors;
}

/// The command line given to the restarted copy.
Future<List<String>> checkHandoverArguments() async {
  final r = _Report();
  r.expect(parseAfterUpdate(const []) == null, 'a normal start');
  r.expect(parseAfterUpdate(const ['--after-update=']) == null, 'an empty lock path');
  final a = parseAfterUpdate(const ['x', r'--after-update=C:\a b\handover.lock', '--updated-from=3.2.0']);
  r.expect(a?.lockPath == r'C:\a b\handover.lock' && a?.from == '3.2.0', 'path with spaces and version');
  r.expect(await waitForHandover(p.join(Directory.systemTemp.path, 'danon-no-such-lock')), 'no lock, no wait');
  return r.errors;
}
