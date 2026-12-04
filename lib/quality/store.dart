// Danon: audio quality analysis. Pure Dart (no Flutter imports).
//
// Where the results are kept, in `<support dir>/quality/`:
//   index.json      one record per analysed file (headers + measures; the verdict is
//                   recomputed when loading, so improvements reach old analyses)
//   index.json.bak  copy of the index, refreshed at most every 6 hours
//   spectro/<key>.bin  reduced spectrogram and average spectrum of one file
//
// Written so a crash, a full disk or an antivirus cannot lose the data: writes go to a
// temporary file and are renamed over the index; an unreadable index is set aside as
// `index.json.corrupt-<date>` (never overwritten or treated as empty) and the backup is
// used instead.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'analysis.dart';
import 'verdict.dart';

/// Version of the index format.
const int qualityIndexVersion = 1;

/// What happened to a file the last time it was analysed.
enum QualityStatus { done, error }

/// One analysed (or failed) file.
class QualityRecord {
  QualityRecord({
    required this.path,
    required this.size,
    required this.modifiedMs,
    required this.status,
    this.info,
    this.analysis,
    this.error,
    this.decodeError = false,
    required this.analyzedAtMs,
  }) : verdict = (info != null && analysis != null)
           ? judgeTrack(info, analysis)
           : null;

  factory QualityRecord.fromJson(Map<String, Object?> j) {
    final status = j['s'] == 'error' ? QualityStatus.error : QualityStatus.done;
    final info = j['i'] is Map
        ? TrackInfo.fromJson((j['i'] as Map).cast<String, Object?>())
        : null;
    final analysis = j['a'] is Map
        ? QualityAnalysis.fromJson((j['a'] as Map).cast<String, Object?>())
        : null;
    if (status == QualityStatus.done && (info == null || analysis == null)) {
      throw const FormatException('Record without measures');
    }
    return QualityRecord(
      path: j['p'] as String,
      size: (j['z'] as num).toInt(),
      modifiedMs: (j['m'] as num).toInt(),
      status: status,
      info: info,
      analysis: analysis,
      error: j['e'] as String?,
      decodeError: j['k'] == 'decode',
      analyzedAtMs: (j['t'] as num?)?.toInt() ?? 0,
    );
  }

  final String path;

  /// Size and modification time of the file when it was analysed: if they change, the
  /// file is analysed again.
  final int size;
  final int modifiedMs;
  final QualityStatus status;
  final TrackInfo? info;
  final QualityAnalysis? analysis;

  /// Computed from [info] and [analysis]; null for failed files.
  final Verdict? verdict;
  final String? error;

  /// The failure was a decoding failure (not a missing file or a too big one).
  final bool decodeError;
  final int analyzedAtMs;

  Map<String, Object?> toJson() => {
    'p': path,
    'z': size,
    'm': modifiedMs,
    's': status.name,
    if (info != null) 'i': info!.toJson(),
    if (analysis != null) 'a': analysis!.toJson(),
    if (error != null) 'e': error,
    if (decodeError) 'k': 'decode',
    't': analyzedAtMs,
  };
}

/// Reduced spectrogram of one file.
class SpectroData {
  const SpectroData({
    required this.frames,
    required this.rows,
    required this.data,
    required this.avg,
    required this.dbMin,
    required this.dbMax,
    required this.sampleRate,
  });

  /// Time columns and frequency rows of [data] (row-major by column).
  final int frames;
  final int rows;
  final Uint8List data;

  /// Average spectrum in dB, from 0 Hz to Nyquist.
  final Float32List avg;
  final double dbMin;
  final double dbMax;
  final int sampleRate;

  static const _magic = 0x31535144; // 'DQS1' little endian

  Uint8List encode() {
    final packed = ZLibCodec(level: 6).encode(data);
    final head = ByteData(28 + avg.length * 2);
    head.setUint32(0, _magic, Endian.little);
    head.setUint32(4, frames, Endian.little);
    head.setUint32(8, rows, Endian.little);
    head.setUint32(12, avg.length, Endian.little);
    head.setFloat32(16, dbMin, Endian.little);
    head.setFloat32(20, dbMax, Endian.little);
    head.setUint32(24, sampleRate, Endian.little);
    for (var i = 0; i < avg.length; i++) {
      // centi-dB, clamped to the Int16 range
      final v = (avg[i] * 100).round().clamp(-32768, 32767);
      head.setInt16(28 + i * 2, v, Endian.little);
    }
    final out = BytesBuilder(copy: false)
      ..add(head.buffer.asUint8List())
      ..add(packed);
    return out.takeBytes();
  }

  /// Null when [bytes] is not a spectrogram file this version understands.
  static SpectroData? decode(Uint8List bytes) {
    try {
      if (bytes.length < 28) return null;
      final dv = ByteData.sublistView(bytes);
      if (dv.getUint32(0, Endian.little) != _magic) return null;
      final frames = dv.getUint32(4, Endian.little);
      final rows = dv.getUint32(8, Endian.little);
      final n = dv.getUint32(12, Endian.little);
      if (frames == 0 || rows == 0 || frames > 4096 || rows > 4096 || n > 8192) {
        return null;
      }
      final start = 28 + n * 2;
      if (bytes.length < start) return null;
      final avg = Float32List(n);
      for (var i = 0; i < n; i++) {
        avg[i] = dv.getInt16(28 + i * 2, Endian.little) / 100;
      }
      final data = Uint8List.fromList(
        ZLibCodec().decode(Uint8List.sublistView(bytes, start)),
      );
      if (data.length != frames * rows) return null;
      return SpectroData(
        frames: frames,
        rows: rows,
        data: data,
        avg: avg,
        dbMin: dv.getFloat32(16, Endian.little),
        dbMax: dv.getFloat32(20, Endian.little),
        sampleRate: dv.getUint32(24, Endian.little),
      );
    } on Object {
      return null;
    }
  }
}

/// The result of [QualityStore.load].
class LoadedIndex {
  const LoadedIndex(this.records, {this.fromBackup = false, this.setAside});
  final Map<String, QualityRecord> records;

  /// The index was unreadable and the backup was used.
  final bool fromBackup;

  /// Where the unreadable index was moved, if there was one.
  final String? setAside;
}

/// Parses an index file (runs in an isolate: a big library makes a big file).
Map<String, QualityRecord> _parseIndex(String text) {
  final j = jsonDecode(text);
  if (j is! Map || j['version'] != qualityIndexVersion || j['records'] is! List) {
    throw const FormatException('Unknown index format');
  }
  final out = <String, QualityRecord>{};
  for (final r in j['records'] as List) {
    try {
      final rec = QualityRecord.fromJson((r as Map).cast<String, Object?>());
      out[rec.path] = rec;
    } on Object {
      // One damaged record must not cost the others.
    }
  }
  return out;
}

class QualityStore {
  QualityStore(this.dir);

  /// `<support dir>/quality`.
  final String dir;

  /// How often the `.bak` copy is refreshed.
  static const backupEvery = Duration(hours: 6);

  File get _index => File('$dir${Platform.pathSeparator}index.json');
  File get _backup => File('$dir${Platform.pathSeparator}index.json.bak');
  Directory get _spectroDir =>
      Directory('$dir${Platform.pathSeparator}spectro');

  Future<Map<String, QualityRecord>?> _tryRead(File f) async {
    try {
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      return await Isolate.run(() => _parseIndex(text));
    } on Object {
      return null;
    }
  }

  /// Reads the index. A missing file means a first run (empty). A file that cannot be
  /// read is moved aside and the backup is used; it is never ignored silently.
  Future<LoadedIndex> load() async {
    final ok = await _tryRead(_index);
    if (ok != null) return LoadedIndex(ok);
    String? aside;
    if (await _index.exists()) {
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      // Date for people, microseconds so two sets-aside never collide.
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}-'
          '${two(now.hour)}${two(now.minute)}${two(now.second)}-'
          '${now.microsecondsSinceEpoch % 1000000}';
      aside = '${_index.path}.corrupt-$stamp';
      try {
        await _index.rename(aside);
      } on FileSystemException {
        aside = null;
      }
    }
    final bak = await _tryRead(_backup);
    if (bak != null) return LoadedIndex(bak, fromBackup: true, setAside: aside);
    return LoadedIndex(const {}, setAside: aside);
  }

  /// How long results may wait before being written, while a library is being analysed.
  /// The whole index is rewritten each time, so a big library is written less often.
  static Duration saveDelay(int records) => Duration(seconds: 4 + records ~/ 250);

  /// The save under way, if any: two at once would write the same temporary file.
  Future<void> _saving = Future.value();

  /// Writes the whole index, atomically. Saves follow one another.
  Future<void> save(Iterable<QualityRecord> records) {
    final snapshot = List.of(records);
    final previous = _saving;
    return _saving = () async {
      try {
        await previous;
      } on Object {
        // Whoever asked for that save was told.
      }
      await _write(snapshot);
    }();
  }

  Future<void> _write(List<QualityRecord> records) async {
    await Directory(dir).create(recursive: true);
    final text = jsonEncode({
      'version': qualityIndexVersion,
      'records': [for (final r in records) r.toJson()],
    });
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    // Keep a copy of the previous index, at most every [backupEvery].
    try {
      if (await _index.exists()) {
        final stale = !await _backup.exists() ||
            DateTime.now().difference(await _backup.lastModified()) >
                backupEvery;
        if (stale) await _index.copy(_backup.path);
      }
    } on FileSystemException {
      // A locked backup must not stop the save.
    }
    await tmp.rename(_index.path);
  }

  static String keyFor(String path) =>
      sha1.convert(utf8.encode(path)).toString();

  File _spectroFile(String path) => File(
    '${_spectroDir.path}${Platform.pathSeparator}${keyFor(path)}.bin',
  );

  Future<void> saveSpectro(String path, SpectroData data) async {
    await _spectroDir.create(recursive: true);
    final f = _spectroFile(path);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(data.encode(), flush: true);
    await tmp.rename(f.path);
  }

  Future<SpectroData?> loadSpectro(String path) async {
    try {
      final f = _spectroFile(path);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      return SpectroData.decode(bytes);
    } on Object {
      return null;
    }
  }

  /// Gives the spectrogram of [from] to [to] (the file moved: see backup/relink.dart).
  Future<void> moveSpectro(String from, String to) async {
    try {
      final src = _spectroFile(from);
      if (!await src.exists()) return;
      await _spectroDir.create(recursive: true);
      final dst = _spectroFile(to);
      if (await dst.exists()) await dst.delete();
      await src.rename(dst.path);
    } on FileSystemException {
      // The analysis moves anyway; the detail view will just lack its picture.
    }
  }

  Future<void> deleteSpectro(String path) async {
    try {
      final f = _spectroFile(path);
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Nothing to do.
    }
  }

  /// Deletes every spectrogram (when everything is analysed again).
  Future<void> clearSpectrograms() async {
    try {
      if (await _spectroDir.exists()) await _spectroDir.delete(recursive: true);
    } on FileSystemException {
      // Left for next time.
    }
  }
}
