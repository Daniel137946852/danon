// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Reads a WAV file from disk in chunks, so a long track never needs the file and its
// decoded samples in memory at the same time. Same sample conversions as wav.dart.

import 'dart:io';
import 'dart:typed_data';

import 'wav.dart';

/// Decodes the PCM (tag 1) or float (tag 3) WAV at [path], keeping at most
/// [maxChannels] channels. Blocking: call it from an isolate. Throws a
/// [FormatException] for anything that is not a readable WAV.
PcmAudio decodeWavFileSync(String path, {int maxChannels = 2}) {
  final raf = File(path).openSync();
  try {
    final size = raf.lengthSync();
    if (size < 44) throw const FormatException('WAV too short');
    final head = raf.readSync(12);
    final riff = String.fromCharCodes(head, 0, 4);
    if ((riff != 'RIFF' && riff != 'RF64') ||
        String.fromCharCodes(head, 8, 12) != 'WAVE') {
      throw const FormatException('Not a WAV file');
    }
    var pos = 12;
    int? tag;
    var nch = 0;
    var sr = 0;
    var bits = 0;
    var dataOff = -1;
    var dataLen = 0;
    while (pos + 8 <= size) {
      raf.setPositionSync(pos);
      final h = raf.readSync(8);
      final id = String.fromCharCodes(h, 0, 4);
      final sz = ByteData.sublistView(h).getUint32(4, Endian.little);
      if (id == 'fmt ') {
        raf.setPositionSync(pos + 8);
        final d = raf.readSync(sz < 40 ? sz : 40);
        if (d.length < 16) throw const FormatException('WAV fmt cut');
        final dv = ByteData.sublistView(d);
        tag = dv.getUint16(0, Endian.little);
        nch = dv.getUint16(2, Endian.little);
        sr = dv.getUint32(4, Endian.little);
        bits = dv.getUint16(14, Endian.little);
        if (tag == 0xfffe && d.length >= 26) {
          tag = dv.getUint16(24, Endian.little);
        }
      } else if (id == 'data') {
        dataOff = pos + 8;
        final rest = size - dataOff;
        // A streamed file may carry 0 or 0xFFFFFFFF as the data size.
        dataLen = (sz == 0 || sz == 0xFFFFFFFF || sz > rest) ? rest : sz;
        break;
      }
      pos += 8 + sz + (sz & 1);
    }
    if (tag == null || dataOff < 0 || nch < 1 || sr < 1) {
      throw const FormatException('Invalid WAV');
    }
    if (tag != 1 && tag != 3) {
      throw FormatException('WAV format $tag is not supported');
    }
    final bps = bits ~/ 8;
    final okDepth = tag == 3 ? (bits == 32 || bits == 64) : (bits == 16 || bits == 24 || bits == 32);
    if (!okDepth || bps < 1) {
      throw FormatException('WAV depth $bits is not supported');
    }
    final frameBytes = bps * nch;
    final n = dataLen ~/ frameBytes;
    final keep = nch < maxChannels ? nch : maxChannels;
    final chs = [for (var c = 0; c < keep; c++) Float32List(n)];
    const chunkFrames = 1 << 16;
    var done = 0;
    while (done < n) {
      final frames = n - done < chunkFrames ? n - done : chunkFrames;
      raf.setPositionSync(dataOff + done * frameBytes);
      final buf = raf.readSync(frames * frameBytes);
      if (buf.length < frames * frameBytes) {
        throw const FormatException('WAV data cut short');
      }
      final dv = ByteData.sublistView(buf);
      for (var i = 0; i < frames; i++) {
        for (var c = 0; c < keep; c++) {
          final o = (i * nch + c) * bps;
          double v;
          if (tag == 3) {
            v = bits == 32
                ? dv.getFloat32(o, Endian.little)
                : dv.getFloat64(o, Endian.little);
          } else if (bits == 16) {
            v = dv.getInt16(o, Endian.little) / 32768;
          } else if (bits == 24) {
            var x = buf[o] | (buf[o + 1] << 8) | (buf[o + 2] << 16);
            if (x & 0x800000 != 0) x -= 0x1000000;
            v = x / 8388608;
          } else {
            v = dv.getInt32(o, Endian.little) / 2147483648;
          }
          chs[c][done + i] = v;
        }
      }
      done += frames;
    }
    return PcmAudio(channels: chs, sampleRate: sr, bits: bits, isFloat: tag == 3);
  } finally {
    raf.closeSync();
  }
}
