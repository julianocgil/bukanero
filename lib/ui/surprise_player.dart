import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../data/surprise.dart';
import '../domain/section.dart';

/// Por que o "Me surpreenda" parou sozinho.
enum SurpriseEnd { idle, nothing, failing }

/// Toca no [player] um sorteado depois do outro, cada um por [clip].
class SurprisePlayer {
  SurprisePlayer({
    required this.player,
    required this.draw,
    required this.lastActivity,
    required this.onEnd,
    required this.clip,
  });

  final Player player;
  final SurprisePick? Function() draw;

  /// Último movimento do usuário: sem ninguém há [_idleLimit], para (o
  /// sorteio ocupa uma tela do plano).
  final DateTime Function() lastActivity;
  final void Function(SurpriseEnd why) onEnd;

  /// Quanto fica em cada um. Lido enquanto toca: mudar vale na hora.
  final Duration Function() clip;

  static const Duration _idleLimit = Duration(minutes: 15);
  static const Duration _stall = Duration(seconds: 8);
  static const int _maxFailures = 8;

  /// O sorteado na vez; null com o sorteio parado.
  final ValueNotifier<SurprisePick?> now = ValueNotifier<SurprisePick?>(null);

  /// Só esta seção no sorteio; null = tudo.
  final ValueNotifier<Section?> only = ValueNotifier<Section?>(null);

  /// Já com imagem (dá para continuar assistindo).
  final ValueNotifier<bool> ready = ValueNotifier<bool>(false);

  final Random _rnd = Random();
  // Muda a cada início, pulo ou parada: o que era de antes para sozinho.
  int _token = 0;
  bool _on = false;

  bool get active => _on;

  void start() {
    _on = true;
    unawaited(_run(++_token));
  }

  void next() {
    if (_on) start();
  }

  /// Para de sortear e devolve o que estava tocando. O vídeo continua: quem
  /// chama decide se fica com ele, troca ou para.
  SurprisePick? stop() {
    final SurprisePick? p = now.value;
    _on = false;
    _token++;
    now.value = null;
    ready.value = false;
    return p;
  }

  void dispose() {
    _on = false;
    _token++;
    now.dispose();
    ready.dispose();
    only.dispose();
  }

  Future<void> _run(int token) async {
    int failures = 0;
    while (token == _token) {
      if (DateTime.now().difference(lastActivity()) > _idleLimit) {
        return _end(SurpriseEnd.idle);
      }
      final SurprisePick? p = draw();
      if (p == null) return _end(SurpriseEnd.nothing);
      ready.value = false;
      now.value = p;
      final bool ok = await _open(p, token);
      if (token != _token) return;
      if (!ok) {
        if (++failures >= _maxFailures) return _end(SurpriseEnd.failing);
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      failures = 0;
      ready.value = true;
      await _watch(token);
    }
  }

  void _end(SurpriseEnd why) {
    stop();
    unawaited(player.stop());
    onEnd(why);
  }

  /// Abre [p] (filme e episódio entre 20% e 30%). False se não abriu, ou se
  /// o servidor não deixou começar do meio.
  Future<bool> _open(SurprisePick p, int token) async {
    final bool vod = p.section != Section.live;
    final int percent = 20 + _rnd.nextInt(11);
    bool failed = false;
    StreamSubscription<String>? err;
    try {
      final NativePlayer np = player.platform! as NativePlayer;
      // O media_kit zera o "start" ao fechar o vídeo anterior: fecha antes,
      // senão o seguinte começa do zero (medido).
      await player.stop().timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (token != _token) return false;
      await np.setProperty('start', vod ? '$percent%' : 'none');
      if (token != _token) {
        await np.setProperty('start', 'none');
        return false;
      }
      err = player.stream.error.listen((String _) => failed = true);
      await player.open(Media(p.url)).timeout(const Duration(seconds: 5));
      final DateTime limit = DateTime.now().add(const Duration(seconds: 15));
      Duration first = Duration.zero;
      while (token == _token && !failed && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final Duration at = player.state.position;
        if (at == Duration.zero || (player.state.width ?? 0) == 0) continue;
        if (first == Duration.zero) {
          first = at;
        } else if (at > first) {
          final Duration total = player.state.duration;
          return !vod || at.inMilliseconds > total.inMilliseconds * 0.1;
        }
      }
      return false;
    } on Object {
      return false;
    } finally {
      await err?.cancel();
    }
  }

  /// Deixa tocar por [clip]; volta antes se o vídeo acabar ou travar. Pausa
  /// do usuário não conta.
  Future<void> _watch(int token) async {
    const Duration tick = Duration(milliseconds: 500);
    Duration played = Duration.zero;
    Duration still = Duration.zero;
    Duration last = player.state.position;
    while (token == _token && played < clip()) {
      await Future<void>.delayed(tick);
      if (player.state.completed) return;
      if (!player.state.playing) continue;
      final Duration at = player.state.position;
      still = at == last ? still + tick : Duration.zero;
      last = at;
      if (still >= _stall) return;
      played += tick;
    }
  }
}
