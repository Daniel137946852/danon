// Checks of lib/music/local/wav_tags.dart: WAV titles written as UTF-8 and WAVs written
// to a pipe. No test framework: returns the list of problems, so it runs both under
// `flutter test` (wav_tags_test.dart) and on the plain Dart VM (tool/wav_tags_check.dart).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:yesplaymusic/music/local/wav_tags.dart';

/// A small mono 8-bit WAV with 8000 samples a second. [info]: field name to the bytes of
/// its text. [announced]: the size written for the "data" chunk, if not the real one.
Uint8List wavBytes({
  Map<String, List<int>> info = const {},
  int ms = 1000,
  int? announced,
  bool listAfterData = false,
  bool id3 = false,
}) {
  List<int> u32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
  List<int> u16(int v) => (ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List();
  List<int> chunk(String id, List<int> data, {int? size}) => [
    ...id.codeUnits,
    ...u32(size ?? data.length),
    ...data,
    if (data.length.isOdd) 0,
  ];
  final fields = [
    'INFO'.codeUnits,
    for (final e in info.entries) chunk(e.key, [...e.value, 0]),
  ].expand((x) => x).toList();
  final samples = List<int>.filled(8 * ms, 128);
  final list = info.isEmpty ? <int>[] : chunk('LIST', fields);
  final body = [
    ...'WAVE'.codeUnits,
    ...chunk('fmt ', [...u16(1), ...u16(1), ...u32(8000), ...u32(8000), ...u16(1), ...u16(8)]),
    if (!listAfterData) ...list,
    ...chunk('data', samples, size: announced),
    if (listAfterData) ...list,
    if (id3) ...chunk('id3 ', [...'ID3'.codeUnits, 4, 0, 0, 0, 0, 0, 0]),
  ];
  return Uint8List.fromList([...'RIFF'.codeUnits, ...u32(body.length), ...body]);
}

List<String> checkWavTags() {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  final dir = Directory.systemTemp.createTempSync('danon_wavtags_');
  var n = 0;
  WavTags? read(Uint8List bytes) {
    final f = File('${dir.path}${Platform.pathSeparator}${n++}.wav')..writeAsBytesSync(bytes);
    return readWavTags(f);
  }

  try {
    const arabic = 'المجد لك';
    const bold = '𝐌𝐄𝐒𝐒𝐀𝐆𝐄 (slowed)';
    // UTF-8 text, as ffmpeg writes it, including a last letter whose second byte is
    // a "space" in Latin-1 (à).
    final utf = read(
      wavBytes(info: {'INAM': utf8.encode(arabic), 'IART': utf8.encode(bold), 'IPRD': utf8.encode('Voilà')}),
    );
    expect(utf?.title == arabic && utf?.artist == bold && utf?.album == 'Voilà', 'UTF-8 text: ${utf?.title} / ${utf?.artist} / ${utf?.album}');
    expect(utf?.duration == const Duration(seconds: 1), 'length ${utf?.duration}');
    // Real Latin-1 text stays as it was.
    final latin = read(wavBytes(info: {'INAM': latin1.encode('Café déjà')}));
    expect(latin?.title == 'Café déjà', 'Latin-1 text: ${latin?.title}');
    // Written to a pipe: the size of the data is unknown.
    for (final announced in [0xFFFFFFFF, 0, 1 << 30]) {
      final piped = read(wavBytes(info: {'INAM': 'Piped'.codeUnits}, ms: 2500, announced: announced));
      expect(
        piped?.title == 'Piped' && piped?.duration == const Duration(milliseconds: 2500),
        'data announced as $announced: ${piped?.duration}',
      );
    }
    final after = read(wavBytes(info: {'INAM': 'After'.codeUnits}, listAfterData: true));
    expect(after?.title == 'After' && after?.duration == const Duration(seconds: 1), 'text after the audio: ${after?.title}');
    final bare = read(wavBytes());
    expect(bare != null && bare.title == null && !bare.hasId3, 'no text');
    expect(read(wavBytes(id3: true))?.hasId3 == true, 'an ID3 chunk is noticed');
    expect(read(Uint8List.fromList(List.filled(100, 3))) == null, 'not a WAV');
    expect(read(Uint8List.fromList('RIFF'.codeUnits)) == null, 'a stub');
    expect(readWavTags(File('${dir.path}${Platform.pathSeparator}none.wav')) == null, 'no file');

    // What UTF-8 read as Latin-1 looks like, and what it does not.
    for (final text in [arabic, bold, 'Voilà', 'été']) {
      final garbled = latin1.decode(utf8.encode(text));
      expect(looksGarbled(garbled) && !looksGarbled(text), 'garbled form of $text');
    }
    expect(!looksGarbled('Café déjà, Øneheart, naïve') && !looksGarbled('晚風'), 'ordinary names');

    // Put right, also when trimming ate the last byte; ordinary text is left alone.
    for (final text in [arabic, bold, 'Voilà', 'été', 'Ça va']) {
      final read = latin1.decode(utf8.encode(text)).trim();
      expect(repairGarbled(read) == text, 'repaired $text: ${repairGarbled(read)}');
    }
    for (final text in ['Café déjà', 'Øneheart', '晚風', 'plain', '']) {
      expect(repairGarbled(text) == text, 'left alone: $text');
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
  return errors;
}
