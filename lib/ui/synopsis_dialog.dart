import 'package:flutter/material.dart';

import '../l10n/tr.dart';
import 'cover_image.dart';

/// "1h 42min" ou "42 min".
String durationText(int secs) {
  final int min = (secs / 60).round();
  return min >= 60
      ? tr.durationHours(min ~/ 60, (min % 60).toString().padLeft(2, '0'))
      : tr.durationMinutes(min);
}

/// Coração com nome, igual em todo lugar que mostra a sinopse.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    required this.favorite,
    required this.onPressed,
    super.key,
  });

  final bool favorite;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: Icon(
      favorite ? Icons.favorite : Icons.favorite_border,
      color: favorite ? Colors.redAccent : null,
    ),
    label: Text(favorite ? tr.favorited : tr.addFavorite),
    onPressed: onPressed,
  );
}

/// O que se sabe do que está tocando.
class Synopsis {
  const Synopsis({this.facts = const <String>[], this.text});

  /// Ano, duração, gênero, horário do programa...
  final List<String> facts;
  final String? text;
}

class SynopsisText extends StatelessWidget {
  const SynopsisText({required this.synopsis, super.key});

  final Future<Synopsis> synopsis;

  @override
  Widget build(BuildContext context) => FutureBuilder<Synopsis>(
    future: synopsis,
    builder: (BuildContext c, AsyncSnapshot<Synopsis> s) {
      if (s.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(minHeight: 2);
      }
      final Synopsis x = s.data ?? const Synopsis();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (x.facts.isNotEmpty) ...<Widget>[
            Text(x.facts.join(' · '), style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 8),
          ],
          Text(x.text ?? tr.noSynopsis),
        ],
      );
    },
  );
}

/// Canal no espaço da lista: o que está passando, segundo o guia.
class ChannelPanel extends StatelessWidget {
  const ChannelPanel({
    required this.name,
    required this.logo,
    required this.synopsis,
    required this.favorite,
    required this.onBack,
    required this.onWatch,
    required this.onToggleFavorite,
    super.key,
  });

  final String name;
  final String? logo;
  final Future<Synopsis> synopsis;
  final bool favorite;
  final VoidCallback onBack;
  final VoidCallback onWatch;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
    children: <Widget>[
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
          label: Text(tr.back),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 96,
            height: 96,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: CoverImage(
                url: logo,
                icon: Icons.live_tv_outlined,
                cacheWidth: 200,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(name, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow),
                      label: Text(tr.watch),
                      onPressed: onWatch,
                    ),
                    FavoriteButton(
                      favorite: favorite,
                      onPressed: onToggleFavorite,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      SynopsisText(synopsis: synopsis),
    ],
  );
}

/// Sinopse numa janela sobre o vídeo. True se o usuário quis continuar
/// assistindo.
Future<bool> showSynopsis(
  BuildContext context, {
  required String title,
  required String? cover,
  required IconData icon,
  required Future<Synopsis> synopsis,
  required Listenable favorites,
  required bool Function() isFavorite,
  required VoidCallback onFavorite,
}) async =>
    await showDialog<bool>(
      context: context,
      // O vídeo continua à vista.
      barrierColor: Colors.black26,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 110,
                height: 165,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CoverImage(url: cover, icon: icon, cacheWidth: 300),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: SingleChildScrollView(
                  child: SynopsisText(synopsis: synopsis),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          ListenableBuilder(
            listenable: favorites,
            builder: (BuildContext _, Widget? _) =>
                FavoriteButton(favorite: isFavorite(), onPressed: onFavorite),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr.close),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.play_arrow),
            label: Text(tr.surpriseKeep),
          ),
        ],
      ),
    ) ??
    false;
