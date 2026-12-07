import 'package:flutter_test/flutter_test.dart';
import 'package:bukanero/domain/channel.dart';

void main() {
  test('ano só entre parênteses ou colchetes', () {
    expect(yearFromName('Filme Exemplo (2021) 4K'), 2021);
    expect(yearFromName('Outro Filme [1999]'), 1999);
    expect(yearFromName('Blade Runner 2049'), isNull);
    expect(yearFromName('Filme Sem Ano'), isNull);
  });
}
