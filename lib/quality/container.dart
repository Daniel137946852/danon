// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Reads what an audio file declares about itself (container, codec, sample rate,
// channels, bit depth, bitrate, encoder) from its headers, without decoding. Tags
// and covers are not read here (the app already does that). Ported from Sillon's
// engine.js (`parseTrack` and the format parsers).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'verdict.dart';

/// Random access to the bytes of a file (or of a buffer, for tests).
abstract class ByteSource {
  int get size;

  /// Up to [length] bytes from [offset] (fewer at the end of the data).
  Future<Uint8List> read(int offset, int length);
  Future<void> close();
}

class MemoryByteSource implements ByteSource {
  MemoryByteSource(this._bytes);
  final Uint8List _bytes;

  @override
  int get size => _bytes.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final s = offset < 0 ? 0 : (offset > size ? size : offset);
    final e = offset + length > size ? size : offset + length;
    return Uint8List.sublistView(_bytes, s, e < s ? s : e);
  }

  @override
  Future<void> close() async {}
}

class FileByteSource implements ByteSource {
  FileByteSource._(this._file, this.size);

  static Future<FileByteSource> open(String path) async {
    final f = await File(path).open();
    return FileByteSource._(f, await f.length());
  }

  final RandomAccessFile _file;

  @override
  final int size;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final s = offset < 0 ? 0 : (offset > size ? size : offset);
    final e = offset + length > size ? size : offset + length;
    if (e <= s) return Uint8List(0);
    await _file.setPosition(s);
    return _file.read(e - s);
  }

  @override
  Future<void> close() => _file.close();
}

/// Thrown when a file is not an audio format this reader knows.
class UnrecognizedFormat implements Exception {
  const UnrecognizedFormat(this.message);
  final String message;

  @override
  String toString() => 'UnrecognizedFormat: $message';
}

String _latin1(Uint8List b, int s, int e) {
  final end = e > b.length ? b.length : e;
  if (s >= end) return '';
  return String.fromCharCodes(b, s, end);
}

int _be16(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
int _be32(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
int _le16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
int _le32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
int _syncsafe(Uint8List b, int o) =>
    (b[o] << 21) | (b[o + 1] << 14) | (b[o + 2] << 7) | b[o + 3];

/// FORK CHANGE (Danon): no real file goes near this sample rate (DSD as PCM is 2.8 MHz). A
/// header that says more is damaged, and is refused like one that says 0.
const int _maxSampleRate = 10000000;

/// Bytes taken by an ID3v2 tag at [at] (0 if there is none).
Future<int> _id3Total(ByteSource rd, [int at = 0]) async {
  final h = await rd.read(at, 10);
  if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33) return 0;
  final ver = h[3];
  final flags = h[5];
  return _syncsafe(h, 6) + 10 + (ver == 4 && (flags & 0x10) != 0 ? 10 : 0);
}

/// Reads the headers of an audio file and returns what it declares.
Future<TrackInfo> probeAudioSource(ByteSource rd, {String name = ''}) async {
  final h = await rd.read(0, 16);
  if (h.length < 4) throw const UnrecognizedFormat('File too short');
  final s4 = _latin1(h, 0, 4);
  String? kind;
  if (s4 == 'RIFF' || s4 == 'RF64') {
    kind = 'wav';
  } else if (s4 == 'fLaC') {
    kind = 'flac';
  } else if (s4 == 'OggS') {
    kind = 'ogg';
  } else if (h.length >= 8 && _latin1(h, 4, 8) == 'ftyp') {
    kind = 'mp4';
  } else if (s4 == 'FORM' && h.length >= 12 && const ['AIFF', 'AIFC'].contains(_latin1(h, 8, 12))) {
    kind = 'aiff'; // FORK CHANGE: AIFF and APE are analysed too.
  } else if (s4 == 'MAC ') {
    kind = 'ape';
  } else if (s4.startsWith('ID3')) {
    final total = await _id3Total(rd);
    final n = await rd.read(total, 4);
    if (_latin1(n, 0, 4) == 'fLaC') {
      kind = 'flac';
    } else if (_latin1(n, 0, 4) == 'MAC ') {
      kind = 'ape';
    } else if (n.length >= 2 && n[0] == 0xff && (n[1] & 0xf6) == 0xf0) {
      kind = 'adts';
    } else {
      kind = 'mp3';
    }
  } else if (h[0] == 0xff && (h[1] & 0xe0) == 0xe0) {
    kind = (h[1] & 0xf6) == 0xf0 ? 'adts' : 'mp3';
  } else {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    kind = const {
      'wav': 'wav',
      'flac': 'flac',
      'ogg': 'ogg',
      'oga': 'ogg',
      'opus': 'ogg',
      'm4a': 'mp4',
      'mp4': 'mp4',
      'mp3': 'mp3',
      'aac': 'adts',
      'aif': 'aiff',
      'aiff': 'aiff',
      'aifc': 'aiff',
      'ape': 'ape',
    }[ext];
  }
  if (kind == null) throw const UnrecognizedFormat('Unrecognized format');
  try {
    final info = switch (kind) {
      'wav' => await _parseWav(rd),
      'flac' => await _parseFlac(rd),
      'ogg' => await _parseOgg(rd),
      'mp4' => await _parseMp4(rd),
      'adts' => await _parseAdts(rd),
      'aiff' => await _parseAiff(rd),
      'ape' => await _parseApe(rd),
      _ => await _parseMp3(rd),
    };
    return info;
  } on RangeError {
    throw UnrecognizedFormat('Truncated or damaged $kind file');
  }
}

/// Reads the headers of the audio file at [path].
Future<TrackInfo> probeAudioFile(String path) async {
  final rd = await FileByteSource.open(path);
  try {
    return await probeAudioSource(rd, name: path);
  } finally {
    await rd.close();
  }
}

// ───────── MP3 ─────────

const _mp3Bitrates = <String, List<int>>{
  '1-1': [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
  '1-2': [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
  '1-3': [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
  '2-1': [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
  '2-2': [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
  '2-3': [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
};
const _mp3SampleRates = <int, List<int>>{
  3: [44100, 48000, 32000],
  2: [22050, 24000, 16000],
  0: [11025, 12000, 8000],
};

class _MpegHeader {
  const _MpegHeader({
    required this.mpeg1,
    required this.layer,
    required this.br,
    required this.sr,
    required this.spf,
    required this.len,
    required this.ver,
    required this.prot,
    required this.mono,
  });
  final bool mpeg1;
  final int layer;
  final int br;
  final int sr;
  final int spf;
  final int len;
  final int ver;
  final int prot;
  final bool mono;
}

_MpegHeader? _mpegHeader(Uint8List b, int i) {
  if (i < 0 || i + 4 > b.length || b[i] != 0xff || (b[i + 1] & 0xe0) != 0xe0) {
    return null;
  }
  final verBits = (b[i + 1] >> 3) & 3;
  final layerBits = (b[i + 1] >> 1) & 3;
  if (verBits == 1 || layerBits == 0) return null;
  final brIdx = b[i + 2] >> 4;
  final srIdx = (b[i + 2] >> 2) & 3;
  final pad = (b[i + 2] >> 1) & 1;
  if (brIdx == 0 || brIdx == 15 || srIdx == 3) return null;
  final mpeg1 = verBits == 3;
  final layer = 4 - layerBits;
  final br = _mp3Bitrates['${mpeg1 ? 1 : 2}-$layer']![brIdx];
  final sr = _mp3SampleRates[verBits]![srIdx];
  final spf = layer == 1
      ? 384
      : (layer == 2 || mpeg1)
      ? 1152
      : 576;
  final len = layer == 1
      ? ((12000 * br) ~/ sr + pad) * 4
      : ((layer == 3 && !mpeg1 ? 72 : 144) * br * 1000) ~/ sr + pad;
  return _MpegHeader(
    mpeg1: mpeg1,
    layer: layer,
    br: br,
    sr: sr,
    spf: spf,
    len: len,
    ver: verBits,
    prot: b[i + 1] & 1,
    mono: ((b[i + 3] >> 6) & 3) == 3,
  );
}

Future<TrackInfo> _parseMp3(ByteSource rd) async {
  final start = await _id3Total(rd);
  final buf = await rd.read(start, 768 * 1024);
  var ff = -1;
  _MpegHeader? hh;
  for (var i = 0; i + 4 < buf.length; i++) {
    final h = _mpegHeader(buf, i);
    if (h == null) continue;
    final h2 = _mpegHeader(buf, i + h.len);
    if (i + h.len + 4 <= buf.length && h2 == null) continue;
    if (h2 != null && (h2.sr != h.sr || h2.layer != h.layer)) continue;
    ff = i;
    hh = h;
    break;
  }
  if (ff < 0 || hh == null) {
    throw const UnrecognizedFormat('No valid MP3 frame');
  }
  final H = hh;
  // ID3v1 tag at the end.
  var v1Bytes = 0;
  if (rd.size >= 128) {
    final t = await rd.read(rd.size - 128, 3);
    if (_latin1(t, 0, 3) == 'TAG') v1Bytes = 128;
  }
  // Xing / Info / VBRI header and LAME tag.
  final side = H.mpeg1 ? (H.mono ? 17 : 32) : (H.mono ? 9 : 17);
  final xo = ff + 4 + (H.prot == 0 ? 2 : 0) + side;
  final sig = _latin1(buf, xo, xo + 4);
  var vbr = false;
  int? frames;
  String? encoder;
  int? lameLowpassHz;
  if (sig == 'Xing' || sig == 'Info') {
    vbr = sig == 'Xing';
    final fl = _be32(buf, xo + 4);
    var p = xo + 8;
    if (fl & 1 != 0) {
      frames = _be32(buf, p) & 0xFFFFFFFF;
      p += 4;
    }
    if (fl & 2 != 0) p += 4;
    if (fl & 4 != 0) p += 100;
    if (fl & 8 != 0) p += 4;
    final enc = _latin1(buf, p, p + 9);
    if (RegExp(r'^[\x20-\x7e]{4,9}$').hasMatch(enc)) {
      encoder = enc.replaceAll(RegExp(r'\s+$'), '');
      if (enc.startsWith('LAME') && p + 10 < buf.length && buf[p + 10] > 0) {
        lameLowpassHz = buf[p + 10] * 100;
      }
    }
  } else if (_latin1(buf, ff + 36, ff + 40) == 'VBRI') {
    vbr = true;
    frames = _be32(buf, ff + 14) & 0xFFFFFFFF;
  }
  final audioBytes = rd.size - start - v1Bytes;
  final duration = (frames != null && frames > 0)
      ? frames * H.spf / H.sr
      : audioBytes * 8 / (H.br * 1000);
  return TrackInfo(
    container: 'MP3',
    codec:
        'MPEG-${H.ver == 3
            ? '1'
            : H.ver == 2
            ? '2'
            : '2.5'} Layer ${const ['I', 'II', 'III'][H.layer - 1]}',
    lossless: false,
    sampleRate: H.sr,
    channels: H.mono ? 1 : 2,
    duration: duration,
    bitrateKbps: audioBytes * 8 / duration / 1000,
    nominalKbps: H.br,
    vbr: vbr,
    encoder: encoder,
    lameLowpassHz: lameLowpassHz,
    size: rd.size,
  );
}

// ───────── ADTS (raw .aac) ─────────

Future<TrackInfo> _parseAdts(ByteSource rd) async {
  final start = await _id3Total(rd);
  final b = await rd.read(start, 4096);
  const sampleRates = [
    96000,
    88200,
    64000,
    48000,
    44100,
    32000,
    24000,
    22050,
    16000,
    12000,
    11025,
    8000,
    7350,
  ];
  for (var i = 0; i + 7 < b.length; i++) {
    if (b[i] == 0xff && (b[i + 1] & 0xf6) == 0xf0) {
      final idx = (b[i + 2] >> 2) & 15;
      if (idx >= sampleRates.length) continue;
      final ch = ((b[i + 2] & 1) << 2) | (b[i + 3] >> 6);
      return TrackInfo(
        container: 'AAC',
        codec: 'AAC-LC (ADTS)',
        lossless: false,
        sampleRate: sampleRates[idx],
        channels: ch == 0 ? 2 : ch,
        size: rd.size,
      );
    }
  }
  throw const UnrecognizedFormat('Unreadable AAC stream');
}

// ───────── FLAC ─────────

Future<TrackInfo> _parseFlac(ByteSource rd) async {
  var off = await _id3Total(rd);
  if (_latin1(await rd.read(off, 4), 0, 4) != 'fLaC') {
    throw const UnrecognizedFormat('FLAC signature missing');
  }
  off += 4;
  int? sampleRate;
  int? channels;
  int? bitDepth;
  double? duration;
  var last = false;
  while (!last && off + 4 <= rd.size) {
    final h = await rd.read(off, 4);
    last = (h[0] & 0x80) != 0;
    final type = h[0] & 0x7f;
    final len = (h[1] << 16) | (h[2] << 8) | h[3];
    off += 4;
    if (type == 0 && len >= 18) {
      final d = await rd.read(off, len);
      sampleRate = (d[10] << 12) | (d[11] << 4) | (d[12] >> 4);
      channels = ((d[12] >> 1) & 7) + 1;
      bitDepth = (((d[12] & 1) << 4) | (d[13] >> 4)) + 1;
      final total = (d[13] & 15) * 4294967296 + (_be32(d, 14) & 0xFFFFFFFF);
      duration = total > 0 && sampleRate > 0 ? total / sampleRate : null;
    }
    off += len;
  }
  if (sampleRate == null || sampleRate == 0) {
    throw const UnrecognizedFormat('FLAC STREAMINFO missing');
  }
  final audioBytes = rd.size - off;
  return TrackInfo(
    container: 'FLAC',
    codec: 'FLAC',
    lossless: true,
    sampleRate: sampleRate,
    channels: channels,
    bitDepth: bitDepth,
    duration: duration,
    bitrateKbps: duration != null ? audioBytes * 8 / duration / 1000 : null,
    size: rd.size,
  );
}

// ───────── WAV ─────────

Future<TrackInfo> _parseWav(ByteSource rd) async {
  final h = await rd.read(0, 12);
  final id = _latin1(h, 0, 4);
  if ((id != 'RIFF' && id != 'RF64') || _latin1(h, 8, 12) != 'WAVE') {
    throw const UnrecognizedFormat('WAV signature missing');
  }
  var off = 12;
  var dataSize = 0;
  var fmtOk = false;
  var channels = 0;
  var sampleRate = 0;
  var bitDepth = 0;
  var tag = 0;
  while (off + 8 <= rd.size) {
    final ch = await rd.read(off, 8);
    final cid = _latin1(ch, 0, 4);
    final sz = _le32(ch, 4) & 0xFFFFFFFF;
    if (cid == 'fmt ') {
      final d = await rd.read(off + 8, sz < 40 ? sz : 40);
      tag = _le16(d, 0);
      channels = _le16(d, 2);
      sampleRate = _le32(d, 4) & 0xFFFFFFFF;
      bitDepth = _le16(d, 14);
      if (tag == 0xfffe && d.length >= 26) tag = _le16(d, 24);
      fmtOk = true;
    } else if (cid == 'data') {
      dataSize = (sz == 0xffffffff || off + 8 + sz > rd.size)
          ? rd.size - off - 8
          : sz;
    }
    if (sz == 0xffffffff) break;
    off += 8 + sz + (sz & 1);
  }
  if (!fmtOk) throw const UnrecognizedFormat('WAV fmt block missing');
  // FORK CHANGE (Danon): only PCM and float samples are lossless. A WAV can also carry μ-law,
  // A-law, ADPCM or even MP3: those were judged as lossless ("Authentic lossless" for μ-law),
  // or refused as if their header were missing. Refused like compressed AIFC files now.
  if (tag != 1 && tag != 3) throw UnrecognizedFormat('Compressed WAV (format $tag)');
  if (channels < 1 || sampleRate < 1 || sampleRate >= _maxSampleRate || bitDepth < 8) {
    throw const UnrecognizedFormat('WAV fmt block missing');
  }
  // Samples take whole bytes: 20 bits are stored in 3 (the block size of some writers is wrong,
  // so it is not used).
  final frameBytes = channels * ((bitDepth + 7) ~/ 8);
  return TrackInfo(
    container: 'WAV',
    codec: tag == 3 ? 'PCM float' : 'PCM',
    lossless: true,
    sampleRate: sampleRate,
    channels: channels,
    bitDepth: bitDepth,
    isFloat: tag == 3,
    duration: dataSize / frameBytes / sampleRate,
    bitrateKbps: sampleRate * frameBytes * 8 / 1000,
    size: rd.size,
  );
}

// ───────── AIFF / AIFC ─────────
// FORK CHANGE (Danon): Apple's uncompressed format. AIFC files compressed with loss (μ-law,
// A-law, ADPCM) are refused rather than judged with the rules of MP3.

/// The 80-bit IEEE 754 extended number of AIFF's COMM chunk (the sample rate).
double _extended80(Uint8List b, int o) {
  final exponent = ((b[o] & 0x7f) << 8) | b[o + 1];
  var mantissa = 0.0;
  for (var i = 0; i < 8; i++) {
    mantissa = mantissa * 256 + b[o + 2 + i];
  }
  if (exponent == 0 && mantissa == 0) return 0;
  // 2.0, not 2: with two ints a large power wraps around instead of growing.
  final v = mantissa * math.pow(2.0, exponent - 16383 - 63);
  return (b[o] & 0x80) != 0 ? -v : v;
}

Future<TrackInfo> _parseAiff(ByteSource rd) async {
  final h = await rd.read(0, 12);
  final form = _latin1(h, 8, 12);
  if (_latin1(h, 0, 4) != 'FORM' || (form != 'AIFF' && form != 'AIFC')) {
    throw const UnrecognizedFormat('AIFF signature missing');
  }
  var off = 12;
  var channels = 0, bitDepth = 0, sampleRate = 0, frames = 0;
  var compression = 'NONE';
  while (off + 8 <= rd.size) {
    final ch = await rd.read(off, 8);
    if (ch.length < 8) break;
    final sz = _be32(ch, 4) & 0xFFFFFFFF;
    if (_latin1(ch, 0, 4) == 'COMM') {
      final d = await rd.read(off + 8, sz < 64 ? sz : 64);
      if (d.length >= 18) {
        channels = _be16(d, 0);
        frames = _be32(d, 2) & 0xFFFFFFFF;
        bitDepth = _be16(d, 6);
        // A damaged rate can be infinite or absurd: then the file is refused like one
        // without COMM, rather than failing on round().
        final rate = _extended80(d, 8);
        sampleRate = rate.isFinite && rate < _maxSampleRate ? rate.round() : 0;
        if (form == 'AIFC' && d.length >= 22) compression = _latin1(d, 18, 22);
      }
    }
    off += 8 + sz + (sz & 1);
  }
  if (channels < 1 || sampleRate < 1 || bitDepth < 1) {
    throw const UnrecognizedFormat('AIFF COMM block missing');
  }
  final c = compression.toLowerCase();
  final isFloat = c == 'fl32' || c == 'fl64';
  if (!isFloat && !const ['none', 'sowt', 'twos', 'in24', 'in32', 'raw '].contains(c)) {
    throw UnrecognizedFormat('Compressed AIFF ($compression)');
  }
  final depth = c == 'fl64' ? 64 : (isFloat ? 32 : bitDepth);
  return TrackInfo(
    container: 'AIFF',
    codec: isFloat ? 'PCM float' : 'PCM',
    lossless: true,
    sampleRate: sampleRate,
    channels: channels,
    bitDepth: depth,
    isFloat: isFloat,
    duration: frames / sampleRate,
    bitrateKbps: sampleRate * channels * depth / 1000,
    size: rd.size,
  );
}

// ───────── APE (Monkey's Audio) ─────────
// FORK CHANGE (Danon): lossless, read from its descriptor and header (3.98 and later) or from
// the older single header.

Future<TrackInfo> _parseApe(ByteSource rd) async {
  final start = await _id3Total(rd);
  final d = await rd.read(start, 32);
  if (d.length < 32 || _latin1(d, 0, 4) != 'MAC ') {
    throw const UnrecognizedFormat('APE signature missing');
  }
  final version = _le16(d, 4);
  int channels, sampleRate, bitDepth, totalFrames, finalBlocks, blocksPerFrame;
  if (version >= 3980) {
    final header = await rd.read(start + (_le32(d, 8) & 0xFFFFFFFF), 24);
    if (header.length < 24) throw const UnrecognizedFormat('APE header damaged');
    blocksPerFrame = _le32(header, 4) & 0xFFFFFFFF;
    finalBlocks = _le32(header, 8) & 0xFFFFFFFF;
    totalFrames = _le32(header, 12) & 0xFFFFFFFF;
    bitDepth = _le16(header, 16);
    channels = _le16(header, 18);
    sampleRate = _le32(header, 20) & 0xFFFFFFFF;
  } else {
    final level = _le16(d, 6);
    final flags = _le16(d, 8);
    channels = _le16(d, 10);
    sampleRate = _le32(d, 12) & 0xFFFFFFFF;
    totalFrames = _le32(d, 24) & 0xFFFFFFFF;
    finalBlocks = _le32(d, 28) & 0xFFFFFFFF;
    blocksPerFrame = version >= 3950
        ? 73728 * 4
        : (version >= 3900 || (version >= 3800 && level == 4000))
        ? 73728
        : 9216;
    bitDepth = (flags & 1) != 0 ? 8 : ((flags & 8) != 0 ? 24 : 16);
  }
  if (channels < 1 || sampleRate < 1 || sampleRate >= _maxSampleRate || bitDepth < 8) {
    throw const UnrecognizedFormat('APE header damaged');
  }
  final samples = totalFrames > 0 ? (totalFrames - 1) * blocksPerFrame + finalBlocks : 0;
  final duration = samples > 0 ? samples / sampleRate : null;
  return TrackInfo(
    container: 'APE',
    codec: "Monkey's Audio",
    lossless: true,
    sampleRate: sampleRate,
    channels: channels,
    bitDepth: bitDepth,
    duration: duration,
    bitrateKbps: duration != null ? (rd.size - start) * 8 / duration / 1000 : null,
    size: rd.size,
  );
}

// ───────── MP4 / M4A ─────────

class _Box {
  const _Box(this.type, this.ds, this.de);
  final String type;
  final int ds;
  final int de;
}

List<_Box> _mp4Boxes(Uint8List b, int s, int e) {
  final out = <_Box>[];
  var p = s;
  while (p + 8 <= e) {
    var size = _be32(b, p) & 0xFFFFFFFF;
    var hdr = 8;
    final type = _latin1(b, p + 4, p + 8);
    if (size == 1) {
      size = (_be32(b, p + 8) & 0xFFFFFFFF) * 4294967296 +
          (_be32(b, p + 12) & 0xFFFFFFFF);
      hdr = 16;
    } else if (size == 0) {
      size = e - p;
    }
    if (size < hdr) break;
    if (p + size > e) size = e - p;
    out.add(_Box(type, p + hdr, p + size));
    p += size;
  }
  return out;
}

_Box? _mp4Find(Uint8List b, _Box box, String type) {
  for (final x in _mp4Boxes(b, box.ds, box.de)) {
    if (x.type == type) return x;
  }
  return null;
}

Future<TrackInfo> _parseMp4(ByteSource rd) async {
  var off = 0;
  Uint8List? moov;
  var mdat = 0;
  while (off + 8 <= rd.size) {
    final h = await rd.read(off, 16);
    var size = _be32(h, 0) & 0xFFFFFFFF;
    var hdr = 8;
    final type = _latin1(h, 4, 8);
    if (size == 1) {
      size = (_be32(h, 8) & 0xFFFFFFFF) * 4294967296 +
          (_be32(h, 12) & 0xFFFFFFFF);
      hdr = 16;
    } else if (size == 0) {
      size = rd.size - off;
    }
    if (size < hdr) break;
    if (type == 'moov' && size < 96 * 1024 * 1024) {
      moov = await rd.read(off + hdr, size - hdr);
    }
    if (type == 'mdat') mdat = size - hdr;
    off += size;
  }
  if (moov == null) throw const UnrecognizedFormat('moov box missing');
  final m = moov;
  final root = _Box('', 0, m.length);
  var codec = 'AAC';
  var lossless = false;
  int? bitDepth;
  int? channels;
  int? sampleRate;
  double? duration;
  final mvhd = _mp4Find(m, root, 'mvhd');
  if (mvhd != null) {
    int ts;
    double dur;
    if (m[mvhd.ds] == 1) {
      ts = _be32(m, mvhd.ds + 20) & 0xFFFFFFFF;
      dur = ((_be32(m, mvhd.ds + 24) & 0xFFFFFFFF) * 4294967296 +
              (_be32(m, mvhd.ds + 28) & 0xFFFFFFFF))
          .toDouble();
    } else {
      ts = _be32(m, mvhd.ds + 12) & 0xFFFFFFFF;
      dur = (_be32(m, mvhd.ds + 16) & 0xFFFFFFFF).toDouble();
    }
    if (ts != 0) duration = dur / ts;
  }
  for (final trak in _mp4Boxes(m, root.ds, root.de).where((x) => x.type == 'trak')) {
    final mdia = _mp4Find(m, trak, 'mdia');
    if (mdia == null) continue;
    final hdlr = _mp4Find(m, mdia, 'hdlr');
    if (hdlr == null || _latin1(m, hdlr.ds + 8, hdlr.ds + 12) != 'soun') {
      continue;
    }
    final minf = _mp4Find(m, mdia, 'minf');
    final stbl = minf == null ? null : _mp4Find(m, minf, 'stbl');
    final stsd = stbl == null ? null : _mp4Find(m, stbl, 'stsd');
    if (stsd == null) continue;
    final eStart = stsd.ds + 8;
    final eSize = _be32(m, eStart) & 0xFFFFFFFF;
    final fourcc = _latin1(m, eStart + 4, eStart + 8);
    final ec = eStart + 8;
    channels = _be16(m, ec + 16);
    sampleRate = _be16(m, ec + 24);
    if (fourcc == 'alac') {
      codec = 'ALAC';
      lossless = true;
      final end = (eStart + eSize) < m.length ? eStart + eSize : m.length;
      _Box? cfg;
      for (final x in _mp4Boxes(m, ec + 28, end)) {
        if (x.type == 'alac') {
          cfg = x;
          break;
        }
      }
      if (cfg != null) {
        bitDepth = m[cfg.ds + 9];
        channels = m[cfg.ds + 13];
        final sr = _be32(m, cfg.ds + 24) & 0xFFFFFFFF;
        if (sr != 0) sampleRate = sr;
      } else {
        bitDepth = _be16(m, ec + 18);
      }
    } else if (fourcc == 'mp4a') {
      codec = 'AAC';
    } else {
      codec = fourcc;
    }
    final mdhd = _mp4Find(m, mdia, 'mdhd');
    if (mdhd != null && duration == null) {
      final v1 = m[mdhd.ds] == 1;
      final t2 = (v1 ? _be32(m, mdhd.ds + 20) : _be32(m, mdhd.ds + 12)) & 0xFFFFFFFF;
      final d2 = v1
          ? (_be32(m, mdhd.ds + 24) & 0xFFFFFFFF) * 4294967296 +
                (_be32(m, mdhd.ds + 28) & 0xFFFFFFFF)
          : (_be32(m, mdhd.ds + 16) & 0xFFFFFFFF);
      if (t2 != 0) duration = d2 / t2;
    }
    break;
  }
  if (sampleRate == null || sampleRate == 0) {
    throw const UnrecognizedFormat('No audio track');
  }
  return TrackInfo(
    container: 'M4A',
    codec: codec,
    lossless: lossless,
    sampleRate: sampleRate,
    channels: channels,
    bitDepth: bitDepth,
    duration: duration,
    bitrateKbps: (duration != null && duration > 0 && mdat > 0)
        ? mdat * 8 / duration / 1000
        : null,
    size: rd.size,
  );
}

// ───────── OGG (Vorbis / Opus) ─────────

Future<TrackInfo> _parseOgg(ByteSource rd) async {
  final head = await rd.read(0, rd.size < 4096 ? rd.size : 4096);
  // First packet only (identification header).
  Uint8List? p0;
  if (head.length >= 27 &&
      head[0] == 0x4f &&
      head[1] == 0x67 &&
      head[2] == 0x67 &&
      head[3] == 0x53) {
    final ns = head[26];
    var dp = 27 + ns;
    final bytes = BytesBuilder();
    for (var i = 0; i < ns; i++) {
      final l = head[27 + i];
      if (dp + l > head.length) break;
      bytes.add(Uint8List.sublistView(head, dp, dp + l));
      dp += l;
      if (l < 255) {
        p0 = bytes.toBytes();
        break;
      }
    }
  }
  if (p0 == null) throw const UnrecognizedFormat('Unreadable Ogg stream');
  String codec;
  String container = 'OGG';
  int channels;
  int sampleRate;
  int? nominalKbps;
  var pre = 0;
  if (p0.length >= 28 && p0[0] == 1 && _latin1(p0, 1, 7) == 'vorbis') {
    codec = 'Vorbis';
    channels = p0[11];
    sampleRate = _le32(p0, 12) & 0xFFFFFFFF;
    final nom = _le32(p0, 20);
    if (nom > 0 && nom < 10000000) nominalKbps = (nom / 1000).round();
  } else if (p0.length >= 12 && _latin1(p0, 0, 8) == 'OpusHead') {
    codec = 'Opus';
    container = 'OPUS';
    channels = p0[9];
    sampleRate = 48000;
    pre = _le16(p0, 10);
  } else {
    throw const UnrecognizedFormat('Unsupported Ogg codec');
  }
  // FORK CHANGE (Danon): a damaged header with no channel or no rate is refused (a rate of 0
  // made an endless length).
  if (channels < 1 || sampleRate < 1 || sampleRate >= _maxSampleRate) {
    throw const UnrecognizedFormat('Unreadable Ogg stream');
  }
  double? duration;
  final tail = await rd.read(rd.size - 65536 < 0 ? 0 : rd.size - 65536, 65536);
  for (var i = tail.length - 27; i >= 0; i--) {
    if (tail[i] == 0x4f &&
        tail[i + 1] == 0x67 &&
        tail[i + 2] == 0x67 &&
        tail[i + 3] == 0x53) {
      final hi = _le32(tail, i + 10) & 0xFFFFFFFF;
      if (hi == 0xffffffff) continue;
      final g = (_le32(tail, i + 6) & 0xFFFFFFFF) + hi * 4294967296;
      duration = (g - pre) / (codec == 'Opus' ? 48000 : sampleRate);
      break;
    }
  }
  return TrackInfo(
    container: container,
    codec: codec,
    lossless: false,
    sampleRate: sampleRate,
    channels: channels,
    nominalKbps: nominalKbps,
    duration: duration,
    bitrateKbps: (duration != null && duration > 0)
        ? rd.size * 8 / duration / 1000
        : null,
    size: rd.size,
  );
}
