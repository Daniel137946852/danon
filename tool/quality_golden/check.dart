// Runs the golden comparisons of the audio quality analysis on the plain Dart VM
// (no Flutter, no C compiler needed):
//
//   dart --packages=.dart_tool/package_config.json tool/quality_golden/check.dart [media dir]
//
// The same comparisons run under `flutter test` (test/quality/golden_test.dart).

import 'dart:io';

import '../../test/quality/demo_signals.dart';
import '../../test/quality/golden_checks.dart';
import '../../test/quality/header_checks.dart';
import '../../test/quality/store_checks.dart';
import '../../test/quality/wav_file_checks.dart';

Future<void> main(List<String> args) async {
  final golden = loadGolden();
  var failed = 0;

  void report(String name, List<String> errors, Stopwatch sw) {
    if (errors.isEmpty) {
      stdout.writeln('ok    $name (${sw.elapsedMilliseconds} ms)');
    } else {
      failed++;
      stdout.writeln('FAIL  $name: ${errors.length} mismatches');
      for (final e in errors.take(12)) {
        stdout.writeln('        $e');
      }
    }
  }

  var sw = Stopwatch()..start();
  report('results store', await checkStore(), sw);

  sw = Stopwatch()..start();
  report('verdict table', checkVerdicts(golden), sw);

  sw = Stopwatch()..start();
  report('Danon wording', checkDanonWording(), sw);

  sw = Stopwatch()..start();
  report('wall behind bursts', checkHiddenWall(), sw);

  sw = Stopwatch()..start();
  report('WAV read in blocks', checkWavBlocks(), sw);

  sw = Stopwatch()..start();
  report('AIFF and APE headers', await checkNewHeaders(), sw);

  sw = Stopwatch()..start();
  final synth = synthMusic(1 << 19, 44100, 4242);
  stdout.writeln('      synthetic music ready (${sw.elapsedMilliseconds} ms)');
  for (final kind in ['full', 'lp16', 'fake24', 'up88', 'hires']) {
    sw = Stopwatch()..start();
    report('demo $kind', checkDemo(golden, kind, synth), sw);
  }

  final media = args.isNotEmpty ? args[0] : Platform.environment['DANON_TEST_MEDIA'];
  if (media == null) {
    stdout.writeln('skip  container headers (no media dir given)');
  } else {
    for (final c in (golden['containers'] as List).map(obj)) {
      sw = Stopwatch()..start();
      final name = c['name'] as String;
      report('container $name', await checkContainers(golden, media, name), sw);
    }
  }
  stdout.writeln(failed == 0 ? 'ALL OK' : '$failed group(s) failed');
  exit(failed == 0 ? 0 : 1);
}
