/// Text normalisation shared by the scanner, database and UI.
///
/// * [identityKey] decides when two tag values refer to the same entity
///   ("Beatles, The" vs "the beatles" are different, but "Björk" and "BJÖRK"
///   are the same).
/// * [sortKey] mirrors classic player behaviour: case-insensitive, diacritics
///   folded, a leading English article ignored, and names starting with
///   digits/symbols sorted after letters.
library;

const _articles = ['the ', 'a ', 'an '];

const Map<String, String> _fold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'ă': 'a', 'ą': 'a', 'æ': 'ae', 'ç': 'c', 'ć': 'c', 'č': 'c', 'ĉ': 'c',
  'ď': 'd', 'đ': 'd', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e',
  'ė': 'e', 'ę': 'e', 'ě': 'e', 'ğ': 'g', 'ģ': 'g', 'ì': 'i', 'í': 'i',
  'î': 'i', 'ï': 'i', 'ī': 'i', 'į': 'i', 'ı': 'i', 'ķ': 'k', 'ł': 'l',
  'ľ': 'l', 'ļ': 'l', 'ñ': 'n', 'ń': 'n', 'ň': 'n', 'ņ': 'n', 'ò': 'o',
  'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o', 'ő': 'o',
  'œ': 'oe', 'ŕ': 'r', 'ř': 'r', 'ś': 's', 'š': 's', 'ş': 's', 'ș': 's',
  'ß': 'ss', 'ť': 't', 'ţ': 't', 'ț': 't', 'ù': 'u', 'ú': 'u', 'û': 'u',
  'ü': 'u', 'ū': 'u', 'ů': 'u', 'ű': 'u', 'ų': 'u', 'ý': 'y', 'ÿ': 'y',
  'ź': 'z', 'ż': 'z', 'ž': 'z', 'þ': 'th', 'ð': 'd',
};

final RegExp _whitespace = RegExp(r'\s+');

String foldDiacritics(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_fold[char] ?? char);
  }
  return buffer.toString();
}

/// Trims and collapses internal whitespace. Returns null for empty input so
/// callers can apply "Unknown Artist"-style fallbacks consistently.
String? cleanTag(String? value) {
  if (value == null) return null;
  final cleaned = value.replaceAll('\u0000', '').replaceAll(_whitespace, ' ').trim();
  return cleaned.isEmpty ? null : cleaned;
}

String identityKey(String value) =>
    foldDiacritics(value.toLowerCase()).replaceAll(_whitespace, ' ').trim();

String sortKey(String value) {
  var key = identityKey(value);
  for (final article in _articles) {
    if (key.startsWith(article) && key.length > article.length) {
      key = key.substring(article.length);
      break;
    }
  }
  key = key.replaceFirst(RegExp(r'''^[\s"'(\[¿¡.]+'''), '');
  if (key.isEmpty) return '\u{10FFFF}';
  final first = key.codeUnitAt(0);
  final isLatinLetter = first >= 0x61 && first <= 0x7a;
  // Non-letters (digits, symbols) sort after Z, like the originals' "#" group.
  // Non-Latin scripts keep their natural Unicode order after that.
  if (!isLatinLetter) {
    final isDigitOrSymbol = first < 0x61;
    return isDigitOrSymbol ? '\u{FFF0}$key' : key;
  }
  return key;
}

/// The single index letter used for fast-scroll overlays ("#" for non-letters).
String indexLetter(String value) {
  final key = sortKey(value);
  if (key.isEmpty || key.startsWith('\u{FFF0}') || key.startsWith('\u{10FFFF}')) {
    return '#';
  }
  final first = key.substring(0, 1).toUpperCase();
  return first;
}
