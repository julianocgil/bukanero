import 'dart:convert';
import 'dart:io';

import 'download.dart';
import 'metadata.dart';
import 'profile_store.dart';

/// Dados do plano no servidor da lista (Xtream): quantas telas o plano
/// permite, quantas estão em uso agora e até quando vale.
class AccountInfo {
  const AccountInfo({
    this.maxConnections,
    this.activeConnections,
    this.expiresAt,
  });

  final int? maxConnections;
  final int? activeConnections;
  final DateTime? expiresAt;

  /// Telas livres agora (nulo se o servidor não informou).
  int? get freeConnections {
    final int? max = maxConnections;
    final int? active = activeConnections;
    if (max == null || active == null) return null;
    return max - active < 0 ? 0 : max - active;
  }
}

int? _int(Object? v) => int.tryParse((v ?? '').toString().trim());

/// Lê o `user_info` da resposta do `player_api.php` sem `action`.
AccountInfo? parseAccountInfo(Object? json) {
  if (json is! Map<String, dynamic>) return null;
  final Object? u = json['user_info'];
  if (u is! Map<String, dynamic>) return null;
  final int? max = _int(u['max_connections']);
  final int? active = _int(u['active_cons']);
  final int? exp = _int(u['exp_date']);
  if (max == null && active == null && exp == null) return null;
  return AccountInfo(
    maxConnections: max,
    activeConnections: active,
    expiresAt: (exp == null || exp <= 0)
        ? null
        : DateTime.fromMillisecondsSinceEpoch(exp * 1000),
  );
}

/// Consulta o plano no próprio servidor da lista. Devolve null se não der.
Future<AccountInfo?> fetchAccountInfo(
  ApiAccess api, {
  bool allowInsecure = false,
}) async {
  final Uri uri = Uri.parse(api.base).replace(
    path: '/player_api.php',
    queryParameters: <String, String>{
      'username': api.user,
      'password': api.pass,
    },
  );
  final File f = File('${dataDir().path}/account_info.json');
  try {
    await downloadFile(uri.toString(), f, allowInsecure: allowInsecure);
    return parseAccountInfo(
      jsonDecode(utf8.decode(await f.readAsBytes(), allowMalformed: true)),
    );
  } on DownloadException {
    return null;
  } on FormatException {
    return null;
  } finally {
    if (f.existsSync()) f.deleteSync();
  }
}
