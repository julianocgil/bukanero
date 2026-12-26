import 'package:flutter/material.dart';

import '../data/surprise.dart';
import '../domain/section.dart';
import '../domain/series.dart';
import '../l10n/tr.dart';
import 'surprise_player.dart';

/// Faixa sobre o vídeo do "Me surpreenda": o que está tocando e os botões
/// para ficar com ele. Some com o sorteio parado.
class SurpriseBar extends StatelessWidget {
  const SurpriseBar({
    required this.surprise,
    required this.onKeep,
    required this.onMute,
    required this.onOnly,
    required this.onCategories,
    super.key,
  });

  final SurprisePlayer surprise;
  final void Function({required bool fromStart}) onKeep;
  final VoidCallback onMute;

  /// Escolheu sortear só uma seção (null = tudo).
  final ValueChanged<Section?> onOnly;

  /// null em tela cheia (a janela abriria atrás do vídeo).
  final VoidCallback? onCategories;

  static String _name(SurprisePick p) {
    final Episode? e = p.episode;
    if (e == null) return p.item.name;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${p.item.name} S${two(e.season)}E${two(e.episode)}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[
      surprise.now,
      surprise.ready,
      surprise.only,
    ]),
    builder: (BuildContext context, Widget? _) {
      final SurprisePick? p = surprise.now.value;
      if (p == null) return const SizedBox.shrink();
      final ThemeData t = Theme.of(context);
      final bool ready = surprise.ready.value;
      return Material(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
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
                    child: Text(
                      _name(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              SegmentedButton<Section?>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: Colors.white,
                ),
                segments: <ButtonSegment<Section?>>[
                  ButtonSegment<Section?>(
                    value: null,
                    label: Text(tr.surpriseAll),
                  ),
                  ButtonSegment<Section?>(
                    value: Section.live,
                    label: Text(tr.surpriseChannels),
                  ),
                  ButtonSegment<Section?>(
                    value: Section.movies,
                    label: Text(tr.movies),
                  ),
                  ButtonSegment<Section?>(
                    value: Section.series,
                    label: Text(tr.series),
                  ),
                ],
                selected: <Section?>{surprise.only.value},
                onSelectionChanged: (Set<Section?> s) => onOnly(s.first),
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
                  IconButton(
                    tooltip: tr.surpriseNext,
                    color: Colors.white,
                    icon: const Icon(Icons.skip_next),
                    onPressed: surprise.next,
                  ),
                  StreamBuilder<double>(
                    stream: surprise.player.stream.volume,
                    initialData: surprise.player.state.volume,
                    builder: (BuildContext context, AsyncSnapshot<double> s) {
                      final bool muted = (s.data ?? 100) == 0;
                      return IconButton.filledTonal(
                        tooltip: muted ? tr.unmute : tr.mute,
                        icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
                        onPressed: onMute,
                      );
                    },
                  ),
                  if (onCategories != null)
                    IconButton(
                      tooltip: tr.surpriseCategories,
                      color: Colors.white,
                      icon: const Icon(Icons.tune),
                      onPressed: onCategories,
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
