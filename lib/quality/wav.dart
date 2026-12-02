// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Exact WAV decoding (integer and float PCM) and a small integer WAV writer used
// by tests. Ported from Sillon's engine.js (`decodeWAV`, `encodeWAVInt`).

import 'dart:typed_data';

/// Decoded audio: one [Float32List] per channel, samples in -1..1.
class PcmAudio {
  const PcmAudio({
    required this.channels,
    required this.sampleRate,
    required this.bits,
    required this.isFloat,
  });

  final List<Float32List> channels;
  final int sampleRate;

  /// Bit depth of the source samples.
  final int bits;
  final bool isFloat;

  int get length => channels.isEmpty ? 0 : channels[0].length;
  double get seconds => sampleRate == 0 ? 0 : length / sampleRate;
}

String _tag(Uint8List b, int o) => String.fromCharCodes(b, o, o + 4);

/// Decodes a PCM (tag 1) or IEEE float (tag 3) WAV file. Keeps at most
/// [maxChannels] channels (the analysis only needs the first two). Throws a
/// [FormatException] for anything else.
PcmAudio decodeWav(Uint8List bytes, {int maxChannels = 2}) {
  if (bytes.length < 12) throw const FormatException('WAV too short');
  final dv = ByteData.sublistView(bytes);
  var p = 12;
  int? tag;
  var nch = 0;
  var sr = 0;
  var bits = 0;
  var dOff = 0;
  var dLen = 0;
  while (p + 8 <= bytes.length) {
    final id = _tag(bytes, p);
    final sz = dv.getUint32(p + 4, Endian.little);
    if (id == 'fmt ') {
      if (p + 8 + 16 > bytes.length) throw const FormatException('WAV fmt cut');
      tag = dv.getUint16(p + 8, Endian.little);
      nch = dv.getUint16(p + 10, Endian.little);
      sr = dv.getUint32(p + 12, Endian.little);
      bits = dv.getUint16(p + 22, Endian.little);
      if (tag == 0xfffe && sz >= 26 && p + 8 + 26 <= bytes.length) {
        tag = dv.getUint16(p + 8 + 24, Endian.little);
      }
    }
    if (id == 'data') {
      dOff = p + 8;
      dLen = sz < bytes.length - dOff ? sz : bytes.length - dOff;
      break;
    }
    p += 8 + sz + (sz & 1);
  }
  if (tag == null || nch < 1 || sr < 1) {
    throw const FormatException('Invalid WAV');
  }
  if (tag != 1 && tag != 3) {
    throw FormatException('WAV format $tag is not supported');
  }
  final bps = bits ~/ 8;
  if (bps < 1) throw const FormatException('Invalid WAV bit depth');
  if (tag == 1 && bits != 16 && bits != 24 && bits != 32) {
    throw FormatException('WAV depth $bits is not supported');
  }
  if (tag == 3 && bits != 32 && bits != 64) {
    throw FormatException('WAV float depth $bits is not supported');
  }
  final n = dLen ~/ (bps * nch);
  final keep = nch < maxChannels ? nch : maxChannels;
  final chs = [for (var c = 0; c < keep; c++) Float32List(n)];
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < keep; c++) {
      final o = dOff + (i * nch + c) * bps;
      double v;
      if (tag == 3) {
        v = bits == 32
            ? dv.getFloat32(o, Endian.little)
            : dv.getFloat64(o, Endian.little);
      } else if (bits == 16) {
        v = dv.getInt16(o, Endian.little) / 32768;
      } else if (bits == 24) {
        var x = bytes[o] | (bytes[o + 1] << 8) | (bytes[o + 2] << 16);
        if (x & 0x800000 != 0) x -= 0x1000000;
        v = x / 8388608;
      } else {
        v = dv.getInt32(o, Endian.little) / 2147483648;
      }
      chs[c][i] = v;
    }
  }
  return PcmAudio(channels: chs, sampleRate: sr, bits: bits, isFloat: tag == 3);
}

/// Writes integer PCM (16 or 24 bits) as a WAV file. [ints] holds one list per
/// channel. Used by tests.
Uint8List encodeWavInt(List<Int32List> ints, int sampleRate, int bits) {
  if (bits != 16 && bits != 24) {
    throw ArgumentError.value(bits, 'bits', 'Only 16 and 24 are supported');
  }
  final nc = ints.length;
  final n = ints[0].length;
  final bps = bits ~/ 8;
  final dataSize = n * nc * bps;
  final total = 12 + 24 + 8 + dataSize;
  final out = Uint8List(total);
  final dv = ByteData.sublistView(out);
  void w4(int o, String s) {
    for (var i = 0; i < 4; i++) {
      out[o + i] = s.codeUnitAt(i);
    }
  }

  w4(0, 'RIFF');
  dv.setUint32(4, total - 8, Endian.little);
  w4(8, 'WAVE');
  w4(12, 'fmt ');
  dv.setUint32(16, 16, Endian.little);
  dv.setUint16(20, 1, Endian.little);
  dv.setUint16(22, nc, Endian.little);
  dv.setUint32(24, sampleRate, Endian.little);
  dv.setUint32(28, sampleRate * nc * bps, Endian.little);
  dv.setUint16(32, nc * bps, Endian.little);
  dv.setUint16(34, bits, Endian.little);
  w4(36, 'data');
  dv.setUint32(40, dataSize, Endian.little);
  var p = 44;
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < nc; c++) {
      final v = ints[c][i];
      if (bits == 16) {
        dv.setInt16(p, v, Endian.little);
      } else {
        out[p] = v & 255;
        out[p + 1] = (v >> 8) & 255;
        out[p + 2] = (v >> 16) & 255;
      }
      p += bps;
    }
  }
  return out;
}
