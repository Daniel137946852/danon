// Danon: backup, restore and relink of the library. Pure Dart.
//
// Runs the long jobs in a background isolate so the interface never freezes, reports their
// progress, and lets the person cancel them. The jobs check for cancellation between files,
// so a cancel takes effect when the file being copied is done.

import 'dart:async';
import 'dart:isolate';

import 'common.dart';
import 'create.dart';
import 'relink.dart';
import 'restore.dart';

/// A job running in the background.
class JobHandle<T> {
  JobHandle._(this.progress, this.result, this._cancel);

  /// What the job is doing; closed when it ends.
  final Stream<BackupStep> progress;

  /// The result, or a [BackupException] / [BackupCancelled].
  final Future<T> result;
  final void Function() _cancel;

  void cancel() => _cancel();
}

enum _Kind { create, restore, plan }

/// What a job sends back: exactly one of these.
class _Done {
  const _Done(this.value);
  final Object? value;
}

class _Failed {
  const _Failed(this.message, {required this.known});
  final String message;

  /// A problem to tell the person about, not a bug.
  final bool known;
}

class _Cancelled {
  const _Cancelled();
}

class _Request {
  const _Request(this.out, this.kind, this.args);
  final SendPort out;
  final _Kind kind;
  final Object args;
}

Future<void> _entry(_Request r) async {
  final control = ReceivePort();
  var cancelled = false;
  control.listen((m) {
    if (m == 'cancel') cancelled = true;
  });
  r.out.send(control.sendPort);
  void step(BackupStep s) => r.out.send(s);
  bool isCancelled() => cancelled;
  try {
    final value = switch (r.kind) {
      _Kind.create => await createBackup(
        r.args as BackupOptions,
        onStep: step,
        cancelled: isCancelled,
      ),
      _Kind.restore => await stageRestore(
        r.args as RestoreOptions,
        onStep: step,
        cancelled: isCancelled,
      ),
      _Kind.plan => await _plan(r.args as RelinkRequest, isCancelled),
    };
    r.out.send(_Done(value));
  } on BackupCancelled {
    r.out.send(const _Cancelled());
  } on BackupException catch (e) {
    r.out.send(_Failed(e.message, known: true));
  } on Object catch (e) {
    r.out.send(_Failed('$e', known: false));
  } finally {
    control.close();
  }
}

/// What to look for, and where.
class RelinkRequest {
  const RelinkRequest({required this.missing, required this.root, required this.extensions});
  final List<KnownFile> missing;
  final String root;
  final List<String> extensions;
}

Future<RelinkPlan> _plan(RelinkRequest q, CancelCheck cancelled) =>
    planRelink(q.missing, q.root, q.extensions, cancelled: cancelled);

JobHandle<T> _start<T>(_Kind kind, Object args) {
  final port = ReceivePort();
  final progress = StreamController<BackupStep>.broadcast();
  final done = Completer<T>();
  SendPort? control;
  var cancelRequested = false;

  void finish() {
    port.close();
    unawaited(progress.close());
  }

  port.listen((m) {
    switch (m) {
      case final SendPort sp:
        control = sp;
        if (cancelRequested) sp.send('cancel');
      case final BackupStep s:
        progress.add(s);
      case _Done(:final value):
        if (!done.isCompleted) done.complete(value as T);
        finish();
      case _Failed(:final message, :final known):
        if (!done.isCompleted) {
          done.completeError(
            known ? BackupException(message) : StateError(message),
          );
        }
        finish();
      case _Cancelled():
        if (!done.isCompleted) done.completeError(const BackupCancelled());
        finish();
      default:
        // An uncaught error ([message, stack]) or the isolate ending without a result.
        if (!done.isCompleted) {
          done.completeError(
            const BackupException('The background task stopped unexpectedly.'),
          );
        }
        finish();
    }
  });
  unawaited(
    Isolate.spawn(
      _entry,
      _Request(port.sendPort, kind, args),
      onError: port.sendPort,
      onExit: port.sendPort,
    ).catchError((Object e) {
      if (!done.isCompleted) {
        done.completeError(BackupException('Could not start the background task: $e'));
      }
      finish();
      return Isolate.current;
    }),
  );

  return JobHandle<T>._(progress.stream, done.future, () {
    cancelRequested = true;
    control?.send('cancel');
  });
}

/// Makes a backup in the background.
JobHandle<BackupResult> startBackup(BackupOptions o) => _start(_Kind.create, o);

/// Stages a restore in the background (step 1: see restore.dart).
JobHandle<RestoreResult> startRestore(RestoreOptions o) => _start(_Kind.restore, o);

/// Looks for moved files in the background.
JobHandle<RelinkPlan> startRelinkPlan(RelinkRequest q) => _start(_Kind.plan, q);
