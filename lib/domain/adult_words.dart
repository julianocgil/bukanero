/// Palavras de referência sexual, para o "Me surpreenda" nunca sortear nada
/// com elas. Só vale para o sorteio: na lista tudo continua aparecendo.
///
/// A comparação é por palavra inteira e sem acentos ("sexta-feira" e "sexto
/// sentido" passam; "Essex" também).
library;

import 'search_key.dart';

/// Palavras inteiras, já sem acentos (pt, en, es, fr, de, it).
const Set<String> _words = <String>{
  // sexo
  'sex', 'sexo', 'sexos', 'sexe', 'sexes', 'sexy', 'sexies', 'sexi', //
  'sexual', 'sexuais', 'sexuales', 'sexually', 'sexualmente', //
  'sexuel', 'sexuels', 'sexuelle', 'sexuelles', 'sexuell', 'sexueller', //
  'sexuellen', 'sesso', 'sessuale', 'sessuali', 'sexualidade', //
  'sexualidad', 'sexuality', 'sexualite', 'sexualitat', 'sessualita', //
  'sexshop', 'sextape', 'sexting', 'sexcam', 's3x', //
  // adultos
  'adulto', 'adultos', 'adulta', 'adultas', 'adult', 'adults', 'adulte', //
  'adultes', 'adulti', 'erwachsene', 'erwachsenen', //
  // nudez
  'nua', 'nuas', 'pelada', 'peladas', 'pelado', 'pelados', 'nudez', //
  'nude', 'nudes', 'nudity', 'naked', 'topless', 'desnuda', 'desnudas', //
  'desnudo', 'desnudos', 'nuda', 'nudi', 'nackt', 'nackte', 'nackten', //
  'nacktheit', //
  // atos, gíria e gêneros
  'orgasmo', 'orgasmos', 'orgasm', 'orgasms', 'orgasme', 'orgasmus', //
  'orgia', 'orgias', 'orgy', 'orgies', 'orgie', 'orgien', 'gangbang', //
  'threesome', 'blowjob', 'handjob', 'boquete', 'masturbacao', //
  'masturbation', 'masturbacion', 'masturbazione', 'anal', 'bdsm', //
  'fetiche', 'fetiches', 'fetish', 'fetisch', 'feticcio', 'voyeur', //
  'putaria', 'puta', 'putas', 'puttana', 'putain', 'pute', 'putes', //
  'sacanagem', 'safada', 'safadas', 'safadeza', 'safadinha', 'tesao', //
  'tesuda', 'gostosa', 'gostosas', 'novinha', 'novinhas', 'buceta', //
  'xoxota', 'transando', 'foda', 'fuder', 'foder', 'fuck', 'fucking', //
  'fucked', 'pussy', 'boobs', 'tits', 'cum', 'cumshot', 'creampie', //
  'follar', 'follando', 'coger', 'tetas', 'baise', 'baiser', 'salope', //
  'salopes', 'ficken', 'fick', 'scopare', 'scopata', 'troia', 'milf', //
  'milfs', 'hentai', 'ecchi', 'camgirl', 'camgirls', 'onlyfans', //
  'stripper', 'strippers', 'striptease', 'strip', 'swingers', 'escort', //
  'escorts', 'hooker', 'hookers', 'prostituta', 'prostitutas', //
  'prostitute', 'prostitutes', 'prostituee', 'prostituees', //
  'prostituierte', 'prostituicao', 'prostitution', //
  'prostitucion', 'prostituzione', 'bordel', 'bordell', 'bordello', //
  'brothel', 'burdel', 'ninfomaniaca', 'ninfomaniacas', 'nymphomaniac', //
  'nymphomaniaque', 'ninfomane', 'ninfeta', 'ninfetas', 'kamasutra', //
  'incesto', 'incest', 'inceste', 'inzest', 'hardcore', 'softcore', //
  'sensual', 'sensuais', 'sensuales', 'sensuel', 'sensuelle', //
  'pornochanchada', 'libertinagem', 'libertine', 'libertines', 'nsfw', //
  // marcas
  'playboy', 'brazzers', 'penthouse', 'hustler', 'brasileirinhas', //
  'sexyhot', 'sextreme', 'redtube', 'xvideos', 'pornhub', 'bangbros', //
  'dorcel', 'xhamster', 'realitykings', 'vixen', 'blacked', //
};

/// Começos de palavra que não têm uso inocente.
const List<String> _prefixes = <String>[
  'porn', 'p0rn', 'xxx', 'erotic', 'erotism', 'erotik', 'erotiq', //
  'sexfilm', 'sexvideo', 'sexszene', 'nudit', //
];

const List<String> _phrases = <String>[
  'kama sutra', 'private spice', 'maiores de 18', 'mayores de 18', //
  'plus de 18', 'over 18', 'ab 18', 'vietato ai minori', //
];

final RegExp _eighteen = RegExp(r'(^|\D)(\+\s*18|18\s*\+)(\D|$)');
final RegExp _split = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// True se [text] (nome de categoria, filme, série ou canal) tem alguma
/// palavra de referência sexual.
bool hasAdultWord(String text) {
  final String s = searchKey(text);
  if (_eighteen.hasMatch(s)) return true;
  final List<String> words = s.split(_split);
  for (final String w in words) {
    if (_words.contains(w) || _prefixes.any(w.startsWith)) return true;
  }
  final String line = ' ${words.join(' ')} ';
  return _phrases.any((String p) => line.contains(' $p '));
}
