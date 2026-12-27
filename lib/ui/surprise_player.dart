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
    required this.allowed,
    required this.lastActivity,
    required this.onEnd,
    required this.clip,
  });

  final Player player;
  final SurprisePick? Function() draw;

  /// Um já mostrado ainda pode voltar (não foi ocultado depois).
  final bool Function(SurprisePick p) allowed;

  /// Último movimento do usuário: sem ninguém há [idleLimit], avisa e, se
  /// ninguém responder, para (o sorteio ocupa uma tela do plano).
  final DateTime Function() lastActivity;
  final void Function(SurpriseEnd why) onEnd;

  /// Quanto fica em cada um. Lido enquanto toca: mudar vale na hora.
  final Duration Function() clip;

  static Duration idleLimit = const Duration(minutes: 30);
  static const Duration _idleWarning = Duration(seconds: 60);
  static const Duration _stall = Duration(seconds: 8);
  static const int _maxFailures = 8;

  /// O sorteado na vez; null com o sorteio parado.
  final ValueNotifier<SurprisePick?> now = ValueNotifier<SurprisePick?>(null);

  /// Só esta seção no sorteio; null = tudo.
  final ValueNotifier<Section?> only = ValueNotifier<Section?>(null);

  /// Já com imagem (dá para continuar assistindo).
  final ValueNotifier<bool> ready = ValueNotifier<bool>(false);

  /// Quanto do tempo deste já passou (0 a 1).
  final ValueNotifier<double> progress = ValueNotifier<double>(0);

  /// Vai parar por falta de uso em tantos segundos; null = ninguém sumiu.
  final ValueNotifier<int?> idleLeft = ValueNotifier<int?>(null);

  /// Enquanto lê a sinopse, o tempo não corre.
  bool held = false;

  Timer? _idleTimer;

  final SurpriseHistory _history = SurpriseHistory();
  final Random _rnd = Random();
  // Muda a cada início, pulo ou parada: o que era de antes para sozinho.
  int _token = 0;
  bool _on = false;

  bool get active => _on;

  bool get hasPrevious => _history.hasPrevious;

  /// Começa por um sorteado novo.
  void start() {
    _leave();
    _history.dropForward();
    _on = true;
    _idleTimer?.cancel();
    _idleTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkIdle(),
    );
    unawaited(_run(++_token));
  }

  void _checkIdle() {
    final Duration left =
        idleLimit + _idleWarning - DateTime.now().difference(lastActivity());
    if (left <= Duration.zero) {
      _end(SurpriseEnd.idle);
    } else {
      idleLeft.value = left <= _idleWarning ? left.inSeconds + 1 : null;
    }
  }

  void next() {
    if (_on) unawaited(_run(++_token));
  }

  /// Volta ao anterior, no ponto em que ele estava.
  void previous() {
    if (_on && hasPrevious) unawaited(_run(++_token, back: true));
  }

  /// Outra lista: o que passou não vale mais.
  void forget() => _history.clear();

  void _leave() {
    if (ready.value) _history.leave(player.state.position);
  }

  /// Para de sortear e devolve o que estava tocando. O vídeo continua: quem
  /// chama decide se fica com ele, troca ou para.
  SurprisePick? stop() {
    held = false;
    final SurprisePick? p = now.value;
    _leave();
    _on = false;
    _token++;
    _idleTimer?.cancel();
    idleLeft.value = null;
    now.value = null;
    ready.value = false;
    return p;
  }

  void dispose() {
    _on = false;
    _token++;
    _idleTimer?.cancel();
    progress.dispose();
    idleLeft.dispose();
    now.dispose();
    ready.dispose();
    only.dispose();
  }

  Future<void> _run(int token, {bool back = false}) async {
    int failures = 0;
    bool goBack = back;
    while (token == _token) {
      _leave();
      final SurprisePick? seen = goBack
          ? _history.back(allowed)
          : _history.forward(allowed);
      goBack = false;
      final SurprisePick? p = seen ?? draw();
      if (p == null) return _end(SurpriseEnd.nothing);
      ready.value = false;
      progress.value = 0;
      now.value = p;
      final bool ok = await _open(p, token);
      if (token != _token) return;
      if (!ok) {
        _history.failed();
        if (++failures >= _maxFailures) return _end(SurpriseEnd.failing);
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      failures = 0;
      if (seen == null) _history.add(p);
      ready.value = true;
      await _watch(token);
    }
  }

  void _end(SurpriseEnd why) {
    stop();
    unawaited(player.stop());
    onEnd(why);
  }

  /// Abre [p] (filme e episódio entre 20% e 30%, ou onde estava se já
  /// passou). False se não abriu, ou se
  /// o servidor não deixou começar do meio.
  Future<bool> _open(SurprisePick p, int token) async {
    final bool vod = p.section != Section.live;
    final Duration? at = _history.position(p);
    // Volta uns segundos, para pegar o fio.
    final String from = at == null
        ? '${20 + _rnd.nextInt(11)}%'
        : '${max(0, at.inSeconds - 3)}';
    bool failed = false;
    StreamSubscription<String>? err;
    try {
      final NativePlayer np = player.platform! as NativePlayer;
      // O media_kit zera o "start" ao fechar o vídeo anterior: fecha antes,
      // senão o seguinte começa do zero (medido).
      await player.stop().timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (token != _token) return false;
      await np.setProperty('start', vod ? from : 'none');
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
      if (token != _token) return;
      if (held) continue;
      if (player.state.completed) return;
      if (!player.state.playing) continue;
      final Duration at = player.state.position;
      still = at == last ? still + tick : Duration.zero;
      last = at;
      if (still >= _stall) return;
      played += tick;
      progress.value = min(1, played.inMilliseconds / clip().inMilliseconds);
    }
  }
}
