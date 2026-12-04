// Checks of the results store (lib/quality/store.dart): round trips, and above all that
// damaged data is never lost silently. No test framework: returns the list of problems,
// so it runs under `flutter test` and on the plain Dart VM.

import 'dart:io';
import 'dart:typed_data';

import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/store.dart';
import 'package:yesplaymusic/quality/verdict.dart';
import 'package:yesplaymusic/quality/wav.dart';

import 'demo_signals.dart';

QualityAnalysis _sampleAnalysis() {
  final music = synthMusic(1 << 17, 44100, 7);
  final rnd = mulberry32(5);
  final ints = [for (final c in music) quantize(c, 16, rnd)];
  final wav = decodeWav(encodeWavInt(ints, 44100, 16));
  return analyzePcm(wav.channels, wav.sampleRate, declaredBits: 16);
}

Future<List<String>> checkStore() async {
  final errors = <String>[];
  void expect(bool ok, String what) {
    if (!ok) errors.add(what);
  }

  final tmp = Directory.systemTemp.createTempSync('danon_store_');
  try {
    final dir = '${tmp.path}${Platform.pathSeparator}quality';
    final store = QualityStore(dir);
    final analysis = _sampleAnalysis();
    const info = TrackInfo(
      container: 'FLAC',
      codec: 'FLAC',
      lossless: true,
      sampleRate: 44100,
      channels: 2,
      bitDepth: 16,
    );
    final good = QualityRecord(
      path: r'C:\music\a.flac',
      size: 1234,
      modifiedMs: 5678,
      status: QualityStatus.done,
      info: info,
      analysis: analysis,
      analyzedAtMs: 42,
    );
    final bad = QualityRecord(
      path: r'C:\music\b.mp3',
      size: 9,
      modifiedMs: 8,
      status: QualityStatus.error,
      error: 'No audio could be decoded.',
      decodeError: true,
      analyzedAtMs: 43,
    );

    // 1. first run: nothing yet
    var loaded = await store.load();
    expect(loaded.records.isEmpty && !loaded.fromBackup && loaded.setAside == null, 'first run is empty');

    // 2. round trip
    await store.save([good, bad]);
    expect(!File('$dir${Platform.pathSeparator}index.json.tmp').existsSync(), 'no temp file left behind');
    loaded = await store.load();
    expect(loaded.records.length == 2, 'two records come back');
    final g = loaded.records[good.path];
    expect(g != null && g.size == 1234 && g.modifiedMs == 5678, 'size and mtime kept');
    expect(g?.verdict?.key == good.verdict?.key && g?.verdict?.summary == good.verdict?.summary, 'verdict recomputed identically');
    expect(g?.analysis?.peakDb == analysis.peakDb, 'measures kept exactly');
    expect(g?.analysis?.bits.declared == 16, 'bit depth info kept');
    final b = loaded.records[bad.path];
    expect(b != null && b.status == QualityStatus.error && b.error == bad.error && b.decodeError, 'failures kept');

    // 3. a second save creates the backup (the first index)
    await store.save([good, bad]);
    expect(File('$dir${Platform.pathSeparator}index.json.bak').existsSync(), 'backup created');

    // 4. unreadable index: set aside, backup used, nothing lost
    final index = File('$dir${Platform.pathSeparator}index.json');
    index.writeAsStringSync('{"version":1,"records":[ this is damaged');
    loaded = await store.load();
    expect(loaded.fromBackup, 'backup used when the index is damaged');
    expect(loaded.records.length == 2, 'backup restores the records');
    expect(loaded.setAside != null && File(loaded.setAside!).existsSync(), 'damaged index set aside, not deleted');
    expect(File(loaded.setAside!).readAsStringSync().contains('this is damaged'), 'set-aside file keeps the damaged content');

    // 5. both damaged: empty, but the damaged files stay on disk
    await store.save([good]);
    index.writeAsStringSync('garbage 1');
    File('$dir${Platform.pathSeparator}index.json.bak').writeAsStringSync('garbage 2');
    loaded = await store.load();
    expect(loaded.records.isEmpty && !loaded.fromBackup, 'empty when nothing is readable');
    expect(loaded.setAside != null && File(loaded.setAside!).existsSync(), 'second damaged index also set aside');
    final aside = Directory(dir).listSync().where((f) => f.path.contains('.corrupt-')).length;
    expect(aside >= 2, 'both damaged indexes are kept ($aside)');

    // 6. a damaged record does not cost the others
    index.writeAsStringSync(
      '{"version":1,"records":[{"p":"x"},{"p":"C:\\\\y.flac","z":1,"m":2,"s":"error","e":"boom","t":3}]}',
    );
    loaded = await store.load();
    expect(loaded.records.length == 1 && loaded.records.containsKey(r'C:\y.flac'), 'good records survive a bad one');

    // 7. spectrogram round trip
    final data = SpectroData(
      frames: 4,
      rows: 3,
      data: Uint8List.fromList(List.generate(12, (i) => i * 20)),
      avg: Float32List.fromList([-50.25, -60.5, -130, -20]),
      dbMin: -130,
      dbMax: -20,
      sampleRate: 44100,
    );
    await store.saveSpectro(good.path, data);
    final back = await store.loadSpectro(good.path);
    expect(back != null && back.frames == 4 && back.rows == 3 && back.sampleRate == 44100, 'spectrogram header kept');
    expect(back != null && back.data.length == 12 && back.data[7] == 140, 'spectrogram cells kept');
    expect(back != null && (back.avg[0] + 50.25).abs() < 0.01 && (back.avg[2] + 130).abs() < 0.01, 'average spectrum kept');
    expect(await store.loadSpectro(r'C:\nothing.flac') == null, 'missing spectrogram is null');
    // a damaged spectrogram file is null, not an exception
    File('$dir${Platform.pathSeparator}spectro${Platform.pathSeparator}${QualityStore.keyFor(good.path)}.bin')
        .writeAsBytesSync([1, 2, 3, 4, 5]);
    expect(await store.loadSpectro(good.path) == null, 'damaged spectrogram is null');
    await store.clearSpectrograms();
    expect(await store.loadSpectro(good.path) == null, 'spectrograms can be cleared');

    // 8. saves started on top of each other follow one another, and the last one wins
    await Future.wait([
      for (var i = 0; i < 12; i++) store.save(i.isEven ? [good] : [good, bad]),
    ]);
    loaded = await store.load();
    expect(loaded.records.length == 2 && !loaded.fromBackup, 'the last of many saves is the one kept (${loaded.records.length})');

    // 9. a save that fails says so and does not stop the next one
    final blocked = File('${tmp.path}${Platform.pathSeparator}blocked')..writeAsStringSync('a file');
    final other = QualityStore(blocked.path);
    var refused = false;
    final first = other.save([good]).catchError((Object _) {
      refused = true;
    });
    await first;
    blocked.deleteSync();
    await other.save([good]);
    expect(refused && (await other.load()).records.length == 1, 'saving works again after a failure');

    // 10. a big library is written less often, a small one soon
    expect(
      QualityStore.saveDelay(39).inSeconds == 4 && QualityStore.saveDelay(10000).inSeconds == 44,
      'delay before saving',
    );
  } finally {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Left in the temp folder.
    }
  }
  return errors;
}
