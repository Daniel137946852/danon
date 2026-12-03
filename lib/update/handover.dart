// Danon: updating the program from inside itself. Pure Dart.
//
// The old copy starts the new one before it has finished quitting. So that the new one does
// not read the settings while the old one is still saving them, the old copy holds a lock on a
// small file until its process ends, and the new one waits for that lock.

import 'dart:async';
import 'dart:io';

/// Command line of a copy started by the update: where the lock is, and the version before.
const String afterUpdateFlag = '--after-update=';
const String updatedFromFlag = '--updated-from=';

/// Kept open until the process ends: that is what releases the lock.
RandomAccessFile? _held;

/// Takes the lock at [path], for as long as this process lives.
void holdHandoverLock(String path) {
  File(path).parent.createSync(recursive: true);
  _held?.closeSync();
  _held = File(path).openSync(mode: FileMode.write)
    ..writeStringSync('$pid')
    ..lockSync(FileLock.exclusive);
}

/// Releases the lock, when the new copy could not be started after all.
void releaseHandoverLock() {
  _held?.closeSync();
  _held = null;
}

/// What the command line of a freshly updated copy says.
class AfterUpdate {
  const AfterUpdate({required this.lockPath, required this.from});
  final String lockPath;

  /// The version that was replaced ('' when not said).
  final String from;
}

AfterUpdate? parseAfterUpdate(List<String> args) {
  String? lock;
  var from = '';
  for (final a in args) {
    if (a.startsWith(afterUpdateFlag)) lock = a.substring(afterUpdateFlag.length);
    if (a.startsWith(updatedFromFlag)) from = a.substring(updatedFromFlag.length);
  }
  if (lock == null || lock.isEmpty) return null;
  return AfterUpdate(lockPath: lock, from: from);
}

/// Waits until the copy that holds the lock at [path] has ended, at most [timeout]. Returns
/// false when it was still there after that.
Future<bool> waitForHandover(String path, {Duration timeout = const Duration(seconds: 30)}) async {
  if (!File(path).existsSync()) return true;
  try {
    // Append: opening must not need to change what the other copy has locked.
    final file = await File(path).open(mode: FileMode.append);
    Future<void> release(RandomAccessFile f) async {
      await f.unlock();
      await f.close();
    }

    final request = file.lock(FileLock.blockingExclusive);
    try {
      await request.timeout(timeout);
    } on TimeoutException {
      // The request cannot be withdrawn: give the lock back whenever it is granted, or this
      // copy would hold it for the rest of its life.
      unawaited(request.then(release).catchError((Object _) {}));
      return false;
    }
    await release(file);
    return true;
  } on FileSystemException {
    return false;
  }
}
