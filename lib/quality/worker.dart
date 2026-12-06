// Danon: audio quality analysis. Pure Dart + dart:ffi (no Flutter imports).
//
// The whole analysis of one file, meant to run in a background isolate: read its
// headers, decode it (WAV directly, anything else through libmpv), measure it, judge it.

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'analysis.dart';
import 'container.dart';
import 'mpv_decode.dart';
import 'verdict.dart';
import 'wav_file.dart';

/// Raised when a file cannot be analysed (unreadable, too big, undecodable).
class AnalysisException implements Exception {
  const AnalysisException(this.message, {this.decode = false});
  final String message;

  /// The cause is that the audio could not be decoded.
  final bool decode;

  @override
  String toString() => 'AnalysisException: $message';
}

/// What is kept of an analysis: only simple types and typed data, so it can cross
/// isolates.
class AnalysisOutcome {
  const AnalysisOutcome({
    required this.info,
    required this.analysis,
    required this.verdict,
    required this.avg,
    required this.spectroFrames,
    required this.spectroRows,
    required this.spectro,
  });

  /// [TrackInfo.toJson].
  final Map<String, Object?> info;

  /// [QualityAnalysis.toJson] (without the spectrogram).
  final Map<String, Object?> analysis;

  /// [Verdict.toJson].
  final Map<String, Object?> verdict;

  /// Average spectrum in dB, [spectroRows] x 2 values from 0 Hz to Nyquist.
  final Float32List avg;

  /// Spectrogram reduced for storage.
  final int spectroFrames;
  final int spectroRows;
  final Uint8List spectro;
}

/// Averages 2 x 2 cells: a 240 x 512 spectrogram becomes 120 x 256 (a quarter of the
/// size, still plenty for a 600 pixel wide view).
({int frames, int rows, Uint8List data}) reduceSpectrogram(
  Uint8List spectro,
  int frames,
  int rows,
) {
  final nf = frames ~/ 2 < 1 ? 1 : frames ~/ 2;
  final nr = rows ~/ 2 < 1 ? 1 : rows ~/ 2;
  final out = Uint8List(nf * nr);
  for (var t = 0; t < nf; t++) {
    final t0 = t * 2;
    final t1 = t0 + 1 < frames ? t0 + 1 : t0;
    for (var r = 0; r < nr; r++) {
      final r0 = r * 2;
      final r1 = r0 + 1 < rows ? r0 + 1 : r0;
      final s = spectro[t0 * rows + r0] +
          spectro[t0 * rows + r1] +
          spectro[t1 * rows + r0] +
          spectro[t1 * rows + r1];
      out[t * nr + r] = (s + 2) ~/ 4;
    }
  }
  return (frames: nf, rows: nr, data: out);
}

/// Audio decoded through libmpv above this size (2 channels, 32-bit floats) is not analysed:
/// it is written to a temporary file first, and several files are analysed at once.
const int maxDecodedBytes = 900 * 1024 * 1024;

/// Whether the file [info] describes is a WAV that [WavFile] reads where it is. Other depths
/// (8-bit, 20-bit...) go through libmpv like any other format: until 3.2.7 they failed
/// ("WAV depth 8 is not supported").
bool readsInPlace(TrackInfo info) =>
    info.container == 'WAV' &&
    (info.codec == 'PCM'
        ? const {16, 24, 32}.contains(info.bitDepth)
        : info.codec == 'PCM float' && const {32, 64}.contains(info.bitDepth));

/// Whether decoding the file [info] describes would make too big a temporary file. Only audio
/// decoded through libmpv goes through one; a WAV read in place is read block by block,
/// whatever its length (until 3.2.7 it was refused too past this size: a WAV of 45 minutes at
/// 44.1 kHz, 20 at 96 kHz).
bool tooBigToDecode(TrackInfo info) =>
    !readsInPlace(info) &&
    (info.duration ?? 0) * (info.sampleRate ?? 44100) * 2 * 4 > maxDecodedBytes;

/// Analyses the file at [path]. Blocking in its decoding and measuring: call it through
/// [analyzeInIsolate].
Future<AnalysisOutcome> analyzeFile(String path, {String? mpvLibrary}) async {
  final TrackInfo info;
  try {
    info = await probeAudioFile(path);
  } on UnrecognizedFormat catch (e) {
    throw AnalysisException(e.message);
  } on FileSystemException catch (e) {
    throw AnalysisException('File not found or not readable (${e.osError?.message ?? e.message}).');
  }
  if (tooBigToDecode(info)) {
    throw const AnalysisException('Track too long or too high-resolution to analyze.');
  }
  final isPcmWav = readsInPlace(info);

  final QualityAnalysis a;
  Directory? scratch;
  WavFile? wav;
  try {
    var source = path;
    if (!isPcmWav) {
      // A folder of its own, made by the system so its name is unique: several files are
      // analysed at the same time and a shared output file would mix their audio up.
      scratch = Directory.systemTemp.createTempSync('danon_q_');
      source = '${scratch.path}${Platform.pathSeparator}decoded.wav';
      decodeToFloatWav(path, source, library: mpvLibrary);
    }
    // Read from disk block by block while it is measured: the whole track is never in memory.
    wav = WavFile.open(source, maxChannels: info.channels == 1 ? 1 : 2);
    if (wav.length == 0) {
      throw const AnalysisException('No audio could be decoded.', decode: true);
    }
    // The decoded audio must be about as long as the file says: a much shorter result is a
    // truncated or wrong decode, and a verdict on it would be wrong.
    final declared = info.duration;
    if (declared != null && declared > 2) {
      final tolerance = declared * 0.1 > 1 ? declared * 0.1 : 1.0;
      if ((wav.seconds - declared).abs() > tolerance) {
        throw AnalysisException(
          'Decoded audio (${wav.seconds.toStringAsFixed(1)} s) does not match the file (${declared.toStringAsFixed(1)} s).',
          decode: true,
        );
      }
    }
    a = analyzeBlocks(
      wav,
      wav.sampleRate,
      declaredBits: info.lossless ? (info.bitDepth ?? 0) : 0,
      isFloat: info.isFloat,
    );
  } on DecodeException catch (e) {
    throw AnalysisException(e.message, decode: true);
  } on FormatException catch (e) {
    throw AnalysisException('Decoded audio is not readable: ${e.message}', decode: true);
  } finally {
    wav?.close();
    try {
      scratch?.deleteSync(recursive: true);
    } on FileSystemException {
      // Antivirus scanners may still hold it: the temp folder gets cleaned later.
    }
  }
  final v = judgeTrack(info, a);
  final small = reduceSpectrogram(a.spectro, a.frames, a.rows);
  return AnalysisOutcome(
    info: info.toJson(),
    analysis: a.toJson(),
    verdict: v.toJson(),
    avg: a.avg,
    spectroFrames: small.frames,
    spectroRows: small.rows,
    spectro: small.data,
  );
}

/// [analyzeFile] in a background isolate, so the interface never waits for it.
Future<AnalysisOutcome> analyzeInIsolate(String path, {String? mpvLibrary}) =>
    Isolate.run(() => analyzeFile(path, mpvLibrary: mpvLibrary));
