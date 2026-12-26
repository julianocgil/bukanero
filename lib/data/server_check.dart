import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'download.dart';

/// O servidor de [url] responde? Pergunta só pela raiz dele (sem usuário,
/// senha ou canal), o que não ocupa tela do plano.
///
/// Na dúvida diz que sim: só é "fora do ar" o que não deixa conectar (também
/// sem internet) ou responde que o serviço caiu. Quem recusa a raiz, ou
/// conecta e fica calado, pode estar funcionando.
Future<bool> serverUp(
  String url, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final Uri? u = Uri.tryParse(url);
  if (u == null || !u.isScheme('http') && !u.isScheme('https')) return true;
  final HttpClient client = HttpClient()..connectionTimeout = timeout;
  try {
    final HttpClientRequest req = await client.openUrl(
      'HEAD',
      Uri(scheme: u.scheme, host: u.host, port: u.port, path: '/'),
    );
    req.followRedirects = false;
    final HttpClientResponse res = await req.close().timeout(timeout);
    final int s = res.statusCode;
    // 502 a 504: o que está na frente não acha o servidor. 520 a 530: idem,
    // na Cloudflare.
    return !(s >= 502 && s <= 504 || s >= 520 && s <= 530);
  } on SocketException {
    return false;
  } on Object {
    return true;
  } finally {
    client.close(force: true);
  }
}

/// O servidor responde mas não entrega nem a lista ([url], a do perfil)?
/// Então o problema é o servidor ou o acesso, não um canal. Lê só o começo.
///
/// Na dúvida (demorou, sem conexão, lista em arquivo) diz que não.
Future<bool> listRefused(
  String url, {
  bool allowInsecure = false,
  Duration timeout = const Duration(seconds: 6),
}) async {
  final Uri? u = Uri.tryParse(url.trim());
  if (u == null || !u.isScheme('http') && !u.isScheme('https')) return false;
  final HttpClient client = HttpClient()
    ..connectionTimeout = timeout
    ..badCertificateCallback = (X509Certificate _, String host, int _) =>
        allowInsecure && host == u.host;
  Future<bool> ask() async {
    for (final String ua in userAgents) {
      final HttpClientRequest req = await client.getUrl(u);
      req.headers.set(HttpHeaders.userAgentHeader, ua);
      final HttpClientResponse res = await req.close();
      final int s = res.statusCode;
      // Pedidos demais: não diz nada sobre o acesso.
      if (s == 429) return false;
      // Recusou este cliente: tenta com outra identidade, como no download.
      if (s != 200) continue;
      final StringBuffer head = StringBuffer();
      await for (final String t in res.transform(
        const Utf8Decoder(allowMalformed: true),
      )) {
        head.write(t);
        if (head.length >= 1024) break;
      }
      return !head.toString().contains('#EXT');
    }
    return true;
  }

  try {
    return await ask().timeout(timeout);
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}
