import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bukanero/data/catalog_db.dart';
import 'package:bukanero/data/series_db.dart';
import 'package:bukanero/domain/section.dart';

void main() {
  test('busca em todas as categorias da seção', () async {
    final Directory dir = Directory.systemTemp.createTempSync('bukanero');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File m3u = File('${dir.path}/a.m3u')
      ..writeAsStringSync('''
#EXTM3U
#EXTINF:-1 group-title="Filmes | A",Matrix 100%
http://s/movie/u/p/1.mp4
#EXTINF:-1 group-title="Filmes | B",Matrix Reloaded
http://s/movie/u/p/2.mp4
#EXTINF:-1 group-title="Filmes | B",Outro Filme
http://s/movie/u/p/3.mp4
#EXTINF:-1 group-title="Canais | X",Matrix TV
http://s/live/u/p/4.ts
''');
    final String dbPath = '${dir.path}/c.db';
    await importCatalog(m3u.path, dbPath);
    final CatalogDb db = CatalogDb.open(dbPath);
    addTearDown(db.close);

    expect(db.search(Section.movies, 'matrix'), hasLength(2));
    expect(db.search(Section.movies, ''), hasLength(3));
    expect(db.search(Section.movies, '100%'), hasLength(1));
    expect(db.search(Section.live, 'matrix'), hasLength(1));
    expect(db.search(Section.series, 'matrix'), isEmpty);
    expect(db.search(Section.movies, 'matrix', limit: 1), hasLength(1));
    expect(
      db.search(
        Section.movies,
        'matrix',
        isHidden: (String g, String n) => g == 'Filmes | B',
      ),
      hasLength(1),
    );
    expect(db.search(Section.movies, 'matrix').first.group, 'Filmes | A');
  });

  test('busca sem acento acha com acento, e o contrário', () async {
    final Directory dir = Directory.systemTemp.createTempSync('bukanero');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File m3u = File('${dir.path}/a.m3u')
      ..writeAsStringSync('''
#EXTM3U
#EXTINF:-1 group-title="Filmes | A",Os Cavaleiros do ZODÍACO: Além
http://s/movie/u/p/1.mp4
#EXTINF:-1 group-title="Filmes | A",El Niño Über Crème
http://s/movie/u/p/2.mp4
#EXTINF:-1 group-title="Séries | A",Os Cavaleiros do Zodíaco S01E01
http://s/series/u/p/3.mp4
#EXTINF:-1 group-title="Séries | A",Os Cavaleiros do Zodíaco S01E02
http://s/series/u/p/4.mp4
''');
    final String dbPath = '${dir.path}/c.db';
    final String seriesPath = '${dir.path}/s.db';
    await importCatalog(m3u.path, dbPath);
    await ensureSeriesIndex(dbPath, seriesPath);
    final CatalogDb db = CatalogDb.open(dbPath);
    addTearDown(db.close);
    final SeriesDb series = SeriesDb.open(seriesPath);
    addTearDown(series.close);

    for (final String q in <String>[
      'os cavaleiros do zodiaco',
      'os cavaleiros do zodíaco',
      'ZODÍACO',
      // Acento escrito separado da letra.
      'zodi\u0301aco',
    ]) {
      expect(db.search(Section.movies, q), hasLength(1), reason: q);
      expect(db.items(Section.movies, 'Filmes | A', q), hasLength(1));
      expect(series.search(q), hasLength(1), reason: q);
      expect(series.list('Séries | A', q), hasLength(1), reason: q);
    }
    expect(db.search(Section.movies, 'nino uber creme'), hasLength(1));
    // O nome na tela continua como veio na lista.
    expect(
      db.search(Section.movies, 'zodiaco').first.name,
      'Os Cavaleiros do ZODÍACO: Além',
    );
  });
}
