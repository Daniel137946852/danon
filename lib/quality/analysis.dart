// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Spectral analysis of a decoded track: average spectrum, spectrogram, lowpass
// cutoff detection, loudness / clipping / fake-stereo / effective bit depth.
// Ported from Sillon's engine.js (`analyze`, `detectCutoff`); results are meant to
// match the JavaScript engine (see test/quality/golden_*).

import 'dart:math' as math;
import 'dart:typed_data';

import 'fft.dart';

/// log10 with the same role as JavaScript's Math.log10.
double log10(double x) => math.log(x) / math.ln10;

/// JavaScript's Math.round: halves round towards +infinity (Dart's round() rounds
/// them away from zero, which differs for negative halves).
double jsRound(double x) {
  final f = x.floorToDouble();
  return (x - f) >= 0.5 ? f + 1 : f;
}

/// FFT size of the analysis (4096 points: about 10.8 Hz per bin at 44.1 kHz).
const int analysisFftSize = 4096;

/// Number of frequency rows of the spectrogram and of the average spectrum.
const int spectroRows = 512;

/// Spectrogram range in dB (each cell is one byte, 0 = dbMin, 255 = dbMax).
const double spectroDbMin = -130;
const double spectroDbMax = -20;

/// FORK CHANGE (Danon): decoded audio read a block at a time, so a long or
/// high-resolution track never has to be whole in memory.
abstract interface class SampleBlocks {
  int get channels;

  /// Samples per channel.
  int get length;

  /// Copies samples [start] to [start] + [count] of every channel to the beginning of
  /// the lists of [into] (one per channel).
  void read(int start, int count, List<Float32List> into);
}

/// Audio that is already in memory, one list per channel, all of the same length.
class MemoryBlocks implements SampleBlocks {
  const MemoryBlocks(this.data);
  final List<Float32List> data;

  @override
  int get channels => data.length;

  @override
  int get length => data.isEmpty ? 0 : data[0].length;

  @override
  void read(int start, int count, List<Float32List> into) {
    for (var c = 0; c < data.length; c++) {
      into[c].setRange(0, count, data[c], start);
    }
  }
}

/// Samples per block of the first pass over a track.
const int _passBlock = 1 << 16;

/// Result of the spectral cutoff detection.
class CutoffResult {
  const CutoffResult({
    required this.ok,
    required this.cutoffHz,
    required this.cliffDb,
    required this.plateauDb,
    required this.aboveDb,
    required this.floorDb,
    required this.bandwidthHz,
  });

  /// A sharp lowpass was found (a drop of at least 14 dB, plateau 20 dB above).
  final bool ok;
  final double? cutoffHz;
  final double cliffDb;
  final double? plateauDb;
  final double? aboveDb;
  final double floorDb;

  /// Highest frequency with measurable signal (the Nyquist frequency if none is
  /// missing).
  final double bandwidthHz;
}

/// Finds a sharp lowpass in an average spectrum ([avgDb], one value per FFT bin,
/// `fftSize / 2 + 1` bins). [absThr] is the absolute level (dB) under which a bin
/// counts as empty, known for integer PCM; null to infer it from the spectrum.
CutoffResult detectCutoff(
  Float64List avgDb,
  int sampleRate,
  int fftSize,
  double? absThr,
) {
  final half = fftSize ~/ 2;
  final df = sampleRate / fftSize;
  final nyq = sampleRate / 2;
  final ws = math.max(1, jsRound(150 / df).toInt());

  final pre = Float64List(half + 2);
  for (var k = 0; k <= half; k++) {
    pre[k + 1] = pre[k] + avgDb[k];
  }
  final s = Float64List(half + 1);
  for (var k = 0; k <= half; k++) {
    final a = math.max(0, k - (ws >> 1));
    final b = math.min(half, k + (ws >> 1));
    s[k] = (pre[b + 1] - pre[a]) / (b - a + 1);
  }
  final ps = Float64List(half + 2);
  for (var k = 0; k <= half; k++) {
    ps[k + 1] = ps[k] + s[k];
  }
  double m(int a, int b) => (ps[b + 1] - ps[a]) / (b - a + 1);

  final kTop = math.min(half, (0.985 * nyq / df).floor());
  final w = math.max(4, jsRound(400 / df).toInt());
  final kMin = (6000 / df).ceil() + w;
  final kMax = kTop - w;
  final kf0 = (0.4 * nyq / df).floor();

  var minS = double.infinity;
  for (var k = kf0; k <= kTop; k++) {
    if (s[k] < minS) minS = s[k];
  }

  // Extent of the signal: above the quantisation floor (known for PCM), otherwise
  // relative to the lowest measured level, unless the spectrum is flat to the top.
  final double thr;
  if (absThr != null) {
    thr = absThr;
  } else {
    final rlo = math.min((5000 / df).floor(), kf0);
    final rhi = math.min(kTop, (12000 / df).floor());
    final ref = rhi > rlo ? m(rlo, rhi) : s[kf0];
    final topBand = m(math.max(kf0 + 1, (0.93 * nyq / df).ceil()), kTop);
    thr = topBand > ref - 25 ? double.negativeInfinity : minS + 8;
  }
  var kb = kTop;
  while (kb > kf0 && s[kb] < thr) {
    kb--;
  }
  final bandwidthHz = kb >= kTop - 2 ? nyq : kb * df;

  var bestK = -1;
  var bestDrop = double.negativeInfinity;
  if (kMax > kMin) {
    for (var k = kMin; k <= kMax; k++) {
      final d = m(k - w + 1, k) - m(k + 1, k + w);
      if (d > bestDrop) {
        bestDrop = d;
        bestK = k;
      }
    }
  }

  var ok = false;
  var cliffDb = 0.0;
  double? cutoffHz;
  double? plateauDb;
  double? aboveDb;
  if (bestK > 0) {
    final above = m(bestK + w, kTop);
    final plateau = m(bestK - 2 * w + 1, bestK - w);
    cliffDb = bestDrop;
    plateauDb = plateau;
    aboveDb = above;
    ok = bestDrop >= 14 && (plateau - above) >= 20;
    if (ok) {
      final mid = (plateau + above) / 2;
      var k = bestK - 2 * w;
      while (k < bestK + 2 * w && s[k] > mid) {
        k++;
      }
      cutoffHz = k * df;
    }
  }
  return CutoffResult(
    ok: ok,
    cutoffHz: cutoffHz,
    cliffDb: cliffDb,
    plateauDb: plateauDb,
    aboveDb: aboveDb,
    floorDb: minS,
    bandwidthHz: bandwidthHz,
  );
}

/// Effective bit depth measured on integer PCM.
class BitDepthInfo {
  const BitDepthInfo({
    required this.declared,
    required this.checked,
    required this.unused,
    required this.effective,
  });

  factory BitDepthInfo.fromJson(Map<String, Object?> j) => BitDepthInfo(
    declared: (j['declared'] as num?)?.toInt() ?? 0,
    checked: j['checked'] == true,
    unused: (j['unused'] as num?)?.toInt() ?? 0,
    effective: (j['effective'] as num?)?.toInt(),
  );

  /// Bit depth declared by the file (0 when unknown or floating point).
  final int declared;

  /// The samples could be checked (enough non-zero integer samples).
  final bool checked;

  /// Number of least significant bits that are always zero.
  final int unused;

  /// `declared - unused`, null when not [checked].
  final int? effective;

  Map<String, Object?> toJson() => {
    'declared': declared,
    'checked': checked,
    'unused': unused,
    'effective': effective,
  };
}

/// Everything measured on a track. The spectrogram is kept apart ([spectro]) because
/// it is much bigger than the measures (see [toJson], which leaves it out).
class QualityAnalysis {
  QualityAnalysis({
    required this.version,
    required this.sampleRate,
    required this.nyquist,
    required this.seconds,
    required this.frames,
    required this.rows,
    required this.activeFrames,
    required this.insufficient,
    required this.avg,
    required this.spectro,
    required this.dbMin,
    required this.dbMax,
    required this.cutoffOk,
    required this.cutoffHz,
    required this.cliffDb,
    required this.plateauDb,
    required this.aboveDb,
    required this.floorDb,
    required this.bandwidthHz,
    required this.peakDb,
    required this.rmsDb,
    required this.crestDb,
    required this.dynamicRange,
    required this.clipRuns,
    required this.clipPerMin,
    required this.monoFake,
    required this.bits,
    this.hiddenCutoffHz,
    this.hiddenDropDb,
  });

  /// Rebuilds the measures saved by [toJson] (no spectrogram).
  factory QualityAnalysis.fromJson(
    Map<String, Object?> j, {
    Float32List? avg,
    Uint8List? spectro,
  }) {
    double d(String k) => (j[k] as num).toDouble();
    double? dn(String k) => (j[k] as num?)?.toDouble();
    return QualityAnalysis(
      version: (j['v'] as num).toInt(),
      sampleRate: (j['sr'] as num).toInt(),
      nyquist: d('nyq'),
      seconds: d('seconds'),
      frames: (j['T'] as num).toInt(),
      rows: (j['R'] as num).toInt(),
      activeFrames: (j['active'] as num).toInt(),
      insufficient: j['insufficient'] == true,
      avg: avg ?? Float32List(0),
      spectro: spectro ?? Uint8List(0),
      dbMin: d('dbMin'),
      dbMax: d('dbMax'),
      cutoffOk: j['cutoffOk'] == true,
      cutoffHz: dn('cutoffHz'),
      cliffDb: d('cliffDb'),
      plateauDb: dn('plateauDb'),
      aboveDb: dn('aboveDb'),
      floorDb: d('floorDb'),
      bandwidthHz: d('bandwidthHz'),
      peakDb: d('peakDb'),
      rmsDb: d('rmsDb'),
      crestDb: d('crestDb'),
      dynamicRange: d('dr'),
      clipRuns: (j['clipRuns'] as num).toInt(),
      clipPerMin: d('clipPerMin'),
      monoFake: j['monoFake'] == true,
      bits: BitDepthInfo.fromJson((j['bits'] as Map).cast<String, Object?>()),
      hiddenCutoffHz: dn('hiddenCutoffHz'),
      hiddenDropDb: dn('hiddenDropDb'),
    );
  }

  /// Format version of the measures.
  final int version;
  final int sampleRate;
  final double nyquist;
  final double seconds;

  /// Spectrogram columns (time) and rows (frequency).
  final int frames;
  final int rows;

  /// Frames loud enough to count in the average spectrum.
  final int activeFrames;

  /// Too short or too quiet to conclude anything.
  final bool insufficient;

  /// Average spectrum in dB, [rows] values from 0 Hz to Nyquist.
  final Float32List avg;

  /// Spectrogram, [frames] x [rows] bytes (row-major by frame).
  final Uint8List spectro;
  final double dbMin;
  final double dbMax;
  final bool cutoffOk;
  final double? cutoffHz;
  final double cliffDb;
  final double? plateauDb;
  final double? aboveDb;
  final double floorDb;
  final double bandwidthHz;
  final double peakDb;
  final double rmsDb;
  final double crestDb;

  /// Dynamic range: peak minus the level of the loudest 20% of 3-second blocks.
  final double dynamicRange;
  final int clipRuns;
  final double clipPerMin;

  /// Both channels are identical (duplicated mono).
  final bool monoFake;
  final BitDepthInfo bits;

  /// FORK CHANGE (Danon): a sharp lowpass that only the typical (median) spectrum shows,
  /// because short bursts above it blur the average one; null otherwise. Sillon's engine
  /// has no such pass.
  final double? hiddenCutoffHz;

  /// How far the typical spectrum drops there.
  final double? hiddenDropDb;

  /// The lowpass a verdict rests on, if any.
  double? get judgedCutoffHz =>
      cutoffOk && cutoffHz != null && cutoffHz! < 0.92 * nyquist ? cutoffHz : hiddenCutoffHz;

  /// The measures, without the spectrogram or the average spectrum.
  Map<String, Object?> toJson() => {
    'v': version,
    'sr': sampleRate,
    'nyq': nyquist,
    'seconds': seconds,
    'T': frames,
    'R': rows,
    'active': activeFrames,
    'insufficient': insufficient,
    'dbMin': dbMin,
    'dbMax': dbMax,
    'cutoffOk': cutoffOk,
    'cutoffHz': cutoffHz,
    'cliffDb': cliffDb,
    'plateauDb': plateauDb,
    'aboveDb': aboveDb,
    'floorDb': floorDb,
    'bandwidthHz': bandwidthHz,
    'peakDb': peakDb,
    'rmsDb': rmsDb,
    'crestDb': crestDb,
    'dr': dynamicRange,
    'clipRuns': clipRuns,
    'clipPerMin': clipPerMin,
    'monoFake': monoFake,
    'bits': bits.toJson(),
    if (hiddenCutoffHz != null) 'hiddenCutoffHz': hiddenCutoffHz,
    if (hiddenDropDb != null) 'hiddenDropDb': hiddenDropDb,
  };
}

/// Current format version of [QualityAnalysis]. Tracks measured by an older version are
/// analysed again. 2: [QualityAnalysis.hiddenCutoffHz].
const int qualityAnalysisVersion = 2;

/// The typical spectrum must show an unmistakable wall before it counts: both limits are
/// well above those of the average spectrum.
const double _hiddenMinDropDb = 20;
const double _hiddenMinStepDb = 30;

/// Above this, a wall is as likely to be a mastering filter as a lossy encoder.
const double _hiddenMaxHz = 19300;

/// Fewest loud frames for a median to mean anything.
const int _hiddenMinFrames = 20;

/// The value in the middle of each bin over time: short bursts do not move it.
Float64List _medianSpectrum(List<Float32List> frames, int bins) {
  final out = Float64List(bins);
  final column = Float32List(frames.length);
  for (var k = 0; k < bins; k++) {
    for (var i = 0; i < frames.length; i++) {
      column[i] = frames[i][k];
    }
    column.sort();
    out[k] = column[column.length >> 1];
  }
  return out;
}

/// Analyses decoded audio held in memory: [analyzeBlocks] on [MemoryBlocks].
///
/// [chs] are the channels (all the same length, at least one sample).
QualityAnalysis analyzePcm(
  List<Float32List> chs,
  int sampleRate, {
  int declaredBits = 0,
  bool isFloat = false,
}) => analyzeBlocks(
  MemoryBlocks(chs),
  sampleRate,
  declaredBits: declaredBits,
  isFloat: isFloat,
);

/// Analyses decoded audio: one pass over every sample, then one short window per column
/// of the spectrogram.
///
/// [audio] holds at least one sample. [declaredBits] is the bit depth declared by a
/// lossless file (0 for lossy files), [isFloat] says the samples were floating point (no
/// bit depth check then).
///
/// This is CPU heavy (seconds for a long track): run it in an isolate.
QualityAnalysis analyzeBlocks(
  SampleBlocks audio,
  int sampleRate, {
  int declaredBits = 0,
  bool isFloat = false,
}) {
  if (audio.channels == 0 || audio.length == 0) {
    throw ArgumentError('No audio samples to analyse');
  }
  const n = analysisFftSize;
  const half = n ~/ 2;
  final nch = audio.channels;
  final len = audio.length;
  final nyq = sampleRate / 2;
  final declared = declaredBits;
  final checkBits = declared >= 8 && declared <= 32 && !isFloat;
  final scale = checkBits ? math.pow(2, declared - 1).toDouble() : 1.0;
  final stride = math.max(1, len ~/ 1500000);
  final blockLen = math.max(1, jsRound(3.0 * sampleRate).toInt());
  final bp = Float64List((len + blockLen - 1) ~/ blockLen + 1);

  var peak = 0.0;
  var sumSq = 0.0;
  var clipRuns = 0;
  var orBits = 0;
  var nonZero = 0;
  var nonInt = 0;
  final block = List.generate(nch, (_) => Float32List(_passBlock));
  final runs = Int32List(nch);
  // Fake stereo: how far apart the first two channels are, on a sample of the track.
  final monoStep = math.max(1, len ~/ 400000);
  var monoAt = 0;
  var monoDiff = 0.0;
  var monoCount = 0;
  for (var start = 0; start < len; start += _passBlock) {
    final count = math.min(_passBlock, len - start);
    audio.read(start, count, block);
    for (var c = 0; c < nch; c++) {
      final x = block[c];
      var runLen = runs[c];
      var bi = start ~/ blockLen;
      var bc = start % blockLen;
      for (var i = 0; i < count; i++) {
        final v = x[i];
        final a = v < 0 ? -v : v;
        if (a > peak) peak = a;
        final q = v * v;
        sumSq += q;
        bp[bi] += q;
        if (++bc == blockLen) {
          bc = 0;
          bi++;
        }
        if (a >= 0.999) {
          if (++runLen == 3) clipRuns++;
        } else {
          runLen = 0;
        }
        if (checkBits && (start + i) % stride == 0) {
          final sv = v * scale;
          final r = jsRound(sv);
          if (r != 0) {
            nonZero++;
            if ((sv - r).abs() > 0.05) {
              nonInt++;
            } else {
              orBits |= r.abs().toInt();
            }
          }
        }
      }
      runs[c] = runLen;
    }
    if (nch >= 2) {
      for (; monoAt < start + count; monoAt += monoStep) {
        monoDiff += (block[0][monoAt - start] - block[1][monoAt - start]).abs();
        monoCount++;
      }
    }
  }
  final monoFake = nch >= 2 && monoDiff / monoCount < 1e-6;

  final peakDb = 20 * log10(peak + 1e-9);
  final rmsDb = 10 * log10(sumSq / (len * nch) + 1e-14);
  final nb = math.max(1, (len + blockLen - 1) ~/ blockLen);
  final pows = <double>[];
  for (var b = 0; b < nb; b++) {
    pows.add(bp[b] / (math.min(blockLen, len - b * blockLen) * nch));
  }
  pows.sort((a, b) => b.compareTo(a));
  final topCount = math.max(1, jsRound(nb * 0.2).toInt());
  var topSum = 0.0;
  for (var i = 0; i < topCount && i < pows.length; i++) {
    topSum += pows[i];
  }
  final topLen = math.min(topCount, pows.length);
  final loud = 10 * log10(topSum / topLen + 1e-14);
  var ctz = 0;
  if (orBits != 0) {
    var o = orBits;
    while ((o & 1) == 0) {
      o >>= 1;
      ctz++;
    }
  }
  final bitsChecked =
      checkBits && nonZero >= 2000 && nonInt <= nonZero * 0.01 && orBits != 0;

  // Spectrogram.
  final frames = math.max(6, math.min(240, len ~/ (n ~/ 2)));
  const rows = spectroRows;
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final re = Float64List(n);
  final im = Float64List(n);
  const norm = 16 / (n * n);
  final pAct = Float64List(half + 1);
  final pAll = Float64List(half + 1);
  final dbF = Float64List(half + 1);
  final spectro = Uint8List(frames * rows);
  final grp = Int32List(rows + 1);
  for (var r = 0; r <= rows; r++) {
    grp[r] = (r * (half + 1)) ~/ rows;
  }
  var active = 0;
  final loudFrames = <Float32List>[]; // FORK CHANGE: for the median spectrum
  final window = List.generate(nch, (_) => Float32List(n));
  for (var t = 0; t < frames; t++) {
    final s0 = len > n ? (t * (len - n)) ~/ (frames - 1) : 0;
    // A track shorter than one window is padded with silence.
    final have = math.min(n, len - s0);
    audio.read(s0, have, window);
    var fr = 0.0;
    for (var i = 0; i < n; i++) {
      var v = 0.0;
      if (i < have) {
        for (var c = 0; c < nch; c++) {
          v += window[c][i];
        }
        v /= nch;
      }
      fr += v * v;
      re[i] = v * hann[i];
      im[i] = 0;
    }
    fft(re, im);
    final act = 10 * log10(fr / n + 1e-14) > -62;
    for (var k = 0; k <= half; k++) {
      final p = (re[k] * re[k] + im[k] * im[k]) * norm;
      pAll[k] += p;
      if (act) pAct[k] += p;
      dbF[k] = 10 * log10(p + 1e-14);
    }
    if (act) {
      active++;
      loudFrames.add(Float32List.fromList(dbF));
    }
    for (var r = 0; r < rows; r++) {
      var sum = 0.0;
      var cnt = 0;
      final end = math.max(grp[r + 1], grp[r] + 1);
      for (var k = grp[r]; k < end; k++) {
        sum += dbF[k];
        cnt++;
      }
      final v = jsRound(
        ((sum / cnt) - spectroDbMin) / (spectroDbMax - spectroDbMin) * 255,
      );
      spectro[t * rows + r] = v < 0 ? 0 : (v > 255 ? 255 : v.toInt());
    }
  }
  final useAct = active >= 3;
  final src = useAct ? pAct : pAll;
  final cnt = useAct ? active : frames;
  final avgDb = Float64List(half + 1);
  for (var k = 0; k <= half; k++) {
    avgDb[k] = 10 * log10(src[k] / cnt + 1e-21);
  }
  final avg = Float32List(rows);
  for (var r = 0; r < rows; r++) {
    var sum = 0.0;
    var c = 0;
    final end = math.max(grp[r + 1], grp[r] + 1);
    for (var k = grp[r]; k < end; k++) {
      sum += avgDb[k];
      c++;
    }
    avg[r] = sum / c;
  }
  final absThr = checkBits ? -129.4 + (16 - declared) * 6.02 + 12 : null;
  final cut = detectCutoff(avgDb, sampleRate, n, absThr);
  // FORK CHANGE: when the average shows no wall, look for one hidden by short bursts.
  CutoffResult? hidden;
  if (!cut.ok && loudFrames.length >= _hiddenMinFrames) {
    final m = detectCutoff(_medianSpectrum(loudFrames, half + 1), sampleRate, n, absThr);
    if (m.ok &&
        m.cutoffHz! < _hiddenMaxHz &&
        m.cliffDb >= _hiddenMinDropDb &&
        m.plateauDb! - m.aboveDb! >= _hiddenMinStepDb) {
      hidden = m;
    }
  }
  return QualityAnalysis(
    hiddenCutoffHz: hidden?.cutoffHz,
    hiddenDropDb: hidden?.cliffDb,
    version: qualityAnalysisVersion,
    sampleRate: sampleRate,
    nyquist: nyq,
    seconds: len / sampleRate,
    frames: frames,
    rows: rows,
    activeFrames: active,
    insufficient: !useAct && peakDb < -50,
    avg: avg,
    spectro: spectro,
    dbMin: spectroDbMin,
    dbMax: spectroDbMax,
    cutoffOk: cut.ok,
    cutoffHz: cut.cutoffHz,
    cliffDb: cut.cliffDb,
    plateauDb: cut.plateauDb,
    aboveDb: cut.aboveDb,
    floorDb: cut.floorDb,
    bandwidthHz: cut.bandwidthHz,
    peakDb: peakDb,
    rmsDb: rmsDb,
    crestDb: peakDb - rmsDb,
    dynamicRange: peakDb - loud,
    clipRuns: clipRuns,
    clipPerMin: clipRuns / math.max(1, len / sampleRate / 60),
    monoFake: monoFake,
    bits: BitDepthInfo(
      declared: declared,
      checked: bitsChecked,
      unused: bitsChecked ? ctz : 0,
      effective: bitsChecked ? declared - ctz : null,
    ),
  );
}
