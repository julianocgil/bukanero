import 'dart:math';

import '../domain/adult_words.dart';
import '../domain/channel.dart';
import '../domain/section.dart';
import '../domain/series.dart';
import 'catalog_db.dart';
import 'series_db.dart';
import 'user_data.dart';

/// Um sorteado do "Me surpreenda".
class SurprisePick {
  const SurprisePick({
    required this.section,
    required this.item,
    required this.url,
    this.episodes = const <Episode>[],
    this.index = 0,
  });

  final Section section;

  /// O canal, o filme ou a série (cartão).
  final Channel item;

  /// O que toca: em série, o episódio sorteado.
  final String url;
  final List<Episode> episodes;
  final int index;

  Episode? get episode => episodes.isEmpty ? null : episodes[index];
}

/// Sorteia canal, filme ou episódio. Nunca sai daqui nada de categoria ou
/// item oculto, nem com palavra de referência sexual ([hasAdultWord]) na
/// categoria, no título ou no que está passando.
class SurpriseSource {
  SurpriseSource({
    required this.catalog,
    required this.series,
    required this.user,
    this.nowOn,
    Random? random,
  }) : _rnd = random ?? Random();

  final CatalogDb catalog;
  final SeriesDb? series;
  final UserData user;

  /// Programa que está passando no canal, segundo o guia.
  final String? Function(Channel c)? nowOn;
  final Random _rnd;

  // Sorteados há pouco: não repetem.
  final List<String> _last = <String>[];
  static const int _memory = 200;

  /// Categorias que podem ser oferecidas ao usuário e sorteadas: nem
  /// ocultas, nem bloqueadas.
  List<String> allowed(Section s) {
    final Map<String, int> counts = s == Section.series
        ? (series?.groupCounts() ?? const <String, int>{})
        : catalog.groupCounts(s);
    final Set<String> hidden = user.hiddenGroups(s);
    return <String>[
      for (final String g in counts.keys)
        if (!hidden.contains(g) && !hasAdultWord(g) && !isAdultGroup(g)) g,
    ]..sort();
  }

  /// As categorias do sorteio: as favoritas ou, se o usuário não escolheu
  /// nenhuma em seção nenhuma, todas as permitidas. Com [only], só as dessa
  /// seção (todas as permitidas, se ela não tem favorita).
  Map<Section, List<String>> pool([Section? only]) {
    if (only != null) {
      final List<String> ok = allowed(only);
      final Set<String> favs = user.surpriseGroups(only) ?? const <String>{};
      final List<String> liked = ok.where(favs.contains).toList();
      // Lista sem essa seção: vale o sorteio de tudo.
      if (ok.isNotEmpty) {
        return <Section, List<String>>{only: liked.isEmpty ? ok : liked};
      }
    }
    final Map<Section, Set<String>> favs = <Section, Set<String>>{
      for (final Section s in Section.values)
        s: user.surpriseGroups(s) ?? const <String>{},
    };
    final bool any = favs.values.every((Set<String> f) => f.isEmpty);
    return <Section, List<String>>{
      for (final Section s in Section.values)
        s: <String>[
          for (final String g in allowed(s))
            if (any || favs[s]!.contains(g)) g,
        ],
    }..removeWhere((Section _, List<String> g) => g.isEmpty);
  }

  /// Seção, categoria e item, cada um sorteado por igual (senão a categoria
  /// maior ganharia sempre). null se não há nada para sortear.
  SurprisePick? draw([Section? only]) {
    final Map<Section, List<String>> groups = pool(only);
    for (int i = 0; i < 40 && groups.isNotEmpty; i++) {
      final Section s = groups.keys.elementAt(_rnd.nextInt(groups.length));
      final String g = groups[s]![_rnd.nextInt(groups[s]!.length)];
      final SurprisePick? p = _from(s, g, allowRepeat: i >= 20);
      if (p == null) continue;
      _last.add(p.item.url);
      if (_last.length > _memory) _last.removeAt(0);
      return p;
    }
    return null;
  }

  SurprisePick? _from(Section s, String group, {required bool allowRepeat}) {
    final Set<String> hidden = user.hiddenItems(s, group);
    final List<Channel> items = s == Section.series
        ? (series?.random(group, 20) ?? const <Channel>[])
        : catalog.randomItems(s, group, 20);
    for (final Channel c in items) {
      if (hidden.contains(c.name) || hasAdultWord(c.name)) continue;
      if (!allowRepeat && _last.contains(c.url)) continue;
      if (s == Section.live && hasAdultWord(nowOn?.call(c) ?? '')) continue;
      if (s != Section.series) {
        return SurprisePick(section: s, item: c, url: c.url);
      }
      final List<Episode> eps = series!.episodes(c.name, group: group);
      if (eps.isEmpty) continue;
      final int i = _rnd.nextInt(eps.length);
      if (hasAdultWord(eps[i].name)) continue;
      return SurprisePick(
        section: s,
        item: c,
        url: eps[i].url,
        episodes: eps,
        index: i,
      );
    }
    return null;
  }
}
