// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Turns the measures of [QualityAnalysis] and what the file declares ([TrackInfo])
// into a verdict a person can read: authentic, fake lossless, fake Hi-Res, fake bit
// depth, re-encoded, or a plain lossy file. Ported from Sillon's engine.js
// (`judge`, `bitrateFromCutoff`, `lossyScore`).

import 'analysis.dart';

/// What a file says about itself (read from its headers, not from the audio).
class TrackInfo {
  const TrackInfo({
    required this.container,
    required this.lossless,
    this.codec,
    this.sampleRate,
    this.channels,
    this.bitDepth,
    this.duration,
    this.bitrateKbps,
    this.nominalKbps,
    this.vbr = false,
    this.encoder,
    this.lameLowpassHz,
    this.isFloat = false,
    this.size,
  });

  factory TrackInfo.fromJson(Map<String, Object?> j) => TrackInfo(
    container: '${j['container'] ?? ''}',
    lossless: j['lossless'] == true,
    codec: j['codec'] as String?,
    sampleRate: (j['sampleRate'] as num?)?.toInt(),
    channels: (j['channels'] as num?)?.toInt(),
    bitDepth: (j['bitDepth'] as num?)?.toInt(),
    duration: (j['duration'] as num?)?.toDouble(),
    bitrateKbps: (j['bitrateKbps'] as num?)?.toDouble(),
    nominalKbps: (j['nominalKbps'] as num?)?.toInt(),
    vbr: j['vbr'] == true,
    encoder: j['encoder'] as String?,
    lameLowpassHz: (j['lameLowpassHz'] as num?)?.toInt(),
    isFloat: j['float'] == true,
    size: (j['size'] as num?)?.toInt(),
  );

  /// 'MP3', 'FLAC', 'WAV', 'M4A', 'AAC', 'OGG', 'OPUS'.
  final String container;
  final bool lossless;

  /// 'MPEG-1 Layer III', 'FLAC', 'ALAC', 'AAC', 'Vorbis', 'Opus', 'PCM'...
  final String? codec;
  final int? sampleRate;
  final int? channels;

  /// Declared bit depth (lossless files).
  final int? bitDepth;

  /// Seconds.
  final double? duration;

  /// Average bitrate over the file.
  final double? bitrateKbps;

  /// Bitrate announced by the stream (CBR MP3, Vorbis nominal).
  final int? nominalKbps;
  final bool vbr;
  final String? encoder;

  /// Lowpass announced in a LAME header.
  final int? lameLowpassHz;

  /// Samples are floating point (WAV float).
  final bool isFloat;
  final int? size;

  Map<String, Object?> toJson() => {
    'container': container,
    'lossless': lossless,
    'codec': codec,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitDepth': bitDepth,
    'duration': duration,
    'bitrateKbps': bitrateKbps,
    'nominalKbps': nominalKbps,
    'vbr': vbr,
    'encoder': encoder,
    'lameLowpassHz': lameLowpassHz,
    'float': isFloat,
    'size': size,
  };
}

/// How good a verdict is, for colours and sorting.
enum VerdictLevel { good, ok, warn, bad, unknown }

/// Broad families used by filters and by the lab page.
enum VerdictCategory { authentic, lossy, fake, unknown }

/// The result of [judgeTrack].
class Verdict {
  const Verdict({
    required this.key,
    required this.label,
    required this.shortLabel,
    required this.level,
    required this.category,
    required this.score,
    required this.summary,
    required this.reasons,
    required this.confidence,
    required this.flags,
    this.origin,
    this.sourceKbps,
  });

  factory Verdict.fromJson(Map<String, Object?> j) => Verdict(
    key: '${j['key']}',
    label: '${j['label']}',
    shortLabel: '${j['short']}',
    level: VerdictLevel.values.firstWhere(
      (e) => e.name == j['level'],
      orElse: () => VerdictLevel.unknown,
    ),
    category: VerdictCategory.values.firstWhere(
      (e) => e.name == j['cat'],
      orElse: () => VerdictCategory.unknown,
    ),
    score: (j['score'] as num?)?.toInt(),
    summary: '${j['summary']}',
    reasons: [for (final r in (j['reasons'] as List? ?? const [])) '$r'],
    confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
    flags: {
      for (final e in ((j['flags'] as Map?) ?? const {}).entries)
        '${e.key}': e.value == true,
    },
    origin: j['origin'] as String?,
    sourceKbps: (j['srcKbps'] as num?)?.toInt(),
  );

  /// 'authentic'... see [judgeTrack] for the list: lossless, hires,
  /// fake-lossless, suspect-lossless, fake-hires, fake-depth, reencoded, lossy,
  /// unsure.
  final String key;

  /// Full label ("Fake lossless").
  final String label;

  /// Label for badges ("Fake lossless", "Hi-Res", "MP3 128").
  final String shortLabel;
  final VerdictLevel level;
  final VerdictCategory category;

  /// 0 to 100, null when unknown.
  final int? score;

  /// One or two sentences.
  final String summary;

  /// Readable reasons, most important first.
  final List<String> reasons;

  /// 0 to 1.
  final double confidence;

  /// 'lossyOrigin', 'upsampled', 'depthFake', 'reencoded' (those that apply).
  final Map<String, bool> flags;

  /// What the audio really is ("MP3/AAC ≈ 128 kb/s", "Lossless").
  final String? origin;

  /// Estimated bitrate of the source, when relevant.
  final int? sourceKbps;

  Map<String, Object?> toJson() => {
    'key': key,
    'label': label,
    'short': shortLabel,
    'level': level.name,
    'cat': category.name,
    'score': score,
    'summary': summary,
    'reasons': reasons,
    'confidence': confidence,
    'flags': flags,
    'origin': origin,
    'srcKbps': sourceKbps,
  };
}

/// "16.9 kHz".
String formatKhz(double hz) => '${(hz / 1000).toStringAsFixed(1)} kHz';

/// Signal measured at least this far above a cutoff means the file is not empty there.
const double residueAboveCutHz = 1000;

/// A title or file name that announces an edit changing the speed of the music.
final RegExp _speedEdit = RegExp(
  r'slowed|slow\s*(?:\+|&|and|n)\s*reverb|ralenti|daycore',
  caseSensitive: false,
);

/// A note to show with a "lowpass found" verdict when [name] announces a slowed down
/// version: slowing a track down moves its highest frequencies down too, so the cut can
/// come from the edit even if its source was lossless. Null when it does not apply. The
/// verdict itself is not changed.
String? speedEditNote(Verdict v, String name) {
  if (v.flags['lossyOrigin'] != true || !_speedEdit.hasMatch(name)) return null;
  return 'This looks like a slowed-down version. Slowing a track down also moves its highest '
      'frequencies down, so this cut alone does not prove a lossy source.';
}

/// Bitrate of a typical MP3 whose lowpass is at [hz].
int bitrateFromCutoff(double hz) {
  if (hz >= 19300) return 256;
  if (hz >= 18300) return 192;
  if (hz >= 17200) return 160;
  if (hz >= 15300) return 128;
  if (hz >= 13000) return 96;
  if (hz >= 10000) return 64;
  return 48;
}

/// Quality score (0 to 100) of a lossy file at [kbps]; AAC, Opus and Vorbis are
/// credited 30% more than MP3 at the same bitrate.
int lossyScore(num kbps, String codec) {
  final k = (codec == 'AAC' || codec == 'Opus' || codec == 'Vorbis')
      ? kbps * 1.3
      : kbps;
  if (k >= 320) return 80;
  if (k >= 256) return 74;
  if (k >= 192) return 64;
  if (k >= 160) return 56;
  if (k >= 128) return 46;
  if (k >= 96) return 34;
  return 22;
}

bool _truthy(num? x) => x != null && x != 0 && !x.isNaN;

/// Judges a track from its declared [info] and the measures [a].
Verdict judgeTrack(TrackInfo info, QualityAnalysis a) {
  final reasons = <String>[];
  var flags = <String, bool>{};
  final nyq = a.sampleRate / 2;
  final cut = a.cutoffOk && a.cutoffHz != null && a.cutoffHz! < 0.92 * nyq
      ? a.cutoffHz
      : null;
  final bw = a.bandwidthHz;

  if (a.insufficient) {
    return const Verdict(
      key: 'unsure',
      label: 'Inconclusive analysis',
      shortLabel: 'Unsure',
      level: VerdictLevel.unknown,
      category: VerdictCategory.unknown,
      score: null,
      summary: 'The track is too short or too quiet to draw a reliable conclusion.',
      reasons: [],
      confidence: 0,
      flags: {},
    );
  }

  String key;
  String label;
  String shortLabel;
  VerdictLevel level;
  VerdictCategory cat;
  double confidence = 0.85;
  int? score;
  String summary;
  String? origin;
  int? srcKbps;

  if (info.lossless) {
    final upsampled = a.sampleRate >= 88200 && bw < 25000;
    final eff = a.bits.effective;
    final decl = info.bitDepth ?? 0;
    final depthFake = a.bits.checked && decl >= 24 && eff != null && eff <= 16;
    final lossyOrigin = cut != null && cut < 20500;
    final srcBr = cut != null ? bitrateFromCutoff(cut) : null;
    // FORK CHANGE: a wall that only shows between short bursts (see analysis.dart)
    final hidden = cut == null ? a.hiddenCutoffHz : null;
    flags = {
      'lossyOrigin': lossyOrigin || hidden != null,
      'upsampled': upsampled,
      'depthFake': depthFake,
    };
    if (lossyOrigin) {
      final hard = cut < 19300;
      key = hard ? 'fake-lossless' : 'suspect-lossless';
      label = hard ? 'Fake lossless' : 'Suspect lossless';
      shortLabel = label;
      level = hard ? VerdictLevel.bad : VerdictLevel.warn;
      cat = VerdictCategory.fake;
      final base = hard ? 0.6 : 0.4;
      final c = 0.55 + (a.cliffDb - 14) / 60;
      confidence = (c < 0.98 ? (c > base ? c : base) : (base > 0.98 ? base : 0.98)) *
          (hard ? 1 : 0.8);
      summary = hard
          ? 'Spectrum cut sharply at ${formatKhz(cut)}: the signature of an MP3/AAC of about $srcBr kb/s converted to ${info.container}.'
          : 'Spectrum cut sharply at ${formatKhz(cut)}. Either an MP3 of about $srcBr kb/s that was converted, or a master filtered at 20 kHz.';
      final drop = jsRound(a.cliffDb).toInt();
      // "an 8 dB drop", "an 11 dB drop", "an 18 dB drop"...
      final article = drop == 8 || drop == 11 || drop == 18 || (drop >= 80 && drop < 90)
          ? 'an'
          : 'a';
      // Sillon's wording says "no signal at all", which is wrong when something much
      // weaker is still measured above the cliff.
      if (bw > cut + residueAboveCutHz) {
        reasons.add(
          'Abrupt cutoff at ${formatKhz(cut)} ($article $drop dB drop). Only much weaker content remains above it, up to ${formatKhz(bw)}.',
        );
        reasons.add('A lossless master normally fades out gradually: a wall like this comes from a lowpass filter.');
      } else {
        reasons.add(
          'Abrupt cutoff at ${formatKhz(cut)} ($article $drop dB drop), then no signal at all up to ${formatKhz(nyq)}.',
        );
        reasons.add('A truly lossless file keeps signal up to the limit of its sample rate.');
      }
      reasons.add('Likely source: an MP3 or AAC of about $srcBr kb/s.');
      origin = 'MP3/AAC ≈ $srcBr kb/s';
      srcKbps = srcBr;
      final s = lossyScore(srcBr!, 'MP3') - 5;
      score = s > 15 ? s : 15;
    } else if (hidden != null) {
      // Less certain than a wall in the average spectrum, so never more than "suspect".
      final kbps = bitrateFromCutoff(hidden);
      key = 'suspect-lossless';
      label = 'Suspect lossless';
      shortLabel = label;
      level = VerdictLevel.warn;
      cat = VerdictCategory.fake;
      confidence = 0.6;
      summary =
          'Most of the time the spectrum stops at ${formatKhz(hidden)}; only short bursts go higher. Probably a lossy source hidden by those bursts.';
      reasons.add(
        'Between the bursts, the spectrum drops ${jsRound(a.hiddenDropDb ?? 0).toInt()} dB at ${formatKhz(hidden)} and stays there.',
      );
      reasons.add(
        'What reaches higher comes in brief bursts, such as the harmonics of clipping (a very loud master) or added effects.',
      );
      reasons.add('Likely source: an MP3 or AAC of about $kbps kb/s.');
      origin = 'MP3/AAC ≈ $kbps kb/s';
      srcKbps = kbps;
      final s = lossyScore(kbps, 'MP3') - 5;
      score = s > 15 ? s : 15;
    } else if (upsampled) {
      key = 'fake-hires';
      label = 'Fake Hi-Res';
      shortLabel = 'Fake Hi-Res';
      level = VerdictLevel.warn;
      cat = VerdictCategory.fake;
      confidence = 0.8;
      summary =
          'Sampled at ${formatKhz(a.sampleRate.toDouble())} but with no measurable signal above ${formatKhz(bw)}: 44.1 or 48 kHz audio that was upscaled.';
      reasons.add(
        'No content beyond ${formatKhz(bw)}, although ${formatKhz(a.sampleRate.toDouble())} would allow up to ${formatKhz(nyq)}.',
      );
      reasons.add('The real gain is that of a CD-quality file: the file is just bigger.');
      origin = 'Lossless ${bw < 23000 ? '44.1/48 kHz' : 'low resolution'}';
      score = 88;
    } else if (depthFake) {
      key = 'fake-depth';
      label = 'Fake $decl-bit';
      shortLabel = label;
      level = VerdictLevel.warn;
      cat = VerdictCategory.fake;
      confidence = 0.92;
      summary = 'Declared as $decl-bit, but only $eff bits carry information.';
      reasons.add(
        'The ${a.bits.unused} least significant bits are zero on every sample measured.',
      );
      reasons.add('Likely source: a $eff-bit file simply repackaged as $decl-bit.');
      origin = 'Lossless $eff-bit';
      score = 88;
    } else {
      final hires =
          (a.sampleRate >= 88200 && bw >= 25000) ||
          (decl >= 24 && a.bits.checked && eff != null && eff >= 20);
      key = hires ? 'hires' : 'lossless';
      label = hires ? 'Authentic Hi-Res' : 'Authentic lossless';
      shortLabel = hires ? 'Hi-Res' : 'Lossless';
      level = VerdictLevel.good;
      cat = VerdictCategory.authentic;
      confidence = 0.9;
      score = hires ? 100 : 95;
      summary = hires
          ? 'Real signal measured up to ${formatKhz(bw)}${a.bits.checked ? ' and $eff bits actually in use.' : '.'}'
          : 'Continuous spectrum up to ${formatKhz(bw)}, no trace of lossy encoding.';
      if (a.sampleRate >= 88200 && bw >= 25000) {
        reasons.add(
          'Content measured up to ${formatKhz(bw)}, well beyond the 22 kHz of a CD.',
        );
      } else {
        reasons.add(
          'The spectrum shows no abrupt cutoff below ${formatKhz(nyq < 20500 ? nyq : 20500)}.',
        );
      }
      if (a.bits.checked) {
        reasons.add('$eff bits actually used out of $decl declared.');
      }
      origin = 'Lossless';
    }
    if (a.bits.checked &&
        !depthFake &&
        decl != 0 &&
        eff != null &&
        eff < decl - 1 &&
        decl >= 24) {
      reasons.add('Effective depth: $eff bits out of $decl.');
    }
  } else {
    final measured = _truthy(info.bitrateKbps)
        ? info.bitrateKbps!
        : (_truthy(info.nominalKbps) ? info.nominalKbps!.toDouble() : 0.0);
    final cbr =
        info.container == 'MP3' && !info.vbr && _truthy(info.nominalKbps);
    final std = jsRound(
      cbr ? info.nominalKbps!.toDouble() : (measured != 0 ? measured : 128.0),
    ).toInt();
    final bwUse = cut ?? (bw >= nyq * 0.98 ? nyq : bw);
    final implied = cut != null
        ? (cut >= 20300 ? 320 : bitrateFromCutoff(cut))
        : null;
    final codec = info.codec == 'Opus'
        ? 'Opus'
        : info.container == 'OGG'
        ? 'Vorbis'
        : (info.container == 'M4A' || info.container == 'AAC')
        ? 'AAC'
        : 'MP3';
    final name = info.container == 'OPUS'
        ? 'Opus'
        : info.container == 'M4A'
        ? 'AAC'
        : info.container == 'OGG'
        ? 'Vorbis'
        : info.container;
    final reenc =
        codec != 'Opus' && implied != null && std >= 160 && implied * 1.6 < std;
    flags = {'reencoded': reenc};
    if (reenc) {
      key = 'reencoded';
      label = 'Re-encoded';
      shortLabel = 'Re-encoded';
      cat = VerdictCategory.fake;
      level = implied <= 128 ? VerdictLevel.bad : VerdictLevel.warn;
      final c = 0.55 + (a.cliffDb - 14) / 60;
      confidence = c < 0.95 ? (c > 0.5 ? c : 0.5) : 0.95;
      summary =
          '$std kb/s declared, but the bandwidth (${formatKhz(bwUse)}) matches a $name of about $implied kb/s.';
      reasons.add(
        'The file was compressed at a low bitrate then inflated again: the displayed bitrate does not reflect the real quality.',
      );
      reasons.add(
        'Measured bandwidth: ${formatKhz(bwUse)} (expected for $std kb/s: close to 20 kHz).',
      );
      origin = '$name ≈ $implied kb/s';
      srcKbps = implied;
      final s = lossyScore(implied, codec) - 6;
      score = s > 10 ? s : 10;
    } else {
      final good = codec == 'Opus' ? std >= 96 : std >= 160;
      key = 'lossy';
      label = '$name $std kb/s';
      shortLabel = '$name $std';
      cat = VerdictCategory.lossy;
      level = good ? VerdictLevel.ok : VerdictLevel.warn;
      confidence = 0.85;
      score = lossyScore(std, codec);
      summary =
          'Lossy file (${info.codec}), $std kb/s. ${bwUse >= nyq ? 'No abnormal cutoff in the spectrum.' : 'Measured bandwidth: ${formatKhz(bwUse)}, consistent with this bitrate.'}';
      reasons.add(
        'Lossy format: part of the information in the master is permanently missing.',
      );
      reasons.add(
        std >= 256
            ? 'At this bitrate, the difference from a lossless file is hard to hear.'
            : std >= 160
            ? 'Fine for everyday listening.'
            : 'Low bitrate: artifacts may be audible on high frequencies and transients.',
      );
      if (_truthy(info.lameLowpassHz)) {
        reasons.add(
          'Low-pass filter announced by the encoder: ${formatKhz(info.lameLowpassHz!.toDouble())}${info.encoder != null && info.encoder!.isNotEmpty ? ' (${info.encoder})' : ''}.',
        );
      }
      origin = '$name $std kb/s';
      srcKbps = std;
    }
  }
  if (a.monoFake) {
    reasons.add('Fake stereo: both channels are identical (duplicated mono).');
  }
  if (a.clipPerMin > 6) {
    reasons.add(
      'Heavy clipping: ${a.clipRuns} saturated passages detected (very compressed or too loud master).',
    );
  }
  return Verdict(
    key: key,
    label: label,
    shortLabel: shortLabel,
    level: level,
    category: cat,
    score: score,
    summary: summary,
    reasons: reasons,
    confidence: confidence,
    flags: flags,
    origin: origin,
    sourceKbps: srcKbps,
  );
}
