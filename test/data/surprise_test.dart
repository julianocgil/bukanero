import 'dart:io';
import 'dart:math';

import 'package:bukanero/data/catalog_db.dart';
import 'package:bukanero/data/series_db.dart';
import 'package:bukanero/data/surprise.dart';
import 'package:bukanero/data/user_data.dart';
import 'package:bukanero/domain/section.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late CatalogDb cat;
  late SeriesDb ser;
  late UserData user;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('bukanero');
    final File m3u = File('${dir.path}/a.m3u')
      ..writeAsStringSync('''
#EXTM3U
#EXTINF:-1 group-title="Canais | Abertos",Canal Um
http://s/live/u/p/1.ts
#EXTINF:-1 group-title="Canais | Abertos",Canal Oculto
http://s/live/u/p/2.ts
#EXTINF:-1 group-title="Canais | Abertos",Sexy TV
http://s/live/u/p/3.ts
#EXTINF:-1 group-title="Canais | Adultos",Canal Inocente
http://s/live/u/p/4.ts
#EXTINF:-1 group-title="Canais | Escondidos",Canal Dois
http://s/live/u/p/5.ts
#EXTINF:-1 group-title="Filmes | Drama",Filme Bom
http://s/movie/u/p/6.mp4
#EXTINF:-1 group-title="Filmes | Drama",Noite Erótica
http://s/movie/u/p/7.mp4
#EXTINF:-1 group-title="Filmes | XXX",Outro Filme
http://s/movie/u/p/8.mp4
#EXTINF:-1 group-title="Series | A",Rick S01E01
http://s/series/u/p/9.mp4
#EXTINF:-1 group-title="Series | A",Rick S01E02
http://s/series/u/p/10.mp4
#EXTINF:-1 group-title="Series | Oculta",Rick S01E03
http://s/series/u/p/11.mp4
''');
    final String c = '${dir.path}/c.db';
    final String s = '${dir.path}/s.db';
    await importCatalog(m3u.path, c);
    await ensureSeriesIndex(c, s);
    cat = CatalogDb.open(c);
    ser = SeriesDb.open(s);
    user = UserData.open('${dir.path}/u.db')
      ..setGroupHidden(Section.live, 'Canais | Escondidos', hidden: true)
      ..setGroupHidden(Section.series, 'Series | Oculta', hidden: true)
      ..setItemHidden(
        Section.live,
        'Canais | Abertos',
        'Canal Oculto',
        hidden: true,
      );
  });
  tearDown(() {
    cat.close();
    ser.close();
    user.close();
    dir.deleteSync(recursive: true);
  });

  SurpriseSource source({String? now}) => SurpriseSource(
    catalog: cat,
    series: ser,
    user: user,
    nowOn: (_) => now,
    random: Random(1),
  );

  Set<String> drawMany(SurpriseSource s) => <String>{
    for (int i = 0; i < 300; i++) ?s.draw()?.url,
  };

  test('nunca sorteia oculto nem conteúdo sexual', () {
    expect(drawMany(source()), <String>{
      'http://s/live/u/p/1.ts',
      'http://s/movie/u/p/6.mp4',
      'http://s/series/u/p/9.mp4',
      'http://s/series/u/p/10.mp4',
    });
    expect(source().allowed(Section.live), <String>['Canais | Abertos']);
  });

  test('canal com programa sexual no guia fica de fora', () {
    expect(
      drawMany(source(now: 'Cine Erótico')),
      isNot(contains('http://s/live/u/p/1.ts')),
    );
  });

  test('só uma seção: favoritas dela, ou todas as permitidas', () {
    final SurpriseSource s = source();
    Set<String> only(Section x) => <String>{
      for (int i = 0; i < 200; i++) ?s.draw(x)?.url,
    };
    const Set<String> film = <String>{'http://s/movie/u/p/6.mp4'};
    const Set<String> eps = <String>{
      'http://s/series/u/p/9.mp4',
      'http://s/series/u/p/10.mp4',
    };
    expect(only(Section.live), <String>{'http://s/live/u/p/1.ts'});
    expect(only(Section.movies), film);
    expect(only(Section.series), eps);
    // Favorita só de filmes: séries ainda funcionam quando pedidas.
    user.setSurpriseGroups(Section.movies, <String>{'Filmes | Drama'});
    expect(only(Section.movies), film);
    expect(only(Section.series), eps);
    // Lista sem canal permitido: cai no sorteio de tudo, sem nada oculto.
    user.setGroupHidden(Section.live, 'Canais | Abertos', hidden: true);
    expect(only(Section.live), film);
  });

  test('anterior volta no ponto, próximo refaz o caminho', () {
    final SurpriseHistory h = SurpriseHistory();
    bool all(SurprisePick _) => true;
    final SurpriseSource s = source();
    final List<SurprisePick> p = <SurprisePick>[
      for (int i = 0; i < 3; i++) s.draw()!,
    ];
    expect(h.hasPrevious, isFalse);
    h.add(p[0]);
    expect(h.hasPrevious, isFalse);
    h.leave(const Duration(minutes: 20));
    expect(h.forward(all), isNull);
    // O segundo ainda está abrindo: "Anterior" já volta ao primeiro.
    expect(h.hasPrevious, isTrue);
    expect(h.back(all), p[0]);
    expect(h.position(p[0]), const Duration(minutes: 20));
    h
      ..leave(const Duration(minutes: 21))
      ..add(p[1])
      ..leave(Duration.zero)
      ..add(p[2])
      ..leave(Duration.zero);
    expect(h.back(all), p[1]);
    h.leave(Duration.zero);
    expect(h.back(all), p[0]);
    expect(h.hasPrevious, isFalse);
    expect(h.forward(all), p[1]);
    // Não abriu mais: sai, e o próximo é o terceiro; depois, sorteio.
    h.failed();
    expect(h.forward(all), p[2]);
    expect(h.forward(all), isNull);
    // Ocultado depois de passar: pula.
    expect(h.back((SurprisePick x) => x != p[2]), p[0]);
  });

  test('o que foi ocultado depois não volta', () {
    final SurpriseSource s = source();
    final SurprisePick film = s.draw(Section.movies)!;
    expect(s.stillAllowed(film), isTrue);
    user.setGroupHidden(Section.movies, 'Filmes | Drama', hidden: true);
    expect(s.stillAllowed(film), isFalse);
  });

  test('favoritas limitam o sorteio; ocultar depois vale na hora', () {
    user
      ..setSurpriseGroups(Section.live, const <String>{})
      ..setSurpriseGroups(Section.movies, <String>{'Filmes | Drama'})
      ..setSurpriseGroups(Section.series, const <String>{});
    final SurpriseSource s = source();
    expect(drawMany(s), <String>{'http://s/movie/u/p/6.mp4'});
    // Favorita bloqueada ou oculta continua fora.
    user.setSurpriseGroups(Section.movies, <String>{'Filmes | XXX'});
    expect(s.draw(), isNull);
    user
      ..setSurpriseGroups(Section.movies, <String>{'Filmes | Drama'})
      ..setGroupHidden(Section.movies, 'Filmes | Drama', hidden: true);
    expect(s.draw(), isNull);
  });
}
