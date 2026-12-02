// Development probe: decodes audio files to float WAV with libmpv ("ao=pcm"), the way
// Danon's analysis decodes tracks, then runs the analysis on the result.
//
//   dart --packages=.dart_tool/package_config.json tool/quality_golden/mpv_decode_probe.dart \
//        <libmpv-2.dll> <out dir> <audio file>...
//
// It talks to libmpv directly through dart:ffi (no Flutter), so the decoding recipe can
// be checked without building the app. The WAV files it leaves in <out dir> can be fed
// to the JavaScript engine to compare real decoded audio (see mpv_js_compare.mjs).

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/container.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/wav.dart';

typedef _Create = Pointer<Void> Function();
typedef _CreateC = Pointer<Void> Function();
typedef _Init = int Function(Pointer<Void>);
typedef _InitC = Int32 Function(Pointer<Void>);
typedef _SetOpt = int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _SetOptC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _Command = int Function(Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef _CommandC = Int32 Function(Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef _Wait = Pointer<Int32> Function(Pointer<Void>, double);
typedef _WaitC = Pointer<Int32> Function(Pointer<Void>, Double);
typedef _Destroy = void Function(Pointer<Void>);
typedef _DestroyC = Void Function(Pointer<Void>);
typedef _ErrStr = Pointer<Utf8> Function(int);
typedef _ErrStrC = Pointer<Utf8> Function(Int32);

/// Decodes [input] to a float WAV at [output]. Returns the seconds it took.
double decodeWithMpv(DynamicLibrary lib, String input, String output) {
  final create = lib.lookupFunction<_CreateC, _Create>('mpv_create');
  final init = lib.lookupFunction<_InitC, _Init>('mpv_initialize');
  final setOpt = lib.lookupFunction<_SetOptC, _SetOpt>('mpv_set_option_string');
  final command = lib.lookupFunction<_CommandC, _Command>('mpv_command');
  final wait = lib.lookupFunction<_WaitC, _Wait>('mpv_wait_event');
  final destroy = lib.lookupFunction<_DestroyC, _Destroy>('mpv_terminate_destroy');
  final errStr = lib.lookupFunction<_ErrStrC, _ErrStr>('mpv_error_string');

  final sw = Stopwatch()..start();
  final ctx = create();
  if (ctx == nullptr) throw StateError('mpv_create failed');
  // Options a given libmpv build may not have (scripting, ytdl...) are skipped.
  void opt(String k, String v, {bool optional = false}) {
    final kp = k.toNativeUtf8();
    final vp = v.toNativeUtf8();
    final r = setOpt(ctx, kp, vp);
    calloc.free(kp);
    calloc.free(vp);
    if (r < 0 && !optional) {
      throw StateError('option $k=$v: ${errStr(r).toDartString()}');
    }
  }

  try {
    opt('config', 'no', optional: true);
    opt('load-scripts', 'no', optional: true);
    opt('terminal', 'no', optional: true);
    opt('ytdl', 'no', optional: true);
    opt('vid', 'no');
    opt('vo', 'null');
    opt('sub-auto', 'no', optional: true);
    opt('audio-display', 'no', optional: true);
    opt('gapless-audio', 'no');
    opt('replaygain', 'no');
    opt('volume', '100');
    opt('ao', 'pcm');
    opt('ao-pcm-file', output);
    opt('ao-pcm-waveheader', 'yes');
    opt('audio-format', 'float');
    opt('audio-channels', 'auto');
    final r = init(ctx);
    if (r < 0) throw StateError('mpv_initialize: ${errStr(r).toDartString()}');

    final args = calloc<Pointer<Utf8>>(4);
    final a0 = 'loadfile'.toNativeUtf8();
    final a1 = input.toNativeUtf8();
    args[0] = a0;
    args[1] = a1;
    args[2] = nullptr;
    final cr = command(ctx, args);
    calloc.free(a0);
    calloc.free(a1);
    calloc.free(args);
    if (cr < 0) throw StateError('loadfile: ${errStr(cr).toDartString()}');

    // Wait for the end of the file (MPV_EVENT_END_FILE = 7) or a shutdown.
    for (;;) {
      final ev = wait(ctx, 30);
      final id = ev.value;
      if (id == 7) {
        // mpv_event { int event_id; int error; uint64 reply_userdata; void* data }
        final data = (ev.cast<Uint8>() + 16).cast<Pointer<Int32>>().value;
        final reason = data.value;
        final error = (data + 1).value;
        if (reason == 4 || error < 0) {
          throw StateError('decode error: ${errStr(error).toDartString()}');
        }
        break;
      }
      if (id == 1) break;
      if (id == 0 && sw.elapsed.inSeconds > 600) {
        throw StateError('decode timed out');
      }
    }
  } finally {
    destroy(ctx); // closes the output: the WAV header gets its final size
  }
  return sw.elapsedMicroseconds / 1e6;
}

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln('usage: mpv_decode_probe.dart <libmpv-2.dll> <out dir> <audio file>...');
    exit(2);
  }
  final lib = DynamicLibrary.open(args[0]);
  final outDir = Directory(args[1])..createSync(recursive: true);
  for (final input in args.skip(2)) {
    final name = input.split(RegExp(r'[\\/]')).last;
    final out = '${outDir.path}${Platform.pathSeparator}$name.wav';
    final info = await probeAudioFile(input);
    final secs = decodeWithMpv(lib, input, out);
    final bytes = File(out).readAsBytesSync();
    final pcm = decodeWav(Uint8List.fromList(bytes));
    final t0 = Stopwatch()..start();
    final channels = info.channels == 1 ? [pcm.channels[0]] : pcm.channels;
    final a = analyzePcm(
      channels,
      pcm.sampleRate,
      declaredBits: info.lossless ? (info.bitDepth ?? 0) : 0,
      isFloat: info.isFloat,
    );
    final v = judgeTrack(info, a);
    // Machine-readable line for tool/quality_golden/mpv_js_compare.mjs.
    stdout.writeln(
      'JSON:${jsonEncode({'name': name, 'key': v.key, 'label': v.label, 'cutoffHz': a.cutoffHz, 'bandwidthHz': a.bandwidthHz, 'cliffDb': a.cliffDb, 'peakDb': a.peakDb, 'rmsDb': a.rmsDb, 'dr': a.dynamicRange, 'clipRuns': a.clipRuns, 'active': a.activeFrames, 'confidence': v.confidence, 'score': v.score})}',
    );
    stdout.writeln(
      '$name: decoded ${pcm.seconds.toStringAsFixed(2)} s @ ${pcm.sampleRate} Hz x ${pcm.channels.length} '
      'in ${secs.toStringAsFixed(2)} s (${bytes.length ~/ 1024} KB), analysed in ${t0.elapsedMilliseconds} ms\n'
      '    -> ${v.label} [${v.key}/${v.level.name}] cutoff=${a.cutoffHz?.toStringAsFixed(0)} '
      'bw=${a.bandwidthHz.toStringAsFixed(0)} peak=${a.peakDb.toStringAsFixed(2)} dr=${a.dynamicRange.toStringAsFixed(2)}\n'
      '    ${v.summary}',
    );
  }
}
