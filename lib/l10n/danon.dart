// FORK CHANGE (new file): what Danon adds to YesPlayMusic, in the language of the app. Pure Dart.
//
// Apart from the .arb files on purpose: upstream keeps 17 of them in step and changes them at
// every version, and the parts of Danon that write backups or install updates run (and are
// tested) without Flutter. The code says things in English and the words of a language are
// looked up when they are shown; a language without words of its own here shows English.
//
// Every sentence needs its French: test/l10n/danon_l10n_checks.dart reads the code and fails
// when one is missing.

import 'danon_fr.dart';

/// The words of one language. `ui` holds the texts of the interface, found as they are;
/// `messages` what other parts of the code (verdicts, errors) already made into a sentence.
typedef Words = ({Map<String, String> ui, Map<String, String> messages});

const Map<String, Words> danonWords = {'fr': (ui: frenchUi, messages: frenchMessages)};

/// The language of the interface ('en', 'fr'...), kept in step by `syncGlobalL10n`.
String uiLanguage = 'en';

/// [english] in the language of the interface, with `{0}`, `{1}`... taken from [args].
String tr(String english, [List<Object?> args = const []]) => trIn(uiLanguage, english, args);

String trIn(String language, String english, [List<Object?> args = const []]) =>
    _fill(danonWords[language]?.ui[english] ?? english, args);

/// [tr] for a sentence about [n] things, which is its `{0}`; [more] are `{1}`, `{2}`...
String trN(int n, String one, String many, [List<Object?> more = const []]) {
  // Nothing is plural in English and singular in French.
  final single = n == 1 || (n == 0 && uiLanguage == 'fr');
  return tr(single ? one : many, [n, ...more]);
}

/// A [message] made elsewhere in the code, in English, in the language of the interface. An
/// unknown one stays as it is.
String trMessage(String message) {
  final words = danonWords[uiLanguage];
  if (words == null) return message;
  final whole = words.messages[message];
  if (whole != null) return whole;
  for (final (shape, text) in _shapesOf(uiLanguage, words.messages)) {
    final m = shape.firstMatch(message);
    if (m == null) continue;
    // What fills a message can be a message too ("The restore could not be applied (...)").
    return _fill(text, [for (var i = 1; i <= m.groupCount; i++) trNumber(trMessage(m[i]!))]);
  }
  return message;
}

/// A measure such as "16.9 kHz" with the decimal mark of the language. Anything else is left.
String trNumber(String s) =>
    uiLanguage == 'fr' && _measure.hasMatch(s) ? s.replaceFirst('.', ',') : s;

final _measure = RegExp(r'^-?\d+\.\d+ (kHz|dB|KB|MB|GB|TB)$|^-?\d+\.\d$');

final _hole = RegExp(r'\{(\d)\}');

String _fill(String text, List<Object?> args) => args.isEmpty
    ? text
    : text.replaceAllMapped(_hole, (m) => '${args[int.parse(m[1]!)]}');

final _shapes = <String, List<(RegExp, String)>>{};

/// The messages with holes, as patterns: those that say the most come first.
List<(RegExp, String)> _shapesOf(String language, Map<String, String> messages) =>
    _shapes[language] ??= [
      for (final key in messages.keys.where(_hole.hasMatch).toList()
        ..sort((a, b) => b.replaceAll(_hole, '').length - a.replaceAll(_hole, '').length))
        (
          RegExp('^${key.split(_hole).map(RegExp.escape).join('(.*?)')}\$', dotAll: true),
          messages[key]!,
        ),
    ];
