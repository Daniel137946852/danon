// FORK CHANGE (Danon): the tags of MP3, AAC, FLAC, Ogg and MP4 files, for those the tag library
// (audio_metadata_reader 1.8.1) cannot read. One odd field makes it give up on the whole file (an
// empty track number in a FLAC: no title, no artist, no cover, 0:00), and it does not know the
// ID3v2.2 tags of old iTunes MP3s nor big-endian UTF-16. Here what is odd is left out and the
// rest is kept. Ported from the tag readers of the author's former app. Pure Dart.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'wav_tags.dart';

class FileTags {
  /// Several artists are separated by ";".
  String? title, artist, album, albumArtist;
  String? lyrics;

  /// 0 when unknown.
  int year = 0, disc = 0, number = 0;
  Duration? duration;
  Uint8List? cover;
}

/// The tags of [file]; null when it cannot be opened.
FileTags? readFileTags(File file, {bool cover = true}) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    return (_Reader(raf, cover)..read()).tags;
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
}

/// Whether [text], from the tag library, looks like text it read the wrong way.
bool looksMisread(String text) =>
    looksGarbled(text) ||
    _oddCharacters.hasMatch(text) ||
    text.codeUnits.any((c) => c != 0 && c & 0xff == 0); // the two bytes of each letter swapped

/// Controls that are letters or quotes in Windows' Western text, and what cannot be decoded.
final _oddCharacters = RegExp('[\u0080-\u009f\ufffd\ufffe]');

/// Whether [file] starts with an ID3 tag.
bool startsWithId3(File file) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    return String.fromCharCodes(raf.readSync(3)) == 'ID3';
  } on FileSystemException {
    return false;
  } finally {
    raf?.closeSync();
  }
}

/// Text that does not say how it was written: UTF-8 when most of its accents are valid UTF-8, else
/// Windows' Western text.
String westernText(List<int> bytes) {
  final text = utf8.decode(bytes, allowMalformed: true);
  var good = 0, bad = 0;
  for (final r in text.runes) {
    if (r == 0xfffd) {
      bad++;
    } else if (r >= 0x80) {
      good++;
    }
  }
  if (good >= bad) return text;
  return String.fromCharCodes([
    for (final b in bytes) b >= 0x80 && b < 0xa0 ? _windows1252[b - 0x80] : b,
  ]);
}

const _windows1252 = [
  0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, //
  0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
  0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
  0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
];

/// Whether [bytes], not UTF-8, are Western text: a few accents among plain letters. Chinese or
/// Japanese text written the old way is nearly nothing but accents.
bool looksWestern(List<int> bytes) {
  var accents = 0, inRow = 0, longest = 0;
  for (final b in bytes) {
    inRow = b >= 0x80 ? inRow + 1 : 0;
    if (b >= 0x80) accents++;
    longest = max(longest, inRow);
  }
  return longest <= 2 && accents * 2 < bytes.length;
}

/// Larger tags are not read.
const _largest = 64 << 20;

class _Reader {
  _Reader(this.raf, this.cover) : length = raf.lengthSync();

  final RandomAccessFile raf;
  final bool cover;
  final int length;
  final tags = FileTags();

  /// The cover is the front one, not just any picture.
  bool _front = false;

  Uint8List _at(int offset, int n) {
    if (offset < 0 || offset >= length || n <= 0) return Uint8List(0);
    raf.setPositionSync(offset);
    return raf.readSync(min(n, length - offset));
  }

  void read() {
    var start = 0;
    for (var i = 0; i < 8; i++) {
      final n = _id3(start);
      if (n == 0) break;
      start += n;
    }
    final head = _at(start, 12);
    if (head.length < 12) return;
    _tolerant(() {
      if (_ascii(head, 0, 4) == 'fLaC') return _flac(start + 4);
      if (_ascii(head, 0, 4) == 'OggS') return _ogg(start);
      if (_ascii(head, 4, 8) == 'ftyp') return _mp4(start);
      _mpeg(start);
    });
  }

  /// What is cut off or makes no sense is left out.
  void _tolerant(void Function() body) {
    try {
      body();
    } on RangeError {
      // Cut off.
    } on FormatException {
      // Not what it says.
    }
  }

  void _picture(int type, Uint8List data) {
    if (!cover || data.length < 32) return;
    if (tags.cover != null && (_front || type != 3)) return;
    tags.cover = data;
    _front = type == 3;
  }

  // ───── ID3v2 ─────

  /// Reads the ID3v2 tag at [at], if there is one. Returns its length, 0 for none.
  int _id3(int at) {
    final h = _at(at, 10);
    if (h.length < 10 || _ascii(h, 0, 3) != 'ID3') return 0;
    final version = h[3], flags = h[5], size = _syncsafe(h, 6);
    final total = 10 + size + (version == 4 && flags & 0x10 != 0 ? 10 : 0);
    if (version < 2 || version > 4 || size > _largest) return total;
    if (version == 2 && flags & 0x40 != 0) return total; // compressed: never used
    _tolerant(() {
      var body = _at(at + 10, size);
      if (flags & 0x80 != 0 && version < 4) body = _synchronised(body);
      var p = 0;
      if (flags & 0x40 != 0) p = version == 4 ? _syncsafe(body, 0) : 4 + _be32(body, 0);
      _frames(body, p, version);
    });
    return total;
  }

  void _frames(Uint8List body, int p, int version) {
    final header = version == 2 ? 6 : 10, name = version == 2 ? 3 : 4;
    while (p + header <= body.length && body[p] != 0) {
      final id = _ascii(body, p, p + name);
      final size = switch (version) {
        2 => body[p + 3] << 16 | body[p + 4] << 8 | body[p + 5],
        3 => _be32(body, p + 4),
        _ => _size24(body, p),
      };
      final flags = version == 2 ? 0 : body[p + 9];
      final start = p + header, end = start + size;
      if (end > body.length) return;
      _tolerant(() {
        var data = Uint8List.sublistView(body, start, end);
        // Compressed or encrypted.
        if (flags & (version == 3 ? 0xc0 : 0x0c) != 0) return;
        if (version == 4 && flags & 1 != 0) data = Uint8List.sublistView(data, 4);
        if (version == 4 && flags & 2 != 0) data = _synchronised(data);
        if (data.length > 1) _frame(_oldNames[id] ?? id, data, version);
      });
      p = end;
    }
  }

  /// The size of a v2.4 frame. Old versions of iTunes wrote it as in v2.3: the size is the one
  /// that leads to another frame.
  int _size24(Uint8List body, int p) {
    final plain = _be32(body, p + 4), safe = _syncsafe(body, p + 4);
    if (plain & 0x80808080 != 0) return plain;
    bool leads(int size) {
      final q = p + 10 + size;
      return q == body.length ||
          q < body.length && body[q] == 0 ||
          q + 4 <= body.length && _frameName.hasMatch(_ascii(body, q, q + 4));
    }

    return plain != safe && !leads(safe) && leads(plain) ? plain : safe;
  }

  static final _frameName = RegExp(r'^[A-Z][A-Z0-9]{3}$');

  /// Names of v2.2 frames.
  static const _oldNames = {
    'TT2': 'TIT2',
    'TP1': 'TPE1',
    'TP2': 'TPE2',
    'TAL': 'TALB',
    'TRK': 'TRCK',
    'TPA': 'TPOS',
    'TYE': 'TYER',
    'TOR': 'TORY',
    'ULT': 'USLT',
    'TXX': 'TXXX',
    'PIC': 'APIC',
  };

  void _frame(String id, Uint8List d, int version) {
    final encoding = d[0];
    List<String> texts([int from = 1]) => [
      for (final t in _decode(encoding, Uint8List.sublistView(d, from)).split('\x00'))
        if (t.trim().isNotEmpty) t.trim(),
    ];
    String? first() => texts().firstOrNull;
    switch (id) {
      case 'TIT2':
        tags.title ??= first();
      case 'TPE1':
        final all = texts();
        if (all.isNotEmpty) tags.artist ??= all.join(';');
      case 'TPE2':
        tags.albumArtist ??= first();
      case 'TALB':
        tags.album ??= first();
      case 'TDOR' || 'TORY': // as the library does, when the album first came out
        tags.year = _year(first()) ?? tags.year;
      case 'TDRC' || 'TYER':
        if (tags.year == 0) tags.year = _year(first()) ?? 0;
      case 'TRCK':
        tags.number = _number(first());
      case 'TPOS':
        tags.disc = _number(first());
      case 'USLT':
        _lyrics(encoding, _afterZero(encoding, d, 4)); // after the language and a description
      case 'TXXX':
        if (_aboutLyrics.hasMatch(first() ?? '')) _lyrics(encoding, _afterZero(encoding, d, 1));
      case 'APIC':
        // v2.2 has a format of three letters instead of a MIME type that ends with a zero.
        final type = version == 2 ? 4 : d.indexOf(0, 1) + 1;
        _picture(d[type], _afterZero(encoding, d, type + 1));
    }
  }

  static final _aboutLyrics = RegExp(r'^((un)?sync(ed)? ?)?lyrics$|^uslt$', caseSensitive: false);

  /// What follows the text at [p] and its zero.
  static Uint8List _afterZero(int encoding, Uint8List d, int p) {
    final wide = encoding == 1 || encoding == 2;
    while (d[p] != 0 || wide && d[p + 1] != 0) {
      p += wide ? 2 : 1;
    }
    return Uint8List.sublistView(d, p + (wide ? 2 : 1));
  }

  void _lyrics(int encoding, Uint8List text) {
    final t = _decode(encoding, text).replaceAll('\x00', '').trim();
    if (t.isNotEmpty) tags.lyrics ??= t;
  }

  static String _decode(int encoding, Uint8List b) {
    if (encoding == 3) return utf8.decode(b, allowMalformed: true);
    if (encoding != 1 && encoding != 2) return westernText(b);
    var endian = encoding == 2 ? Endian.big : Endian.little;
    final units = <int>[];
    final view = ByteData.sublistView(b);
    for (var i = 0; i + 1 < b.length; i += 2) {
      final unit = view.getUint16(i, endian);
      if (unit == 0xfffe) endian = endian == Endian.big ? Endian.little : Endian.big;
      if (unit != 0xfffe && unit != 0xfeff) units.add(unit);
    }
    return String.fromCharCodes(units);
  }

  // ───── FLAC and Ogg ─────

  void _flac(int at) {
    for (var last = false; !last && at + 4 <= length;) {
      final h = _at(at, 4);
      last = h[0] & 0x80 != 0;
      final size = h[1] << 16 | h[2] << 8 | h[3];
      at += 4;
      _tolerant(() {
        switch (h[0] & 0x7f) {
          case 0:
            final d = _at(at, size);
            final rate = d[10] << 12 | d[11] << 4 | d[12] >> 4;
            final samples = (d[13] & 15) << 32 | _be32(d, 14);
            if (rate > 0 && samples > 0) {
              tags.duration = Duration(microseconds: samples * 1000000 ~/ rate);
            }
          case 4:
            _comments(_at(at, size), 0);
          case 6 when cover:
            _flacPicture(_at(at, size));
        }
      });
      at += size;
    }
  }

  void _flacPicture(Uint8List d) {
    var p = 8 + _be32(d, 4); // after the type and the MIME type
    p += 4 + _be32(d, p) + 16; // after the description and the dimensions
    final size = min(_be32(d, p), d.length - p - 4);
    _picture(_be32(d, 0), Uint8List.sublistView(d, p + 4, p + 4 + size));
  }

  /// Vorbis comments: those of a FLAC come before its ID3 tag.
  void _comments(Uint8List b, int p) {
    final found = <String, List<String>>{};
    p += 4 + _le32(b, p);
    final count = _le32(b, p);
    p += 4;
    for (var i = 0; i < count && p + 4 <= b.length; i++) {
      final end = p + 4 + _le32(b, p);
      if (end > b.length) break;
      final comment = Uint8List.sublistView(b, p + 4, end);
      p = end;
      final equals = comment.indexOf(0x3d);
      if (equals < 1) continue;
      final name = _ascii(comment, 0, equals).toUpperCase();
      final value = Uint8List.sublistView(comment, equals + 1);
      if (name == 'METADATA_BLOCK_PICTURE') {
        _tolerant(() => _flacPicture(base64.decode(base64.normalize(_ascii(value, 0, value.length)))));
      } else if (westernText(value).trim() case final text when text.isNotEmpty) {
        (found[name] ??= []).add(text);
      }
    }
    String? first(List<String> names) => [for (final n in names) ...?found[n]].firstOrNull;
    tags
      ..title = first(['TITLE']) ?? tags.title
      ..artist = found['ARTIST']?.join(';') ?? tags.artist
      ..album = first(['ALBUM']) ?? tags.album
      ..albumArtist = first(['ALBUMARTIST', 'ALBUM_ARTIST', 'ALBUM ARTIST']) ?? tags.albumArtist
      ..year = _year(first(['DATE', 'YEAR'])) ?? tags.year
      ..number = _number(first(['TRACKNUMBER']))
      ..disc = _number(first(['DISCNUMBER']))
      ..lyrics = first(['SYNCEDLYRICS', 'LYRICS', 'UNSYNCEDLYRICS']) ?? tags.lyrics;
  }

  void _ogg(int start) {
    // The first packet says what the sound is, the second has the comments, over many pages
    // when there is a cover.
    final packets = <Uint8List>[];
    var packet = BytesBuilder(copy: false);
    for (var at = start; packets.length < 2;) {
      final h = _at(at, 27);
      if (h.length < 27 || _ascii(h, 0, 4) != 'OggS' || at - start > _largest) return;
      final sizes = _at(at + 27, h[26]);
      at += 27 + sizes.length;
      for (final size in sizes) {
        packet.add(_at(at, size));
        at += size;
        if (size == 255 || packets.length == 2) continue;
        packets.add(packet.takeBytes());
      }
    }
    final [kind, comments] = packets;
    final opus = _ascii(kind, 0, 8) == 'OpusHead';
    if (!opus && _ascii(kind, 1, 7) != 'vorbis') return;
    _tolerant(() => _comments(comments, opus ? 8 : 7));
    final rate = opus ? 48000 : _le32(kind, 12), skipped = opus ? kind[10] | kind[11] << 8 : 0;
    final end = _at(max(start, length - 65536), 65536);
    for (var i = end.length - 27; i >= 0 && rate > 0; i--) {
      if (end[i] != 0x4f || _ascii(end, i, i + 4) != 'OggS') continue;
      final samples = ByteData.sublistView(end).getInt64(i + 6, Endian.little) - skipped;
      if (samples <= 0) continue;
      tags.duration = Duration(microseconds: samples * 1000000 ~/ rate);
      return;
    }
  }

  // ───── MP4 ─────

  void _mp4(int at) {
    while (at + 8 <= length) {
      final h = _at(at, 16);
      var size = _be32(h, 0), header = 8;
      if (size == 1 && h.length == 16) {
        size = ByteData.sublistView(h).getInt64(8);
        header = 16;
      }
      if (size == 0) size = length - at;
      if (size < header) return;
      if (_ascii(h, 4, 8) == 'moov') {
        if (size <= _largest) _moov(_at(at + header, size - header));
        return;
      }
      at += size;
    }
  }

  static Iterable<(String, int, int)> _boxes(Uint8List b, int from, int to) sync* {
    for (var p = from; p + 8 <= to;) {
      final size = _be32(b, p);
      final end = size == 0 ? to : min(to, p + size);
      if (size != 0 && size < 8) return;
      yield (_ascii(b, p + 4, p + 8), p + 8, end);
      p = end;
    }
  }

  void _moov(Uint8List b) {
    void boxes(int from, int to) {
      for (final (type, start, end) in _boxes(b, from, to)) {
        _tolerant(() {
          switch (type) {
            case 'mvhd':
              final long = b[start] == 1;
              final scale = _be32(b, start + (long ? 20 : 12));
              final time = long
                  ? ByteData.sublistView(b).getInt64(start + 24)
                  : _be32(b, start + 16);
              if (scale > 0) tags.duration = Duration(microseconds: time * 1000000 ~/ scale);
            case 'udta':
              boxes(start, end);
            case 'meta':
              // Four bytes come first, except in some files made by phones.
              boxes(_ascii(b, start + 4, start + 8) == 'hdlr' ? start : start + 4, end);
            case 'ilst':
              for (final (name, from, to) in _boxes(b, start, end)) {
                _tolerant(() => _item(b, name, from, to));
              }
          }
        });
      }
    }

    boxes(0, b.length);
  }

  void _item(Uint8List b, String name, int from, int to) {
    for (final (type, start, end) in _boxes(b, from, to)) {
      if (type != 'data') continue;
      final value = Uint8List.sublistView(b, start + 8, end);
      String? text() => westernText(value).trim() == '' ? null : westernText(value).trim();
      switch (name) {
        case '\u00a9nam':
          tags.title ??= text();
        case '\u00a9ART':
          if (text() case final name?) tags.artist = [?tags.artist, name].join(';');
        case '\u00a9alb':
          tags.album ??= text();
        case 'aART':
          tags.albumArtist ??= text();
        case '\u00a9day':
          tags.year = _year(text()) ?? 0;
        case '\u00a9lyr':
          tags.lyrics ??= text();
        case 'trkn':
          tags.number = value[2] << 8 | value[3];
        case 'disk':
          tags.disc = value[2] << 8 | value[3];
        case 'covr':
          _picture(3, value);
      }
    }
  }

  // ───── MPEG audio: only its length ─────

  void _mpeg(int start) {
    final b = _at(start, 256 * 1024);
    for (var i = 0; i + 54 <= b.length; i++) {
      final h = _mpegFrame(b, i);
      if (h == null) continue;
      final next = i + h.length;
      if (next + 4 <= b.length && _mpegFrame(b, next)?.rate != h.rate) continue;
      int? frames;
      final info = i + 4 + h.side;
      if (const ['Xing', 'Info'].contains(_ascii(b, info, info + 4))) {
        if (b[info + 7] & 1 != 0) frames = _be32(b, info + 8);
      } else if (_ascii(b, i + 36, i + 40) == 'VBRI') {
        frames = _be32(b, i + 50);
      }
      tags.duration = frames != null && frames > 0
          ? Duration(microseconds: frames * h.samples * 1000000 ~/ h.rate)
          : Duration(microseconds: (length - start - i) * 8000 ~/ h.kilobits);
      return;
    }
  }

  static ({int rate, int kilobits, int samples, int length, int side})? _mpegFrame(
    Uint8List b,
    int i,
  ) {
    if (b[i] != 0xff || b[i + 1] & 0xe0 != 0xe0) return null;
    // 3 = MPEG-1, 2 = MPEG-2, 0 = MPEG-2.5; only Layer III.
    final version = b[i + 1] >> 3 & 3, layer = b[i + 1] >> 1 & 3;
    final bits = b[i + 2] >> 4, speed = b[i + 2] >> 2 & 3;
    if (version == 1 || layer != 1 || bits == 0 || bits == 15 || speed == 3) return null;
    final first = version == 3, mono = b[i + 3] >> 6 == 3;
    final rate = const [44100, 48000, 32000][speed] >> (first ? 0 : (version == 2 ? 1 : 2));
    final kilobits = (first
        ? const [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        : const [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])[bits];
    final samples = first ? 1152 : 576;
    return (
      rate: rate,
      kilobits: kilobits,
      samples: samples,
      length: samples * 125 * kilobits ~/ rate + (b[i + 2] >> 1 & 1),
      side: first ? (mono ? 17 : 32) : (mono ? 9 : 17),
    );
  }

  // ───── Bytes ─────

  static String _ascii(Uint8List b, int from, int to) => String.fromCharCodes(b, from, to);

  static int _be32(Uint8List b, int p) => ByteData.sublistView(b).getUint32(p);

  static int _le32(Uint8List b, int p) => ByteData.sublistView(b).getUint32(p, Endian.little);

  static int _syncsafe(Uint8List b, int p) =>
      (b[p] & 127) << 21 | (b[p + 1] & 127) << 14 | (b[p + 2] & 127) << 7 | b[p + 3] & 127;

  /// Without the zeros put after each 0xff so that players do not take tags for sound.
  static Uint8List _synchronised(Uint8List b) {
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < b.length; i++) {
      out.addByte(b[i]);
      if (b[i] == 0xff && i + 1 < b.length && b[i + 1] == 0) i++;
    }
    return out.takeBytes();
  }

  static int? _year(String? text) =>
      text == null ? null : int.tryParse(RegExp(r'\d{4}').stringMatch(text) ?? '');

  /// "3", "03/12", "3 of 12"; 0 for what is not a number.
  static int _number(String? text) =>
      int.tryParse(RegExp(r'^\d{1,6}').stringMatch(text?.trim() ?? '') ?? '') ?? 0;
}
