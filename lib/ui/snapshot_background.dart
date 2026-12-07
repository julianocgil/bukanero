import 'dart:async';
import 'dart:typed_data';

import '../data/snapshots.dart';
import '../domain/channel.dart';
import 'snapshot_player.dart';

/// Fotos do carrossel tiradas em segundo plano, com o app aberto: uma volta
/// pelos [cards] (a última lista aberta no carrossel), um canal por vez, e
/// [pause] de espera até a próxima. Usa uma conexão a mais no servidor, por
/// isso só com 2 telas no plano.
class SnapshotBackground {
  SnapshotBackground({
    required this.cards,
    required this.store,
    required this.versionsOf,
    required this.busy,
    this.pause = const Duration(minutes: 30),
  });

  final List<Channel> cards;
  final SnapshotStore store;
  final List<Channel> Function(Channel card) versionsOf;

  /// Chave do cartão tocando no player principal (ele mesmo tira a foto).
  final String? Function() busy;
  final Duration pause;

  final Map<String, DateTime> _failedUntil = <String, DateTime>{};
  SnapshotPlayer? _player;
  Timer? _wait;
  Completer<void>? _waiting;
  bool _stopped = false;

  Future<void> run() async {
    while (!_stopped) {
      final DateTime start = DateTime.now();
      while (!_stopped) {
        final DateTime now = DateTime.now();
        final String? playing = busy();
        final Channel? c = nextSnapshot(
          cards: cards,
          visible: const <String>{},
          takenAt: store.takenAt,
          failedUntil: _failedUntil,
          busy: <String>{?playing},
          now: now,
          refresh: lapRefresh(start, now),
        );
        if (c == null) break;
        await _grab(c);
      }
      // Entre as voltas a conexão fica livre.
      final SnapshotPlayer? p = _player;
      _player = null;
      await p?.dispose();
      if (_stopped) break;
      final Completer<void> done = _waiting = Completer<void>();
      _wait = Timer(pause, done.complete);
      await done.future;
    }
  }

  Future<void> _grab(Channel c) async {
    final SnapshotPlayer p = _player ??= SnapshotPlayer();
    final String key = snapshotKey(c);
    List<Uint8List> shots = const <Uint8List>[];
    for (final Channel v in versionsOf(c).take(2)) {
      shots = await p.grab(v.url);
      if (shots.isNotEmpty || _stopped) break;
    }
    if (_stopped) return;
    if (shots.isEmpty) {
      _failedUntil[key] = DateTime.now().add(const Duration(minutes: 10));
    } else {
      store.save(key, shots.first, second: shots.length > 1 ? shots[1] : null);
    }
  }

  /// Para já, mesmo no meio de uma foto.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _wait?.cancel();
    final Completer<void>? w = _waiting;
    if (w != null && !w.isCompleted) w.complete();
    unawaited(_player?.dispose());
    _player = null;
  }
}
