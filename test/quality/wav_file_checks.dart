// A WAV read from disk block by block (lib/quality/wav_file.dart) must give the same
// samples and the same measures as the whole file decoded in memory (wav.dart).
//
// No test framework in here: it returns a list of mismatches, so it runs both from
// `flutter test` (golden_test.dart) and from tool/quality_golden/check.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/wav.dart';
import 'package:yesplaymusic/quality/wav_file.dart';

/// Noise with a few clipped passages; [channels] different ones.
List<Int32List> _signal(int channels, int length, int bits) {
  final rnd = math.Random(11);
  final top = (1 << (bits - 1)) - 1;
  return [
    for (var c = 0; c < channels; c++)
      Int32List.fromList([
        for (var i = 0; i < length; i++)
          // Clipped runs, one of them across the border between two blocks of the reader.
          (i % 9000 < 6 || (i >= 65534 && i < 65540))
              ? top
              : ((rnd.nextDouble() - 0.5) * top * 0.8).round(),
      ]),
  ];
}

List<String> checkWavBlocks() {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  final dir = Directory.systemTemp.createTempSync('danon_wavtest_');
  try {
    for (final (name, channels, bits, length) in [
      ('stereo 24-bit, three blocks', 2, 24, 150000),
      ('mono 16-bit', 1, 16, 70001),
      ('three channels, two kept', 3, 16, 66000),
      ('shorter than one window', 2, 16, 1000),
    ]) {
      final bytes = encodeWavInt(_signal(channels, length, bits), 44100, bits);
      final file = File('${dir.path}${Platform.pathSeparator}$channels-$bits-$length.wav')
        ..writeAsBytesSync(bytes);
      final memory = decodeWav(bytes);
      final disk = WavFile.open(file.path);
      try {
        expect(
          disk.channels == memory.channels.length && disk.length == memory.length,
          '$name: size ${disk.channels} x ${disk.length}',
        );
        expect(disk.sampleRate == 44100 && disk.bits == bits && !disk.isFloat, '$name: format');
        // Blocks read out of order, one of them up to the very end.
        for (final (start, count) in [(length - 100, 100), (0, 64), (length ~/ 3, 500)]) {
          final into = List.generate(disk.channels, (_) => Float32List(count));
          disk.read(start, count, into);
          for (var c = 0; c < disk.channels; c++) {
            for (var i = 0; i < count; i++) {
              if (into[c][i] != memory.channels[c][start + i]) {
                errors.add('$name: sample $c/${start + i} differs');
                i = count;
              }
            }
          }
        }
        final a = analyzeBlocks(disk, 44100, declaredBits: bits);
        final b = analyzePcm(memory.channels, 44100, declaredBits: bits);
        expect(jsonEncode(a.toJson()) == jsonEncode(b.toJson()), '$name: the measures differ\n${a.toJson()}\n${b.toJson()}');
        expect(base64.encode(a.spectro) == base64.encode(b.spectro), '$name: the spectrograms differ');
        expect(a.avg.join(',') == b.avg.join(','), '$name: the average spectra differ');
        if (length > 66000) expect(a.clipRuns > 0, '$name: clipping is seen');
      } finally {
        disk.close();
      }
    }

    // Not a WAV: refused, and the file is not kept open (Windows could not delete it).
    final junk = File('${dir.path}${Platform.pathSeparator}junk.wav')
      ..writeAsBytesSync(List.filled(200, 7));
    try {
      WavFile.open(junk.path).close();
      errors.add('junk was opened as a WAV');
    } on FormatException {
      // Expected.
    }
    junk.deleteSync();
  } finally {
    dir.deleteSync(recursive: true);
  }
  return errors;
}
