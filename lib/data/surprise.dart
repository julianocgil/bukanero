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

  /// [p], já sorteado antes, ainda pode tocar? (o usuário pode ter ocultado)
  bool stillAllowed(SurprisePick p) =>
      !user.hiddenGroups(p.section).contains(p.item.group ?? '') &&
      !user.hiddenItems(p.section, p.item.group ?? '').contains(p.item.name);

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

/// O que o "Me surpreenda" já mostrou, para o "Anterior" (e o "Próximo"
/// depois dele). Só entra o que chegou a ter imagem.
class SurpriseHistory {
  static const int _max = 50;

  final List<SurprisePick> _seen = <SurprisePick>[];
  final Map<SurprisePick, Duration> _at = <SurprisePick, Duration>{};
  int _i = -1;
  // O da vez é o _seen[_i]; false enquanto um sorteado novo abre.
  bool _here = false;

  bool get hasPrevious => _here ? _i > 0 : _i >= 0;

  /// Onde [p] estava quando saiu; null se nunca passou.
  Duration? position(SurprisePick p) => _at[p];

  /// Um sorteado novo abriu.
  void add(SurprisePick p) {
    dropForward();
    _seen.add(p);
    if (_seen.length > _max) _at.remove(_seen.removeAt(0));
    _i = _seen.length - 1;
    _here = true;
  }

  /// O da vez vai sair, em [at].
  void leave(Duration at) {
    if (_here) _at[_seen[_i]] = at;
  }

  /// O anterior que ainda pode tocar ([ok]: não foi ocultado depois).
  SurprisePick? back(bool Function(SurprisePick p) ok) {
    if (_here) _i--;
    while (_i >= 0) {
      if (ok(_seen[_i])) return _enter();
      _remove(_i--);
    }
    _here = false;
    return null;
  }

  /// O seguinte, para quem voltou; null = hora de sortear.
  SurprisePick? forward(bool Function(SurprisePick p) ok) {
    while (_i + 1 < _seen.length) {
      _i++;
      if (ok(_seen[_i])) return _enter();
      _remove(_i--);
    }
    _here = false;
    return null;
  }

  /// O da vez não abriu mais: sai da lista.
  void failed() {
    if (!_here) return;
    _remove(_i--);
    _here = false;
  }

  /// Esquece os seguintes: o próximo é sorteado.
  void dropForward() {
    while (_seen.length > _i + 1) {
      _remove(_seen.length - 1);
    }
  }

  void clear() {
    _seen.clear();
    _at.clear();
    _i = -1;
    _here = false;
  }

  SurprisePick _enter() {
    _here = true;
    return _seen[_i];
  }

  void _remove(int i) => _at.remove(_seen.removeAt(i));
}
