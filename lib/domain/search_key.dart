const Map<String, String> _accents = <String, String>{
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', //
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', //
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', //
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', //
  'ç': 'c', 'ñ': 'n', 'ß': 'ss', 'œ': 'oe', 'æ': 'ae', //
};

/// Texto como a busca compara: minúsculas e sem acentos, para "zodiaco" achar
/// "Zodíaco". Quem procura e o que é procurado passam os dois por aqui.
String searchKey(String s) {
  final StringBuffer b = StringBuffer();
  for (final int r in s.toLowerCase().runes) {
    // Acento solto, escrito depois da letra.
    if (r >= 0x300 && r <= 0x36f) continue;
    final String ch = String.fromCharCode(r);
    b.write(_accents[ch] ?? ch);
  }
  return b.toString();
}
