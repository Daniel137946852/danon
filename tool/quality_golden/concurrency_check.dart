// Development check: analysing several files at the same time must give the same results
// as analysing them one by one. (An early version shared a temp file name between
// parallel analyses and silently gave several tracks the same verdict.)
//
//   dart --packages=.dart_tool/package_config.json tool/quality_golden/concurrency_check.dart \
//        <libmpv-2.dll> <audio file> <audio file>...
//
// Needs at least two files that differ in content.

import 'dart:io';

import 'package:yesplaymusic/quality/worker.dart';

double _fingerprint(AnalysisOutcome o) =>
    (o.analysis['peakDb'] as num).toDouble() +
    (o.analysis['bandwidthHz'] as num).toDouble() +
    (o.analysis['rmsDb'] as num).toDouble();

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln('usage: concurrency_check.dart <libmpv-2.dll> <audio file> <audio file>...');
    exit(2);
  }
  final dll = args[0];
  final files = args.skip(1).toList();
  final alone = <String, double>{};
  for (final f in files) {
    alone[f] = _fingerprint(await analyzeInIsolate(f, mpvLibrary: dll));
  }
  var bad = 0;
  const rounds = 8;
  for (var round = 0; round < rounds; round++) {
    final outs = await Future.wait([
      for (final f in files) analyzeInIsolate(f, mpvLibrary: dll),
    ]);
    for (var i = 0; i < files.length; i++) {
      if ((_fingerprint(outs[i]) - alone[files[i]]!).abs() > 1e-9) {
        bad++;
        stdout.writeln('MISMATCH in round $round for ${files[i]}');
      }
    }
  }
  stdout.writeln(
    bad == 0
        ? 'OK: $rounds rounds of ${files.length} parallel analyses, all identical to the sequential ones'
        : '$bad mismatches',
  );
  exit(bad == 0 ? 0 : 1);
}
