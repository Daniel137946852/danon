// Checks of lib/music/local/file_tags.dart: files whose tags the tag library gives up on or reads
// the wrong way. No test framework: returns the list of problems, so it runs both under
// `flutter test` (file_tags_test.dart) and on the plain Dart VM (tool/file_tags_check.dart).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart' as tags;
import 'package:yesplaymusic/music/local/file_tags.dart';

const _title = 'L’été à Ünïque Ø', _artist = 'Édith Piaf', _album = 'Été';

final _picture = [0xff, 0xd8, 0xff, 0xe0, ...List.filled(60, 7)];
const _lrc = '[00:01.00]Première ligne';

List<int> _be32(int n) => [n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255];
List<int> _le32(int n) => _be32(n).reversed.toList();
List<int> _safe(int n) => [n >> 21 & 127, n >> 14 & 127, n >> 7 & 127, n & 127];

List<int> _utf16(String s, {bool big = false, bool mark = true}) => [
  for (final c in [if (mark) 0xfeff, ...s.codeUnits])
    ...big ? [c >> 8, c & 255] : [c & 255, c >> 8],
];

/// Windows' Western text.
List<int> _western(String s) => [for (final c in s.codeUnits) c == 0x2019 ? 0x92 : c];

List<int> _frame(int version, String id, List<int> body) => [
  ...ascii.encode(id),
  ...switch (version) {
    2 => _be32(body.length).sublist(1),
    3 => _be32(body.length),
    _ => _safe(body.length),
  },
  if (version != 2) ...[0, 0],
  ...body,
];

List<int> _id3(int version, List<int> frames, {int flags = 0}) {
  final body = [...frames, ...List.filled(40, 0)];
  return [...ascii.encode('ID3'), version, 0, flags, ..._safe(body.length), ...body];
}

/// The usual three texts, with [extra] between them.
List<int> _texts(int version, List<int> Function(String) text, [List<int> extra = const []]) => [
  ..._frame(version, version == 2 ? 'TT2' : 'TIT2', text(_title)),
  ...extra,
  ..._frame(version, version == 2 ? 'TP1' : 'TPE1', text(_artist)),
  ..._frame(version, version == 2 ? 'TAL' : 'TALB', text(_album)),
];

/// Two seconds of silence: 128 kb/s, 44.1 kHz, without a header that gives the length.
final mp3Sound = [
  for (var i = 0; i < 77; i++) ...[0xff, 0xfb, 0x90, 0, ...List.filled(413, 0)],
];

List<int> flacBytes(List<List<int>> comments, {List<int> before = const [], List<int>? picture}) {
  List<int> block(int type, List<int> b) => [type, ..._be32(b.length).sublist(1), ...b];
  return [
    ...before,
    ...ascii.encode('fLaC'),
    // 44.1 kHz, stereo, 16 bits, 88200 samples
    ...block(0, [...List.filled(10, 0), 0x0a, 0xc4, 0x42, 0xf0, ..._be32(88200), ...List.filled(16, 0)]),
    if (picture != null) ...block(6, picture),
    ...block(0x84, vorbisComments(comments)),
    ...List.filled(500, 0),
  ];
}

List<int> vorbisComments(List<List<int>> comments) => [
  ..._le32(4),
  ...ascii.encode('test'),
  ..._le32(comments.length),
  for (final c in comments) ...[..._le32(c.length), ...c],
];

List<int> _flacPicture(List<int> data, {int? announced}) => [
  ..._be32(3),
  ..._be32(10),
  ...ascii.encode('image/jpeg'),
  ..._be32(0),
  ...List.filled(16, 0),
  ..._be32(announced ?? data.length),
  ...data,
];

/// The pages of an Ogg stream, [samples] long.
List<int> _ogg(List<List<int>> packets, int samples) {
  final sizes = [
    for (final p in packets) ...[...List.filled(p.length ~/ 255, 255), p.length % 255],
  ];
  final data = [for (final p in packets) ...p];
  final out = <int>[];
  for (var i = 0, at = 0; i < sizes.length;) {
    final page = sizes.skip(i).take(255).toList();
    final n = page.fold(0, (a, b) => a + b);
    i += page.length;
    out.addAll([
      ...ascii.encode('OggS'), 0, i == sizes.length ? 4 : 0, //
      ..._le32(i == sizes.length ? samples : 0), ..._le32(0), ...List.filled(12, 0),
      page.length, ...page, ...data.sublist(at, at + n),
    ]);
    at += n;
  }
  return out;
}

List<int> _box(String type, List<int> body) => [
  ..._be32(body.length + 8),
  ...latin1.encode(type),
  ...body,
];

List<int> _mp4({bool phone = false}) {
  List<int> item(String name, List<int> value) =>
      _box(name, _box('data', [..._be32(1), ..._be32(0), ...value]));
  final list = _box('ilst', [
    ...item('©nam', utf8.encode(_title)),
    ...item('©ART', utf8.encode(_artist)),
    ...item('trkn', [0]), // too short: left out
    ...item('©alb', utf8.encode(_album)),
    ...item('©lyr', utf8.encode(_lrc)),
    ...item('disk', [0, 0, 0, 2, 0, 2]),
    ...item('covr', _picture),
  ]);
  final handler = _box('hdlr', List.filled(25, 0));
  final meta = _box('meta', [if (!phone) ..._be32(0), ...handler, ...list]);
  return [
    ..._box('ftyp', ascii.encode('M4A ')),
    ..._box('mdat', List.filled(100, 0)),
    ..._box('moov', [
      ..._box('mvhd', [...List.filled(12, 0), ..._be32(1000), ..._be32(2000), ...List.filled(80, 0)]),
      ..._box('udta', meta),
    ]),
  ];
}

List<String> checkFileTags() {
  final errors = <String>[];
  final dir = Directory.systemTemp.createTempSync('danon_tags_');
  final file = File('${dir.path}${Platform.pathSeparator}a');
  void check(String name, List<int> bytes, bool Function(FileTags t) ok) {
    file.writeAsBytesSync(bytes);
    final t = readFileTags(file);
    if (t == null || !ok(t)) {
      errors.add(
        '$name: ${t?.title} | ${t?.artist} | ${t?.album} | ${t?.albumArtist} | ${t?.duration} | '
        'year ${t?.year} disc ${t?.disc} number ${t?.number} | cover ${t?.cover?.length} | ${t?.lyrics}',
      );
    }
  }

  bool right(FileTags t) => t.title == _title && t.artist == _artist && t.album == _album;
  bool lasts(FileTags t, [int ms = 2000]) => ((t.duration?.inMilliseconds ?? 0) - ms).abs() < 30;

  try {
    // Every way to write text, in every version of ID3.
    for (final v in [2, 3, 4]) {
      final ways = <String, List<int> Function(String)>{
        'Western': (s) => [0, ..._western(s)],
        'UTF-8 that says Western': (s) => [0, ...utf8.encode(s)],
        'UTF-16': (s) => [1, ..._utf16(s)],
        'UTF-16 with a zero': (s) => [1, ..._utf16(s), 0, 0],
        'big-endian UTF-16': (s) => [1, ..._utf16(s, big: true)],
        'UTF-16BE': (s) => [2, ..._utf16(s, big: true, mark: false), 0, 0],
        'UTF-8': (s) => [3, ...utf8.encode(s), 0],
      };
      for (final w in ways.entries) {
        check('ID3v2.$v ${w.key}', [..._id3(v, _texts(v, w.value)), ...mp3Sound], (t) => right(t) && lasts(t));
      }
    }

    // One odd frame does not cost the others.
    List<int> plain(String s) => [3, ...utf8.encode(s)];
    for (final (id, body) in [
      ('TCOM', <int>[]),
      ('TXXX', [0]),
      ('TXXX', [0, 65, 66]),
      ('USLT', [0, 101, 110, 103]),
      ('USLT', [1, 101, 110, 103, 0xff, 0xfe, 65]),
      ('APIC', [0]),
      ('APIC', [0, 65, 66]),
      ('TRCK', plain('A1')),
      ('TPOS', plain('')),
      ('TYER', plain('soon')),
    ]) {
      check('odd $id ${body.length}', [..._id3(3, _texts(3, plain, _frame(3, id, body))), ...mp3Sound], right);
    }
    check(
      'sizes of a v2.4 tag written as in v2.3',
      [
        ..._id3(4, [
          ..._frame(4, 'TIT2', plain(_title)),
          ...ascii.encode('TENC'), ..._be32(300), 0, 0, 3, ...List.filled(299, 97), //
          ..._frame(4, 'TPE1', plain(_artist)),
          ..._frame(4, 'TALB', plain(_album)),
        ]),
        ...mp3Sound,
      ],
      right,
    );
    check(
      'extended header',
      [..._id3(3, [..._be32(6), 0, 0, 0, 0, 0, 0, ..._texts(3, plain)], flags: 0x40), ...mp3Sound],
      right,
    );
    check(
      'several artists, numbers, year, pictures and lyrics',
      [
        ..._id3(4, [
          ..._frame(4, 'TPE1', [3, ...utf8.encode('One\x00Two')]),
          ..._frame(4, 'TPE2', plain('Both')),
          ..._frame(4, 'TRCK', plain('03/12')),
          ..._frame(4, 'TPOS', plain('2')),
          ..._frame(4, 'TDRC', plain('2020-05-01')),
          ..._frame(4, 'APIC', [0, ...ascii.encode('image/png'), 0, 4, 0, ...List.filled(40, 1)]),
          ..._frame(4, 'APIC', [1, ...ascii.encode('image/jpeg'), 0, 3, ..._utf16('x'), 0, 0, ..._picture]),
          ..._frame(4, 'TXXX', [1, ..._utf16('USLT'), 0, 0, ..._utf16(_lrc)]),
        ]),
        ...mp3Sound,
      ],
      (t) =>
          t.artist == 'One;Two' &&
          t.albumArtist == 'Both' &&
          (t.number, t.disc, t.year) == (3, 2, 2020) &&
          t.cover?.length == _picture.length &&
          t.lyrics == _lrc,
    );
    check(
      'lyrics and cover of an old iTunes',
      [
        ..._id3(2, [
          ..._frame(2, 'ULT', [0, ...ascii.encode('eng'), 0, ..._western(_lrc)]),
          ..._frame(2, 'PIC', [0, ...ascii.encode('JPG'), 3, 0, ..._picture]),
        ]),
        ...mp3Sound,
      ],
      (t) => t.lyrics == _lrc && t.cover?.length == _picture.length,
    );

    // FLAC: each of these made the library give up.
    final texts = ['TITLE=$_title', 'artist=$_artist', 'ALBUM=$_album'].map(utf8.encode).toList();
    for (final odd in [
      'TRACKNUMBER=', 'TRACKNUMBER=A1', 'TRACKTOTAL=', 'DISCNUMBER=CD1', 'DISCTOTAL=x', //
      'no equals sign', '', '=', 'METADATA_BLOCK_PICTURE=abc',
    ]) {
      check('FLAC with "$odd"', flacBytes([utf8.encode(odd), ...texts]), (t) => right(t) && lasts(t));
    }
    check('FLAC, Western text', flacBytes([_western('TITLE=$_title'), ...texts.skip(1)]), right);
    check(
      'FLAC after an ID3 tag',
      flacBytes(texts, before: _id3(3, _frame(3, 'TIT2', plain('Other')))),
      (t) => right(t) && lasts(t),
    );
    check(
      'FLAC cover',
      flacBytes(texts, picture: _flacPicture(_picture)),
      (t) => right(t) && t.cover?.length == _picture.length,
    );
    check(
      'FLAC cover cut short',
      flacBytes(texts, picture: _flacPicture(_picture, announced: 5000)),
      right,
    );

    // Ogg: the cover makes the comments go over several pages.
    final big = [..._picture, ...List.filled(90000, 9)];
    final comments = vorbisComments([
      utf8.encode('TRACKNUMBER='),
      utf8.encode('METADATA_BLOCK_PICTURE=${base64.encode(_flacPicture(big))}'),
      ...texts,
      utf8.encode('UNSYNCEDLYRICS=$_lrc'),
    ]);
    bool whole(FileTags t) =>
        right(t) && lasts(t) && t.cover?.length == big.length && t.lyrics == _lrc;
    check(
      'Opus',
      _ogg([
        [...ascii.encode('OpusHead'), 1, 2, 0x38, 1, ..._le32(44100), 0, 0, 0],
        [...ascii.encode('OpusTags'), ...comments],
        List.filled(300, 1),
      ], 96312),
      whole,
    );
    check(
      'Vorbis',
      _ogg([
        [1, ...ascii.encode('vorbis'), 0, 0, 0, 0, 2, ..._le32(44100), ...List.filled(14, 0)],
        [3, ...ascii.encode('vorbis'), ...comments],
        List.filled(300, 1),
      ], 88200),
      whole,
    );

    for (final phone in [false, true]) {
      check(
        'MP4${phone ? ' of a phone' : ''}',
        _mp4(phone: phone),
        (t) =>
            right(t) && lasts(t) && t.disc == 2 && t.lyrics == _lrc && t.cover?.length == _picture.length,
      );
    }

    // Whatever is in the file, and wherever it stops, nothing is thrown.
    final samples = [
      [..._id3(4, _texts(4, plain)), ...mp3Sound.take(900)],
      flacBytes(texts, picture: _flacPicture(_picture)),
      _ogg([
        [...ascii.encode('OpusHead'), 1, 2, 0x38, 1, ..._le32(44100), 0, 0, 0],
        [...ascii.encode('OpusTags'), ...vorbisComments(texts)],
      ], 96312),
      _mp4(),
    ];
    var seed = 12345;
    int random(int n) => (seed = seed * 1103515245 + 12345 & 0x7fffffff) % n;
    for (final s in samples) {
      for (var i = 0; i < 400; i++) {
        final bytes = Uint8List.fromList(i.isEven ? s.sublist(0, random(s.length)) : s);
        if (i.isOdd) {
          for (var k = 0; k < 8; k++) {
            bytes[random(i % 4 == 1 ? 120 : s.length)] = random(256);
          }
        }
        file.writeAsBytesSync(bytes);
        try {
          readFileTags(file);
        } catch (e) {
          errors.add('damaged file: $e');
          break;
        }
      }
    }

    // The tag library (third_party/audio_metadata_reader/DANON.md) allocated the sizes it read
    // before reading: a small MP3 whose title says 2 GB took 2 GB.
    final peak = ProcessInfo.maxRss;
    final watch = Stopwatch()..start();
    file.writeAsBytesSync([
      ...ascii.encode('ID3'), 3, 0, 0, ..._safe(40), //
      ...ascii.encode('TIT2'), 0x7f, 0xff, 0xff, 0xf0, 0, 0, 0, 65, ...List.filled(29, 0),
      ...mp3Sound,
    ]);
    try {
      // The frame is left out (or the file refused), and what came before it is kept.
      if (tags.readMetadata(file, getImage: true).title != null) errors.add('huge frame: read');
    } on tags.MetadataParserException {
      // Refused: the own reader takes the file.
    } catch (e) {
      errors.add('huge frame: $e');
    }
    if (ProcessInfo.maxRss - peak > 200 << 20 || watch.elapsedMilliseconds > 1000) {
      errors.add('huge frame: ${(ProcessInfo.maxRss - peak) >> 20} MB, ${watch.elapsedMilliseconds} ms');
    }
    if (readFileTags(file) == null) errors.add('huge frame: own reader');

    if (westernText(latin1.encode('« Été »')) != '« Été »') errors.add('Western text');
    if (westernText([...utf8.encode('« Été »'), 0xc3]) != '« Été »�') errors.add('UTF-8 cut short');
    if (!looksWestern(latin1.encode('Ça a été créé là'))) errors.add('French is Western');
    if (looksWestern([0x5b, 0x5d, 0xcd, 0xed, 0xb7, 0xe7])) errors.add('GBK is not Western');
    for (final (text, odd) in [
      ('Été', false), ('晚风', false), ('Ã‰tÃ©', true), ('\u0092', true), ('䄀戀', true), //
    ]) {
      if (looksMisread(text) != odd) errors.add('looksMisread $text');
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
  return errors;
}
