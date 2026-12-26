import 'package:flutter/material.dart';

import '../domain/section.dart';
import '../l10n/tr.dart';

/// Pergunta as categorias preferidas para o "Me surpreenda". [groups] já vem
/// sem as ocultas e as bloqueadas. Devolve a escolha (tudo vazio = vale
/// tudo), ou null se fechado sem escolher.
Future<Map<Section, Set<String>>?> showSurpriseCategories(
  BuildContext context, {
  required Map<Section, List<String>> groups,
  required Map<Section, Set<String>> chosen,
  required String Function(Section s) sectionName,
}) => showDialog<Map<Section, Set<String>>>(
  context: context,
  builder: (BuildContext ctx) =>
      _SurpriseDialog(groups: groups, chosen: chosen, sectionName: sectionName),
);

class _SurpriseDialog extends StatefulWidget {
  const _SurpriseDialog({
    required this.groups,
    required this.chosen,
    required this.sectionName,
  });

  final Map<Section, List<String>> groups;
  final Map<Section, Set<String>> chosen;
  final String Function(Section s) sectionName;

  @override
  State<_SurpriseDialog> createState() => _SurpriseDialogState();
}

class _SurpriseDialogState extends State<_SurpriseDialog> {
  // Categoria que saiu da lista, ou foi ocultada depois, não conta mais.
  late final Map<Section, Set<String>> _chosen = <Section, Set<String>>{
    for (final Section s in Section.values)
      s: <String>{
        for (final String g in widget.groups[s] ?? const <String>[])
          if (widget.chosen[s]?.contains(g) ?? false) g,
      },
  };

  int get _count =>
      _chosen.values.fold<int>(0, (int a, Set<String> b) => a + b.length);

  @override
  Widget build(BuildContext context) {
    final ThemeData t = Theme.of(context);
    return AlertDialog(
      title: Text(tr.surpriseAskTitle),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tr.surpriseAskText),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final Section s in Section.values)
                    if (widget.groups[s]?.isNotEmpty ?? false) ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 8),
                        child: Text(
                          widget.sectionName(s),
                          style: t.textTheme.titleMedium,
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final String g in widget.groups[s]!)
                            FilterChip(
                              label: Text(g),
                              selected: _chosen[s]!.contains(g),
                              onSelected: (bool on) => setState(() {
                                on ? _chosen[s]!.add(g) : _chosen[s]!.remove(g);
                              }),
                            ),
                        ],
                      ),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context, <Section, Set<String>>{
            for (final Section s in Section.values) s: <String>{},
          }),
          child: Text(tr.surpriseAny),
        ),
        FilledButton(
          onPressed: _count == 0 ? null : () => Navigator.pop(context, _chosen),
          child: Text(tr.surpriseStart),
        ),
      ],
    );
  }
}
