// Runs the comparisons of golden_checks.dart under `flutter test`.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'demo_signals.dart';
import 'golden_checks.dart';
import 'header_checks.dart';
import 'wav_file_checks.dart';

void main() {
  final golden = loadGolden();

  test('AIFF, AIFC and APE headers are read', () async {
    expect(await checkNewHeaders(), isEmpty);
  });

  test('a WAV read block by block gives the same measures as one held in memory', () {
    expect(checkWavBlocks(), isEmpty);
  });

  test('judgeTrack gives the same verdicts as the JavaScript engine', () {
    final errors = checkVerdicts(golden);
    expect(errors.take(20).toList(), isEmpty, reason: '${errors.length} mismatches');
  });

  test("where Danon's wording differs from it", () {
    expect(checkDanonWording(), isEmpty);
  });

  test('a lowpass hidden behind short bursts is found, and only then', () {
    expect(checkHiddenWall(), isEmpty);
  });

  group('analyzePcm matches the JavaScript engine on demo signals', () {
    final synth = synthMusic(1 << 19, 44100, 4242);
    for (final kind in ['full', 'lp16', 'fake24', 'up88', 'hires']) {
      test(kind, () {
        final errors = checkDemo(golden, kind, synth);
        expect(errors.take(20).toList(), isEmpty, reason: '${errors.length} mismatches');
      });
    }
  });

  // Needs the author's own sample files; set DANON_TEST_MEDIA to their folder.
  final media = Platform.environment['DANON_TEST_MEDIA'];
  group('probeAudioFile matches the JavaScript engine on real files', () {
    for (final c in (golden['containers'] as List).map(obj)) {
      final name = c['name'] as String;
      test(name, () async {
        final errors = await checkContainers(golden, media!, name);
        expect(errors, isEmpty);
      }, skip: media == null ? 'DANON_TEST_MEDIA is not set' : false);
    }
  });
}
