import 'package:bukanero/domain/adult_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bloqueia nos 6 idiomas, com ou sem acento e maiúsculas', () {
    for (final String s in <String>[
      'Canais | Adultos',
      'FILMES ADULTO',
      'XXX',
      '⭐ XXX ⭐',
      'xxxhd',
      'VOD +18',
      '18+ Movies',
      'Filmes (+ 18)',
      'Para maiores de 18',
      'Adults Only',
      'Películas eróticas',
      'Erotismo',
      'Porno',
      'Pornografía',
      'Films érotiques',
      'Chaînes adultes',
      'Erwachsene',
      'Erotikfilme',
      'Sexfilme',
      'Canali per adulti',
      'Sesso',
      'Film sensuel',
      'Sexy_Hot',
      'Playboy TV',
      'Nudité / Naked',
      'Hentai',
    ]) {
      expect(hasAdultWord(s), isTrue, reason: s);
    }
  });

  test('não confunde com palavras parecidas', () {
    for (final String s in <String>[
      'Sexta-Feira 13',
      'O Sexto Sentido',
      'Le Sixième Sens',
      'Essex',
      'Filmes | Ação',
      'Canais | Esportes',
      'Série S01E18',
      'Filme 2018',
      '18 Anos de História',
      'Infantil',
      'Analista',
      'Terror 180+ min',
    ]) {
      expect(hasAdultWord(s), isFalse, reason: s);
    }
  });
}
