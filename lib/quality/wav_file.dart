// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// A WAV file on disk, read a block at a time, so the analysis never holds a whole track
// in memory. Same sample conversions as wav.dart.

import 'dart:io';
import 'dart:typed_data';

import 'analysis.dart';

/// The PCM (tag 1) or float (tag 3) WAV at a path. Blocking: use it in an isolate, and
/// [close] it when done.
class WavFile implements SampleBlocks {
  WavFile._(
    this._file,
    this._dataOffset,
    this._tag,
    this._sourceChannels, {
    required this.sampleRate,
    required this.bits,
    required this.channels,
    required this.length,
  });

  /// Opens [path], keeping at most [maxChannels] channels. Throws a [FormatException]
  /// for anything that is not a readable WAV.
  factory WavFile.open(String path, {int maxChannels = 2}) {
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
      final okDepth = tag == 3
          ? (bits == 32 || bits == 64)
          : (bits == 16 || bits == 24 || bits == 32);
      if (!okDepth || bps < 1) {
        throw FormatException('WAV depth $bits is not supported');
      }
      return WavFile._(
        raf,
        dataOff,
        tag,
        nch,
        sampleRate: sr,
        bits: bits,
        channels: nch < maxChannels ? nch : maxChannels,
        length: dataLen ~/ (bps * nch),
      );
    } on Object {
      raf.closeSync();
      rethrow;
    }
  }

  final RandomAccessFile _file;
  final int _dataOffset;
  final int _tag;
  final int _sourceChannels;

  final int sampleRate;

  /// Bit depth of the samples.
  final int bits;

  @override
  final int channels;

  @override
  final int length;

  bool get isFloat => _tag == 3;
  double get seconds => length / sampleRate;

  /// Raw bytes of the last block, kept to be filled again.
  Uint8List _raw = Uint8List(0);

  @override
  void read(int start, int count, List<Float32List> into) {
    RangeError.checkValidRange(start, start + count, length);
    final bps = bits ~/ 8;
    final frameBytes = bps * _sourceChannels;
    final wanted = count * frameBytes;
    if (_raw.length < wanted) _raw = Uint8List(wanted);
    final buf = _raw;
    _file.setPositionSync(_dataOffset + start * frameBytes);
    var got = 0;
    while (got < wanted) {
      final r = _file.readIntoSync(buf, got, wanted);
      if (r <= 0) throw const FormatException('WAV data cut short');
      got += r;
    }
    final dv = ByteData.sublistView(buf);
    for (var i = 0; i < count; i++) {
      for (var c = 0; c < channels; c++) {
        final o = (i * _sourceChannels + c) * bps;
        double v;
        if (_tag == 3) {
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
        into[c][i] = v;
      }
    }
  }

  void close() => _file.closeSync();
}
