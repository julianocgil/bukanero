import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/channel.dart';
import '../domain/profile.dart';
import 'profile_store.dart';

/// Identifica o cartão (nome e categoria), não a versão: a foto continua
/// valendo quando a versão preferida muda.
String snapshotKey(Channel card) => '${card.group ?? ''}\u0000${card.name}';

/// FNV-1a de 64 bits em hexadecimal: guarda a identidade sem nada da lista.
String _hash(String s) {
  int h = 0xcbf29ce484222325;
  for (final int b in s.codeUnits) {
    h ^= b;
    h *= 0x100000001b3;
  }
  // Sem sinal: o int do Dart tem sinal, e metade dos hashes sairia "-...".
  return (h >>> 32).toRadixString(16).padLeft(8, '0') +
      (h & 0xffffffff).toRadixString(16).padLeft(8, '0');
}

/// Nome de arquivo sem nada da lista.
String snapshotFileName(String key) => '${_hash(key)}.jpg';

String _snapDirPath(Profile p) => '${dataDir().path}/snap_${p.id}';

void deleteSnapshots(Profile p) {
  final Directory d = Directory(_snapDirPath(p));
  if (d.existsSync()) d.deleteSync(recursive: true);
}

/// Fotos do que está passando nos canais ao vivo, uma por cartão; a data do
/// arquivo é a hora da foto.
class SnapshotStore {
  SnapshotStore(this.dir) {
    dir.createSync(recursive: true);
  }

  factory SnapshotStore.forProfile(Profile p) =>
      SnapshotStore(Directory(_snapDirPath(p)));

  final Directory dir;
  final Map<String, DateTime?> _taken = <String, DateTime?>{};

  // Memória do carrossel, por hash: versões fora do ar (404) até quando, e
  // a última versão de cada cartão que abriu.
  File get _stateFile => File('${dir.path}/memoria.json');
  Map<String, int>? _dead;
  Map<String, String>? _good;

  void _load() {
    if (_dead != null) return;
    _dead = <String, int>{};
    _good = <String, String>{};
    try {
      final Object? j = jsonDecode(_stateFile.readAsStringSync());
      if (j is Map<String, dynamic>) {
        final Object? d = j['dead'];
        final Object? g = j['good'];
        if (d is Map<String, dynamic>) {
          for (final MapEntry<String, dynamic> e in d.entries) {
            if (e.value is int) _dead![e.key] = e.value as int;
          }
        }
        if (g is Map<String, dynamic>) {
          for (final MapEntry<String, dynamic> e in g.entries) {
            if (e.value is String) _good![e.key] = e.value as String;
          }
        }
      }
    } on Object {
      return; // sem arquivo (ou estragado): começa vazia
    }
  }

  void _saveState() {
    final File tmp = File('${_stateFile.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode(<String, Object>{'dead': _dead!, 'good': _good!}),
      flush: true,
    );
    tmp.renameSync(_stateFile.path);
  }

  /// A versão em [url] respondeu "não existe" há menos de 24 h.
  bool isDead(String url, {DateTime? now}) {
    _load();
    final int? until = _dead![_hash(url)];
    return until != null &&
        until > (now ?? DateTime.now()).millisecondsSinceEpoch;
  }

  void markDead(
    String url, {
    DateTime? now,
    Duration span = const Duration(hours: 24),
  }) {
    _load();
    _dead![_hash(url)] = (now ?? DateTime.now())
        .add(span)
        .millisecondsSinceEpoch;
    _saveState();
  }

  /// A versão em [url] abriu: deixa de estar fora do ar e passa a ser a
  /// primeira tentativa do cartão [key].
  void markGood(String key, String url) {
    _load();
    final String h = _hash(url);
    final bool changed = _dead!.remove(h) != null || _good![_hash(key)] != h;
    _good![_hash(key)] = h;
    if (changed) _saveState();
  }

  /// Botão Atualizar: tenta de novo os fora do ar.
  void clearDead() {
    _load();
    if (_dead!.isEmpty) return;
    _dead!.clear();
    _saveState();
  }

  /// Versões a tentar para o cartão [key]: a última que abriu primeiro, as
  /// fora do ar de fora (vazio: o cartão está fora do ar).
  List<Channel> versionsToTry(String key, List<Channel> versions) {
    _load();
    final String? good = _good![_hash(key)];
    final List<Channel> alive = <Channel>[
      for (final Channel v in versions)
        if (!isDead(v.url)) v,
    ];
    final int i = alive.indexWhere((Channel v) => _hash(v.url) == good);
    if (i > 0) alive.insert(0, alive.removeAt(i));
    return alive;
  }

  final Map<String, bool> _second = <String, bool>{};

  File fileFor(String key) => File('${dir.path}/${snapshotFileName(key)}');

  /// A segunda foto, tirada logo depois da primeira (pode não haver).
  File secondFor(String key) => File(
    '${dir.path}/${snapshotFileName(key).replaceFirst('.jpg', 'b.jpg')}',
  );

  /// Se há a segunda foto.
  bool hasSecond(String key) =>
      _second[key] ??= takenAt(key) != null && secondFor(key).existsSync();

  /// Quando a foto foi tirada (null se não há).
  DateTime? takenAt(String key) {
    if (_taken.containsKey(key)) return _taken[key];
    final File f = fileFor(key);
    return _taken[key] = f.existsSync() ? f.lastModifiedSync() : null;
  }

  void save(String key, Uint8List bytes, {Uint8List? second, DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final File b = secondFor(key);
    if (second == null) {
      if (b.existsSync()) b.deleteSync();
    } else {
      _write(b, second, at);
    }
    _write(fileFor(key), bytes, at);
    _taken[key] = at;
    _second[key] = second != null;
  }

  static void _write(File f, Uint8List bytes, DateTime at) {
    final File tmp = File('${f.path}.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(f.path);
    f.setLastModifiedSync(at);
  }

  /// Apaga todas as fotos (botão do carrossel); a memória fica.
  void clear() {
    for (final FileSystemEntity e in dir.listSync()) {
      if (e is File && e.path.endsWith('.jpg')) e.deleteSync();
    }
    _taken.clear();
    _second.clear();
  }

  /// Apaga fotos mais velhas que [maxAge] (canais que saíram da lista).
  void prune({Duration maxAge = const Duration(days: 7), DateTime? now}) {
    final DateTime limit = (now ?? DateTime.now()).subtract(maxAge);
    for (final FileSystemEntity e in dir.listSync()) {
      if (e is File &&
          e.path.endsWith('.jpg') &&
          e.lastModifiedSync().isBefore(limit)) {
        e.deleteSync();
      }
    }
    _taken.clear();
    _second.clear();
  }
}

/// Próximo cartão a fotografar: primeiro os que estão na tela sem foto,
/// depois os da tela com foto mais velha que [refresh], depois os de fora da
/// tela na mesma ordem. Cartões em [failedUntil] esperam a vez deles, e os
/// de [busy] já estão sendo fotografados.
Channel? nextSnapshot({
  required List<Channel> cards,
  required Set<String> visible,
  required DateTime? Function(String key) takenAt,
  required Map<String, DateTime> failedUntil,
  required DateTime now,
  Set<String> busy = const <String>{},
  Duration refresh = const Duration(minutes: 5),
}) {
  bool waiting(String k) =>
      busy.contains(k) || (failedUntil[k]?.isAfter(now) ?? false);
  Channel? best(bool onScreen) {
    Channel? oldest;
    DateTime? oldestAt;
    for (final Channel c in cards) {
      final String k = snapshotKey(c);
      if (visible.contains(k) != onScreen || waiting(k)) continue;
      final DateTime? at = takenAt(k);
      if (at == null) return c;
      if (now.difference(at) < refresh) continue;
      if (oldestAt == null || at.isBefore(oldestAt)) {
        oldest = c;
        oldestAt = at;
      }
    }
    return oldest;
  }

  return best(true) ?? best(false);
}
