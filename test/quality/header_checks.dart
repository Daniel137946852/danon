// FORK CHANGE (Danon): the headers of AIFF, AIFC and APE files (lib/quality/container.dart),
// built here byte by byte. No test framework: it returns a list of mismatches, so it runs both
// from `flutter test` (golden_test.dart) and from tool/quality_golden/check.dart.

import 'dart:typed_data';

import 'package:yesplaymusic/quality/container.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/worker.dart';

List<int> _be16(int n) => [n >> 8 & 255, n & 255];
List<int> _be32(int n) => [n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255];
List<int> _le16(int n) => [n & 255, n >> 8 & 255];
List<int> _le32(int n) => [n & 255, n >> 8 & 255, n >> 16 & 255, n >> 24 & 255];

/// The 80-bit extended number AIFF stores its sample rate in.
List<int> _ext80(int rate) {
  var e = 16383 + 63;
  var m = rate;
  while (m & (1 << 63) == 0) {
    m <<= 1;
    e--;
  }
  return [..._be16(e), for (var i = 7; i >= 0; i--) (m >> (8 * i)) & 255];
}

List<int> _chunk(String id, List<int> body) =>
    [...id.codeUnits, ..._be32(body.length), ...body, if (body.length.isOdd) 0];

Uint8List _aiff({String? compression, int rate = 44100, int bits = 16, int frames = 44100}) {
  final aifc = compression != null;
  final comm = [
    ..._be16(2), ..._be32(frames), ..._be16(bits), ..._ext80(rate),
    if (aifc) ...[...compression.codeUnits, 0, 0],
  ];
  final body = [
    ...(aifc ? 'AIFC' : 'AIFF').codeUnits,
    ..._chunk('COMM', comm),
    ..._chunk('SSND', [..._be32(0), ..._be32(0), ...List.filled(64, 0)]),
  ];
  return Uint8List.fromList([...'FORM'.codeUnits, ..._be32(body.length), ...body]);
}

/// Monkey's Audio 3.98 and later: a 52-byte descriptor, then the header.
Uint8List _apeNew({int frames = 3, int last = 1000, int bits = 16, int rate = 44100}) =>
    Uint8List.fromList([
      ...'MAC '.codeUnits, ..._le16(3990), 0, 0, ..._le32(52), ..._le32(24), ...List.filled(36, 0),
      ..._le16(2000), ..._le16(0), ..._le32(73728 * 4), ..._le32(last), ..._le32(frames),
      ..._le16(bits), ..._le16(2), ..._le32(rate),
      ...List.filled(200, 0),
    ]);

/// The single header of older versions.
Uint8List _apeOld({int version = 3950, int flags = 8, int frames = 2, int last = 500}) =>
    Uint8List.fromList([
      ...'MAC '.codeUnits, ..._le16(version), ..._le16(2000), ..._le16(flags), ..._le16(2),
      ..._le32(48000), ..._le32(44), ..._le32(0), ..._le32(frames), ..._le32(last),
      ...List.filled(200, 0),
    ]);

/// A WAV with [frames] frames of silence. [subformat] makes it WAVE_FORMAT_EXTENSIBLE.
Uint8List _wav({int tag = 1, int bits = 16, int rate = 44100, int channels = 2, int frames = 44100, int? subformat}) {
  final bytesPer = (bits + 7) ~/ 8;
  final data = List.filled(frames * channels * bytesPer, 0);
  final fmt = [
    ..._le16(subformat != null ? 0xfffe : tag), ..._le16(channels), ..._le32(rate),
    ..._le32(rate * channels * bytesPer), ..._le16(channels * bytesPer), ..._le16(bits),
    if (subformat != null) ...[..._le16(22), ..._le16(bits), ..._le32(3), ..._le16(subformat), ...List.filled(14, 0)],
  ];
  final body = [...'WAVE'.codeUnits, ...'fmt '.codeUnits, ..._le32(fmt.length), ...fmt, ...'data'.codeUnits, ..._le32(data.length), ...data];
  return Uint8List.fromList([...'RIFF'.codeUnits, ..._le32(body.length), ...body]);
}

/// The first page of an Ogg Vorbis stream (identification header only).
Uint8List _vorbis({int rate = 44100, int channels = 2}) {
  final id = [1, ...'vorbis'.codeUnits, ..._le32(0), channels, ..._le32(rate), ..._le32(0), ..._le32(128000), ..._le32(0), 0xb8, 1];
  return Uint8List.fromList([
    ...'OggS'.codeUnits, 0, 2, ...List.filled(8, 0), ...List.filled(4, 0), ...List.filled(4, 0), ...List.filled(4, 0),
    1, id.length, ...id,
  ]);
}

Future<List<String>> checkNewHeaders() async {
  final errors = <String>[];
  Future<TrackInfo?> probe(String name, Uint8List bytes) async {
    try {
      return await probeAudioSource(MemoryByteSource(bytes), name: name);
    } on UnrecognizedFormat catch (e) {
      errors.add('$name: ${e.message}');
      return null;
    }
  }

  void expect(String what, Object? got, Object? want) {
    if (got != want) errors.add('$what: $got, expected $want');
  }

  for (final rate in [22050, 44100, 48000, 96000, 192000]) {
    final i = await probe('a.aiff', _aiff(rate: rate, frames: rate * 3));
    expect('AIFF $rate Hz', i?.sampleRate, rate);
    expect('AIFF $rate Hz length', i?.duration, 3.0);
  }
  final aiff = await probe('a.aiff', _aiff(bits: 24));
  expect('AIFF', [aiff?.container, aiff?.codec, aiff?.lossless, aiff?.channels, aiff?.bitDepth, aiff?.isFloat].join(' '), 'AIFF PCM true 2 24 false');
  final sowt = await probe('a.aifc', _aiff(compression: 'sowt'));
  expect('AIFC sowt', [sowt?.codec, sowt?.bitDepth, sowt?.isFloat].join(' '), 'PCM 16 false');
  final fl32 = await probe('a.aifc', _aiff(compression: 'fl32', bits: 32));
  expect('AIFC fl32', [fl32?.codec, fl32?.bitDepth, fl32?.isFloat].join(' '), 'PCM float 32 true');
  try {
    await probeAudioSource(MemoryByteSource(_aiff(compression: 'ulaw', bits: 8)), name: 'a.aifc');
    errors.add('AIFC ulaw: accepted');
  } on UnrecognizedFormat catch (e) {
    expect('AIFC ulaw', e.message, 'Compressed AIFF (ulaw)');
  }

  final ape = await probe('a.ape', _apeNew());
  expect('APE', [ape?.container, ape?.codec, ape?.lossless, ape?.sampleRate, ape?.channels, ape?.bitDepth].join(' '), "APE Monkey's Audio true 44100 2 16");
  expect('APE length', ape?.duration, (2 * 73728 * 4 + 1000) / 44100);
  final old = await probe('a.ape', _apeOld());
  expect('old APE', [old?.sampleRate, old?.bitDepth].join(' '), '48000 24');
  expect('old APE length', old?.duration, (73728 * 4 + 500) / 48000);
  final older = await probe('a.ape', _apeOld(version: 3800, flags: 0, frames: 2, last: 100));
  expect('APE 3.80', [older?.bitDepth, older?.duration].join(' '), '16 ${(9216 + 100) / 48000}');
  // Behind an ID3v2 tag.
  final tagged = await probe('a.ape', Uint8List.fromList([...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, 10, ...List.filled(10, 0), ..._apeNew()]));
  expect('APE after ID3', tagged?.container, 'APE');
  // Cut short: refused, not read past the end.
  try {
    await probeAudioSource(MemoryByteSource(Uint8List.sublistView(_apeNew(), 0, 40)), name: 'a.ape');
    errors.add('cut APE: accepted');
  } on UnrecognizedFormat {
    // Refused.
  }
  // A damaged AIFF rate, absurd (2^10 times too big) or infinite (exponent at its maximum):
  // refused with the usual message, not taken as billions of hertz.
  for (final (what, hi, lo) in [('absurd', 0x40, 0x48), ('infinite', 0x7f, 0xff)]) {
    final broken = _aiff();
    broken[12 + 8 + 8] = hi;
    broken[12 + 8 + 9] = lo;
    try {
      final got = await probeAudioSource(MemoryByteSource(broken), name: 'a.aiff');
      errors.add('AIFF $what rate: accepted (${got.sampleRate} Hz)');
    } on UnrecognizedFormat catch (e) {
      expect('AIFF $what rate', e.message, 'AIFF COMM block missing');
    } catch (e) {
      errors.add('AIFF $what rate: $e');
    }
  }

  // WAV: only PCM and float samples are lossless; μ-law, A-law, ADPCM, MP3... are refused, also
  // behind WAVE_FORMAT_EXTENSIBLE (they were judged as lossless, or said their header was missing).
  Future<void> refused(String what, Uint8List bytes, String message) async {
    try {
      final got = await probeAudioSource(MemoryByteSource(bytes), name: 'a.wav');
      errors.add('$what: accepted (${got.codec}, lossless ${got.lossless})');
    } on UnrecognizedFormat catch (e) {
      expect(what, e.message, message);
    } catch (e) {
      errors.add('$what: $e');
    }
  }

  await refused('WAV mu-law', _wav(tag: 7, bits: 8), 'Compressed WAV (format 7)');
  await refused('WAV A-law', _wav(tag: 6, bits: 8), 'Compressed WAV (format 6)');
  await refused('WAV IMA ADPCM', _wav(tag: 0x11, bits: 4), 'Compressed WAV (format 17)');
  await refused('WAV holding MP3', _wav(tag: 0x55, bits: 0), 'Compressed WAV (format 85)');
  await refused('extensible mu-law', _wav(bits: 8, subformat: 7), 'Compressed WAV (format 7)');
  await refused('WAV absurd rate', _wav(rate: 0x7fffffff), 'WAV fmt block missing');
  final pcm = await probe('a.wav', _wav(bits: 24, subformat: 1));
  expect('extensible PCM', [pcm?.codec, pcm?.lossless, pcm?.bitDepth, pcm?.duration].join(' '), 'PCM true 24 1.0');
  final p8 = await probe('a.wav', _wav(bits: 8, rate: 22050, frames: 22050 * 2));
  expect('8-bit WAV', [p8?.codec, p8?.lossless, p8?.bitDepth, p8?.duration].join(' '), 'PCM true 8 2.0');
  // 20 bits are stored in 3 bytes: the length is not 20 % too long.
  final p20 = await probe('a.wav', _wav(bits: 20, frames: 44100 * 3));
  expect('20-bit WAV length', p20?.duration, 3.0);
  final float = await probe('a.wav', _wav(tag: 3, bits: 32));
  expect('float WAV', [float?.codec, float?.isFloat].join(' '), 'PCM float true');

  // Which WAVs are read in place (no decoding, no temporary file, whatever their length), and
  // which are too big to decode through libmpv.
  TrackInfo info(String container, String codec, int bits, double minutes, {int rate = 44100}) => TrackInfo(
    container: container, lossless: true, codec: codec, bitDepth: bits, sampleRate: rate, duration: minutes * 60,
  );
  expect('16-bit WAV in place', readsInPlace(info('WAV', 'PCM', 16, 3)), true);
  expect('float 64 WAV in place', readsInPlace(info('WAV', 'PCM float', 64, 3)), true);
  expect('8-bit WAV decoded', readsInPlace(info('WAV', 'PCM', 8, 3)), false);
  expect('20-bit WAV decoded', readsInPlace(info('WAV', 'PCM', 20, 3)), false);
  expect('2-hour WAV analysed', tooBigToDecode(info('WAV', 'PCM', 24, 120, rate: 96000)), false);
  expect('2-hour FLAC too big', tooBigToDecode(info('FLAC', 'FLAC', 24, 120, rate: 96000)), true);
  expect('10-minute FLAC analysed', tooBigToDecode(info('FLAC', 'FLAC', 24, 10, rate: 96000)), false);

  // A damaged rate elsewhere is refused too.
  try {
    await probeAudioSource(MemoryByteSource(_apeNew(rate: 0x7fffffff)), name: 'a.ape');
    errors.add('APE absurd rate: accepted');
  } on UnrecognizedFormat catch (e) {
    expect('APE absurd rate', e.message, 'APE header damaged');
  }
  final ogg = await probe('a.ogg', _vorbis());
  expect('Vorbis', [ogg?.codec, ogg?.sampleRate, ogg?.channels].join(' '), 'Vorbis 44100 2');
  for (final (what, bytes) in [('no rate', _vorbis(rate: 0)), ('no channel', _vorbis(channels: 0))]) {
    try {
      final got = await probeAudioSource(MemoryByteSource(bytes), name: 'a.ogg');
      errors.add('Vorbis $what: accepted (${got.sampleRate} Hz, duration ${got.duration})');
    } on UnrecognizedFormat catch (e) {
      expect('Vorbis $what', e.message, 'Unreadable Ogg stream');
    }
  }
  return errors;
}
