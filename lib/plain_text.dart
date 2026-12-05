// FORK CHANGE (Danon): searches that do not depend on accents or styled letters. Pure Dart.

/// [text] as anyone would type it: lowercase, without accents, and with the letters that only look
/// special (𝐁𝐨𝐥𝐝, ᴄᴀᴘɪᴛᴀʟꜱ, ｗｉｄｅ) as plain ones.
String plainText(String text) {
  final lower = text.toLowerCase();
  if (!lower.codeUnits.any((c) => c >= 0x80)) return lower;
  final out = StringBuffer();
  for (final r in lower.runes) {
    if (r < 0x80) {
      out.writeCharCode(r);
    } else if (r >= 0x300 && r <= 0x36f || r == 0xfe0f) {
      // An accent written after its letter, or a mark that only changes how it is drawn.
    } else if (r >= 0xff01 && r <= 0xff5e) {
      out.write(String.fromCharCode(r - 0xfee0).toLowerCase());
    } else if (r >= 0x1d400 && r <= 0x1d6a3) {
      // Thirteen alphabets one after the other, capitals then small letters.
      out.writeCharCode(0x61 + (r - 0x1d400) % 26);
    } else if (r >= 0x1d7ce && r <= 0x1d7ff) {
      out.writeCharCode(0x30 + (r - 0x1d7ce) % 10);
    } else {
      out.write(_letters[r] ?? String.fromCharCode(r));
    }
  }
  return out.toString();
}

/// The words of [text], already plain.
List<String> plainWords(String text) => [
  for (final w in text.split(_between))
    if (w.isNotEmpty) w,
];

final _between = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

final _letters = {
  for (final MapEntry(key: plain, value: others) in const {
    'a': 'àáâãäåāăąǎạảấầẩẫậắằẳẵặᴀ',
    'b': 'ʙ',
    'c': 'çćĉċčᴄ',
    'd': 'ďđðᴅ',
    'e': 'èéêëēĕėęěẹẻẽếềểễệᴇ',
    'f': 'ꜰ',
    'g': 'ĝğġģɢ',
    'h': 'ĥħʜ',
    'i': 'ìíîïĩīĭįıǐỉịɪ',
    'j': 'ĵᴊ',
    'k': 'ķᴋ',
    'l': 'ĺļľŀłʟ',
    'm': 'ᴍ',
    'n': 'ñńņňŋɴ',
    'o': 'òóôõöøōŏőǒọỏốồổỗộơớờởỡợᴏ',
    'p': 'ᴘ',
    'r': 'ŕŗřʀ',
    's': 'śŝşšșꜱ',
    't': 'ţťŧțᴛ',
    'u': 'ùúûüũūŭůűųǔụủưứừửữựᴜ',
    'v': 'ᴠ',
    'w': 'ŵᴡ',
    'y': 'ýÿŷỳỵỷỹʏ',
    'z': 'źżžᴢ',
    'ae': 'æ',
    'oe': 'œ',
    'ss': 'ß',
    "'": '‘’ʼ',
    '"': '“”',
    '-': '‐‑–—',
  }.entries)
    for (final r in others.runes) r: plain,
};
