// Comparisons between the Dart port of the audio quality analysis (lib/quality) and the
// reference results of Sillon's JavaScript engine (test/fixtures/quality/golden.json,
// made by tool/quality_golden/gen_golden.mjs).
//
// No test framework in here: the functions return a list of mismatches, so they run
// both from `flutter test` (golden_test.dart) and from the plain Dart VM
// (tool/quality_golden/check.dart), which needs no C compiler.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/container.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/wav.dart';

import 'demo_signals.dart';

typedef Json = Map<String, Object?>;

Json obj(Object? o) => (o as Map).cast<String, Object?>();

Json loadGolden([String path = 'test/fixtures/quality/golden.json']) =>
    obj(jsonDecode(File(path).readAsStringSync()));

/// Tolerance for the measures. The Dart port reproduces the JavaScript engine to about
/// 1e-12 on the demo signals; the margin only absorbs last-bit differences between
/// the two maths libraries.
const double dbTolerance = 1e-6;
const double binTolerance = 1e-6;

/// The reference average spectrum is stored rounded to 4 decimals.
const double avgTolerance = 1e-3;

void _near(List<String> errors, String what, num? actual, num? expected, double tol) {
  if (actual == null || expected == null) {
    if (actual != expected) errors.add('$what: $actual != $expected');
    return;
  }
  if ((actual - expected).abs() > tol) {
    errors.add('$what: $actual vs $expected (tolerance $tol)');
  }
}

void _equal(List<String> errors, String what, Object? actual, Object? expected) {
  if (actual != expected) errors.add('$what: $actual != $expected');
}

QualityAnalysis _analysisForVerdict(Json j) {
  return QualityAnalysis(
    version: 1,
    sampleRate: (j['sr'] as num).toInt(),
    nyquist: (j['sr'] as num) / 2,
    seconds: 0,
    frames: 0,
    rows: 0,
    activeFrames: 0,
    insufficient: j['insufficient'] == true,
    avg: Float32List(0),
    spectro: Uint8List(0),
    dbMin: -130,
    dbMax: -20,
    cutoffOk: j['cutoffOk'] == true,
    cutoffHz: (j['cutoffHz'] as num?)?.toDouble(),
    cliffDb: (j['cliffDb'] as num).toDouble(),
    plateauDb: null,
    aboveDb: null,
    floorDb: 0,
    bandwidthHz: (j['bandwidthHz'] as num).toDouble(),
    peakDb: 0,
    rmsDb: 0,
    crestDb: 0,
    dynamicRange: 0,
    clipRuns: (j['clipRuns'] as num).toInt(),
    clipPerMin: (j['clipPerMin'] as num).toDouble(),
    monoFake: j['monoFake'] == true,
    bits: BitDepthInfo.fromJson(obj(j['bits'])),
  );
}

String _sortedJson(Object? m) {
  final e = obj(m).entries.toList()..sort((a, b) => a.key.compareTo(b.key));
  return jsonEncode(Map.fromEntries(e));
}

void _compareVerdicts(List<String> errors, String name, Json actual, Json expected) {
  for (final k in ['key', 'label', 'short', 'level', 'cat', 'summary', 'origin', 'score', 'srcKbps']) {
    _equal(errors, '$name.$k', actual[k], expected[k]);
  }
  _equal(errors, '$name.reasons', jsonEncode(actual['reasons']), jsonEncode(expected['reasons']));
  _near(errors, '$name.confidence', actual['confidence'] as num, expected['confidence'] as num, 1e-9);
  _equal(errors, '$name.flags', _sortedJson(actual['flags']), _sortedJson(expected['flags']));
}

/// judgeTrack against the JavaScript `judge` on a table of (info, measures) pairs.
List<String> checkVerdicts(Json golden) {
  final errors = <String>[];
  final cases = (golden['verdictCases'] as List).map(obj).toList();
  if (cases.isEmpty) errors.add('no verdict cases in the golden file');
  for (var i = 0; i < cases.length; i++) {
    final c = cases[i];
    final info = TrackInfo.fromJson(obj(c['info']));
    final a = _analysisForVerdict(obj(c['analysis']));
    _compareVerdicts(
      errors,
      'case $i (${info.container} ${info.codec})',
      judgeTrack(info, a).toJson(),
      obj(c['verdict']),
    );
  }
  return errors;
}

/// Where Danon's wording differs from the reference engine's, which the golden file does not
/// cover: faint content measured above a cutoff, the article before 18 dB, and the note on
/// slowed-down versions.
List<String> checkDanonWording() {
  final errors = <String>[];
  const info = TrackInfo(container: 'FLAC', lossless: true, codec: 'FLAC', sampleRate: 44100, bitDepth: 16);
  Verdict judge({required double cut, required double bw, required double cliff}) => judgeTrack(
    info,
    _analysisForVerdict({
      'sr': 44100,
      'insufficient': false,
      'cutoffOk': true,
      'cutoffHz': cut,
      'cliffDb': cliff,
      'bandwidthHz': bw,
      'clipRuns': 0,
      'clipPerMin': 0,
      'monoFake': false,
      'bits': {'declared': 16, 'checked': true, 'unused': 0, 'effective': 16},
    }),
  );
  final above = judge(cut: 18400, bw: 22050, cliff: 18);
  _equal(errors, 'residue key', above.key, 'fake-lossless');
  _equal(
    errors,
    'residue wording',
    above.reasons.first,
    'Abrupt cutoff at 18.4 kHz (an 18 dB drop). Only much weaker content remains above it, up to 22.1 kHz.',
  );
  _equal(errors, 'residue: no claim of silence', above.reasons.join().contains('no signal'), false);
  final empty = judge(cut: 16000, bw: 16400, cliff: 30);
  _equal(
    errors,
    'empty wording',
    empty.reasons.first,
    'Abrupt cutoff at 16.0 kHz (a 30 dB drop), then no signal at all up to 22.1 kHz.',
  );
  for (final name in ['Song (slowed + reverb)', 'SONG SUPER SLOWED', 'morceau ralenti.flac', 'x slow & reverb']) {
    _equal(errors, 'note for "$name"', speedEditNote(empty, name) != null, true);
  }
  _equal(errors, 'no note on an ordinary title', speedEditNote(empty, 'Slow Dancing in the Dark.flac'), null);
  final clean = judge(cut: 21500, bw: 22050, cliff: 15);
  _equal(errors, 'no note without a cut', speedEditNote(clean, 'Song (slowed)'), null);
  return errors;
}

/// White noise, optionally lowpassed at [lowpassHz], with short full-band bursts (like the
/// harmonics of clipping) when [bursts]. Quantised to 16 bits.
Float32List _noise(int length, {double? lowpassHz, bool bursts = false}) {
  const sr = 44100;
  final rnd = math.Random(7);
  final white = Float64List(length + 512);
  for (var i = 0; i < white.length; i++) {
    white[i] = (rnd.nextDouble() - 0.5) * 0.4;
  }
  final out = Float64List(length);
  if (lowpassHz == null) {
    out.setRange(0, length, white);
  } else {
    // windowed sinc, 511 taps
    const half = 255;
    final fc = lowpassHz / sr;
    final h = Float64List(2 * half + 1);
    for (var i = -half; i <= half; i++) {
      final sinc = i == 0 ? 2 * fc : math.sin(2 * math.pi * fc * i) / (math.pi * i);
      final w = 0.42 + 0.5 * math.cos(math.pi * i / half) + 0.08 * math.cos(2 * math.pi * i / half);
      h[i + half] = sinc * w;
    }
    for (var i = 0; i < length; i++) {
      var s = 0.0;
      for (var k = 0; k < h.length; k++) {
        s += h[k] * white[i + k];
      }
      out[i] = s;
    }
  }
  if (bursts) {
    for (var at = 5000; at + 96 < length; at += 20480) {
      for (var i = 0; i < 96; i++) {
        out[at + i] = (rnd.nextDouble() - 0.5) * 1.8;
      }
    }
  }
  final q = Float32List(length);
  for (var i = 0; i < length; i++) {
    q[i] = (out[i].clamp(-0.99, 0.99) * 32767).round() / 32768;
  }
  return q;
}

/// Where Danon sees more than Sillon: a lowpass hidden behind short bursts, which only the
/// typical spectrum shows. A full-band signal with the same bursts must stay authentic.
List<String> checkHiddenWall() {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  const info = TrackInfo(container: 'FLAC', lossless: true, codec: 'FLAC', sampleRate: 44100, bitDepth: 16);
  const length = 44100 * 8;
  QualityAnalysis run(Float32List x) => analyzePcm([x], 44100, declaredBits: 16);

  final masked = run(_noise(length, lowpassHz: 17000, bursts: true));
  expect(!masked.cutoffOk, 'the bursts hide the wall from the average spectrum (drop ${masked.cliffDb})');
  final at = masked.hiddenCutoffHz;
  expect(at != null && (at - 17000).abs() < 400, 'the typical spectrum finds it near 17 kHz ($at)');
  final v = judgeTrack(info, masked);
  expect(v.key == 'suspect-lossless' && v.flags['lossyOrigin'] == true, 'judged suspect (${v.key})');
  expect(v.reasons.length >= 2 && v.reasons.first.contains('Between the bursts'), 'and says why (${v.reasons})');

  final saved = QualityAnalysis.fromJson(obj(jsonDecode(jsonEncode(masked.toJson()))));
  expect(saved.hiddenCutoffHz == at && judgeTrack(info, saved).key == v.key, 'the measure is saved');

  final open = run(_noise(length, bursts: true));
  expect(open.hiddenCutoffHz == null, 'no wall, nothing hidden (${open.hiddenCutoffHz})');
  expect(judgeTrack(info, open).key == 'lossless', 'a full-band signal with bursts stays authentic');

  final plain = run(_noise(length, lowpassHz: 17000));
  expect(plain.cutoffOk && plain.hiddenCutoffHz == null, 'a wall the average shows needs no second pass');
  expect(judgeTrack(info, plain).key == 'fake-lossless', 'and stays fake lossless (${judgeTrack(info, plain).key})');
  return errors;
}

/// Builds the demo signal [kind], runs it through a WAV file and the analysis, and
/// compares the result with the JavaScript engine's.
List<String> checkDemo(Json golden, String kind, List<Float64List> synth) {
  final d = (golden['demos'] as List).map(obj).firstWhere((x) => x['kind'] == kind);
  final errors = <String>[];
  final demo = makeDemo(kind, synth);
  final wav = decodeWav(encodeWavInt(demo.ints, demo.sampleRate, demo.bits));
  _equal(errors, 'sample rate', wav.sampleRate, d['sr']);
  _equal(errors, 'bits', wav.bits, d['bits']);
  final a = analyzePcm(
    wav.channels,
    wav.sampleRate,
    declaredBits: wav.bits,
    isFloat: wav.isFloat,
  );
  final e = obj(d['analysis']);
  _equal(errors, 'sr', a.sampleRate, e['sr']);
  _equal(errors, 'T', a.frames, e['T']);
  _equal(errors, 'R', a.rows, e['R']);
  _equal(errors, 'active', a.activeFrames, e['active']);
  _equal(errors, 'insufficient', a.insufficient, e['insufficient']);
  _equal(errors, 'cutoffOk', a.cutoffOk, e['cutoffOk']);
  _equal(errors, 'clipRuns', a.clipRuns, e['clipRuns']);
  _equal(errors, 'monoFake', a.monoFake, e['monoFake']);
  _equal(errors, 'bits', jsonEncode(a.bits.toJson()), jsonEncode(obj(e['bits'])));
  _near(errors, 'seconds', a.seconds, e['seconds'] as num, 1e-9);
  _near(errors, 'peakDb', a.peakDb, e['peakDb'] as num, dbTolerance);
  _near(errors, 'rmsDb', a.rmsDb, e['rmsDb'] as num, dbTolerance);
  _near(errors, 'crestDb', a.crestDb, e['crestDb'] as num, dbTolerance);
  _near(errors, 'dr', a.dynamicRange, e['dr'] as num, dbTolerance);
  _near(errors, 'cliffDb', a.cliffDb, e['cliffDb'] as num, dbTolerance);
  _near(errors, 'floorDb', a.floorDb, e['floorDb'] as num, dbTolerance);
  _near(errors, 'plateauDb', a.plateauDb, e['plateauDb'] as num?, dbTolerance);
  _near(errors, 'aboveDb', a.aboveDb, e['aboveDb'] as num?, dbTolerance);
  _near(errors, 'cutoffHz', a.cutoffHz, e['cutoffHz'] as num?, binTolerance);
  _near(errors, 'bandwidthHz', a.bandwidthHz, e['bandwidthHz'] as num, binTolerance);
  final avg = (e['avg'] as List).cast<num>();
  for (var i = 0; i < avg.length; i++) {
    _near(errors, 'avg[$i]', a.avg[i], avg[i], avgTolerance);
  }
  // Coarse spectrogram (12 x 64 averaged cells): a few cells may differ by one unit
  // because of rounding.
  final coarse = (e['spectroCoarse'] as List).cast<num>();
  const tg = 12;
  const rg = 64;
  var off = 0;
  var off1 = 0;
  for (var t = 0; t < tg; t++) {
    final t0 = (t * a.frames) ~/ tg;
    final t1 = ((t + 1) * a.frames) ~/ tg;
    for (var r = 0; r < rg; r++) {
      final r0 = (r * a.rows) ~/ rg;
      final r1 = ((r + 1) * a.rows) ~/ rg;
      var s = 0;
      var n = 0;
      for (var tt = t0; tt < (t1 > t0 ? t1 : t0 + 1); tt++) {
        for (var rr = r0; rr < r1; rr++) {
          s += a.spectro[tt * a.rows + rr];
          n++;
        }
      }
      final diff = (jsRound(s / n) - coarse[t * rg + r]).abs();
      if (diff > 0) off++;
      if (diff > 1) off1++;
    }
  }
  if (off1 > 0 || off > 8) {
    errors.add('coarse spectrogram: $off cells differ, $off1 by more than 1');
  }
  final info = TrackInfo.fromJson(obj(d['info']));
  _compareVerdicts(errors, 'verdict', judgeTrack(info, a).toJson(), obj(d['verdict']));
  return errors;
}

/// The headers of the files of [mediaDir] against the JavaScript `parseTrack`.
Future<List<String>> checkContainers(Json golden, String mediaDir, String name) async {
  final c = (golden['containers'] as List).map(obj).firstWhere((x) => x['name'] == name);
  final errors = <String>[];
  final info = await probeAudioFile('$mediaDir${Platform.pathSeparator}$name');
  _equal(errors, '$name container', info.container, c['container']);
  _equal(errors, '$name codec', info.codec, c['codec']);
  _equal(errors, '$name lossless', info.lossless, c['lossless']);
  _equal(errors, '$name sampleRate', info.sampleRate, c['sampleRate']);
  _equal(errors, '$name channels', info.channels, c['channels']);
  _equal(errors, '$name bitDepth', info.bitDepth, c['bitDepth']);
  _equal(errors, '$name nominalKbps', info.nominalKbps, c['nominalKbps']);
  _equal(errors, '$name vbr', info.vbr, c['vbr']);
  _equal(errors, '$name encoder', info.encoder, c['encoder']);
  _equal(errors, '$name lameLowpassHz', info.lameLowpassHz, c['lameLowpassHz']);
  _equal(errors, '$name size', info.size, c['size']);
  _near(errors, '$name duration', info.duration, c['duration'] as num?, 1e-6);
  _near(errors, '$name bitrateKbps', info.bitrateKbps, c['bitrateKbps'] as num?, 1e-6);
  return errors;
}
