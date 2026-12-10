import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';

/// Player sem tela e sem som que abre um canal, tira uma foto do primeiro
/// quadro e fecha. Um canal por vez: ocupa uma só conexão no servidor.
class SnapshotPlayer {
  final Player _p = Player();
  bool _ready = false;
  bool _disposed = false;

  Future<void> _setup() async {
    if (_ready) return;
    final NativePlayer np = _p.platform! as NativePlayer;
    // Sem VideoController o media_kit desliga o vídeo; religa sem desenhar,
    // em tamanho de cartão, e sem decodificar o áudio.
    await np.setProperty('vid', 'auto');
    await np.setProperty('vo', 'null');
    await np.setProperty('aid', 'no');
    await np.setProperty('vf', 'scale=640:-2');
    await _p.setVolume(0);
    _ready = true;
  }

  /// Duas fotos JPEG do canal em [url], com [gap] entre elas (só uma se a
  /// segunda falhar); sem fotos se não abrir em [timeout]. [notFound]: o
  /// servidor respondeu que o canal não existe (404/410).
  Future<({List<Uint8List> shots, bool notFound})> grab(
    String url, {
    Duration timeout = const Duration(seconds: 15),
    Duration gap = const Duration(seconds: 1),
  }) async {
    const List<Uint8List> none = <Uint8List>[];
    if (_disposed) return (shots: none, notFound: false);
    await _setup();
    final DateTime limit = DateTime.now().add(timeout);
    bool failed = false;
    bool notFound = false;
    final StreamSubscription<String> err = _p.stream.error.listen(
      (String _) => failed = true,
    );
    // O 404 vem no registro do ffmpeg ("HTTP error 404 Not Found"); o texto
    // é só lido aqui, nunca guardado (pode ter o endereço).
    final StreamSubscription<PlayerLog> log = _p.stream.log.listen((
      PlayerLog l,
    ) {
      if (l.text.contains('HTTP error 404') ||
          l.text.contains('HTTP error 410')) {
        notFound = true;
      }
    });
    try {
      await _p.open(Media(url));
      while (!_disposed && !failed && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // Foto já no primeiro quadro: o mpv só mostra a partir de um quadro
        // completo (medido: nunca sai cinza), e ele chega em ~2 s.
        if (_p.state.width == null || _p.state.width == 0) continue;
        final Uint8List? img = await _p.screenshot(format: 'image/jpeg');
        if (img == null || img.length <= 2000) continue;
        // A segunda, um pouco depois, dá a ideia de movimento no cartão.
        await Future<void>.delayed(gap);
        if (_disposed || failed) {
          return (shots: <Uint8List>[img], notFound: false);
        }
        final Uint8List? img2 = await _p.screenshot(format: 'image/jpeg');
        return (
          shots: <Uint8List>[img, if (img2 != null && img2.length > 2000) img2],
          notFound: false,
        );
      }
      return (shots: none, notFound: notFound);
    } on Object {
      return (shots: none, notFound: notFound);
    } finally {
      await err.cancel();
      await log.cancel();
      if (!_disposed) await _p.stop();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _p.dispose();
  }
}

/// Reduz fotos do player principal (na resolução do canal, até 4K) para o
/// tamanho das do carrossel, fora da tela.
Future<List<Uint8List>> shrinkSnapshots(List<Uint8List> jpegs) =>
    compute(_shrink, jpegs);

List<Uint8List> _shrink(List<Uint8List> jpegs) => <Uint8List>[
  for (final Uint8List j in jpegs)
    if (img.decodeJpg(j) case final img.Image i)
      img.encodeJpg(
        i.width > 640 ? img.copyResize(i, width: 640) : i,
        quality: 85,
      ),
];
