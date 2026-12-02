// Development probe: runs the app's whole analysis pipeline (lib/quality/worker.dart:
// headers, libmpv decoding, measures, verdict) on audio files, without building the app.
//
//   dart --packages=.dart_tool/package_config.json tool/quality_golden/mpv_decode_probe.dart \
//        <libmpv-2.dll> <audio file>...
//
// It prints one human line and one machine-readable JSON line per file; the JSON lines are
// what tool/quality_golden/mpv_js_compare.mjs prints for the JavaScript engine on the same
// decoded audio, so the two can be compared on real files.

import 'dart:convert';
import 'dart:io';

import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/worker.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: mpv_decode_probe.dart <libmpv-2.dll> <audio file>...');
    exit(2);
  }
  final dll = args[0];
  for (final input in args.skip(1)) {
    final name = input.split(RegExp(r'[\\/]')).last;
    final sw = Stopwatch()..start();
    // Through an isolate, like the app does.
    final out = await analyzeInIsolate(input, mpvLibrary: dll);
    final secs = sw.elapsedMilliseconds / 1000;
    final a = QualityAnalysis.fromJson(out.analysis);
    final v = Verdict.fromJson(out.verdict);
    stdout.writeln(
      'JSON:${jsonEncode({'name': name, 'key': v.key, 'label': v.label, 'cutoffHz': a.cutoffHz, 'bandwidthHz': a.bandwidthHz, 'cliffDb': a.cliffDb, 'peakDb': a.peakDb, 'rmsDb': a.rmsDb, 'dr': a.dynamicRange, 'clipRuns': a.clipRuns, 'active': a.activeFrames, 'confidence': v.confidence, 'score': v.score})}',
    );
    stdout.writeln(
      '$name: ${a.seconds.toStringAsFixed(2)} s @ ${a.sampleRate} Hz, analysed in ${secs.toStringAsFixed(2)} s, '
      'spectrogram ${out.spectroFrames}x${out.spectroRows}\n'
      '    -> ${v.label} [${v.key}/${v.level.name}] cutoff=${a.cutoffHz?.toStringAsFixed(0)} '
      'bw=${a.bandwidthHz.toStringAsFixed(0)} peak=${a.peakDb.toStringAsFixed(2)} dr=${a.dynamicRange.toStringAsFixed(2)}\n'
      '    ${v.summary}',
    );
  }
}
