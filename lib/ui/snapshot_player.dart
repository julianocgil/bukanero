import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';

/// Player sem tela e sem som que abre um canal, tira uma foto do primeiro
/// quadro e fecha. Um canal por vez: ocupa uma só conexão no servidor.

class SnapshotPlayer {
  final Player _p = Player();
  bool _ready = false;
  bool _disposed = false;
  bool _abort = false;
  Completer<void>? _running;

  /// Para a foto em andamento (a vez vai para a prévia do carrossel):
  /// [grab] devolve sem fotos e com [aborted]. Termina quando a conexão já
  /// foi fechada.
  Future<void> abort() {
    _abort = true;
    // Se o mpv não responder, não prende a prévia.
    return (_running?.future ?? Future<void>.value()).timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
  }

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
  Future<({List<Uint8List> shots, bool notFound, bool aborted})> grab(
    String url, {
    Duration timeout = const Duration(seconds: 15),
    Duration gap = const Duration(seconds: 1),
  }) async {
    const List<Uint8List> none = <Uint8List>[];
    _abort = false;
    if (_disposed) return (shots: none, notFound: false, aborted: false);
    final Completer<void> running = _running = Completer<void>();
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
      while (!_disposed &&
          !_abort &&
          !failed &&
          DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // Foto já no primeiro quadro: o mpv só mostra a partir de um quadro
        // completo (medido: nunca sai cinza), e ele chega em ~2 s.
        if (_p.state.width == null || _p.state.width == 0) continue;
        final Uint8List? img = await _p.screenshot(format: 'image/jpeg');
        if (img == null || img.length <= 2000) continue;
        // A segunda, um pouco depois, dá a ideia de movimento no cartão.
        await Future<void>.delayed(gap);
        if (_disposed || _abort || failed) {
          return (shots: <Uint8List>[img], notFound: false, aborted: false);
        }
        final Uint8List? img2 = await _p.screenshot(format: 'image/jpeg');
        return (
          shots: <Uint8List>[img, if (img2 != null && img2.length > 2000) img2],
          notFound: false,
          aborted: false,
        );
      }
      return (shots: none, notFound: notFound, aborted: _abort);
    } on Object {
      return (shots: none, notFound: notFound, aborted: _abort);
    } finally {
      await err.cancel();
      await log.cancel();
      if (!_disposed) await _p.stop();
      running.complete();
    }
  }

  /// Fecha o player depois da foto em andamento parar: liberar o mpv no
  /// meio de um comando pode derrubar o app.
  Future<void> dispose() async {
    if (_disposed) return;
    await abort();
    // Outra chamada pode ter fechado durante a espera.
    if (_disposed) return;
    _disposed = true;
    await _p.dispose();
  }
}

/// Quadros do vídeo capturados da tela (largura, altura, RGBA) em JPEG,
/// fora da tela.
Future<List<Uint8List>> encodeFrames(List<(int, int, Uint8List)> frames) =>
    compute(_encode, frames);

List<Uint8List> _encode(List<(int, int, Uint8List)> frames) => <Uint8List>[
  for (final (int w, int h, Uint8List rgba) in frames)
    img.encodeJpg(
      img.Image.fromBytes(
        width: w,
        height: h,
        bytes: rgba.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      ),
      quality: 85,
    ),
];

/// O quadro de um vídeo desenhado dentro de [boundary] (um RepaintBoundary
/// de largura [width]), em 640 px de largura (RGBA). Com a placa de vídeo
/// decodificando o mpv não tira foto (medido: volta vazia); a imagem da tela
/// serve. null se não está desenhado ou ainda está escuro.
Future<(int, int, Uint8List)?> grabFrame(
  GlobalKey boundary,
  double width,
) async {
  final RenderObject? r = boundary.currentContext?.findRenderObject();
  if (r is! RenderRepaintBoundary) return null;
  try {
    final ui.Image im = await r.toImage(pixelRatio: 640 / width);
    final int w = im.width;
    final int h = im.height;
    final ByteData? bytes = await im.toByteData();
    im.dispose();
    if (bytes == null) return null;
    // Amostra: pelo menos 5% dos pontos com alguma luz.
    int lit = 0;
    int seen = 0;
    for (int i = 0; i + 3 < bytes.lengthInBytes; i += 4 * 97) {
      seen++;
      if (bytes.getUint8(i) + bytes.getUint8(i + 1) + bytes.getUint8(i + 2) >
          45) {
        lit++;
      }
    }
    if (lit * 20 < seen) return null;
    return (w, h, bytes.buffer.asUint8List());
  } on Object {
    return null;
  }
}
