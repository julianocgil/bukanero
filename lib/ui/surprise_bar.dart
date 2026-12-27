import 'dart:math';

import 'package:flutter/material.dart';

import '../data/surprise.dart';
import '../domain/section.dart';
import '../domain/series.dart';
import '../l10n/tr.dart';
import 'section_switch.dart';
import 'surprise_player.dart';

/// Segundos em cada sugestão, para escolher.
const List<int> surpriseOptions = <int>[15, 30, 60, 120, 180, 300, 600];

String surpriseTimeLabel(int secs) =>
    secs < 60 ? tr.surpriseSeconds(secs) : tr.durationMinutes(secs ~/ 60);

/// Faixa sobre o vídeo do "Me surpreenda": o que está tocando e os botões
/// para ficar com ele. Some com o sorteio parado.
class SurpriseBar extends StatelessWidget {
  const SurpriseBar({
    required this.surprise,
    required this.onKeep,
    required this.onOnly,
    required this.onCategories,
    required this.favorites,
    required this.isFavorite,
    required this.onFavorite,
    required this.onSynopsis,
    required this.seconds,
    required this.onSeconds,
    super.key,
  });

  final SurprisePlayer surprise;
  final void Function({required bool fromStart}) onKeep;

  /// Escolheu sortear só uma seção (null = tudo).
  final ValueChanged<Section?> onOnly;

  /// null em tela cheia (a janela abriria atrás do vídeo).
  final VoidCallback? onCategories;

  /// Avisa quando os favoritos mudam.
  final Listenable favorites;
  final bool Function(SurprisePick p) isFavorite;
  final ValueChanged<SurprisePick> onFavorite;

  /// Recebe o contexto da faixa: em tela cheia a janela abre sobre ela.
  final void Function(BuildContext context, SurprisePick p) onSynopsis;

  final int Function() seconds;
  final ValueChanged<int> onSeconds;

  static String _name(SurprisePick p) {
    final Episode? e = p.episode;
    if (e == null) return p.item.name;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${p.item.name} S${two(e.season)}E${two(e.episode)}';
  }

  /// Abaixo disto os botões perdem o texto e a faixa fica em duas linhas.
  static const double _small = 920;

  /// Abaixo disto nem os quatro ícones do que sortear cabem ao lado do nome.
  static const double _narrow = 600;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints c) => _build(
      small: onCategories != null && c.maxWidth < _small,
      narrow: c.maxWidth < _narrow,
    ),
  );

  Widget _build({
    required bool small,
    required bool narrow,
  }) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[
      surprise.now,
      surprise.ready,
      surprise.only,
      favorites,
    ]),
    builder: (BuildContext context, Widget? _) {
      final SurprisePick? p = surprise.now.value;
      if (p == null) return const SizedBox.shrink();
      final ThemeData t = Theme.of(context);
      final bool ready = surprise.ready.value;
      final bool fullscreen = onCategories == null;
      final bool fav = isFavorite(p);
      final Widget title = Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (ready)
            const Icon(Icons.auto_awesome, color: Colors.white)
          else
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
          const SizedBox(width: 10),
          Flexible(
            child: ConstrainedBox(
              // Em tela cheia a faixa tem uma linha só: nome comprido
              // não pode empurrar os botões para fora.
              constraints: BoxConstraints(
                maxWidth: fullscreen ? 300 : double.infinity,
              ),
              child: Text(
                _name(p),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.titleSmall?.copyWith(color: Colors.white),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: fav ? tr.removeFavorite : tr.addFavorite,
            color: fav ? Colors.redAccent : Colors.white,
            icon: Icon(fav ? Icons.favorite : Icons.favorite_border),
            onPressed: () => onFavorite(p),
          ),
          IconButton(
            tooltip: tr.synopsis,
            color: Colors.white,
            disabledColor: Colors.white38,
            icon: const Icon(Icons.info_outline),
            onPressed: ready ? () => onSynopsis(context, p) : null,
          ),
        ],
      );
      final Widget segments = SegmentedButton<Section?>(
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          foregroundColor: Colors.white,
        ),
        segments: <ButtonSegment<Section?>>[
          ButtonSegment<Section?>(
            value: null,
            icon: const Icon(Icons.apps),
            tooltip: tr.surpriseAll,
          ),
          for (final MapEntry<Section, (IconData, String)> e
              in SectionSwitch.items.entries)
            ButtonSegment<Section?>(
              value: e.key,
              icon: Icon(e.value.$1),
              tooltip: e.key == Section.live ? tr.surpriseChannels : e.value.$2,
            ),
        ],
        selected: <Section?>{surprise.only.value},
        onSelectionChanged: (Set<Section?> s) => onOnly(s.first),
      );
      final List<Widget> steps = <Widget>[
        IconButton(
          tooltip: tr.surprisePrevious,
          color: Colors.white,
          disabledColor: Colors.white38,
          icon: const Icon(Icons.skip_previous),
          onPressed: surprise.hasPrevious ? surprise.previous : null,
        ),
        IconButton(
          tooltip: tr.surpriseNext,
          color: Colors.white,
          icon: const Icon(Icons.skip_next),
          onPressed: surprise.next,
        ),
      ];
      if (small) {
        return _frame(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Align(alignment: Alignment.centerLeft, child: title),
                  ),
                  if (narrow) _onlyMenu() else segments,
                  IconButton(
                    tooltip: tr.surpriseCategories,
                    color: Colors.white,
                    icon: const Icon(Icons.tune),
                    onPressed: onCategories,
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  IconButton.filled(
                    tooltip: tr.surpriseKeep,
                    icon: const Icon(Icons.play_arrow),
                    onPressed: ready ? () => onKeep(fromStart: false) : null,
                  ),
                  if (p.section != Section.live)
                    IconButton.filledTonal(
                      tooltip: tr.watchFromStart,
                      icon: const Icon(Icons.replay),
                      onPressed: ready ? () => onKeep(fromStart: true) : null,
                    ),
                  ...steps,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(width: 260, child: _time()),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      }
      final Widget bar = Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          title,
          if (fullscreen) SizedBox(width: 200, child: _time()),
          // As duas escolhas do que sortear ficam juntas.
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              segments,
              if (onCategories != null)
                IconButton(
                  tooltip: tr.surpriseCategories,
                  color: Colors.white,
                  icon: const Icon(Icons.tune),
                  onPressed: onCategories,
                ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text(tr.surpriseKeep),
                onPressed: ready ? () => onKeep(fromStart: false) : null,
              ),
              if (p.section != Section.live)
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.replay),
                  label: Text(tr.watchFromStart),
                  onPressed: ready ? () => onKeep(fromStart: true) : null,
                ),
              ...steps,
            ],
          ),
        ],
      );
      return _frame(
        fullscreen
            ? bar
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[bar, _time()],
              ),
      );
    },
  );

  Widget _frame(Widget child) => Material(
    color: Colors.black.withValues(alpha: 0.65),
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      child: child,
    ),
  );

  /// O que sortear, num botão só: onde os quatro ícones não cabem.
  Widget _onlyMenu() {
    final List<(Section?, IconData, String)> all =
        <(Section?, IconData, String)>[
          (null, Icons.apps, tr.surpriseAll),
          for (final MapEntry<Section, (IconData, String)> e
              in SectionSwitch.items.entries)
            (
              e.key,
              e.value.$1,
              e.key == Section.live ? tr.surpriseChannels : e.value.$2,
            ),
        ];
    final int now = all.indexWhere(
      ((Section?, IconData, String) x) => x.$1 == surprise.only.value,
    );
    // Pela posição: o menu não avisa quando o valor escolhido é null.
    return PopupMenuButton<int>(
      tooltip: all[now].$3,
      icon: Icon(all[now].$2, color: Colors.white),
      initialValue: now,
      onSelected: (int i) => onOnly(all[i].$1),
      itemBuilder: (BuildContext _) => <PopupMenuEntry<int>>[
        for (int i = 0; i < all.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: <Widget>[
                Icon(all[i].$2),
                const SizedBox(width: 12),
                Text(all[i].$3),
              ],
            ),
          ),
      ],
    );
  }

  /// A barrinha que enche até a troca e, ao lado, quanto tempo fica.
  Widget _time() => ValueListenableBuilder<double>(
    valueListenable: surprise.progress,
    builder: (BuildContext context, double v, Widget? _) {
      final int now = seconds();
      return Row(
        children: <Widget>[
          Expanded(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: v),
              duration: Duration(milliseconds: v == 0 ? 0 : 500),
              builder: (BuildContext context, double x, Widget? _) =>
                  LinearProgressIndicator(
                    value: x,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(2),
                    backgroundColor: Colors.white24,
                  ),
            ),
          ),
          PopupMenuButton<int>(
            tooltip: tr.surpriseTime,
            initialValue: now,
            onSelected: onSeconds,
            itemBuilder: (BuildContext _) => <PopupMenuEntry<int>>[
              for (final int s in surpriseOptions)
                PopupMenuItem<int>(value: s, child: Text(surpriseTimeLabel(s))),
            ],
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    surpriseTimeLabel(now),
                    style: const TextStyle(color: Colors.white),
                  ),
                  const Icon(Icons.arrow_drop_down, color: Colors.white),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// A faixa em tela cheia, sempre numa linha só: em tela menor que [_width]
/// ela encolhe por inteiro, em vez de quebrar e sair do lugar.
class FitBar extends StatelessWidget {
  const FitBar(this.child, {super.key});

  static const double _width = 1500;

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints c) => FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(width: max(c.maxWidth, _width), child: child),
    ),
  );
}
