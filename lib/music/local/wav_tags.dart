// FORK CHANGE (Danon): the tags and the length of a WAV file where the tag library
// (audio_metadata_reader) gets them wrong. It reads the text of LIST/INFO as Latin-1
// although tools write UTF-8, so titles come out garbled; and it gives up on a "data"
// chunk announced larger than the file, as in WAVs written to a pipe (length 0:00).
// Pure Dart.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class WavTags {
  const WavTags({this.title, this.artist, this.album, this.duration, this.hasId3 = false});

  /// From LIST/INFO; null when absent or empty.
  final String? title, artist, album;
  final Duration? duration;

  /// The file also has an ID3 tag. The library reads that one properly and it comes
  /// first, as before.
  final bool hasId3;
}

/// Largest LIST chunk read for its text.
const _maxList = 1 << 20;

/// The headers of the WAV at [file]; null when it is not a readable RIFF / RF64 WAVE.
WavTags? readWavTags(File file) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final length = raf.lengthSync();
    final head = raf.readSync(12);
    if (head.length < 12) return null;
    final riff = String.fromCharCodes(head, 0, 4);
    if ((riff != 'RIFF' && riff != 'RF64') || String.fromCharCodes(head, 8, 12) != 'WAVE') {
      return null;
    }
    int? byteRate, dataBytes, longData;
    String? title, artist, album;
    var hasId3 = false;
    var at = 12;
    for (var chunks = 0; chunks < 1000 && at + 8 <= length; chunks++) {
      raf.setPositionSync(at);
      final h = raf.readSync(8);
      if (h.length < 8) break;
      final id = String.fromCharCodes(h, 0, 4);
      final size = ByteData.sublistView(h).getUint32(4, Endian.little);
      final start = at + 8;
      final left = length - start;
      if (id == 'data') {
        final announced = riff == 'RF64' && size == 0xFFFFFFFF ? longData ?? size : size;
        // Written to a pipe (0 or all ones), or cut short: the audio is what is there.
        if (announced == 0 || announced == 0xFFFFFFFF || announced > left) {
          dataBytes = left;
          break;
        }
        dataBytes = announced;
        at = start + announced + (announced & 1);
        continue;
      }
      if (size > left) break;
      if (id == 'ds64' && size >= 16) {
        longData = ByteData.sublistView(raf.readSync(16)).getUint64(8, Endian.little);
      } else if (id == 'fmt ' && size >= 12) {
        byteRate = ByteData.sublistView(raf.readSync(12)).getUint32(8, Endian.little);
      } else if (id == 'LIST' && size >= 4 && size <= _maxList) {
        final list = raf.readSync(size);
        if (list.length == size && String.fromCharCodes(list, 0, 4) == 'INFO') {
          final view = ByteData.sublistView(list);
          var q = 4;
          while (q + 8 <= list.length) {
            final field = String.fromCharCodes(list, q, q + 4);
            final n = view.getUint32(q + 4, Endian.little);
            if (n > list.length - q - 8) break;
            final value = Uint8List.sublistView(list, q + 8, q + 8 + n);
            if (field == 'INAM') title = wavText(value);
            if (field == 'IART') artist = wavText(value);
            if (field == 'IPRD') album = wavText(value);
            q += 8 + n + (n & 1);
          }
        }
      } else if (id == 'ID3 ' || id == 'id3 ') {
        hasId3 = true;
      }
      at = start + size + (size & 1);
    }
    return WavTags(
      title: title,
      artist: artist,
      album: album,
      hasId3: hasId3,
      duration: byteRate != null && byteRate > 0 && dataBytes != null
          ? Duration(microseconds: (dataBytes * 1000000 / byteRate).round())
          : null,
    );
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
}

/// The text of an INFO field, up to its first zero: UTF-8 when it is valid UTF-8, else
/// Latin-1. Null when empty.
String? wavText(Uint8List raw) {
  final zero = raw.indexOf(0);
  final bytes = zero < 0 ? raw : Uint8List.sublistView(raw, 0, zero);
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = latin1.decode(bytes);
  }
  text = text.trim();
  return text.isEmpty ? null : text;
}

/// A lead byte of UTF-8 followed by a continuation byte, each shown as a character of
/// its own: what UTF-8 read as Latin-1 looks like.
final _garbled = RegExp('[Â-ô][\u0080-¿]');

bool looksGarbled(String text) => _garbled.hasMatch(text);

/// The title (NAME) and artist (AUTH) of the AIFF at [file], which the library reads as
/// Latin-1 too; null when it is not a readable AIFF.
WavTags? readAiffTags(File file) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final length = raf.lengthSync();
    final head = raf.readSync(12);
    if (head.length < 12 || String.fromCharCodes(head, 0, 4) != 'FORM') return null;
    final form = String.fromCharCodes(head, 8, 12);
    if (form != 'AIFF' && form != 'AIFC') return null;
    String? title, artist;
    var hasId3 = false;
    var at = 12;
    for (var chunks = 0; chunks < 1000 && at + 8 <= length; chunks++) {
      raf.setPositionSync(at);
      final h = raf.readSync(8);
      if (h.length < 8) break;
      final id = String.fromCharCodes(h, 0, 4);
      final size = ByteData.sublistView(h).getUint32(4);
      if (size > length - at - 8) break;
      if ((id == 'NAME' || id == 'AUTH') && size <= _maxList) {
        final text = wavText(raf.readSync(size));
        if (id == 'NAME') title = text;
        if (id == 'AUTH') artist = text;
      } else if (id == 'ID3 ' || id == 'id3 ') {
        hasId3 = true;
      }
      at += 8 + size + (size & 1);
    }
    return WavTags(title: title, artist: artist, hasId3: hasId3);
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
}
