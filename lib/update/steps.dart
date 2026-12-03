// Danon: updating the program from inside itself. Pure Dart.
//
// The heavy half of an update, once the package is downloaded and verified: unpack it, then
// put its files in place. Kept as a plain top-level function so it can run in a background
// isolate.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'install.dart';
import 'unpack.dart';

/// The journal of replaced files, in the update work folder.
String journalPathIn(String workDir) => p.join(workDir, 'installed.json');

/// The lock handed from the old copy to the new one.
String handoverPathIn(String workDir) => p.join(workDir, 'handover.lock');

/// Unpacks [zip] and installs it into [appDir]. The zip and the unpacked copy are removed
/// whatever happens.
InstallReport unpackAndInstall({required String zip, required String workDir, required String appDir}) {
  final unpacked = p.join(workDir, 'unpacked');
  try {
    final files = unpackPackage(zip, unpacked);
    return installFiles(
      from: unpacked,
      files: files,
      appDir: appDir,
      journalPath: journalPathIn(workDir),
    );
  } finally {
    try {
      final d = Directory(unpacked);
      if (d.existsSync()) d.deleteSync(recursive: true);
      final z = File(zip);
      if (z.existsSync()) z.deleteSync();
    } on FileSystemException {
      // Leftovers in the work folder are replaced by the next update.
    }
  }
}
