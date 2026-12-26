import 'package:flutter/material.dart';

import '../domain/section.dart';
import '../l10n/tr.dart';

/// Troca entre Ao vivo, Filmes e Séries: uma pílula com ícone e nome de cada
/// seção, a ativa na cor de destaque.
class SectionSwitch extends StatelessWidget {
  const SectionSwitch({
    required this.selected,
    required this.onChanged,
    this.expanded = false,
    super.key,
  });

  final Section selected;
  final ValueChanged<Section> onChanged;

  /// Ocupa a largura toda, dividida por igual.
  final bool expanded;

  static Map<Section, (IconData, String)> get items =>
      <Section, (IconData, String)>{
        Section.live: (Icons.live_tv_rounded, tr.liveShort),
        Section.movies: (Icons.movie_outlined, tr.movies),
        Section.series: (Icons.video_library_outlined, tr.series),
      };

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          for (final MapEntry<Section, (IconData, String)> e in items.entries)
            if (expanded)
              Expanded(child: _pill(context, e.key, e.value.$1, e.value.$2))
            else
              _pill(context, e.key, e.value.$1, e.value.$2),
        ],
      ),
    );
  }

  Widget _pill(BuildContext context, Section s, IconData icon, String label) {
    final ThemeData t = Theme.of(context);
    final bool on = s == selected;
    final Color fg = on
        ? t.colorScheme.primary
        : t.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: on ? null : () => onChanged(s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: on ? t.colorScheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 20, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontWeight: on ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
