// Checks of Danon's own words (lib/l10n/danon.dart). No test framework: each function returns
// the list of problems, so they run under `flutter test` (danon_l10n_test.dart) and on the
// plain Dart VM (tool/l10n_check.dart).

import 'dart:io';
import 'dart:typed_data';

import 'package:yesplaymusic/l10n/danon.dart';
import 'package:yesplaymusic/l10n/danon_fr.dart';
import 'package:yesplaymusic/quality/analysis.dart';
import 'package:yesplaymusic/quality/verdict.dart';

final _hole = RegExp(r'\{\d\}');

Set<String> _holes(String s) => {for (final m in _hole.allMatches(s)) m[0]!};

/// Reads a Dart expression from [at] and returns its string literals, adjacent ones joined.
/// Each `$x` or `${...}` becomes `{0}`, `{1}`... It stops at the first `,`, `;` or closing
/// bracket that is not inside the expression. Returns where it stopped too.
(List<String>, int) _literals(String s, int at) {
  final out = <String>[];
  StringBuffer? text;
  var holes = 0;
  var depth = 0;
  var i = at;
  void end() {
    if (text != null) out.add('$text');
    text = null;
    holes = 0;
  }

  while (i < s.length) {
    final c = s[i];
    if (c == '/' && s.startsWith('//', i)) {
      i = s.indexOf('\n', i);
    } else if (c == "'" || c == '"') {
      final buf = text ??= StringBuffer();
      for (i++; s[i] != c; i++) {
        if (s[i] == r'\') {
          i++;
          buf.write(s[i] == 'n' ? '\n' : s[i]);
        } else if (s[i] == r'$') {
          buf.write('{${holes++}}');
          if (s[i + 1] == '{') {
            var open = 0;
            do {
              i++;
              if (s[i] == '{') open++;
              if (s[i] == '}') open--;
            } while (open > 0);
          } else {
            i += RegExp(r'\w+').matchAsPrefix(s, i + 1)![0]!.length;
          }
        } else {
          buf.write(s[i]);
        }
      }
      i++;
    } else if (' \n\r\t'.contains(c)) {
      i++;
    } else {
      end();
      if ('([{'.contains(c)) depth++;
      if (')]}'.contains(c)) depth--;
      if (depth < 0 || (depth == 0 && ',;'.contains(c))) return (out, i);
      i++;
    }
  }
  return (out, i);
}

/// The texts of [source] in the argument number [arg] (from 0) after each [head].
Iterable<String> _after(String source, RegExp head, {List<int> arg = const [0]}) sync* {
  for (final m in head.allMatches(source)) {
    var at = m.end;
    for (var n = 0; n <= arg.last; n++) {
      final (texts, end) = _literals(source, at);
      if (arg.contains(n)) yield* texts;
      at = end + 1;
    }
  }
}

/// Every text of the code has its French, and no French is left over.
List<String> checkEveryText([String lib = 'lib']) {
  final errors = <String>[];
  final ui = <String>{};
  final messages = <String>{};
  for (final f in Directory(lib).listSync(recursive: true).whereType<File>()) {
    final path = f.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart') || path.contains('/l10n/')) continue;
    final s = f.readAsStringSync();
    ui
      ..addAll(_after(s, RegExp(r'\btr\(')))
      ..addAll(_after(s, RegExp(r'\btrN\('), arg: [1, 2]))
      ..addAll(_after(s, RegExp(r'\btrIn\('), arg: [1]))
      ..addAll(_after(s, RegExp(r'\bBackupStep\(')));
    messages.addAll(
      _after(
        s,
        RegExp(
          r'\b(?:BackupException|UpdateException|ListsException|AnalysisException'
          r'|UnrecognizedFormat|DecodeException|_fail)\(',
        ),
      ),
    );
    if (path.endsWith('/backup/restore.dart')) {
      messages.addAll(_after(s, RegExp(r'return failed\(')));
    }
    if (path.endsWith('/quality/service.dart')) {
      messages
        ..addAll(_after(s, RegExp(r'\bissue = ')))
        ..addAll(_after(s, RegExp(r'_failure\('), arg: [2]));
    }
    if (path.endsWith('/update/service.dart')) {
      messages.addAll(_after(s, RegExp(r'return (?=.\w+ing from|.This copy|.Danon cannot)')));
    }
  }
  if (ui.length < 150 || messages.length < 60) {
    errors.add('the code is not read as expected (${ui.length} texts, ${messages.length} messages)');
  }
  for (final text in ui) {
    if (!frenchUi.containsKey(text)) errors.add('no French for the text: $text');
  }
  uiLanguage = 'fr';
  for (final text in messages) {
    final said = text.replaceAllMapped(_hole, (m) => 'x${m[0]![1]}');
    final french = trMessage(said);
    if (french == said) errors.add('no French for the message: $text');
    for (final m in _hole.allMatches(text)) {
      if (!french.contains('x${m[0]![1]}')) errors.add('"${m[0]}" is lost in French: $text');
    }
  }
  uiLanguage = 'en';

  // Named in data (the verdicts, the release notes), not written in a call.
  final named = {
    ..._verdictTexts().$1,
    for (final m in RegExp(
      '"label": "([^"]+)"',
    ).allMatches(File('assets/changelog.json').readAsStringSync()))
      m[1]!,
    'New',
    'Changed',
    'Fixed',
    'Action required',
  };
  for (final text in named) {
    if (!frenchUi.containsKey(text) && !RegExp(r'^\w+ \d+( kb/s)?$').hasMatch(text)) {
      errors.add('no French for the name: $text');
    }
  }
  for (final key in frenchUi.keys) {
    if (!ui.contains(key) && !named.contains(key)) errors.add('French for nothing: $key');
  }
  for (final MapEntry(:key, :value) in {...frenchUi, ...frenchMessages}.entries) {
    if (value.trim() != value || value.isEmpty) errors.add('stray spaces in the French of: $key');
    if (!_holes(key).containsAll(_holes(value))) errors.add('the French asks for more than: $key');
  }
  for (final MapEntry(:key, :value) in frenchUi.entries) {
    if (_holes(key).length != _holes(value).length) errors.add('the French drops a part of: $key');
  }
  return errors;
}

/// The names and the sentences of the verdicts on every kind of file.
(Set<String>, Set<String>) _verdictTexts() {
  final names = <String>{};
  final texts = <String>{speedEditNote(_lossyOrigin, 'Song (slowed)')!};
  for (final (container, codec, lossless) in const [
    ('FLAC', 'FLAC', true),
    ('MP3', 'MPEG-1 Layer III', false),
    ('OPUS', 'Opus', false),
  ]) {
    for (final sampleRate in const [44100, 96000]) {
      for (final cutoff in const [null, 11000.0, 16000.0, 19500.0]) {
        for (final bandwidth in const [12000.0, 21900.0, 30000.0, 47900.0]) {
          for (final (bits, effective) in const [(16, 16), (24, 16), (24, 20), (24, 24), (32, 8)]) {
            for (final extra in const [false, true]) {
              final v = judgeTrack(
                TrackInfo(
                  container: container,
                  codec: codec,
                  lossless: lossless,
                  bitDepth: lossless ? bits : null,
                  nominalKbps: lossless ? null : bits * 8,
                  lameLowpassHz: lossless ? null : 20500,
                  encoder: extra ? 'LAME3.100' : null,
                ),
                _measures(
                  sampleRate: sampleRate,
                  cutoff: cutoff,
                  bandwidth: bandwidth,
                  bits: BitDepthInfo.fromJson({
                    'checked': lossless && !extra,
                    'declared': bits,
                    'effective': effective,
                    'unused': bits - effective,
                  }),
                  hidden: extra && bandwidth < 25000 ? 16000 : null,
                  flawed: extra,
                  insufficient: extra && bandwidth == 12000 && cutoff == null,
                ),
              );
              names.addAll([v.label, v.shortLabel]);
              texts.addAll([v.summary, ...v.reasons]);
            }
          }
        }
      }
    }
  }
  return (names, texts);
}

final _lossyOrigin = judgeTrack(
  const TrackInfo(container: 'FLAC', lossless: true, bitDepth: 16),
  _measures(sampleRate: 44100, cutoff: 16000, bandwidth: 16000),
);

QualityAnalysis _measures({
  required int sampleRate,
  required double? cutoff,
  required double bandwidth,
  BitDepthInfo? bits,
  double? hidden,
  bool flawed = false,
  bool insufficient = false,
}) => QualityAnalysis(
  version: 1,
  sampleRate: sampleRate,
  nyquist: sampleRate / 2,
  seconds: 200,
  frames: 0,
  rows: 0,
  activeFrames: 0,
  insufficient: insufficient,
  avg: Float32List(0),
  spectro: Uint8List(0),
  dbMin: -130,
  dbMax: -20,
  cutoffOk: cutoff != null,
  cutoffHz: cutoff,
  cliffDb: 18.2,
  plateauDb: null,
  aboveDb: null,
  floorDb: 0,
  bandwidthHz: bandwidth,
  peakDb: 0,
  rmsDb: 0,
  crestDb: 0,
  dynamicRange: 0,
  clipRuns: flawed ? 40 : 0,
  clipPerMin: flawed ? 12 : 0,
  monoFake: flawed,
  bits: bits ?? BitDepthInfo.fromJson({'checked': false, 'declared': 16}),
  hiddenCutoffHz: hidden,
  hiddenDropDb: hidden == null ? null : 33,
);

/// The sentences of the verdicts, as the app really makes them.
List<String> checkVerdicts() {
  final errors = <String>[];
  final (_, texts) = _verdictTexts();
  uiLanguage = 'fr';
  for (final text in texts) {
    final french = trMessage(text);
    if (french == text) errors.add('no French for: $text');
    if (RegExp(r'\d\.\d+ kHz').hasMatch(french)) errors.add('a number is not in French: $french');
    if (RegExp(r'\b(the|and|of|is|with|about)\b').hasMatch(french)) errors.add('English left: $french');
  }
  uiLanguage = 'en';
  // Each French sentence of the verdicts was used: its English is the one the code says.
  final used = {for (final t in texts) _shapeOf(t)};
  final all = frenchMessages.keys.toList();
  for (final key in all.take(all.indexOf('File not found or not readable ({0}).'))) {
    if (!used.contains(key)) errors.add('French for nothing: $key');
  }
  return errors;
}

/// The English key [text] was found under: French with holes shows which one it is.
String? _shapeOf(String text) {
  if (frenchMessages.containsKey(text)) return text;
  String? best;
  for (final key in frenchMessages.keys.where(_hole.hasMatch)) {
    final shape = RegExp('^${key.split(_hole).map(RegExp.escape).join('(.*?)')}\$');
    if (shape.hasMatch(text) && (best == null || key.length > best.length)) best = key;
  }
  return best;
}

/// The small rules of danon.dart.
List<String> checkRules() {
  final errors = <String>[];
  void same(String what, String got, String want) {
    if (got != want) errors.add('$what: "$got" instead of "$want"');
  }

  uiLanguage = 'en';
  same('English', tr('Retry {0} failed', [3]), 'Retry 3 failed');
  same('English, none', trN(0, '{0} analysis', '{0} analyses'), '0 analyses');
  same('English message', trMessage('Could not read a: b'), 'Could not read a: b');
  same('English number', trNumber('16.9 kHz'), '16.9 kHz');
  uiLanguage = 'th';
  same('a language without words', tr('Backup'), 'Backup');
  same('a message without words', trMessage('No audio track'), 'No audio track');
  uiLanguage = 'fr';
  same('French', tr('Backup saved ({0}): {1}', ['1 MB', 'C:\\{0}\\x']), 'Sauvegarde enregistrée (1 MB) : C:\\{0}\\x');
  same('French, none', trN(0, '{0} analysis', '{0} analyses'), '0 analyse');
  same('French, one', trN(1, '{0} track can no longer be found', '{0} tracks can no longer be found'), '1 titre est introuvable');
  same('French, more', trN(2, 'music ({0} file, {1})', 'music ({0} files, {1})', ['3 MB']), 'musique (2 fichiers, 3 MB)');
  same('unknown text', tr('Never written'), 'Never written');
  same('unknown message', trMessage('Never written: 3.5 dB'), 'Never written: 3.5 dB');
  same('number', trNumber('16.9 kHz'), '16,9 kHz');
  same('not a number', trNumber('Danon 3.2.2'), 'Danon 3.2.2');
  same(
    'a message in a message',
    trMessage('The restore could not be applied (This file is not a Danon backup.). Your data is unchanged.'),
    "La restauration n'a pas pu être appliquée (Ce fichier n'est pas une sauvegarde Danon.). Vos données n'ont pas changé.",
  );
  same(
    'a path with several lines and signs',
    trMessage('Could not write C:\\a (b)\\c.flac: no\nroom'),
    "Impossible d'écrire C:\\a (b)\\c.flac : no\nroom",
  );
  uiLanguage = 'en';
  return errors;
}
