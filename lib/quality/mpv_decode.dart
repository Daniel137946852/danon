// Danon: audio quality analysis. Pure Dart + dart:ffi (no Flutter imports).
//
// Decodes any audio file libmpv can play (MP3, FLAC, M4A, Ogg, Opus, AIFF, APE...) to a
// float WAV, as fast as the CPU allows (mpv's "pcm" audio output is not paced by a
// clock), using libmpv, which the app already ships. It makes its own mpv instance, so
// it never touches the player. Blocking: run it in an isolate.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _CreateC = Pointer<Void> Function();
typedef _Create = Pointer<Void> Function();
typedef _InitC = Int32 Function(Pointer<Void>);
typedef _Init = int Function(Pointer<Void>);
typedef _SetOptC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _SetOpt = int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _CommandC = Int32 Function(Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef _Command = int Function(Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef _WaitC = Pointer<Int32> Function(Pointer<Void>, Double);
typedef _Wait = Pointer<Int32> Function(Pointer<Void>, double);
typedef _DestroyC = Void Function(Pointer<Void>);
typedef _Destroy = void Function(Pointer<Void>);
typedef _ErrStrC = Pointer<Utf8> Function(Int32);
typedef _ErrStr = Pointer<Utf8> Function(int);

/// Raised when libmpv cannot decode a file.
class DecodeException implements Exception {
  const DecodeException(this.message);
  final String message;

  @override
  String toString() => 'DecodeException: $message';
}

/// Name under which libmpv is found by the dynamic loader on this platform (the app
/// ships it next to the executable on Windows).
String defaultMpvLibrary() {
  if (Platform.isWindows) return 'libmpv-2.dll';
  if (Platform.isMacOS) return 'libmpv.2.dylib';
  return 'libmpv.so.2';
}

const int _eventShutdown = 1;
const int _eventEndFile = 7;
const int _endFileError = 4;

/// Decodes [input] to a 32-bit float WAV at [output] and returns the seconds it took.
/// Throws a [DecodeException] if mpv fails or [timeout] passes.
double decodeToFloatWav(
  String input,
  String output, {
  String? library,
  Duration timeout = const Duration(minutes: 10),
}) {
  final DynamicLibrary lib;
  try {
    lib = DynamicLibrary.open(library ?? defaultMpvLibrary());
  } catch (e) {
    throw DecodeException('libmpv could not be loaded: $e');
  }
  final create = lib.lookupFunction<_CreateC, _Create>('mpv_create');
  final init = lib.lookupFunction<_InitC, _Init>('mpv_initialize');
  final setOpt = lib.lookupFunction<_SetOptC, _SetOpt>('mpv_set_option_string');
  final command = lib.lookupFunction<_CommandC, _Command>('mpv_command');
  final wait = lib.lookupFunction<_WaitC, _Wait>('mpv_wait_event');
  final destroy = lib.lookupFunction<_DestroyC, _Destroy>('mpv_terminate_destroy');
  final errStr = lib.lookupFunction<_ErrStrC, _ErrStr>('mpv_error_string');

  final sw = Stopwatch()..start();
  final ctx = create();
  if (ctx == nullptr) throw const DecodeException('mpv_create failed');
  try {
    // Options a given libmpv build may not have (scripting, ytdl...) are optional.
    void opt(String k, String v, {bool optional = false}) {
      final kp = k.toNativeUtf8();
      final vp = v.toNativeUtf8();
      final r = setOpt(ctx, kp, vp);
      calloc.free(kp);
      calloc.free(vp);
      if (r < 0 && !optional) {
        throw DecodeException('mpv option $k=$v: ${errStr(r).toDartString()}');
      }
    }

    opt('config', 'no', optional: true);
    opt('load-scripts', 'no', optional: true);
    opt('terminal', 'no', optional: true);
    opt('ytdl', 'no', optional: true);
    opt('sub-auto', 'no', optional: true);
    opt('audio-display', 'no', optional: true);
    opt('vid', 'no');
    opt('vo', 'null');
    opt('gapless-audio', 'no');
    opt('replaygain', 'no');
    opt('volume', '100');
    opt('ao', 'pcm');
    opt('ao-pcm-file', output);
    opt('ao-pcm-waveheader', 'yes');
    opt('audio-format', 'float');
    opt('audio-channels', 'auto');
    final r = init(ctx);
    if (r < 0) {
      throw DecodeException('mpv_initialize: ${errStr(r).toDartString()}');
    }

    final args = calloc<Pointer<Utf8>>(3);
    final a0 = 'loadfile'.toNativeUtf8();
    final a1 = input.toNativeUtf8();
    args[0] = a0;
    args[1] = a1;
    args[2] = nullptr;
    final cr = command(ctx, args);
    calloc.free(a0);
    calloc.free(a1);
    calloc.free(args);
    if (cr < 0) {
      throw DecodeException('loadfile: ${errStr(cr).toDartString()}');
    }

    // Wait for the end of the file or a shutdown.
    for (;;) {
      final ev = wait(ctx, 5);
      final id = ev.value;
      if (id == _eventEndFile) {
        // mpv_event { int event_id; int error; uint64 reply_userdata; void* data }
        // data -> mpv_event_end_file { int reason; int error; ... }
        final data = (ev.cast<Uint8>() + 16).cast<Pointer<Int32>>().value;
        final reason = data.value;
        final error = (data + 1).value;
        if (reason == _endFileError || error < 0) {
          throw DecodeException(
            'mpv could not decode this file: ${errStr(error).toDartString()}',
          );
        }
        break;
      }
      if (id == _eventShutdown) break;
      if (sw.elapsed > timeout) {
        throw const DecodeException('decoding timed out');
      }
    }
  } finally {
    // Also closes the output file: the WAV header gets its final size.
    destroy(ctx);
  }
  return sw.elapsedMicroseconds / 1e6;
}
