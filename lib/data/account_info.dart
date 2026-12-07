import 'dart:convert';
import 'dart:io';

import 'download.dart';
import 'metadata.dart';
import 'profile_store.dart';

/// Dados do plano no servidor da lista (Xtream): até quando vale.
class AccountInfo {
  const AccountInfo({this.expiresAt});

  final DateTime? expiresAt;
}

int? _int(Object? v) => int.tryParse((v ?? '').toString().trim());

/// Lê o `user_info` da resposta do `player_api.php` sem `action`.
AccountInfo? parseAccountInfo(Object? json) {
  if (json is! Map<String, dynamic>) return null;
  final Object? u = json['user_info'];
  if (u is! Map<String, dynamic>) return null;
  final int? exp = _int(u['exp_date']);
  if (exp == null || exp <= 0) return null;
  return AccountInfo(
    expiresAt: DateTime.fromMillisecondsSinceEpoch(exp * 1000),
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
