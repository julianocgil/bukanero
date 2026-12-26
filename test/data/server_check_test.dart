import 'dart:io';

import 'package:bukanero/data/server_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // O flutter_test troca o HttpClient por um falso; aqui a rede é local.
  setUp(() => HttpOverrides.global = null);

  test('no ar, com erro de gateway e desligado', () async {
    int status = 200;
    final List<Uri> asked = <Uri>[];
    final HttpServer s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((HttpRequest r) {
      asked.add(r.uri);
      r.response.statusCode = status;
      r.response.close();
    });
    final String url = 'http://127.0.0.1:${s.port}/live/fulano/segredo/1.ts';
    expect(await serverUp(url), isTrue);
    // Recusar a raiz não é estar fora do ar.
    status = 403;
    expect(await serverUp(url), isTrue);
    status = 502;
    expect(await serverUp(url), isFalse);
    // Usuário e senha não vão na pergunta.
    expect(asked.map((Uri u) => u.toString()).toSet(), <String>{'/'});
    await s.close(force: true);
    expect(await serverUp(url), isFalse);
  });

  test('conecta e fica calado: não dá para dizer que caiu', () async {
    final ServerSocket s = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    s.listen((Socket _) {});
    addTearDown(s.close);
    expect(
      await serverUp(
        'http://127.0.0.1:${s.port}/x',
        timeout: const Duration(milliseconds: 300),
      ),
      isTrue,
    );
  });

  test('arquivo local não tem servidor', () async {
    expect(await serverUp('/tmp/a.ts'), isTrue);
  });

  test('lista recusada, vazia ou trocada por aviso', () async {
    int status = 200;
    String body = '#EXTM3U\n#EXTINF:-1,Canal\nhttp://s/live/u/p/1.ts\n';
    final HttpServer s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((HttpRequest r) {
      r.response.statusCode = status;
      r.response.write(body);
      r.response.close();
    });
    final String url = 'http://127.0.0.1:${s.port}/get.php?username=u';
    expect(await listRefused(url), isFalse);
    body = '';
    expect(await listRefused(url), isTrue);
    body = '<html>conta suspensa</html>';
    expect(await listRefused(url), isTrue);
    status = 404;
    expect(await listRefused(url), isTrue);
    // Pedidos demais, sem conexão ou lista em arquivo: não dá para afirmar.
    status = 429;
    expect(await listRefused(url), isFalse);
    await s.close(force: true);
    expect(await listRefused(url), isFalse);
    expect(await listRefused('/tmp/lista.m3u'), isFalse);
  });
}
